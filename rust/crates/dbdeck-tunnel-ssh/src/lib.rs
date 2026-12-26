use std::sync::{Arc, Mutex};
use std::time::Duration;

use async_trait::async_trait;
use dbdeck_core::{DbError, DbResult, SshAuth, SshTunnelConfig, TunnelHandle, TunnelProvider};
use russh::client;
use russh::keys::{
    decode_secret_key, HashAlg, PrivateKeyWithHashAlg, PublicKeyOrCertificate,
};
use tokio::io::copy_bidirectional;
use tokio::net::TcpListener;
use tokio::sync::watch;

struct DbDeckSshHandler {
    expected_fingerprint: Option<String>,
    observed_fingerprint: Arc<Mutex<Option<String>>>,
}

impl client::Handler for DbDeckSshHandler {
    type Error = russh::Error;

    async fn check_server_key(
        &mut self,
        server_public_key: &PublicKeyOrCertificate,
    ) -> Result<bool, Self::Error> {
        let fingerprint = match server_public_key {
            PublicKeyOrCertificate::PublicKey { key, .. } => {
                key.fingerprint(HashAlg::Sha256).to_string()
            }
            PublicKeyOrCertificate::Certificate(cert) => {
                cert.public_key().fingerprint(HashAlg::Sha256).to_string()
            }
        };
        if let Ok(mut guard) = self.observed_fingerprint.lock() {
            *guard = Some(fingerprint.clone());
        }

        if let Some(expected) = &self.expected_fingerprint {
            let trimmed = expected.trim();
            if !trimmed.is_empty() && trimmed != fingerprint {
                tracing::warn!(
                    expected = trimmed,
                    observed = %fingerprint,
                    "SSH host key fingerprint mismatch"
                );
                return Ok(false);
            }
        }
        Ok(true)
    }
}

pub struct SshTunnelHandle {
    local_host: String,
    local_port: u16,
    fingerprint: Option<String>,
    shutdown_tx: watch::Sender<bool>,
    session: Arc<client::Handle<DbDeckSshHandler>>,
}

#[async_trait]
impl TunnelHandle for SshTunnelHandle {
    fn local_host(&self) -> &str {
        &self.local_host
    }

    fn local_port(&self) -> u16 {
        self.local_port
    }

    fn host_fingerprint(&self) -> Option<&str> {
        self.fingerprint.as_deref()
    }

    async fn is_alive(&self) -> bool {
        !self.session.is_closed() && !*self.shutdown_tx.borrow()
    }

    async fn close(&self) -> DbResult<()> {
        let _ = self.shutdown_tx.send(true);
        let _ = self
            .session
            .disconnect(russh::Disconnect::ByApplication, "DBDeck session closed", "en")
            .await;
        Ok(())
    }
}

impl Drop for SshTunnelHandle {
    fn drop(&mut self) {
        let _ = self.shutdown_tx.send(true);
    }
}

/// Pure-Rust async SSH local-port-forwarding provider built on `russh`.
pub struct SshTunnelProvider;

impl SshTunnelProvider {
    pub fn new() -> Self {
        Self
    }
}

impl Default for SshTunnelProvider {
    fn default() -> Self {
        Self::new()
    }
}

#[async_trait]
impl TunnelProvider for SshTunnelProvider {
    fn name(&self) -> &'static str {
        "ssh"
    }

    async fn open(
        &self,
        config: &SshTunnelConfig,
        target_host: &str,
        target_port: u16,
    ) -> DbResult<Box<dyn TunnelHandle>> {
        if config.host.trim().is_empty() {
            return Err(DbError::InvalidConfig("SSH host is required".to_string()));
        }
        if config.username.trim().is_empty() {
            return Err(DbError::InvalidConfig(
                "SSH username is required".to_string(),
            ));
        }

        let mut ssh_cfg = client::Config::default();
        if config.keepalive_secs > 0 {
            ssh_cfg.keepalive_interval = Some(Duration::from_secs(config.keepalive_secs));
            ssh_cfg.keepalive_max = 3;
        }
        ssh_cfg.inactivity_timeout = Some(Duration::from_secs(60 * 15));

        let observed_fingerprint = Arc::new(Mutex::new(None));
        let handler = DbDeckSshHandler {
            expected_fingerprint: config.expected_host_fingerprint.clone(),
            observed_fingerprint: Arc::clone(&observed_fingerprint),
        };

        let mut handle = client::connect(
            Arc::new(ssh_cfg),
            (config.host.as_str(), config.port),
            handler,
        )
        .await
        .map_err(|e| DbError::TunnelError(format!("SSH handshake failed: {e}")))?;

        let auth_result = match &config.auth {
            SshAuth::Password { password } => handle
                .authenticate_password(&config.username, password)
                .await
                .map_err(|e| DbError::AuthenticationFailed(format!("SSH password auth error: {e}")))?,
            SshAuth::PrivateKey { pem, passphrase } => {
                let key = decode_secret_key(pem, passphrase.as_deref()).map_err(|e| {
                    DbError::AuthenticationFailed(format!("Failed to decode SSH private key: {e}"))
                })?;
                let hash_alg = handle
                    .best_supported_rsa_hash()
                    .await
                    .map_err(|e| DbError::TunnelError(format!("RSA hash negotiation failed: {e}")))?
                    .flatten();
                handle
                    .authenticate_publickey(
                        &config.username,
                        PrivateKeyWithHashAlg::new(Arc::new(key), hash_alg),
                    )
                    .await
                    .map_err(|e| {
                        DbError::AuthenticationFailed(format!("SSH public key auth error: {e}"))
                    })?
            }
        };

        if !auth_result.success() {
            return Err(DbError::AuthenticationFailed(
                "SSH server rejected credentials".to_string(),
            ));
        }

        let listener = TcpListener::bind(("127.0.0.1", 0))
            .await
            .map_err(|e| DbError::TunnelError(format!("Failed to bind local tunnel port: {e}")))?;
        let local_addr = listener
            .local_addr()
            .map_err(|e| DbError::TunnelError(format!("Failed to read local tunnel address: {e}")))?;

        let (shutdown_tx, mut shutdown_rx) = watch::channel(false);
        let shared_handle = Arc::new(handle);
        let forward_handle = Arc::clone(&shared_handle);
        let remote_host = target_host.to_string();

        tokio::spawn(async move {
            loop {
                tokio::select! {
                    _ = shutdown_rx.changed() => {
                        if *shutdown_rx.borrow() {
                            break;
                        }
                    }
                    accepted = listener.accept() => {
                        let (mut local_stream, peer_addr) = match accepted {
                            Ok(pair) => pair,
                            Err(err) => {
                                tracing::warn!(error = %err, "Local SSH tunnel accept error");
                                break;
                            }
                        };

                        let ssh_handle = Arc::clone(&forward_handle);
                        let target_h = remote_host.clone();
                        tokio::spawn(async move {
                            let channel = match ssh_handle
                                .channel_open_direct_tcpip(
                                    target_h,
                                    u32::from(target_port),
                                    peer_addr.ip().to_string(),
                                    u32::from(peer_addr.port()),
                                )
                                .await
                            {
                                Ok(ch) => ch,
                                Err(err) => {
                                    tracing::warn!(error = %err, "Failed to open SSH direct-tcpip channel");
                                    return;
                                }
                            };

                            let mut ssh_stream = channel.into_stream();
                            let _ = copy_bidirectional(&mut local_stream, &mut ssh_stream).await;
                        });
                    }
                }
            }
        });

        let fingerprint = observed_fingerprint
            .lock()
            .ok()
            .and_then(|g| g.clone());

        Ok(Box::new(SshTunnelHandle {
            local_host: "127.0.0.1".to_string(),
            local_port: local_addr.port(),
            fingerprint,
            shutdown_tx,
            session: shared_handle,
        }))
    }
}
