use super::*;
use std::convert::Infallible;
use std::task::{Context, Poll};
use tonic::codegen::{Body, BoxFuture, Service, StdError};

/// A local lightwalletd that accepts a transaction but delays its acknowledgement.
#[derive(Clone)]
struct DelayedBroadcastService {
    accepted: Arc<Notify>,
    acknowledge: Arc<Notify>,
    received: Arc<Mutex<Vec<Vec<u8>>>>,
}

impl tonic::server::NamedService for DelayedBroadcastService {
    const NAME: &'static str = "pirate.wallet.sdk.rpc.CompactTxStreamer";
}

impl<B> Service<http::Request<B>> for DelayedBroadcastService
where
    B: Body + Send + 'static,
    B::Error: Into<StdError> + Send + 'static,
{
    type Response = http::Response<tonic::body::BoxBody>;
    type Error = Infallible;
    type Future = BoxFuture<Self::Response, Self::Error>;

    fn poll_ready(&mut self, _cx: &mut Context<'_>) -> Poll<std::result::Result<(), Self::Error>> {
        Poll::Ready(Ok(()))
    }

    fn call(&mut self, request: http::Request<B>) -> Self::Future {
        assert_eq!(
            request.uri().path(),
            "/pirate.wallet.sdk.rpc.CompactTxStreamer/SendTransaction"
        );
        let method = self.clone();
        Box::pin(async move {
            let mut grpc = tonic::server::Grpc::new(tonic::codec::ProstCodec::default());
            Ok(grpc.unary(method, request).await)
        })
    }
}

impl tonic::server::UnaryService<proto::RawTransaction> for DelayedBroadcastService {
    type Response = proto::SendResponse;
    type Future = BoxFuture<tonic::Response<Self::Response>, tonic::Status>;

    fn call(&mut self, request: tonic::Request<proto::RawTransaction>) -> Self::Future {
        let service = self.clone();
        Box::pin(async move {
            service
                .received
                .lock()
                .await
                .push(request.into_inner().data);
            service.accepted.notify_one();
            service.acknowledge.notified().await;
            Ok(tonic::Response::new(proto::SendResponse {
                error_code: 0,
                error_message: String::new(),
            }))
        })
    }
}

async fn local_broadcast_client() -> (
    LightClient,
    Arc<NetTransportManager>,
    DelayedBroadcastService,
    tokio::task::JoinHandle<()>,
) {
    shutdown_transport().await;
    select_transport(TransportMode::Direct, None).unwrap();
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let endpoint = format!("http://{}", listener.local_addr().unwrap());
    let service = DelayedBroadcastService {
        accepted: Arc::new(Notify::new()),
        acknowledge: Arc::new(Notify::new()),
        received: Arc::new(Mutex::new(Vec::new())),
    };
    let server_service = service.clone();
    let server = tokio::spawn(async move {
        let incoming = futures_util::stream::unfold(listener, |listener| async move {
            Some((listener.accept().await.map(|(socket, _)| socket), listener))
        });
        tonic::transport::Server::builder()
            .add_service(server_service)
            .serve_with_incoming(incoming)
            .await
            .unwrap();
    });
    let client = LightClient::with_config(LightClientConfig {
        retry: RetryConfig {
            max_attempts: 3,
            ..RetryConfig::default()
        },
        ..LightClientConfig::direct(&endpoint)
    });
    client.connect().await.unwrap();
    let manager = GLOBAL_TRANSPORT.clone().get().await.unwrap();
    (client, manager, service, server)
}

#[tokio::test]
async fn manual_rotation_waits_for_an_accepted_broadcast_acknowledgement() {
    let _guard = TRANSPORT_STATE_TEST_LOCK.lock().await;
    let (client, manager, service, server) = local_broadcast_client().await;
    let raw_tx = b"local broadcast acknowledgement regression".to_vec();
    let expected_txid = compute_txid(&raw_tx);
    let sent_bytes = raw_tx.clone();
    let broadcast = tokio::spawn(async move { client.broadcast(raw_tx).await });
    tokio::time::timeout(Duration::from_secs(5), service.accepted.notified())
        .await
        .expect("local server must accept the transaction");

    // A Direct fixture needs no live Tor. Rotation first waits for broadcasts,
    // then rejects the fixture's mode; it must not return while the ACK is held.
    let rotation = manager.rotate_tor_exit();
    tokio::pin!(rotation);
    assert!(
        tokio::time::timeout(Duration::from_millis(50), &mut rotation)
            .await
            .is_err(),
        "manual circuit rotation must wait for the in-flight acknowledgement"
    );

    service.acknowledge.notify_one();
    assert_eq!(
        tokio::time::timeout(Duration::from_secs(5), broadcast)
            .await
            .unwrap()
            .unwrap()
            .unwrap(),
        expected_txid
    );
    assert!(rotation.await.is_err());
    assert_eq!(*service.received.lock().await, vec![sent_bytes]);
    server.abort();
    shutdown_transport().await;
}

#[tokio::test]
async fn transport_selection_still_revokes_an_in_flight_broadcast() {
    let _guard = TRANSPORT_STATE_TEST_LOCK.lock().await;
    let (client, _manager, service, server) = local_broadcast_client().await;
    let broadcast = tokio::spawn(async move { client.broadcast(vec![1, 2, 3]).await });
    tokio::time::timeout(Duration::from_secs(5), service.accepted.notified())
        .await
        .unwrap();

    select_transport(
        TransportMode::Socks5,
        Some("socks5h://127.0.0.1:9050".to_owned()),
    )
    .unwrap();
    assert!(matches!(
        tokio::time::timeout(Duration::from_secs(5), broadcast)
            .await
            .unwrap()
            .unwrap(),
        Err(Error::Cancelled)
    ));
    assert_eq!(service.received.lock().await.len(), 1);
    service.acknowledge.notify_one();
    server.abort();
    shutdown_transport().await;
}
