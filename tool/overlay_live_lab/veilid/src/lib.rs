//! Private-route provider building blocks. The live fixture alone uses
//! disposable insecure key storage. No NodeId or unsafe routing API is used.
use std::{io, sync::Arc, time::Duration};
use tokio::{sync::mpsc, time::{sleep, timeout, Instant}};
use veilid_core::{VeilidAPI, VeilidConfig, VeilidUpdate, RouteBlob, RouteId,
    RoutingContext, Target, api_startup_json};
pub type Err = Box<dyn std::error::Error + Send + Sync>;

pub async fn start_lab_node(name: &str, dir: &str)
    -> Result<(VeilidAPI, mpsc::Receiver<VeilidUpdate>), Err> {
    let mut cfg = VeilidConfig::new(name, "messengerstreamlab", "org", Some(dir), None);
    // Only ephemeral test identities. Never use this storage setting in Messenger.
    cfg.protected_store.always_use_insecure_storage = true;
    let (tx, rx) = mpsc::channel(256);
    let api = api_startup_json(Arc::new(move |u| {
        if matches!(u, VeilidUpdate::AppCall(_)) {
            let _ = tx.try_send(u);
        }
    }), serde_json::to_string(&cfg)?).await?;
    api.attach().await?;
    Ok((api, rx))
}

pub async fn new_private_route(api: &VeilidAPI) -> Result<RouteBlob, Err> {
    let end = Instant::now() + Duration::from_secs(180);
    while Instant::now() < end {
        if let Ok(Ok(route)) =
            timeout(Duration::from_secs(20), api.new_private_route()).await {
            return Ok(route);
        }
        sleep(Duration::from_secs(5)).await;
    }
    Err(io::Error::other("no public private route after 180s").into())
}

pub async fn private_call(ctx: &RoutingContext, route: RouteId, packet: Vec<u8>)
    -> Result<Vec<u8>, Err> {
    if packet.len() > 32768 || packet.is_empty() {
        return Err(io::Error::other("invalid private packet length").into());
    }
    Ok(timeout(Duration::from_secs(12), ctx.app_call(Target::RouteId(route), packet)).await??)
}

// Compile/link probe only. Android must initialize the real JVM/Context and
// protected store before using Veilid. Never interpret this as runtime readiness.
#[unsafe(no_mangle)]
pub extern "C" fn messenger_veilid_link_abi() -> u32 {
    let (major, minor, patch) = veilid_core::veilid_version();
    (major << 16) | (minor << 8) | patch
}
