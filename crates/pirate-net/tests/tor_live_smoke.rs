//! Explicit release diagnostic using the wallet's real Tor transport.
#![cfg(feature = "embedded-tor")]

use pirate_net::{TorConfig, TransportConfig, TransportManager, TransportMode};
use std::sync::Arc;

#[tokio::test]
#[ignore = "Contacts Tor Project and a public Pirate Chain lightwalletd; run explicitly"]
async fn tor_bootstrap_https_lightwalletd_and_shutdown() {
    let directories = tempfile::tempdir().expect("isolated Tor state");
    let config = TransportConfig {
        mode: TransportMode::Tor,
        tor: TorConfig {
            state_dir: directories.path().join("state"),
            cache_dir: directories.path().join("cache"),
            ..TorConfig::default()
        },
        ..TransportConfig::default()
    };
    let manager = Arc::new(TransportManager::new(config).await.expect("Tor manager"));
    let result: Result<(), Box<dyn std::error::Error>> = async {
        manager.clone().ensure_ready().await?;
        let response = manager
            .fetch_url_bytes("https://check.torproject.org/api/ip", &[])
            .await?;
        let response: serde_json::Value = serde_json::from_slice(&response)?;
        // Do not print the IP address returned by this diagnostic endpoint.
        assert_eq!(response.get("IsTor").and_then(|v| v.as_bool()), Some(true));

        // This uses the production Tor stream and webPKI hostname/chain checks.
        let node = "lightd1.pirate.black".to_string();
        let pin = manager
            .clone()
            .fetch_spki_pin(node.clone(), 443, node)
            .await?;
        assert!(!pin.is_empty(), "lightwalletd supplied a valid certificate");

        manager.invalidate_connections();
        assert!(manager
            .fetch_url_bytes("https://check.torproject.org/api/ip", &[])
            .await
            .is_err());
        Ok(())
    }
    .await;
    manager.shutdown().await;
    result.expect("Tor bootstrap, verified HTTPS, lightwalletd TLS and retirement must succeed");
}
