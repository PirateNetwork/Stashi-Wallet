//! Privacy-preserving network transport layer
//!
//! Ensures all wallet traffic is tunneled through Tor/SOCKS5.

use crate::debug_log::log_debug_event;
use crate::lightwalletd_pins::extract_spki_from_cert_der;
use crate::revocable_stream::RevocableStream;
use crate::tls_connector::{connect_tls, peer_certificate_der};
use crate::{
    DnsConfig, DnsResolver, Error, I2pClient, I2pConfig, Result, TorClient, TorConfig, TorStatus,
};
use http::Uri;
use http_body_util::{BodyExt, Empty};
use hyper::body::{Bytes, Incoming};
use hyper::client::conn::http1;
use hyper::header::{HeaderName, HeaderValue, HOST, LOCATION};
use hyper::{Request, Response};
use hyper_util::rt::TokioIo;
use std::future::Future;
use std::net::SocketAddr;
use std::pin::Pin;
use std::sync::{Arc, RwLock};
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncWrite, AsyncWriteExt};
use tokio::net::TcpStream;
use tokio::sync::{Mutex, OwnedRwLockReadGuard, RwLock as AsyncRwLock};
use tokio_socks::tcp::Socks5Stream;
use tokio_util::sync::CancellationToken;
use tokio_util::task::AbortOnDropHandle;
use tonic::transport::{Channel, Endpoint};
use tower::service_fn;
use tracing::{debug, error, info, warn};

const HTTP_TIMEOUT: Duration = Duration::from_secs(60);
const DOWNLOAD_TIMEOUT: Duration = Duration::from_secs(60 * 60);
const MAX_DOWNLOAD_BYTES: u64 = 1024 * 1024 * 1024;

/// Transport mode
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TransportMode {
    /// Tor (default, most private)
    Tor,
    /// I2P (desktop only)
    I2p,
    /// SOCKS5 proxy
    Socks5,
    /// Direct connection (NOT RECOMMENDED)
    Direct,
}

impl TransportMode {
    /// Reject a transport whose embedded implementation was omitted at build time.
    ///
    /// Host-provided SOCKS5 and direct connections are always available. A missing
    /// private transport never changes the requested mode or falls back to direct.
    pub fn ensure_available(&self) -> Result<()> {
        match self {
            Self::Tor if !cfg!(feature = "embedded-tor") => Err(Error::EmbeddedTorUnavailable),
            Self::I2p if !cfg!(feature = "embedded-i2p") => Err(Error::EmbeddedI2pUnavailable),
            _ => Ok(()),
        }
    }

    /// Get mode name
    pub fn name(&self) -> &str {
        match self {
            Self::Tor => "Tor (Most Private)",
            Self::I2p => "I2P (Desktop Only)",
            Self::Socks5 => "SOCKS5 Proxy",
            Self::Direct => "Direct (Not Private)",
        }
    }

    /// Check if mode is privacy-preserving
    pub fn is_private(&self) -> bool {
        !matches!(self, Self::Direct)
    }
}

/// SOCKS5 configuration
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Socks5Config {
    /// Host address
    pub host: String,
    /// Port
    pub port: u16,
    /// Username (optional)
    pub username: Option<String>,
    /// Password (optional)
    pub password: Option<String>,
}

impl Socks5Config {
    /// Get proxy URL
    pub fn proxy_url(&self) -> String {
        if let (Some(user), Some(pass)) = (&self.username, &self.password) {
            format!("socks5h://{}:{}@{}:{}", user, pass, self.host, self.port)
        } else {
            format!("socks5h://{}:{}", self.host, self.port)
        }
    }
}

/// Transport configuration
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TransportConfig {
    /// Transport mode
    pub mode: TransportMode,
    /// Tor configuration
    pub tor: TorConfig,
    /// I2P configuration (desktop only)
    pub i2p: I2pConfig,
    /// SOCKS5 config (if mode is SOCKS5)
    pub socks5: Option<Socks5Config>,
    /// DNS configuration
    pub dns_config: DnsConfig,
}

impl Default for TransportConfig {
    fn default() -> Self {
        Self {
            mode: TransportMode::Tor,
            tor: TorConfig::default(),
            i2p: I2pConfig::default(),
            socks5: None,
            dns_config: DnsConfig::default(),
        }
    }
}

/// Privacy-preserving transport manager
pub struct TransportManager {
    config: Arc<RwLock<TransportConfig>>,
    tor_client: Arc<RwLock<Option<TorClient>>>,
    i2p_client: Arc<RwLock<Option<I2pClient>>>,
    dns_resolver: Arc<RwLock<DnsResolver>>,
    update_lock: Arc<Mutex<()>>,
    connections: RwLock<ConnectionState>,
    broadcast_lock: Arc<AsyncRwLock<()>>,
}

struct ConnectionState {
    token: CancellationToken,
    retired: bool,
}

#[allow(dead_code)]
fn _assert_transport_manager_send_sync() {
    fn assert_send_sync<T: Send + Sync>() {}
    assert_send_sync::<TransportManager>();
}

fn read_state<T: Clone>(state: &RwLock<T>) -> T {
    state
        .read()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
        .clone()
}

trait AsyncReadWrite: AsyncRead + AsyncWrite {}

impl<T: AsyncRead + AsyncWrite + ?Sized> AsyncReadWrite for T {}

type BoxedStream = Box<dyn AsyncReadWrite + Send + Unpin>;
type ConnectorStream = TokioIo<BoxedStream>;
type ConnectorFuture = Pin<Box<dyn Future<Output = Result<ConnectorStream>> + Send + 'static>>;

impl TransportManager {
    /// Whether this manager still owns the requested transport configuration.
    pub fn matches_config(&self, config: &TransportConfig) -> bool {
        read_state(&self.config) == *config
    }

    /// Create new transport manager
    pub async fn new(config: TransportConfig) -> Result<Self> {
        config.mode.ensure_available()?;
        info!("Creating transport manager: mode={:?}", config.mode);
        let socks5_summary = config
            .socks5
            .as_ref()
            .map(|socks5| {
                let has_auth = socks5.username.as_ref().is_some_and(|u| !u.is_empty())
                    || socks5.password.as_ref().is_some_and(|p| !p.is_empty());
                format!("proxy={}:{} auth={}", socks5.host, socks5.port, has_auth)
            })
            .unwrap_or_else(|| "none".to_string());
        log_debug_event(
            "transport.rs:TransportManager::new",
            "transport_manager_new",
            &format!(
                "mode={:?} dns_provider={} dns_tunnel={} socks5={}",
                config.mode,
                config.dns_config.provider.name(),
                config.dns_config.tunnel_dns,
                socks5_summary
            ),
        );

        // Initialize Tor if enabled
        let tor_client = if config.mode == TransportMode::Tor && config.tor.enabled {
            info!("Initializing embedded Tor client...");
            let client = TorClient::new(config.tor.clone())?;

            // Bootstrap in background
            let client_clone = client.clone();
            tokio::spawn(async move {
                if let Err(e) = client_clone.bootstrap().await {
                    error!("Tor bootstrap failed: {}", e);
                }
            });

            Some(client)
        } else {
            None
        };

        // Initialize I2P if enabled
        let i2p_client = if config.mode == TransportMode::I2p && config.i2p.enabled {
            info!("Initializing embedded I2P router...");
            // Startup is performed by `ensure_ready` after this manager has
            // been installed as the single global owner. Starting here would
            // let a discarded racing manager orphan its native i2pd process.
            Some(I2pClient::new(config.i2p.clone())?)
        } else {
            None
        };

        let dns_resolver = DnsResolver::new(config.dns_config.clone());

        Ok(Self {
            config: Arc::new(RwLock::new(config)),
            tor_client: Arc::new(RwLock::new(tor_client)),
            i2p_client: Arc::new(RwLock::new(i2p_client)),
            dns_resolver: Arc::new(RwLock::new(dns_resolver)),
            update_lock: Arc::new(Mutex::new(())),
            connections: RwLock::new(ConnectionState {
                token: CancellationToken::new(),
                retired: false,
            }),
            broadcast_lock: Arc::new(AsyncRwLock::new(())),
        })
    }

    /// Immediately retire all streams and pending connections owned by this manager.
    /// A retired manager cannot be reused after a later transport selection.
    pub fn invalidate_connections(&self) {
        let mut state = self.connections.write().unwrap_or_else(|p| p.into_inner());
        state.retired = true;
        state.token.cancel();
    }

    /// Whether this manager has been retired by a newer transport selection.
    pub fn is_invalidated(&self) -> bool {
        self.connections
            .read()
            .unwrap_or_else(|p| p.into_inner())
            .retired
    }

    fn connection_token(&self) -> Result<CancellationToken> {
        let state = self.connections.read().unwrap_or_else(|p| p.into_inner());
        if state.retired || state.token.is_cancelled() {
            return Err(retired_connection_error());
        }
        Ok(state.token.clone())
    }

    /// Get current transport mode
    pub async fn mode(&self) -> TransportMode {
        self.config
            .read()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .mode
    }

    /// Check if transport is privacy-preserving
    pub async fn is_private(&self) -> bool {
        self.config
            .read()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .mode
            .is_private()
    }

    async fn ensure_tor_bootstrapped(self: Arc<Self>, config: TransportConfig) -> Result<()> {
        let (client, token) = {
            // Keep selection/publication atomic with update_config, but never
            // hold this lock across the potentially long bootstrap itself.
            let _update_guard = Arc::clone(&self.update_lock).lock_owned().await;
            let token = self.connection_token()?;
            if !self.matches_config(&config) {
                return Err(Error::Network(
                    "Transport changed before Tor startup".to_string(),
                ));
            }
            let mut current = self
                .tor_client
                .write()
                .unwrap_or_else(|poisoned| poisoned.into_inner());
            if let Some(client) = current.as_ref() {
                (client.clone(), token)
            } else {
                log_debug_event(
                    "transport.rs:TransportManager::ensure_tor_bootstrapped",
                    "transport_update_config_tor_recreate",
                    "mode=Tor reason=missing_client",
                );
                let client = TorClient::new(config.tor)?;
                *current = Some(client.clone());
                (client, token)
            }
        };

        #[cfg(feature = "embedded-tor")]
        if let Ok(_guard) = self.broadcast_lock.try_write() {
            client
                .retry_failed_access(tokio::time::Instant::now())
                .await;
        }
        let status = client.status().await;
        if matches!(status, TorStatus::Ready) {
            if token.is_cancelled() {
                return Err(retired_connection_error());
            }
            log_debug_event(
                "transport.rs:TransportManager::ensure_tor_bootstrapped",
                "transport_update_config_skip",
                &format!(
                    "mode={:?} reason=config_unchanged status=ready",
                    config.mode
                ),
            );
            return Ok(());
        }

        log_debug_event(
            "transport.rs:TransportManager::ensure_tor_bootstrapped",
            "transport_update_config_tor_ensure",
            &format!("mode={:?} status={:?}", config.mode, status),
        );
        tokio::select! {
            biased;
            _ = token.cancelled() => Err(retired_connection_error()),
            result = client.bootstrap() => result,
        }
    }

    async fn ensure_i2p_started(self: Arc<Self>, config: TransportConfig) -> Result<()> {
        let (client, token) = {
            // Publish a replacement before startup so update_config can see
            // and shut it down if the user changes mode while I2P is starting.
            let _update_guard = Arc::clone(&self.update_lock).lock_owned().await;
            let token = self.connection_token()?;
            if !self.matches_config(&config) {
                return Err(Error::Network(
                    "Transport changed before I2P startup".to_string(),
                ));
            }
            let mut current = self
                .i2p_client
                .write()
                .unwrap_or_else(|poisoned| poisoned.into_inner());
            if let Some(client) = current.as_ref() {
                (client.clone(), token)
            } else {
                let client = I2pClient::new(config.i2p)?;
                *current = Some(client.clone());
                (client, token)
            }
        };

        tokio::select! {
            biased;
            _ = token.cancelled() => Err(retired_connection_error()),
            result = client.start() => result,
        }
    }

    /// Ensure the active transport has completed any required startup.
    pub async fn ensure_ready(self: Arc<Self>) -> Result<()> {
        self.connection_token()?;
        let config = self
            .config
            .read()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .clone();
        match config.mode {
            TransportMode::Tor if config.tor.enabled => {
                self.clone().ensure_tor_bootstrapped(config).await?;
            }
            TransportMode::I2p if config.i2p.enabled => {
                self.clone().ensure_i2p_started(config).await?;
            }
            _ => {}
        }
        Ok(())
    }

    /// Update transport configuration
    pub async fn update_config(self: Arc<Self>, config: TransportConfig) -> Result<()> {
        config.mode.ensure_available()?;
        // Serialize config mutations to avoid concurrent Tor/I2P re-initialization
        // during rapid transport switches or parallel connection attempts.
        let _update_guard = Arc::clone(&self.update_lock).lock_owned().await;
        self.connection_token()?;
        let current_config = self
            .config
            .read()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .clone();
        if current_config == config {
            log_debug_event(
                "transport.rs:TransportManager::update_config",
                "transport_update_config_skip",
                &format!("mode={:?} reason=config_unchanged", config.mode),
            );
            return Ok(());
        }

        info!("Updating transport config: mode={:?}", config.mode);
        let socks5_summary = config
            .socks5
            .as_ref()
            .map(|socks5| {
                let has_auth = socks5.username.as_ref().is_some_and(|u| !u.is_empty())
                    || socks5.password.as_ref().is_some_and(|p| !p.is_empty());
                format!("proxy={}:{} auth={}", socks5.host, socks5.port, has_auth)
            })
            .unwrap_or_else(|| "none".to_string());
        log_debug_event(
            "transport.rs:TransportManager::update_config",
            "transport_update_config",
            &format!(
                "mode={:?} dns_provider={} dns_tunnel={} socks5={}",
                config.mode,
                config.dns_config.provider.name(),
                config.dns_config.tunnel_dns,
                socks5_summary
            ),
        );

        // Constructors validate the next configuration without starting a
        // native transport. Do this before retiring the current clients so a
        // malformed replacement cannot leave the manager half-configured.
        let next_tor = if config.mode == TransportMode::Tor && config.tor.enabled {
            info!("Initializing Tor client...");
            Some(TorClient::new(config.tor.clone())?)
        } else {
            None
        };
        let next_i2p = if config.mode == TransportMode::I2p && config.i2p.enabled {
            info!("Initializing I2P router...");
            Some(I2pClient::new(config.i2p.clone())?)
        } else {
            None
        };

        // Retire the old epoch before any asynchronous shutdown. Connectors
        // snapshot this token together with the configuration under the same
        // lock; none can pair an old mode with a fresh connection token.
        self.connections
            .write()
            .unwrap_or_else(|p| p.into_inner())
            .token
            .cancel();

        // Detach old clients before awaiting shutdown so any connector created
        // after this point cannot capture a transport that is being retired.
        let tor_current = self
            .tor_client
            .write()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .take();
        if let Some(tor) = tor_current {
            tor.shutdown().await;
        }

        let i2p_current = self
            .i2p_client
            .write()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .take();
        if let Some(i2p) = i2p_current {
            i2p.shutdown().await;
        }

        // Publish the new mode and fresh client handles without waiting for a
        // potentially minutes-long bootstrap. bootstrap_transport/connector
        // calls own readiness; a subsequent mode change can therefore acquire
        // update_lock immediately and cancel those clients via shutdown.
        let mut connections = self.connections.write().unwrap_or_else(|p| p.into_inner());
        if connections.retired {
            return Err(retired_connection_error());
        }
        *self
            .tor_client
            .write()
            .unwrap_or_else(|poisoned| poisoned.into_inner()) = next_tor;
        *self
            .i2p_client
            .write()
            .unwrap_or_else(|poisoned| poisoned.into_inner()) = next_i2p;

        // Update DNS resolver
        self.dns_resolver
            .write()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .set_config(config.dns_config.clone());

        // Update config
        *self
            .config
            .write()
            .unwrap_or_else(|poisoned| poisoned.into_inner()) = config;
        connections.token = CancellationToken::new();

        Ok(())
    }

    /// Create a snapshot HTTP client with the configured transport.
    ///
    /// A returned `reqwest::Client` cannot be revoked when transport settings
    /// change. Wallet requests must use [`Self::fetch_url_bytes`] instead, which
    /// cancels connections when their transport is retired.
    pub async fn create_http_client(&self) -> Result<reqwest::Client> {
        self.connection_token()?;
        let config = read_state(&self.config);

        let mut client_builder = reqwest::Client::builder()
            .use_rustls_tls()
            .timeout(std::time::Duration::from_secs(60));

        match config.mode {
            TransportMode::Tor => {
                let tor = read_state(&self.tor_client);
                if let Some(tor) = tor {
                    if !tor.clone().is_ready().await {
                        warn!("Tor is not ready yet, waiting...");
                        // In production, we'd wait or return error
                    }

                    return Err(Error::Network(
                        "HTTP over Tor requires Arti stream integration (not available via SOCKS5)"
                            .to_string(),
                    ));
                } else {
                    return Err(Error::Network("Tor client not initialized".to_string()));
                }
            }
            TransportMode::I2p => {
                let i2p = read_state(&self.i2p_client)
                    .ok_or_else(|| Error::Network("I2P router not initialized".to_string()))?;
                i2p.clone().start().await?;
                let proxy = i2p.clone().proxy_config().await;
                let proxy_url = proxy.proxy_url();
                debug!("Creating HTTP client with I2P proxy");

                let proxy = reqwest::Proxy::all(&proxy_url)
                    .map_err(|e| Error::Network(format!("Failed to create I2P proxy: {}", e)))?;

                client_builder = client_builder.proxy(proxy);
            }
            TransportMode::Socks5 => {
                if let Some(ref socks5) = config.socks5 {
                    let proxy_url = socks5.proxy_url();
                    debug!("Creating HTTP client with SOCKS5 proxy");

                    let proxy = reqwest::Proxy::all(&proxy_url).map_err(|e| {
                        Error::Network(format!("Failed to create SOCKS5 proxy: {}", e))
                    })?;

                    client_builder = client_builder.proxy(proxy);
                } else {
                    return Err(Error::Network("SOCKS5 config not provided".to_string()));
                }
            }
            TransportMode::Direct => {
                warn!("Creating HTTP client with DIRECT mode - privacy not guaranteed!");
                // No proxy
            }
        }

        client_builder
            .build()
            .map_err(|e| Error::Network(format!("Failed to create HTTP client: {}", e)))
    }

    /// Fetch arbitrary HTTP(S) bytes using the configured transport.
    pub async fn fetch_url_bytes(
        &self,
        url: &str,
        headers: &[(String, String)],
    ) -> Result<Vec<u8>> {
        // Use revocable streams for HTTP as well as gRPC. A pooled reqwest
        // client would retain its original route after a transport change.
        let token = self.connection_token()?;
        tokio::select! {
            biased;
            _ = token.cancelled() => Err(retired_connection_error()),
            result = tokio::time::timeout(HTTP_TIMEOUT, async {
                let (response, _connection) = open_http_response(self, url, headers).await?;
                let body = response.into_body().collect().await
                    .map_err(|e| Error::Network(format!("HTTP body read failed: {e}")))?;
                Ok(body.to_bytes().to_vec())
            }) => {
                result.map_err(|_| Error::Network("HTTP request timed out".to_string()))?
            }
        }
    }

    /// Stream a download using the selected transport. The caller must stage
    /// the output and discard it if the response fails or the route changes.
    pub async fn download_url_to(
        &self,
        url: &str,
        headers: &[(String, String)],
        output: &mut (impl AsyncWrite + Unpin),
    ) -> Result<()> {
        let token = self.connection_token()?;
        tokio::select! {
            biased;
            _ = token.cancelled() => Err(retired_connection_error()),
            result = tokio::time::timeout(DOWNLOAD_TIMEOUT, async {
                let (response, _connection) = open_http_response(self, url, headers).await?;
                if response.status() != http::StatusCode::OK {
                    return Err(Error::Network(format!("Unexpected HTTP download status {}", response.status())));
                }
                copy_http_body(response.into_body(), output, HTTP_TIMEOUT).await
            }) => {
                result.map_err(|_| Error::Network("HTTP download timed out".to_string()))?
            }
        }
    }

    fn grpc_connector(
        &self,
    ) -> impl tower::Service<Uri, Response = ConnectorStream, Error = Error, Future = ConnectorFuture>
           + Clone
           + Send
           + 'static {
        let connections = self.connections.read().unwrap_or_else(|p| p.into_inner());
        let token = connections.token.clone();
        let config = read_state(&self.config);
        let tor_client = read_state(&self.tor_client);
        let i2p_client = read_state(&self.i2p_client);
        let dns_config = config.dns_config.clone();
        let socks5_config = config.socks5.clone();
        let mode = config.mode;

        service_fn(move |uri: Uri| -> ConnectorFuture {
            let token = token.clone();
            let tor_client = tor_client.clone();
            let i2p_client = i2p_client.clone();
            let dns_config = dns_config.clone();
            let socks5_config = socks5_config.clone();
            Box::pin(async move {
                let connecting = async move {
                    match mode {
                        TransportMode::Tor => {
                            let tor = tor_client.ok_or_else(|| {
                                Error::Network("Tor client not initialized".to_string())
                            })?;
                            connect_via_tor(tor, uri).await
                        }
                        TransportMode::I2p => {
                            let i2p = i2p_client.ok_or_else(|| {
                                Error::Network("I2P router not initialized".to_string())
                            })?;
                            connect_via_i2p(i2p, uri).await
                        }
                        TransportMode::Socks5 => {
                            let socks5 = socks5_config.ok_or_else(|| {
                                Error::Network("SOCKS5 config not provided".to_string())
                            })?;
                            connect_via_socks5(socks5, uri).await
                        }
                        TransportMode::Direct => connect_direct(dns_config, mode, uri).await,
                    }
                };
                tokio::select! {
                    biased;
                    _ = token.cancelled() => Err(retired_connection_error()),
                    result = connecting => result.map(|stream| {
                        let stream: BoxedStream = Box::new(RevocableStream::new(stream.into_inner(), token.clone()));
                        TokioIo::new(stream)
                    }),
                }
            })
        })
    }

    fn log_grpc_channel_creation(&self, endpoint: &Endpoint, lazy: bool) {
        let config = read_state(&self.config);
        debug!("Creating gRPC channel via {:?}", config.mode);
        log_debug_event(
            "transport.rs:TransportManager::create_grpc_channel",
            "grpc_channel_create",
            &format!(
                "mode={:?} endpoint={} dns_provider={} dns_tunnel={} lazy={}",
                config.mode,
                endpoint.uri(),
                config.dns_config.provider.name(),
                config.dns_config.tunnel_dns,
                lazy
            ),
        );
    }

    /// Create a gRPC channel and wait for its transport connection.
    pub async fn create_grpc_channel(self: Arc<Self>, endpoint: Endpoint) -> Result<Channel> {
        self.log_grpc_channel_creation(&endpoint, false);
        let connector = self.grpc_connector();

        endpoint
            .connect_with_connector(connector)
            .await
            .map_err(|e| {
                Error::Network(format!(
                    "gRPC connection failed: {}",
                    format_error_chain(&e)
                ))
            })
    }

    /// Create a gRPC channel whose first RPC establishes the transport.
    ///
    /// This is used by concurrent health probes, which immediately issue an
    /// RPC and therefore observe the same connection and TLS failures.
    pub fn create_grpc_channel_lazy(self: Arc<Self>, endpoint: Endpoint) -> Channel {
        self.log_grpc_channel_creation(&endpoint, true);
        let connector = self.grpc_connector();

        endpoint.connect_with_connector_lazy(connector)
    }

    /// Open a raw stream using the configured transport mode.
    async fn open_stream(&self, host: String, port: u16) -> Result<BoxedStream> {
        let (config, tor_client, i2p_client, token) = {
            let connections = self.connections.read().unwrap_or_else(|p| p.into_inner());
            if connections.retired || connections.token.is_cancelled() {
                return Err(retired_connection_error());
            }
            (
                read_state(&self.config),
                read_state(&self.tor_client),
                read_state(&self.i2p_client),
                connections.token.clone(),
            )
        };
        let connecting = async move {
            match config.mode {
                TransportMode::Tor => {
                    let tor = tor_client
                        .ok_or_else(|| Error::Network("Tor client not initialized".to_string()))?;
                    connect_tor_stream(tor, &host, port).await
                }
                TransportMode::I2p => {
                    let i2p = i2p_client
                        .ok_or_else(|| Error::Network("I2P router not initialized".to_string()))?;
                    connect_i2p_stream(i2p, &host, port).await
                }
                TransportMode::Socks5 => {
                    let socks5 = config
                        .socks5
                        .ok_or_else(|| Error::Network("SOCKS5 config not provided".to_string()))?;
                    connect_socks5_stream(socks5, &host, port).await
                }
                TransportMode::Direct => {
                    connect_direct_stream(config.dns_config, &host, port).await
                }
            }
        };
        tokio::select! {
            biased;
            _ = token.cancelled() => Err(retired_connection_error()),
            result = connecting => result.map(|stream| Box::new(RevocableStream::new(stream, token.clone())) as BoxedStream),
        }
    }

    /// Fetch the SPKI pin from the server using the configured transport.
    ///
    /// The certificate must be trusted by webPKI roots and valid for `server_name`,
    /// which may differ from the hostname used to route the connection.
    pub async fn fetch_spki_pin(
        self: Arc<Self>,
        host: String,
        port: u16,
        server_name: String,
    ) -> Result<String> {
        let stream = self.clone().open_stream(host, port).await?;
        // A pin is an additional constraint on a normally valid TLS identity.
        // Validate the supplied TLS hostname, independently of the route host.
        let stream = connect_tls(&server_name, stream).await?;
        let der = peer_certificate_der(&stream)?;
        extract_spki_from_cert_der(&der)
    }

    /// Resolve hostname via configured DNS
    pub async fn resolve_host(&self, hostname: &str) -> Result<Vec<std::net::IpAddr>> {
        let token = self.connection_token()?;
        let resolver = read_state(&self.dns_resolver);
        tokio::select! {
            biased;
            _ = token.cancelled() => Err(retired_connection_error()),
            result = resolver.resolve(hostname) => result,
        }
    }

    /// Get Tor bootstrap status
    pub async fn tor_status(&self) -> Option<crate::tor::TorStatus> {
        let tor = read_state(&self.tor_client);
        if let Some(tor) = tor {
            Some(tor.status().await)
        } else {
            None
        }
    }

    /// Get I2P startup status
    pub async fn i2p_status(&self) -> Option<crate::i2p::I2pStatus> {
        let i2p = read_state(&self.i2p_client);
        if let Some(i2p) = i2p {
            Some(i2p.status().await)
        } else {
            None
        }
    }

    /// Keep a manual circuit switch from interrupting an accepted broadcast
    /// before its response arrives. Callers retain the same signed transaction
    /// when a request fails for any other reason.
    pub async fn acquire_broadcast_guard(&self) -> Result<OwnedRwLockReadGuard<()>> {
        let guard = Arc::clone(&self.broadcast_lock).read_owned().await;
        self.connection_token()?;
        Ok(guard)
    }

    /// Rotate Tor circuits and retire old channels after active broadcasts finish.
    pub async fn rotate_tor_exit(&self) -> Result<()> {
        // Coordinate circuit isolation and epoch replacement with config
        // publication, so rotation cannot resurrect a retired connection epoch.
        let _broadcast_guard = self.broadcast_lock.write().await;
        let _update_guard = self.update_lock.lock().await;
        self.connection_token()?;
        let mode = read_state(&self.config).mode;
        if mode != TransportMode::Tor {
            log_debug_event(
                "transport.rs:TransportManager::rotate_tor_exit",
                "tor_exit_rotate_skip",
                &format!("mode={:?}", mode),
            );
            return Err(Error::Network(format!(
                "Tor exit rotation requested while mode is {:?}",
                mode
            )));
        }

        let tor = read_state(&self.tor_client)
            .ok_or_else(|| Error::Network("Tor client not initialized".to_string()))?;
        log_debug_event(
            "transport.rs:TransportManager::rotate_tor_exit",
            "tor_exit_rotate_start",
            "mode=Tor",
        );

        tor.clone().rotate_exit().await;

        // HTTP/2 connections outlive individual RPCs. Retire those connections
        // so future RPCs cannot keep using the previous circuit isolation.
        {
            let mut connections = self.connections.write().unwrap_or_else(|p| p.into_inner());
            if connections.retired {
                return Err(retired_connection_error());
            }
            connections.token.cancel();
            connections.token = CancellationToken::new();
        }

        Ok(())
    }

    /// Shutdown transport (cleanup)
    pub async fn shutdown(&self) {
        self.invalidate_connections();
        let _update_guard = self.update_lock.lock().await;
        info!("Shutting down transport manager...");

        if let Some(tor) = read_state(&self.tor_client) {
            tor.shutdown().await;
        }
        *self
            .tor_client
            .write()
            .unwrap_or_else(|poisoned| poisoned.into_inner()) = None;
        if let Some(i2p) = read_state(&self.i2p_client) {
            i2p.shutdown().await;
        }
        *self
            .i2p_client
            .write()
            .unwrap_or_else(|poisoned| poisoned.into_inner()) = None;
    }
}

fn retired_connection_error() -> Error {
    Error::Network("Transport selection changed; connection retired".to_string())
}

fn format_error_chain(error: &(dyn std::error::Error + 'static)) -> String {
    let mut message = error.to_string();
    let mut source = error.source();
    while let Some(cause) = source {
        let cause = cause.to_string();
        if !cause.is_empty() && !message.contains(&cause) {
            message.push_str(": ");
            message.push_str(&cause);
        }
        source = source.and_then(std::error::Error::source);
    }
    message
}

type HttpResponse = (Response<Incoming>, AbortOnDropHandle<()>);

async fn open_http_response(
    manager: &TransportManager,
    url: &str,
    headers: &[(String, String)],
) -> Result<HttpResponse> {
    let mut current = reqwest::Url::parse(url)
        .map_err(|e| Error::Network(format!("Invalid URL '{}': {}", url, e)))?;
    let mut headers = headers.to_vec();

    for _ in 0..=5 {
        let (response, connection) = tokio::time::timeout(
            HTTP_TIMEOUT,
            request_http_response(manager, &current, &headers),
        )
        .await
        .map_err(|_| Error::Network("HTTP request timed out".to_string()))??;
        let status = response.status();

        if status.is_redirection() {
            let location = response
                .headers()
                .get(LOCATION)
                .and_then(|value| value.to_str().ok())
                .ok_or_else(|| Error::Network("Invalid HTTP redirect location".to_string()))?;
            let next = current
                .join(location)
                .map_err(|_| Error::Network("Invalid HTTP redirect target".to_string()))?;
            if current.scheme() == "https" && next.scheme() != "https" {
                return Err(Error::Network(
                    "Refusing insecure HTTP redirect".to_string(),
                ));
            }
            if current.origin() != next.origin() {
                // Custom headers may contain API keys under arbitrary names.
                // Never forward caller-supplied headers to a different origin.
                headers.clear();
            }
            current = next;
            continue;
        }

        if !status.is_success() {
            return Err(Error::Network(format!(
                "HTTP request failed with status {status}",
            )));
        }

        return Ok((response, connection));
    }

    Err(Error::Network("Too many HTTP redirects".to_string()))
}

async fn request_http_response(
    manager: &TransportManager,
    url: &reqwest::Url,
    headers: &[(String, String)],
) -> Result<HttpResponse> {
    let host = url
        .host_str()
        .ok_or_else(|| Error::Network(format!("URL '{}' is missing a host", url)))?;
    // URL authorities retain IPv6 brackets, but DNS, SOCKS and TLS need the
    // literal address without them. Keep the brackets in the HTTP Host header.
    let connection_host = host
        .strip_prefix('[')
        .and_then(|host| host.strip_suffix(']'))
        .unwrap_or(host);
    let port = url
        .port_or_known_default()
        .ok_or_else(|| Error::Network(format!("URL '{}' is missing a port", url)))?;

    let mut path = url.path().to_string();
    if path.is_empty() {
        path.push('/');
    }
    if let Some(query) = url.query() {
        path.push('?');
        path.push_str(query);
    }

    let default_port = match url.scheme() {
        "http" => 80,
        "https" => 443,
        other => {
            return Err(Error::Network(format!(
                "Unsupported URL scheme '{}' for '{}'",
                other, url
            )))
        }
    };

    let host_header = if port == default_port {
        host.to_string()
    } else {
        format!("{}:{}", host, port)
    };

    let stream = manager
        .open_stream(connection_host.to_string(), port)
        .await?;

    let mut request = Request::builder().method("GET").uri(path);
    request = request.header(HOST, host_header);

    for (name, value) in headers {
        let header_name = HeaderName::try_from(name.as_str())
            .map_err(|e| Error::Network(format!("Invalid header name '{}': {}", name, e)))?;
        let header_value = HeaderValue::from_str(value)
            .map_err(|e| Error::Network(format!("Invalid value for header '{}': {}", name, e)))?;
        request = request.header(header_name, header_value);
    }

    let request = request
        .body(Empty::<Bytes>::new())
        .map_err(|e| Error::Network(format!("Failed to build HTTP request: {}", e)))?;

    if url.scheme() == "https" {
        let tls_stream = connect_tls(connection_host, stream).await?;
        send_http_request(TokioIo::new(tls_stream), request).await
    } else {
        send_http_request(TokioIo::new(stream), request).await
    }
}

async fn send_http_request<T>(
    io: TokioIo<T>,
    request: Request<Empty<Bytes>>,
) -> Result<HttpResponse>
where
    T: AsyncRead + AsyncWrite + Unpin + Send + 'static,
{
    let (mut sender, conn) = http1::handshake(io)
        .await
        .map_err(|e| Error::Network(format!("HTTP handshake failed: {}", e)))?;

    let connection = AbortOnDropHandle::new(tokio::spawn(async move {
        if let Err(err) = conn.await {
            warn!("HTTP tunnel connection error: {}", err);
        }
    }));

    let response = sender
        .send_request(request)
        .await
        .map_err(|e| Error::Network(format!("HTTP request failed: {}", e)))?;

    Ok((response, connection))
}

async fn copy_http_body(
    mut body: Incoming,
    output: &mut (impl AsyncWrite + Unpin),
    idle_timeout: Duration,
) -> Result<()> {
    let mut bytes_written = 0;
    while let Some(frame) = tokio::time::timeout(idle_timeout, body.frame())
        .await
        .map_err(|_| Error::Network("HTTP download stopped receiving data".to_string()))?
    {
        let frame = frame.map_err(|e| Error::Network(format!("HTTP body read failed: {e}")))?;
        if let Ok(data) = frame.into_data() {
            bytes_written += data.len() as u64;
            if bytes_written > MAX_DOWNLOAD_BYTES {
                return Err(Error::Network(
                    "HTTP download exceeds the size limit".to_string(),
                ));
            }
            output
                .write_all(&data)
                .await
                .map_err(|e| Error::Network(format!("Could not write HTTP download: {e}")))?;
        }
    }
    Ok(())
}

fn uri_host_port(uri: &Uri) -> Result<(String, u16)> {
    let host = uri
        .host()
        .ok_or_else(|| Error::Network("Endpoint missing host".to_string()))?
        .to_string();
    let port = uri.port_u16().unwrap_or_else(|| {
        if uri.scheme_str() == Some("https") {
            443
        } else {
            80
        }
    });
    Ok((host, port))
}

async fn connect_direct(
    mut dns_config: DnsConfig,
    mode: TransportMode,
    uri: Uri,
) -> Result<ConnectorStream> {
    let (host, port) = uri_host_port(&uri)?;
    let dns_provider = dns_config.provider.name().to_string();
    let leak_guard = mode != TransportMode::Direct;
    log_debug_event(
        "transport.rs:connect_direct",
        "connect_direct_start",
        &format!(
            "host={} port={} dns_provider={} dns_tunnel={} mode={:?} leak_guard={}",
            host, port, dns_provider, dns_config.tunnel_dns, mode, leak_guard
        ),
    );
    if leak_guard {
        log_debug_event(
            "transport.rs:connect_direct",
            "connect_direct_leak_guard",
            &format!("host={} port={} mode={:?}", host, port, mode),
        );
    }

    if let Ok(ip) = host.parse() {
        let addr = SocketAddr::new(ip, port);
        let stream = TcpStream::connect(addr).await?;
        log_debug_event(
            "transport.rs:connect_direct",
            "connect_direct_ok",
            &format!("host={} port={} via=ip", host, port),
        );
        return Ok(TokioIo::new(Box::new(stream)));
    }

    dns_config.tunnel_dns = false;
    dns_config.socks_proxy = None;
    let resolver = DnsResolver::new(dns_config);
    let addrs = resolver.resolve_owned(host.clone()).await?;
    let mut last_err = None;

    for ip in addrs {
        let addr = SocketAddr::new(ip, port);
        match TcpStream::connect(addr).await {
            Ok(stream) => {
                log_debug_event(
                    "transport.rs:connect_direct",
                    "connect_direct_ok",
                    &format!("host={} port={} via=dns", host, port),
                );
                return Ok(TokioIo::new(Box::new(stream)));
            }
            Err(e) => last_err = Some(e),
        }
    }

    let error = Error::Connection(format!(
        "Direct connection to {}:{} failed: {:?}",
        host, port, last_err
    ));
    log_debug_event(
        "transport.rs:connect_direct",
        "connect_direct_error",
        &format!("host={} port={} error={}", host, port, error),
    );
    Err(error)
}

async fn connect_direct_stream(
    mut dns_config: DnsConfig,
    host: &str,
    port: u16,
) -> Result<BoxedStream> {
    if let Ok(ip) = host.parse() {
        let addr = SocketAddr::new(ip, port);
        let stream = TcpStream::connect(addr).await?;
        return Ok(Box::new(stream));
    }

    dns_config.tunnel_dns = false;
    dns_config.socks_proxy = None;
    let resolver = DnsResolver::new(dns_config);
    let addrs = resolver.resolve(host).await?;
    let mut last_err = None;

    for ip in addrs {
        let addr = SocketAddr::new(ip, port);
        match TcpStream::connect(addr).await {
            Ok(stream) => {
                return Ok(Box::new(stream));
            }
            Err(e) => last_err = Some(e),
        }
    }

    Err(Error::Connection(format!(
        "Direct connection to {}:{} failed: {:?}",
        host, port, last_err
    )))
}

async fn connect_via_socks5(socks5: Socks5Config, uri: Uri) -> Result<ConnectorStream> {
    let (host, port) = uri_host_port(&uri)?;
    let proxy_addr = (socks5.host.as_str(), socks5.port);
    let has_auth = socks5.username.as_ref().is_some_and(|u| !u.is_empty())
        || socks5.password.as_ref().is_some_and(|p| !p.is_empty());
    log_debug_event(
        "transport.rs:connect_via_socks5",
        "connect_socks5_start",
        &format!(
            "target={}:{} proxy={}:{} auth={}",
            host, port, socks5.host, socks5.port, has_auth
        ),
    );

    let result = match (socks5.username.as_ref(), socks5.password.as_ref()) {
        (Some(user), Some(pass)) => {
            Socks5Stream::connect_with_password(proxy_addr, (host.as_str(), port), user, pass)
                .await
                .map_err(|e| Error::Network(format!("SOCKS5 connect failed: {}", e)))
        }
        _ => Socks5Stream::connect(proxy_addr, (host.as_str(), port))
            .await
            .map_err(|e| Error::Network(format!("SOCKS5 connect failed: {}", e))),
    };
    let stream = result.map_err(|error| {
        log_debug_event(
            "transport.rs:connect_via_socks5",
            "connect_socks5_error",
            &format!(
                "target={}:{} proxy={}:{} auth={} error={}",
                host, port, socks5.host, socks5.port, has_auth, error
            ),
        );
        error
    })?;

    log_debug_event(
        "transport.rs:connect_via_socks5",
        "connect_socks5_ok",
        &format!(
            "target={}:{} proxy={}:{} auth={}",
            host, port, socks5.host, socks5.port, has_auth
        ),
    );
    Ok(TokioIo::new(Box::new(stream)))
}

async fn connect_socks5_stream(socks5: Socks5Config, host: &str, port: u16) -> Result<BoxedStream> {
    let proxy_addr = (socks5.host.as_str(), socks5.port);
    let stream = match (socks5.username.as_ref(), socks5.password.as_ref()) {
        (Some(user), Some(pass)) => {
            Socks5Stream::connect_with_password(proxy_addr, (host, port), user, pass)
                .await
                .map_err(|e| Error::Network(format!("SOCKS5 connect failed: {}", e)))?
        }
        _ => Socks5Stream::connect(proxy_addr, (host, port))
            .await
            .map_err(|e| Error::Network(format!("SOCKS5 connect failed: {}", e)))?,
    };
    Ok(Box::new(stream))
}

async fn connect_via_tor(tor: TorClient, uri: Uri) -> Result<ConnectorStream> {
    let (host, port) = uri_host_port(&uri)?;
    let status = tor.clone().status_owned().await;
    log_debug_event(
        "transport.rs:connect_via_tor",
        "connect_tor_start",
        &format!("target={}:{} status={:?}", host, port, status),
    );
    match tor.connect_stream_owned(host.clone(), port).await {
        Ok(stream) => {
            log_debug_event(
                "transport.rs:connect_via_tor",
                "connect_tor_ok",
                &format!("target={}:{} status={:?}", host, port, status),
            );
            Ok(TokioIo::new(Box::new(stream)))
        }
        Err(e) => {
            log_debug_event(
                "transport.rs:connect_via_tor",
                "connect_tor_error",
                &format!("target={}:{} error={}", host, port, e),
            );
            Err(e)
        }
    }
}

async fn connect_tor_stream(tor: TorClient, host: &str, port: u16) -> Result<BoxedStream> {
    let stream = tor.connect_stream_owned(host.to_string(), port).await?;
    Ok(Box::new(stream))
}

async fn connect_via_i2p(i2p: I2pClient, uri: Uri) -> Result<ConnectorStream> {
    let (host, _) = uri_host_port(&uri)?;
    if !is_i2p_destination(&host) {
        return Err(Error::Network(format!(
            "I2P transport refuses non-I2P destination '{}'",
            host
        )));
    }
    let status = i2p.clone().status().await;
    log_debug_event(
        "transport.rs:connect_via_i2p",
        "connect_i2p_start",
        &format!("status={:?}", status),
    );
    i2p.clone().start().await?;
    let proxy = i2p.clone().proxy_config().await;
    log_debug_event(
        "transport.rs:connect_via_i2p",
        "connect_i2p_proxy",
        &format!("proxy={}:{} auth=false", proxy.host, proxy.port),
    );
    let _connection_guard = i2p.clone().connection_guard().await;
    let retry_delays = [0_u64, 1, 2, 4, 6];
    let mut last_error = None;
    for (attempt, delay_secs) in retry_delays.into_iter().enumerate() {
        if delay_secs > 0 {
            tokio::time::sleep(Duration::from_secs(delay_secs)).await;
        }
        match connect_via_socks5(proxy.clone(), uri.clone()).await {
            Ok(stream) => return Ok(stream),
            Err(error) => {
                log_debug_event(
                    "transport.rs:connect_via_i2p",
                    "connect_i2p_retry",
                    &format!(
                        "target={} attempt={} max_attempts={} error={}",
                        host,
                        attempt + 1,
                        retry_delays.len(),
                        error
                    ),
                );
                last_error = Some(error);
            }
        }
    }
    Err(last_error.unwrap_or_else(|| Error::Network("I2P connection failed".to_string())))
}

async fn connect_i2p_stream(i2p: I2pClient, host: &str, port: u16) -> Result<BoxedStream> {
    if !is_i2p_destination(host) {
        return Err(Error::Network(format!(
            "I2P transport refuses non-I2P destination '{}'",
            host
        )));
    }
    i2p.clone().start().await?;
    let proxy = i2p.clone().proxy_config().await;
    let _connection_guard = i2p.clone().connection_guard().await;
    connect_socks5_stream(proxy, host, port).await
}

fn is_i2p_destination(host: &str) -> bool {
    let normalized = host.trim_end_matches('.').to_ascii_lowercase();
    normalized.ends_with(".i2p")
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpListener;
    use tower::Service;

    async fn direct_manager() -> Arc<TransportManager> {
        Arc::new(
            TransportManager::new(TransportConfig {
                mode: TransportMode::Direct,
                ..TransportConfig::default()
            })
            .await
            .unwrap(),
        )
    }

    #[cfg(feature = "embedded-tor")]
    #[tokio::test]
    async fn manual_tor_rotation_waits_for_all_broadcast_responses() {
        // No Tor bootstrap or external network is needed to change stream
        // isolation. Model two broadcasts whose acknowledgements are pending.
        let manager = direct_manager().await;
        manager.config.write().unwrap().mode = TransportMode::Tor;
        *manager.tor_client.write().unwrap() = Some(TorClient::new(TorConfig::default()).unwrap());
        let original_config = read_state(&manager.config);
        let original_connections = manager.connection_token().unwrap();
        let first = manager.acquire_broadcast_guard().await.unwrap();
        let second = manager.acquire_broadcast_guard().await.unwrap();
        let rotation = manager.rotate_tor_exit();
        tokio::pin!(rotation);

        assert!(
            tokio::time::timeout(Duration::from_millis(20), &mut rotation)
                .await
                .is_err()
        );
        assert!(!original_connections.is_cancelled());
        drop(first);
        assert!(
            tokio::time::timeout(Duration::from_millis(20), &mut rotation)
                .await
                .is_err()
        );
        assert!(!original_connections.is_cancelled());
        drop(second);

        tokio::time::timeout(Duration::from_secs(1), rotation)
            .await
            .unwrap()
            .unwrap();
        assert!(original_connections.is_cancelled());
        assert!(!manager.connection_token().unwrap().is_cancelled());
        assert!(manager.matches_config(&original_config));
        assert_eq!(manager.tor_status().await, Some(TorStatus::NotStarted));
    }

    #[tokio::test]
    async fn queued_broadcast_cannot_acquire_a_retired_transport() {
        let manager = direct_manager().await;
        let rotation = Arc::clone(&manager.broadcast_lock).write_owned().await;
        let broadcast = manager.acquire_broadcast_guard();
        tokio::pin!(broadcast);
        assert!(
            tokio::time::timeout(Duration::from_millis(20), &mut broadcast)
                .await
                .is_err()
        );

        manager.invalidate_connections();
        drop(rotation);
        assert!(broadcast.await.is_err());
    }

    #[tokio::test]
    async fn retired_lazy_connector_cannot_open_a_direct_connection() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let manager = direct_manager().await;
        let mut connector = manager.grpc_connector();
        manager.invalidate_connections();
        let result = connector
            .call(
                format!("http://{}/", listener.local_addr().unwrap())
                    .parse()
                    .unwrap(),
            )
            .await;
        assert!(result.is_err());
        assert!(
            tokio::time::timeout(Duration::from_millis(50), listener.accept())
                .await
                .is_err()
        );
        assert!(
            Arc::clone(&manager)
                .update_config(TransportConfig {
                    mode: TransportMode::Direct,
                    ..TransportConfig::default()
                })
                .await
                .is_err(),
            "old managers must never be resurrected"
        );
    }

    #[tokio::test]
    async fn established_direct_connection_is_revoked_after_selection_changes() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let manager = direct_manager().await;
        let mut connector = manager.grpc_connector();
        let connection = connector.call(
            format!("http://{}/", listener.local_addr().unwrap())
                .parse()
                .unwrap(),
        );
        let (stream, peer) = tokio::join!(connection, listener.accept());
        let mut stream = stream.unwrap().into_inner();
        let (mut peer, _) = peer.unwrap();
        stream.write_all(b"before").await.unwrap();
        let mut received = [0; 6];
        peer.read_exact(&mut received).await.unwrap();
        manager.invalidate_connections();
        assert_eq!(
            stream.write_all(b"after").await.unwrap_err().kind(),
            std::io::ErrorKind::ConnectionAborted
        );
        assert_eq!(peer.read(&mut [0]).await.unwrap(), 0);
    }

    #[tokio::test]
    async fn config_update_revokes_old_connectors_without_disabling_new_ones() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let manager = direct_manager().await;
        let mut old = manager.grpc_connector();
        let mut config = read_state(&manager.config);
        config.dns_config.tunnel_dns = !config.dns_config.tunnel_dns;
        Arc::clone(&manager).update_config(config).await.unwrap();
        let uri: Uri = format!("http://{}/", listener.local_addr().unwrap())
            .parse()
            .unwrap();
        assert!(old.call(uri.clone()).await.is_err());
        assert!(!manager.is_invalidated());
        let mut current = manager.grpc_connector();
        let (stream, peer) = tokio::join!(current.call(uri), listener.accept());
        assert!(stream.is_ok());
        assert!(peer.is_ok());
    }

    #[tokio::test]
    async fn transport_retirement_aborts_http_response_reads() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let manager = direct_manager().await;
        let address = listener.local_addr().unwrap();
        let (started_tx, started_rx) = tokio::sync::oneshot::channel();
        let server = tokio::spawn(async move {
            let (mut socket, _) = listener.accept().await.unwrap();
            let mut request = Vec::new();
            while !request.ends_with(b"\r\n\r\n") {
                request.push(socket.read_u8().await.unwrap());
            }
            started_tx.send(()).unwrap();
            assert_eq!(socket.read(&mut [0]).await.unwrap(), 0);
        });
        let client = Arc::clone(&manager);
        let request = tokio::spawn(async move {
            client
                .fetch_url_bytes(&format!("http://{address}/"), &[])
                .await
        });
        started_rx.await.unwrap();
        manager.invalidate_connections();
        assert!(tokio::time::timeout(Duration::from_secs(1), request)
            .await
            .unwrap()
            .unwrap()
            .is_err());
        tokio::time::timeout(Duration::from_secs(1), server)
            .await
            .unwrap()
            .unwrap();
    }

    #[tokio::test(start_paused = true)]
    async fn download_can_outlast_the_metadata_deadline_while_data_arrives() {
        let (client, mut server) = tokio::io::duplex(1024);
        let serving = tokio::spawn(async move {
            while server.read_u8().await.unwrap() != b'\n' {}
            server
                .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 3\r\n\r\na")
                .await
                .unwrap();
            for byte in [b'b', b'c'] {
                tokio::time::sleep(Duration::from_secs(40)).await;
                server.write_u8(byte).await.unwrap();
            }
        });
        let request = Request::get("/").body(Empty::<Bytes>::new()).unwrap();
        let start = tokio::time::Instant::now();
        let (response, _connection) = send_http_request(TokioIo::new(client), request)
            .await
            .unwrap();
        let mut output = Vec::new();
        copy_http_body(response.into_body(), &mut output, HTTP_TIMEOUT)
            .await
            .unwrap();
        assert_eq!(output, b"abc");
        assert!(start.elapsed() > HTTP_TIMEOUT);
        serving.await.unwrap();
    }

    #[tokio::test(start_paused = true)]
    async fn download_fails_when_body_stops_arriving() {
        let (client, mut server) = tokio::io::duplex(1024);
        let serving = AbortOnDropHandle::new(tokio::spawn(async move {
            while server.read_u8().await.unwrap() != b'\n' {}
            server
                .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\na")
                .await
                .unwrap();
            std::future::pending::<()>().await;
        }));
        let request = Request::get("/").body(Empty::<Bytes>::new()).unwrap();
        let (response, _connection) = send_http_request(TokioIo::new(client), request)
            .await
            .unwrap();
        let mut output = Vec::new();
        let error = copy_http_body(response.into_body(), &mut output, HTTP_TIMEOUT)
            .await
            .unwrap_err();
        assert!(error.to_string().contains("stopped receiving data"));
        assert_eq!(output, b"a");
        drop(serving);
    }

    #[tokio::test]
    async fn http_redirect_does_not_forward_credentials_to_another_origin() {
        let origin = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let destination = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = origin.local_addr().unwrap();
        let destination_address = destination.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let (mut socket, _) = origin.accept().await.unwrap();
            let mut request = Vec::new();
            while !request.ends_with(b"\r\n\r\n") {
                request.push(socket.read_u8().await.unwrap());
            }
            assert!(String::from_utf8_lossy(&request).contains("test-secret"));
            socket.write_all(format!("HTTP/1.1 302 Found\r\nLocation: http://{destination_address}/\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").as_bytes()).await.unwrap();
            let (mut socket, _) = destination.accept().await.unwrap();
            let mut request = Vec::new();
            while !request.ends_with(b"\r\n\r\n") {
                request.push(socket.read_u8().await.unwrap());
            }
            let request = String::from_utf8_lossy(&request);
            assert!(!request.contains("test-secret"));
            assert!(!request.to_lowercase().contains("authorization"));
            socket
                .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
                .await
                .unwrap();
        });
        let manager = direct_manager().await;
        let result = tokio::time::timeout(
            Duration::from_secs(5),
            manager.fetch_url_bytes(
                &format!("http://{address}/"),
                &[
                    ("Authorization".into(), "test-secret".into()),
                    ("X-Custom-Key".into(), "test-secret".into()),
                ],
            ),
        )
        .await
        .unwrap()
        .unwrap();
        assert_eq!(result, b"ok");
        server.await.unwrap();
    }

    #[tokio::test]
    async fn direct_http_preserves_ipv6_authority_without_resolving_brackets() {
        let listener = TcpListener::bind("[::1]:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let (mut socket, _) = listener.accept().await.unwrap();
            let mut request = Vec::new();
            while !request.ends_with(b"\r\n\r\n") {
                request.push(socket.read_u8().await.unwrap());
            }
            assert!(String::from_utf8_lossy(&request)
                .to_lowercase()
                .contains(&format!("host: {address}\r\n")));
            socket
                .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
                .await
                .unwrap();
        });
        let manager = direct_manager().await;
        let body = tokio::time::timeout(
            Duration::from_secs(5),
            manager.fetch_url_bytes(&format!("http://{address}/"), &[]),
        )
        .await
        .unwrap()
        .unwrap();
        assert_eq!(body, b"ok");
        server.await.unwrap();
    }

    #[cfg(feature = "embedded-i2p")]
    #[tokio::test]
    async fn i2p_http_rejects_clearnet_before_starting_a_router() {
        let manager = TransportManager::new(TransportConfig {
            mode: TransportMode::I2p,
            i2p: I2pConfig {
                enabled: true,
                binary_path: Some(std::path::PathBuf::from("missing-i2pd-for-http-test")),
                ..I2pConfig::default()
            },
            ..TransportConfig::default()
        })
        .await
        .unwrap();
        let error = manager
            .fetch_url_bytes("https://example.com/", &[])
            .await
            .unwrap_err();
        assert!(error.to_string().contains("refuses non-I2P destination"));
    }

    #[cfg(feature = "embedded-i2p")]
    #[tokio::test]
    async fn queued_startup_cannot_recreate_a_client_after_retirement() {
        let manager = direct_manager().await;
        let guard = manager.update_lock.lock().await;
        let mut requested = read_state(&manager.config);
        requested.mode = TransportMode::I2p;
        requested.i2p.enabled = true;
        let attempt = tokio::spawn(Arc::clone(&manager).ensure_i2p_started(requested));
        tokio::task::yield_now().await;
        manager.invalidate_connections();
        drop(guard);
        assert!(attempt.await.unwrap().is_err());
        assert!(read_state(&manager.i2p_client).is_none());
    }

    async fn accept_socks5_target(listener: TcpListener) -> (TcpStream, String, u16) {
        let (mut stream, _) = listener.accept().await.expect("SOCKS client");
        let mut greeting = [0; 2];
        stream
            .read_exact(&mut greeting)
            .await
            .expect("SOCKS greeting");
        assert_eq!(greeting[0], 5);
        let mut methods = vec![0; greeting[1] as usize];
        stream
            .read_exact(&mut methods)
            .await
            .expect("SOCKS methods");
        assert!(methods.contains(&0));
        stream.write_all(&[5, 0]).await.expect("SOCKS method");

        let mut request = [0; 4];
        stream
            .read_exact(&mut request)
            .await
            .expect("SOCKS request");
        assert_eq!(request, [5, 1, 0, 3], "destination must remain a hostname");
        let length = stream.read_u8().await.expect("hostname length") as usize;
        let mut hostname = vec![0; length];
        stream.read_exact(&mut hostname).await.expect("hostname");
        let port = stream.read_u16().await.expect("destination port");
        stream
            .write_all(&[5, 0, 0, 1, 127, 0, 0, 1, 0, 0])
            .await
            .expect("SOCKS success");
        (
            stream,
            String::from_utf8(hostname).expect("hostname UTF-8"),
            port,
        )
    }

    async fn respond_http(mut stream: TcpStream) {
        let mut request = Vec::new();
        while !request.ends_with(b"\r\n\r\n") {
            request.push(stream.read_u8().await.expect("HTTP request"));
        }
        stream
            .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
            .await
            .expect("HTTP response");
    }

    #[tokio::test]
    async fn direct_transport_fetches_through_the_requested_connection() {
        let listener = TcpListener::bind("127.0.0.1:0")
            .await
            .expect("HTTP listener");
        let address = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.expect("HTTP client");
            respond_http(stream).await;
        });
        let manager = TransportManager::new(TransportConfig {
            mode: TransportMode::Direct,
            ..TransportConfig::default()
        })
        .await
        .expect("direct manager");
        let result = tokio::time::timeout(
            Duration::from_secs(5),
            manager.fetch_url_bytes(&format!("http://{address}/"), &[]),
        )
        .await
        .expect("local HTTP deadline")
        .expect("direct HTTP response");
        assert_eq!(result, b"ok");
        server.await.expect("HTTP server");
    }

    #[tokio::test]
    async fn host_socks_http_keeps_destination_dns_on_the_proxy() {
        let listener = TcpListener::bind("127.0.0.1:0")
            .await
            .expect("SOCKS listener");
        let address = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let (stream, hostname, port) = accept_socks5_target(listener).await;
            assert_eq!(hostname, "host-managed-networking.invalid");
            assert_eq!(port, 9067);
            respond_http(stream).await;
        });
        let manager = TransportManager::new(TransportConfig {
            mode: TransportMode::Socks5,
            socks5: Some(Socks5Config {
                host: address.ip().to_string(),
                port: address.port(),
                username: None,
                password: None,
            }),
            ..TransportConfig::default()
        })
        .await
        .expect("host SOCKS manager");
        let result = tokio::time::timeout(
            Duration::from_secs(5),
            manager.fetch_url_bytes("http://host-managed-networking.invalid:9067/", &[]),
        )
        .await
        .expect("local SOCKS deadline")
        .expect("proxied HTTP response");
        assert_eq!(result, b"ok");
        server.await.expect("SOCKS server");
    }

    #[tokio::test]
    async fn host_socks_stream_connectors_forward_the_original_hostname() {
        for grpc_connector in [false, true] {
            let listener = TcpListener::bind("127.0.0.1:0")
                .await
                .expect("SOCKS listener");
            let address = listener.local_addr().unwrap();
            let server = tokio::spawn(async move {
                let (_, hostname, port) = accept_socks5_target(listener).await;
                assert_eq!(hostname, "host-managed-networking.invalid");
                assert_eq!(port, 9067);
            });
            let proxy = Socks5Config {
                host: address.ip().to_string(),
                port: address.port(),
                username: None,
                password: None,
            };
            tokio::time::timeout(Duration::from_secs(5), async {
                if grpc_connector {
                    connect_via_socks5(
                        proxy,
                        "http://host-managed-networking.invalid:9067/"
                            .parse()
                            .unwrap(),
                    )
                    .await
                    .expect("gRPC SOCKS connector");
                } else {
                    connect_socks5_stream(proxy, "host-managed-networking.invalid", 9067)
                        .await
                        .expect("raw SOCKS connector");
                }
                server.await.expect("SOCKS server");
            })
            .await
            .expect("local SOCKS deadline");
        }
    }

    #[cfg(any(not(feature = "embedded-tor"), not(feature = "embedded-i2p")))]
    async fn assert_unavailable_transport_is_rejected(mode: TransportMode) {
        let direct = TransportConfig {
            mode: TransportMode::Direct,
            ..TransportConfig::default()
        };
        let manager = Arc::new(
            TransportManager::new(direct.clone())
                .await
                .expect("manager"),
        );
        for enabled in [false, true] {
            let mut unavailable = direct.clone();
            unavailable.mode = mode;
            unavailable.tor.enabled = enabled;
            unavailable.i2p.enabled = enabled;
            let creation = TransportManager::new(unavailable.clone()).await;
            let update = Arc::clone(&manager).update_config(unavailable).await;
            for error in [
                creation.err().expect("creation rejected"),
                update.expect_err("update rejected"),
            ] {
                match mode {
                    TransportMode::Tor => assert!(matches!(error, Error::EmbeddedTorUnavailable)),
                    TransportMode::I2p => assert!(matches!(error, Error::EmbeddedI2pUnavailable)),
                    _ => unreachable!(),
                }
            }
            assert!(
                manager.matches_config(&direct),
                "rejection must preserve configuration"
            );
            assert_eq!(manager.mode().await, TransportMode::Direct);
            assert!(manager.tor_status().await.is_none());
            assert!(manager.i2p_status().await.is_none());
        }
        // Host SOCKS remains selectable after failed private-mode switches.
        let mut socks = direct;
        socks.mode = TransportMode::Socks5;
        socks.socks5 = Some(Socks5Config {
            host: "127.0.0.1".into(),
            port: 1,
            username: None,
            password: None,
        });
        Arc::clone(&manager)
            .update_config(socks.clone())
            .await
            .expect("host SOCKS config");
        assert!(manager.matches_config(&socks));
        Arc::clone(&manager)
            .ensure_ready()
            .await
            .expect("no embedded bootstrap");
    }

    #[cfg(not(feature = "embedded-tor"))]
    #[tokio::test]
    async fn omitted_tor_rejects_creation_and_switches_before_config_changes() {
        assert_unavailable_transport_is_rejected(TransportMode::Tor).await;
        assert_eq!(TransportConfig::default().mode, TransportMode::Tor);
        assert!(matches!(
            TransportManager::new(TransportConfig::default()).await,
            Err(Error::EmbeddedTorUnavailable)
        ));
    }

    #[cfg(not(feature = "embedded-i2p"))]
    #[tokio::test]
    async fn omitted_i2p_rejects_creation_and_switches_before_config_changes() {
        assert_unavailable_transport_is_rejected(TransportMode::I2p).await;
    }

    #[test]
    fn test_transport_mode_privacy() {
        assert!(TransportMode::Tor.is_private());
        assert!(TransportMode::I2p.is_private());
        assert!(TransportMode::Socks5.is_private());
        assert!(!TransportMode::Direct.is_private());
    }

    #[test]
    fn test_socks5_proxy_url() {
        let config = Socks5Config {
            host: "localhost".to_string(),
            port: 9050,
            username: None,
            password: None,
        };
        assert_eq!(config.proxy_url(), "socks5h://localhost:9050");

        let config_auth = Socks5Config {
            host: "proxy.example.com".to_string(),
            port: 1080,
            username: Some("user".to_string()),
            password: Some("pass".to_string()),
        };
        assert_eq!(
            config_auth.proxy_url(),
            "socks5h://user:pass@proxy.example.com:1080"
        );
    }

    #[test]
    fn i2p_transport_accepts_only_i2p_destinations() {
        assert!(is_i2p_destination("example.i2p"));
        assert!(is_i2p_destination("HASH.B32.I2P."));
        assert!(!is_i2p_destination("example.com"));
        assert!(!is_i2p_destination("example.onion"));
    }

    #[tokio::test]
    async fn test_transport_manager_creation() {
        let config = TransportConfig {
            mode: TransportMode::Direct, // Avoid Tor bootstrap in test
            ..Default::default()
        };

        let manager = TransportManager::new(config.clone()).await.unwrap();
        assert_eq!(manager.mode().await, TransportMode::Direct);
        assert!(manager.matches_config(&config));

        let mut other = config;
        other.mode = TransportMode::Socks5;
        assert!(!manager.matches_config(&other));
    }

    #[tokio::test]
    #[cfg(feature = "embedded-i2p")]
    async fn config_updates_do_not_wait_for_private_transport_bootstrap() {
        let direct = TransportConfig {
            mode: TransportMode::Direct,
            ..TransportConfig::default()
        };
        let manager = Arc::new(
            TransportManager::new(direct.clone())
                .await
                .expect("manager"),
        );
        let i2p = TransportConfig {
            mode: TransportMode::I2p,
            i2p: I2pConfig {
                enabled: true,
                binary_path: Some(std::path::PathBuf::from("missing-i2pd-for-config-test")),
                ..I2pConfig::default()
            },
            ..TransportConfig::default()
        };

        tokio::time::timeout(
            Duration::from_secs(1),
            Arc::clone(&manager).update_config(i2p.clone()),
        )
        .await
        .expect("config publication must not await I2P startup")
        .expect("I2P config");
        assert!(manager.matches_config(&i2p));

        tokio::time::timeout(
            Duration::from_secs(1),
            Arc::clone(&manager).update_config(direct.clone()),
        )
        .await
        .expect("switching away must remain responsive")
        .expect("direct config");
        assert!(manager.matches_config(&direct));
    }
}
