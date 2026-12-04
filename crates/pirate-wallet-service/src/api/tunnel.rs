use super::*;
use pirate_sync_lightd::client::{LightClient, LightdInfo, RetryConfig, TransportMode};
use std::time::Duration;

const MAINNET_SAPLING_ACTIVATION_HEIGHT: u64 = 152_855;

pub(super) fn default_tunnel_mode() -> TunnelMode {
    if cfg!(feature = "stashi-transports") {
        TunnelMode::Tor
    } else {
        TunnelMode::Direct
    }
}

fn node_identity_error(network: Option<NetworkType>, info: &LightdInfo) -> Option<String> {
    match network {
        Some(NetworkType::Mainnet)
            if info.sapling_activation_height != MAINNET_SAPLING_ACTIVATION_HEIGHT =>
        {
            Some(format!(
                "Endpoint reports Sapling activation height {}, expected {} for Pirate mainnet",
                info.sapling_activation_height, MAINNET_SAPLING_ACTIVATION_HEIGHT
            ))
        }
        _ => None,
    }
}

fn parse_tunnel_mode_setting(mode: &str, socks5_url: Option<String>) -> Option<TunnelMode> {
    let normalized = mode.trim().to_lowercase();
    match normalized.as_str() {
        "tor" => Some(TunnelMode::Tor),
        "i2p" => Some(TunnelMode::I2p),
        "socks5" => {
            let url = socks5_url
                .filter(|value| !value.trim().is_empty())
                .unwrap_or_else(|| "socks5h://localhost:1080".to_string());
            Some(TunnelMode::Socks5 { url })
        }
        "direct" => Some(TunnelMode::Direct),
        _ => None,
    }
}

pub(super) fn load_registry_tunnel_mode(db: &Database) -> Result<Option<TunnelMode>> {
    // Consumer SDKs have no app transport preference. Ignore old settings
    // without rewriting them; Stashi still restores its own persisted mode.
    if !cfg!(feature = "stashi-transports") {
        return Ok(Some(TunnelMode::Direct));
    }
    let mode = get_registry_setting(db, REGISTRY_TUNNEL_MODE_KEY)?;
    let Some(mode_str) = mode else {
        return Ok(None);
    };
    let socks5_url = get_registry_setting(db, REGISTRY_TUNNEL_SOCKS5_URL_KEY)?;
    let parsed = parse_tunnel_mode_setting(&mode_str, socks5_url);
    if parsed.is_none() {
        tracing::warn!("Unknown tunnel mode setting: {}", mode_str);
    }
    Ok(parsed)
}

pub(super) fn persist_registry_tunnel_mode(db: &Database, mode: &TunnelMode) -> Result<()> {
    let (mode_str, socks5_url) = match mode {
        TunnelMode::Tor => ("tor", None),
        TunnelMode::I2p => ("i2p", None),
        TunnelMode::Socks5 { url } => ("socks5", Some(url.as_str())),
        TunnelMode::Direct => ("direct", None),
    };
    set_registry_setting(db, REGISTRY_TUNNEL_MODE_KEY, Some(mode_str))?;
    set_registry_setting(db, REGISTRY_TUNNEL_SOCKS5_URL_KEY, socks5_url)?;
    Ok(())
}

fn redact_socks5_url(url: &str) -> String {
    if let Some(scheme_pos) = url.find("://") {
        let auth_start = scheme_pos + 3;
        if let Some(at_pos) = url[auth_start..].find('@') {
            let at_pos = auth_start + at_pos;
            let mut redacted = String::new();
            redacted.push_str(&url[..auth_start]);
            redacted.push_str("***@");
            redacted.push_str(&url[at_pos + 1..]);
            return redacted;
        }
    }
    url.to_string()
}

fn tunnel_transport_config_for(mode: &TunnelMode) -> (TransportMode, Option<String>, bool) {
    match mode {
        TunnelMode::Tor => (TransportMode::Tor, None, false),
        TunnelMode::I2p => (TransportMode::I2p, None, false),
        TunnelMode::Socks5 { url } => (TransportMode::Socks5, Some(url.clone()), false),
        TunnelMode::Direct => (TransportMode::Direct, None, true),
    }
}

pub(super) fn tunnel_transport_config() -> (TransportMode, Option<String>, bool) {
    if !cfg!(feature = "stashi-transports") {
        return tunnel_transport_config_for(&TunnelMode::Direct);
    }
    let tunnel_mode = TUNNEL_MODE.read().clone();
    tunnel_transport_config_for(&tunnel_mode)
}

pub(super) fn light_client_config_for_endpoint(
    endpoint: &endpoint::LightdEndpoint,
    retry: RetryConfig,
    connect_timeout: Duration,
    request_timeout: Duration,
) -> pirate_sync_lightd::client::LightClientConfig {
    let (transport, socks5_url, allow_direct_fallback) = tunnel_transport_config();
    endpoint::build_light_client_config(
        endpoint,
        transport,
        socks5_url,
        allow_direct_fallback,
        retry,
        connect_timeout,
        request_timeout,
    )
}

fn spawn_bootstrap_transport(mode: TunnelMode) {
    let (transport, socks5_url, _) = tunnel_transport_config_for(&mode);
    let task = async move {
        match pirate_sync_lightd::bootstrap_transport(transport, socks5_url).await {
            Err(pirate_sync_lightd::Error::Cancelled) => {
                tracing::debug!("Skipped bootstrap for superseded transport selection");
            }
            Err(e) => tracing::warn!("Failed to bootstrap transport: {}", e),
            Ok(()) => {}
        }
    };

    if let Ok(handle) = tokio::runtime::Handle::try_current() {
        handle.spawn(task);
    } else {
        std::thread::spawn(move || {
            if let Ok(runtime) = tokio::runtime::Runtime::new() {
                runtime.block_on(task);
            }
        });
    }
}

fn spawn_disconnect_active_sync_channels(
    plan: Vec<sync_control::TransportSyncRestart>,
    reason: &'static str,
) {
    let task = async move {
        sync_control::restart_foreground_sync_channels(plan, reason).await;
    };

    if let Ok(handle) = tokio::runtime::Handle::try_current() {
        handle.spawn(task);
    } else {
        std::thread::spawn(move || {
            if let Ok(runtime) = tokio::runtime::Runtime::new() {
                runtime.block_on(task);
            }
        });
    }
}

pub fn set_tunnel(mode: TunnelMode) -> Result<()> {
    if !cfg!(feature = "stashi-transports") {
        // Older native callers explicitly selected Direct. Keep that request
        // idempotent without persisting or bootstrapping an app transport.
        if mode == TunnelMode::Direct {
            return Ok(());
        }
        return Err(anyhow!(
            "Transport selection is only available in Stashi Wallet"
        ));
    }
    let (transport, socks5_url, _) = tunnel_transport_config_for(&mode);
    // The SOCKS URL may contain proxy credentials. Log only the transport kind.
    tracing::info!("Setting tunnel mode: {:?}", transport);
    let restart_plan = {
        // Hold the mode lock until the sync layer has recorded this choice.
        // Otherwise two concurrent calls can publish the mode and the
        // selected network transport in opposite orders.
        let mut selected = TUNNEL_MODE.write();
        let plan = if *selected != mode {
            sync_control::plan_transport_sync_restart()
        } else {
            Vec::new()
        };
        pirate_sync_lightd::select_transport(transport, socks5_url)?;
        *selected = mode.clone();
        plan
    };
    // #region agent log
    pirate_core::debug_log::with_locked_file(|file| {
        let ts = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap_or_default()
            .as_millis();
        let (mode_label, socks5_label) = match &mode {
            TunnelMode::Tor => ("tor", "none".to_string()),
            TunnelMode::I2p => ("i2p", "none".to_string()),
            TunnelMode::Direct => ("direct", "none".to_string()),
            TunnelMode::Socks5 { url } => ("socks5", redact_socks5_url(url)),
        };
        let _ = writeln!(
            file,
            r#"{{"id":"log_tunnel_set","timestamp":{},"location":"tunnel.rs:{}", "message":"set_tunnel","data":{{"mode":"{}","socks5":"{}"}}}}"#,
            ts,
            line!(),
            mode_label,
            socks5_label
        );
    });
    // #endregion
    if let Ok(registry_db) = open_wallet_registry() {
        if let Err(e) = persist_registry_tunnel_mode(&registry_db, &mode) {
            tracing::warn!("Failed to persist tunnel mode: {}", e);
            *PENDING_TUNNEL_MODE.write() = Some(mode.clone());
        }
    } else {
        *PENDING_TUNNEL_MODE.write() = Some(mode.clone());
    }
    spawn_bootstrap_transport(mode);
    // Selection has already revoked old streams synchronously. Join and
    // recreate active foreground engines from their durable local height;
    // never wait behind an engine mutex held by a perpetual tip monitor.
    if !restart_plan.is_empty() {
        spawn_disconnect_active_sync_channels(restart_plan, "tunnel_mode_changed");
    }
    Ok(())
}

pub fn get_tunnel() -> Result<TunnelMode> {
    // Ensure registry-backed settings are loaded before reading in-memory mode.
    // Without this, startup reads can observe the default (Tor) and overwrite
    // persisted user choice (e.g. Direct) in higher layers.
    ensure_wallet_registry_loaded()?;
    Ok(TUNNEL_MODE.read().clone())
}

pub async fn bootstrap_tunnel(mode: TunnelMode) -> Result<()> {
    if *TUNNEL_MODE.read() != mode {
        return Err(anyhow!("Transport selection changed before bootstrap"));
    }
    let (transport, socks5_url, _) = tunnel_transport_config_for(&mode);
    // #region agent log
    pirate_core::debug_log::with_locked_file(|file| {
        let ts = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap_or_default()
            .as_millis();
        let (mode_label, socks5_label) = match &mode {
            TunnelMode::Tor => ("tor", "none".to_string()),
            TunnelMode::I2p => ("i2p", "none".to_string()),
            TunnelMode::Direct => ("direct", "none".to_string()),
            TunnelMode::Socks5 { url } => ("socks5", redact_socks5_url(url)),
        };
        let _ = writeln!(
            file,
            r#"{{"id":"log_tunnel_bootstrap","timestamp":{},"location":"tunnel.rs:{}", "message":"bootstrap_tunnel","data":{{"mode":"{}","socks5":"{}"}}}}"#,
            ts,
            line!(),
            mode_label,
            socks5_label
        );
    });
    // #endregion
    pirate_sync_lightd::bootstrap_transport(transport, socks5_url)
        .await
        .map_err(|e| anyhow!("Failed to bootstrap transport: {}", e))?;
    Ok(())
}

/// Shutdown any active transport manager (Tor/I2P/SOCKS5).
pub async fn shutdown_transport() -> Result<()> {
    // #region agent log
    pirate_core::debug_log::with_locked_file(|file| {
        let ts = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap_or_default()
            .as_millis();
        let _ = writeln!(
            file,
            r#"{{"id":"log_tunnel_shutdown","timestamp":{},"location":"tunnel.rs:{}", "message":"shutdown_transport","data":{{}}}}"#,
            ts,
            line!()
        );
    });
    // #endregion
    pirate_sync_lightd::shutdown_transport().await;
    mark_runtime_clean_shutdown("shutdown_transport");
    Ok(())
}

/// Configure Tor bridge settings (Snowflake/obfs4/custom) for censorship circumvention.
pub async fn set_tor_bridge_settings(
    use_bridges: bool,
    fallback_to_bridges: bool,
    transport: String,
    bridge_lines: Vec<String>,
    transport_path: Option<String>,
) -> Result<()> {
    let (restart_tor, restart_plan) = {
        let selected = TUNNEL_MODE.read();
        let restart_tor = matches!(*selected, TunnelMode::Tor);
        // Capture active intent before changing settings can invalidate a
        // client's configuration and cause its task to exit.
        let generation = pirate_sync_lightd::client::transport_selection_generation();
        let plan = if restart_tor {
            sync_control::plan_transport_sync_restart()
        } else {
            Vec::new()
        };
        pirate_sync_lightd::client::set_tor_bridge_settings(
            use_bridges,
            fallback_to_bridges,
            transport.clone(),
            bridge_lines.clone(),
            transport_path.clone(),
        )?;
        if restart_tor {
            pirate_sync_lightd::select_transport(TransportMode::Tor, None)?;
        }
        let plan = if pirate_sync_lightd::client::transport_selection_generation() != generation {
            plan
        } else {
            Vec::new()
        };
        (restart_tor, plan)
    };
    if !restart_plan.is_empty() {
        spawn_disconnect_active_sync_channels(restart_plan, "tor_bridge_settings_changed");
    }

    // #region agent log
    pirate_core::debug_log::with_locked_file(|file| {
        let ts = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap_or_default()
            .as_millis();
        let _ = writeln!(
            file,
            r#"{{"id":"log_tor_bridge_settings","timestamp":{},"location":"tunnel.rs:{}", "message":"set_tor_bridge_settings","data":{{"use_bridges":{},"fallback_to_bridges":{},"transport":"{}","bridge_lines":{},"transport_path_set":{}}}}}"#,
            ts,
            line!(),
            use_bridges,
            fallback_to_bridges,
            escape_json(&transport),
            bridge_lines.len(),
            transport_path
                .as_ref()
                .map(|p| !p.trim().is_empty())
                .unwrap_or(false)
        );
    });
    // #endregion

    if restart_tor {
        pirate_sync_lightd::bootstrap_transport(TransportMode::Tor, None)
            .await
            .map_err(|e| anyhow!("Failed to bootstrap transport: {}", e))?;
    }

    Ok(())
}

/// Get current Tor bootstrap status for UI.
pub async fn get_tor_status() -> Result<String> {
    let status = pirate_sync_lightd::tor_status().await;
    let payload = match status {
        Some(pirate_sync_lightd::TorStatus::Ready) => "{\"status\":\"ready\"}".to_string(),
        Some(pirate_sync_lightd::TorStatus::Bootstrapping { progress, blocked }) => {
            if let Some(blocked) = blocked {
                format!(
                    "{{\"status\":\"bootstrapping\",\"progress\":{},\"blocked\":\"{}\"}}",
                    progress,
                    escape_json(&blocked)
                )
            } else {
                format!("{{\"status\":\"bootstrapping\",\"progress\":{}}}", progress)
            }
        }
        Some(pirate_sync_lightd::TorStatus::Error(message)) => {
            format!(
                "{{\"status\":\"error\",\"error\":\"{}\"}}",
                escape_json(&message)
            )
        }
        Some(pirate_sync_lightd::TorStatus::NotStarted) | None => {
            "{\"status\":\"not_started\"}".to_string()
        }
    };
    Ok(payload)
}

/// Rotate Tor exit circuits for new streams and reconnect sync channels.
pub async fn rotate_tor_exit() -> Result<()> {
    // Rotation revokes existing HTTP/2 channels. Preserve active session
    // intent before awaiting it, not after the old task may have exited.
    let restart_plan = sync_control::plan_transport_sync_restart();
    pirate_sync_lightd::rotate_tor_exit()
        .await
        .map_err(|e| anyhow!("Failed to rotate Tor exit: {}", e))?;

    // #region agent log
    pirate_core::debug_log::with_locked_file(|file| {
        let ts = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap_or_default()
            .as_millis();
        let _ = writeln!(
            file,
            r#"{{"id":"log_tor_exit_rotate","timestamp":{},"location":"tunnel.rs:{}", "message":"tor_exit_rotate","data":{{}},"sessionId":"debug-session","runId":"run1","hypothesisId":"T"}}"#,
            ts,
            line!()
        );
    });
    // #endregion

    sync_control::restart_foreground_sync_channels(restart_plan, "tor_exit_rotate").await;

    Ok(())
}

fn outbound_headers(accept: Option<String>, user_agent: Option<String>) -> Vec<(String, String)> {
    let mut headers = Vec::new();
    if let Some(value) = accept {
        let trimmed = value.trim();
        if !trimmed.is_empty() {
            headers.push(("Accept".to_string(), trimmed.to_string()));
        }
    }
    if let Some(value) = user_agent {
        let trimmed = value.trim();
        if !trimmed.is_empty() {
            headers.push(("User-Agent".to_string(), trimmed.to_string()));
        }
    }
    headers
}

pub async fn fetch_external_bytes(
    url: String,
    accept: Option<String>,
    user_agent: Option<String>,
) -> Result<Vec<u8>> {
    run_on_runtime(move || fetch_external_bytes_inner(url, accept, user_agent)).await
}

async fn fetch_external_bytes_inner(
    url: String,
    accept: Option<String>,
    user_agent: Option<String>,
) -> Result<Vec<u8>> {
    let (transport, socks5_url, _) = tunnel_transport_config();
    let headers = outbound_headers(accept, user_agent);
    pirate_sync_lightd::client::fetch_http_bytes(url, headers, transport, socks5_url)
        .await
        .map_err(|e| anyhow!("External fetch failed: {}", e))
}

pub async fn fetch_external_text(
    url: String,
    accept: Option<String>,
    user_agent: Option<String>,
) -> Result<String> {
    let bytes = fetch_external_bytes(url, accept, user_agent).await?;
    String::from_utf8(bytes)
        .map_err(|e| anyhow!("External text response was not valid UTF-8: {}", e))
}

pub async fn download_external_to_file(
    url: String,
    destination_path: String,
    accept: Option<String>,
    user_agent: Option<String>,
) -> Result<()> {
    run_on_runtime(move || async move {
        let (transport, socks5_url, _) = tunnel_transport_config();
        let headers = outbound_headers(accept, user_agent);
        let path = PathBuf::from(destination_path);
        let parent = path
            .parent()
            .filter(|parent| !parent.as_os_str().is_empty())
            .unwrap_or_else(|| std::path::Path::new("."));
        tokio::fs::create_dir_all(parent).await?;
        let staged = tempfile::NamedTempFile::new_in(parent)?;
        let mut output = tokio::fs::File::from_std(staged.reopen()?);
        pirate_sync_lightd::client::download_http_to(
            url,
            headers,
            transport,
            socks5_url,
            &mut output,
        )
        .await
        .map_err(|e| anyhow!("External download failed: {e}"))?;
        output.sync_all().await?;
        drop(output);
        staged.persist(path).map_err(|e| e.error)?;
        Ok(())
    })
    .await
}

pub async fn test_node(
    url: String,
    tls_pin: Option<String>,
) -> Result<crate::models::NodeTestResult> {
    let transport = tunnel_transport_config().0;
    let timeout = match transport {
        TransportMode::I2p => Duration::from_secs(55),
        TransportMode::Tor => Duration::from_secs(40),
        TransportMode::Socks5 | TransportMode::Direct => Duration::from_secs(20),
    };
    run_on_runtime(move || async move {
        tokio::time::timeout(timeout, test_node_inner(url, tls_pin))
            .await
            .map_err(|_| {
                anyhow!(
                    "Connection test timed out after {} seconds",
                    timeout.as_secs()
                )
            })?
    })
    .await
}

async fn test_node_inner(
    url: String,
    tls_pin: Option<String>,
) -> Result<crate::models::NodeTestResult> {
    let start_time = std::time::Instant::now();

    // Extract all needed data before async context to ensure Send
    let (transport, socks5_url, allow_direct_fallback) = tunnel_transport_config();
    tracing::info!(
        "test_node: Using transport mode: {:?}, endpoint: {}",
        transport,
        url
    );

    let endpoint_config = endpoint::endpoint_from_url(&url, true, tls_pin.clone(), None)?;
    let host = endpoint_config.host.clone();
    let port = endpoint_config.port;
    let tls_enabled = endpoint_config.use_tls;
    let endpoint = endpoint_config.url();

    tracing::info!(
        "test_node: Parsed endpoint URL: {} (TLS: {}, host: {}, port: {})",
        endpoint,
        tls_enabled,
        host,
        port
    );

    let tls_server_name = endpoint::tls_server_name(&endpoint_config);
    if let Some(server_name) = tls_server_name.as_deref() {
        tracing::info!(
            "test_node: Using TLS certificate identity '{}' for {}",
            server_name,
            host
        );
    }

    let actual_pin = if tls_enabled {
        let server_name = tls_server_name.clone().unwrap_or_else(|| host.clone());
        match pirate_sync_lightd::fetch_spki_pin(
            &host,
            port,
            Some(server_name),
            transport,
            socks5_url.clone(),
        )
        .await
        {
            Ok(pin) => Some(pin),
            Err(e) => {
                tracing::warn!("test_node: Failed to extract SPKI pin: {}", e);
                None
            }
        }
    } else {
        None
    };

    let tls_pin_matched = match (tls_pin.as_deref(), actual_pin.as_deref()) {
        (Some(expected), Some(actual)) => {
            let expected = expected.strip_prefix("sha256/").unwrap_or(expected);
            let actual = actual.strip_prefix("sha256/").unwrap_or(actual);
            Some(expected == actual)
        }
        (Some(_), None) => None,
        _ => None,
    };

    let (connect_timeout, request_timeout, retry, info_timeout) = match transport {
        TransportMode::Direct => (
            std::time::Duration::from_secs(8),
            std::time::Duration::from_secs(10),
            RetryConfig {
                max_attempts: 1,
                initial_backoff: std::time::Duration::from_millis(100),
                max_backoff: std::time::Duration::from_millis(100),
                backoff_multiplier: 1.0,
            },
            std::time::Duration::from_secs(2),
        ),
        TransportMode::Socks5 => (
            std::time::Duration::from_secs(10),
            std::time::Duration::from_secs(12),
            RetryConfig {
                max_attempts: 1,
                initial_backoff: std::time::Duration::from_millis(150),
                max_backoff: std::time::Duration::from_millis(150),
                backoff_multiplier: 1.0,
            },
            std::time::Duration::from_secs(3),
        ),
        TransportMode::Tor | TransportMode::I2p => (
            std::time::Duration::from_secs(20),
            std::time::Duration::from_secs(25),
            RetryConfig {
                max_attempts: 2,
                initial_backoff: std::time::Duration::from_millis(250),
                max_backoff: std::time::Duration::from_secs(1),
                backoff_multiplier: 2.0,
            },
            std::time::Duration::from_secs(6),
        ),
    };

    let config = endpoint::build_light_client_config(
        &endpoint_config,
        transport,
        socks5_url,
        allow_direct_fallback,
        retry,
        connect_timeout,
        request_timeout,
    );

    let client = LightClient::with_config(config);

    // Try to connect and get latest block
    tracing::info!(
        "test_node: Attempting to connect to {} (hostname: {})",
        endpoint,
        host
    );
    match client.connect().await {
        Ok(_) => {
            tracing::info!("test_node: Connection successful, fetching latest block...");
            match client.get_latest_block().await {
                Ok(height) => {
                    tracing::info!(
                        "test_node: Successfully retrieved latest block height: {}",
                        height
                    );
                    // Try to get server info if available
                    let (server_version, chain_name, identity_error) =
                        match tokio::time::timeout(info_timeout, client.get_lightd_info()).await {
                            Ok(Ok(info)) => {
                                tracing::info!(
                                    "test_node: Server info - version: {}, chain: {}",
                                    info.version,
                                    info.chain_name
                                );
                                let identity_error = node_identity_error(
                                    endpoint::detect_network_from_endpoint(&host, port),
                                    &info,
                                );
                                (Some(info.version), Some(info.chain_name), identity_error)
                            }
                            Ok(Err(e)) => {
                                tracing::warn!("test_node: Failed to get server info: {}", e);
                                (None, None, None)
                            }
                            Err(_) => {
                                tracing::warn!(
                                    "test_node: Timed out fetching server info after {:?}",
                                    info_timeout
                                );
                                (None, None, None)
                            }
                        };

                    let response_time = start_time.elapsed().as_millis() as u64;

                    if let Some(error_message) = identity_error {
                        return Ok(crate::models::NodeTestResult {
                            success: false,
                            latest_block_height: Some(height),
                            transport_mode: format!("{:?}", transport),
                            tls_enabled,
                            tls_pin_matched,
                            expected_pin: tls_pin,
                            actual_pin,
                            error_message: Some(error_message),
                            response_time_ms: response_time,
                            server_version,
                            chain_name,
                        });
                    }

                    Ok(crate::models::NodeTestResult {
                        success: true,
                        latest_block_height: Some(height),
                        transport_mode: format!("{:?}", transport),
                        tls_enabled,
                        tls_pin_matched,
                        expected_pin: tls_pin,
                        actual_pin,
                        error_message: None,
                        response_time_ms: response_time,
                        server_version,
                        chain_name,
                    })
                }
                Err(e) => {
                    let response_time = start_time.elapsed().as_millis() as u64;
                    // Clean up error message - remove duplicate "transport error" if present
                    let error_msg = format!("{}", e);
                    let cleaned_error = if error_msg.contains("transport error: transport error") {
                        error_msg.replace("transport error: transport error", "transport error")
                    } else {
                        error_msg
                    };

                    Ok(crate::models::NodeTestResult {
                        success: false,
                        latest_block_height: None,
                        transport_mode: format!("{:?}", transport),
                        tls_enabled,
                        tls_pin_matched,
                        expected_pin: tls_pin,
                        actual_pin,
                        error_message: Some(format!(
                            "Failed to get latest block: {}",
                            cleaned_error
                        )),
                        response_time_ms: response_time,
                        server_version: None,
                        chain_name: None,
                    })
                }
            }
        }
        Err(e) => {
            let response_time = start_time.elapsed().as_millis() as u64;
            tracing::error!(
                "test_node: Connection failed after {}ms: {}",
                response_time,
                e
            );

            // Clean up error message - remove duplicate "transport error" if present
            let error_msg = format!("{}", e);
            let cleaned_error = if error_msg.contains("transport error: transport error") {
                error_msg.replace("transport error: transport error", "transport error")
            } else if error_msg.starts_with("Transport error: ") {
                // Remove redundant "Transport error: " prefix if the inner error already says "transport error"
                let inner = error_msg
                    .strip_prefix("Transport error: ")
                    .unwrap_or(&error_msg);
                if inner.contains("transport error") {
                    inner.to_string()
                } else {
                    error_msg
                }
            } else {
                error_msg
            };

            // Provide more helpful error message
            let final_error = if cleaned_error.contains("dns")
                || cleaned_error.contains("name resolution")
                || cleaned_error.contains("failed to lookup")
                || cleaned_error.contains("Name or service not known")
            {
                format!("DNS resolution failed: {}. The hostname '{}' cannot be resolved to an IP address. This may be a DNS configuration issue on your network. Try a known endpoint such as lightd1.pirate.black:443 or check your DNS settings.", cleaned_error, host)
            } else if cleaned_error.contains("transport error") {
                format!("Connection failed: {}. The connection attempt failed before we could query the latest block height. This could be due to DNS resolution failure, TLS/certificate issues, or network connectivity problems. Check your network connection, DNS settings, and endpoint URL.", cleaned_error)
            } else {
                format!("Connection failed: {}. Latest block height not retrieved because connection failed.", cleaned_error)
            };

            Ok(crate::models::NodeTestResult {
                success: false,
                latest_block_height: None, // No block height retrieved because connection failed
                transport_mode: format!("{:?}", transport),
                tls_enabled,
                tls_pin_matched,
                expected_pin: tls_pin,
                actual_pin,
                error_message: Some(final_error),
                response_time_ms: response_time,
                server_version: None,
                chain_name: None,
            })
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lightd_info(sapling_activation_height: u64) -> LightdInfo {
        LightdInfo {
            version: "test".to_string(),
            vendor: "test".to_string(),
            chain_name: "main".to_string(),
            consensus_branch_id: "test".to_string(),
            block_height: 4_102_415,
            estimated_height: 4_102_415,
            sapling_activation_height,
        }
    }

    #[test]
    fn rejects_reachable_server_with_non_mainnet_consensus_metadata() {
        let error = node_identity_error(Some(NetworkType::Mainnet), &lightd_info(61));
        assert!(error.is_some_and(|message| message.contains("expected 152855")));
    }

    #[test]
    fn accepts_mainnet_consensus_metadata() {
        assert!(node_identity_error(
            Some(NetworkType::Mainnet),
            &lightd_info(MAINNET_SAPLING_ACTIVATION_HEIGHT)
        )
        .is_none());
    }

    #[test]
    fn build_policy_controls_initial_and_restored_transport() {
        let _guard = GLOBAL_WALLET_STATE_TEST_MUTEX.lock().unwrap();
        reset_runtime_state_for_storage_switch();
        assert_eq!(*TUNNEL_MODE.read(), default_tunnel_mode());
        let storage = tempfile::tempdir().unwrap();
        configure_wallet_storage(
            storage.path().to_string_lossy().into_owned(),
            "transport-policy-test-passphrase".into(),
        )
        .unwrap();
        assert_eq!(*TUNNEL_MODE.read(), default_tunnel_mode());
        let db = open_wallet_registry().unwrap();

        for saved in [
            TunnelMode::Tor,
            TunnelMode::I2p,
            TunnelMode::Socks5 {
                url: "socks5h://127.0.0.1:9050".into(),
            },
            TunnelMode::Direct,
        ] {
            persist_registry_tunnel_mode(&db, &saved).unwrap();
            let stored_value = get_registry_setting(&db, REGISTRY_TUNNEL_MODE_KEY).unwrap();
            load_wallet_registry_state(&db).unwrap();
            let expected = if cfg!(feature = "stashi-transports") {
                saved.clone()
            } else {
                TunnelMode::Direct
            };
            assert_eq!(get_tunnel().unwrap(), expected);
            assert_eq!(
                tunnel_transport_config(),
                tunnel_transport_config_for(&expected)
            );
            // SDK policy must not rewrite another app's saved preference.
            assert_eq!(
                get_registry_setting(&db, REGISTRY_TUNNEL_MODE_KEY).unwrap(),
                stored_value
            );
        }
        drop(db);
        reset_runtime_state_for_storage_switch();
    }

    #[cfg(not(feature = "stashi-transports"))]
    #[test]
    fn consumer_sdk_rejects_app_transport_commands_without_mutating_state() {
        let _guard = GLOBAL_WALLET_STATE_TEST_MUTEX.lock().unwrap();
        let previous = TUNNEL_MODE.read().clone();
        let selected = default_tunnel_mode();
        *TUNNEL_MODE.write() = selected.clone();
        let pending = PENDING_TUNNEL_MODE.read().clone();

        for mode in [
            serde_json::json!("Tor"),
            serde_json::json!("I2p"),
            serde_json::json!({"Socks5": {"url": "socks5h://127.0.0.1:9050"}}),
        ] {
            let response = crate::service::WalletService::new().execute_json(
                &serde_json::json!({"method": "set_tunnel", "mode": mode}).to_string(),
                false,
            );
            let envelope: serde_json::Value = serde_json::from_str(&response).unwrap();
            assert_eq!(envelope["ok"], false);
            assert!(envelope["error"]
                .as_str()
                .unwrap()
                .contains("only available in Stashi Wallet"));
            assert_eq!(*TUNNEL_MODE.read(), selected);
            assert_eq!(*PENDING_TUNNEL_MODE.read(), pending);
        }
        let response = crate::service::WalletService::new()
            .execute_json(r#"{"method":"set_tunnel","mode":"Direct"}"#, false);
        let envelope: serde_json::Value = serde_json::from_str(&response).unwrap();
        assert_eq!(envelope["ok"], true);
        assert_eq!(*TUNNEL_MODE.read(), selected);
        assert_eq!(*PENDING_TUNNEL_MODE.read(), pending);
        *TUNNEL_MODE.write() = previous;
    }
}
