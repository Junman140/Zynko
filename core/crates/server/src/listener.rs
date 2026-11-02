use std::future::Future;
use std::sync::Arc;

use tokio::net::{TcpListener, TcpStream};
use tokio::task::JoinSet;
use tokio_rustls::TlsAcceptor;
use zynko_proto::LinkConfig;

use crate::auth::TokenValidator;
use crate::conn::serve_connection;
use crate::pairing::PairingService;
use crate::service::{CameraService, EventBus};

#[allow(clippy::too_many_arguments)]
pub async fn serve<S, V, F>(
    listener: TcpListener,
    service: Arc<S>,
    validator: Arc<V>,
    events: EventBus,
    config: LinkConfig,
    tls: Option<Arc<rustls::ServerConfig>>,
    pairing: Option<Arc<dyn PairingService>>,
    shutdown: F,
) -> std::io::Result<()>
where
    S: CameraService,
    V: TokenValidator,
    F: Future<Output = ()> + Send,
{
    tokio::pin!(shutdown);
    let mut connections = JoinSet::new();
    loop {
        tokio::select! {
            accepted = listener.accept() => {
                let (stream, _address) = accepted?;
                let (service, validator, events) =
                    (service.clone(), validator.clone(), events.clone());
                let (config, tls, pairing) = (config.clone(), tls.clone(), pairing.clone());
                connections.spawn(async move {
                    serve_stream(stream, service, validator, events, config, tls, pairing).await;
                });
            }
            () = &mut shutdown => {
                connections.abort_all();
                while connections.join_next().await.is_some() {}
                return Ok(());
            }
        }
    }
}

#[allow(clippy::too_many_arguments)]
async fn serve_stream<S, V>(
    tcp: TcpStream,
    service: Arc<S>,
    validator: Arc<V>,
    events: EventBus,
    config: LinkConfig,
    tls: Option<Arc<rustls::ServerConfig>>,
    pairing: Option<Arc<dyn PairingService>>,
) where
    S: CameraService,
    V: TokenValidator,
{
    match tls {
        Some(config_tls) => {
            if let Ok(tls_stream) = TlsAcceptor::from(config_tls).accept(tcp).await {
                serve_connection(tls_stream, service, validator, events, config, pairing).await
            }
        }
        None => serve_connection(tcp, service, validator, events, config, pairing).await,
    }
}
