//! Public *private-route* Android datagram fixture. No NodeId targeting,
//! direct sockets, weak key storage, messaging gateways or user secrets.
//! These are synthetic audio/video-size packets, not live calls.
use std::{io::{self, Read}, path::Path, sync::Arc, time::Duration};
use tokio::{sync::mpsc, time::{sleep, timeout, Instant}};
use veilid_core::{VeilidAPI, VeilidConfig, VeilidUpdate, RouteBlob, RouteId,
    RoutingContext, Target, api_startup_json};

type Err = Box<dyn std::error::Error + Send + Sync>;
const COUNT: usize = 48;
const SIZES: [usize; 3] = [80, 960, 1200];
const WAIT: Duration = Duration::from_secs(60);

async fn node(name: &str, dir: &Path) -> Result<(VeilidAPI, mpsc::Receiver<VeilidUpdate>), Err> {
    std::fs::create_dir_all(dir)?;
    let path = dir.to_str().ok_or_else(|| io::Error::other("invalid private directory"))?;
    let mut cfg = VeilidConfig::new(name, "media", "org.meshchat", Some(path), None);
    cfg.protected_store.always_use_insecure_storage = false;
    cfg.protected_store.allow_insecure_fallback = false;
    let (tx, rx) = mpsc::channel(256);
    let api = api_startup_json(Arc::new(move |u| {
        if matches!(u, VeilidUpdate::AppMessage(_)) { let _ = tx.try_send(u); }
    }), serde_json::to_string(&cfg)?).await?;
    if let Err(e) = api.attach().await {
        api.shutdown().await;
        return Err(e.into());
    }
    Ok((api, rx))
}
async fn route(api: &VeilidAPI) -> Result<RouteBlob, Err> {
    let end = Instant::now() + Duration::from_secs(180);
    while Instant::now() < end {
        if let Ok(Ok(r)) = timeout(Duration::from_secs(15), api.new_private_route()).await {
            return Ok(r);
        }
        sleep(Duration::from_secs(3)).await;
    }
    Err(io::Error::other("Android private route readiness timeout").into())
}
fn frame(token: &[u8;32], side: u8, seq: usize) -> Vec<u8> {
    let mut data = vec![0; SIZES[seq % 3]];
    data[..32].copy_from_slice(token);
    data[32] = side;
    data[33..37].copy_from_slice(&(seq as u32).to_be_bytes());
    for (i,b) in data.iter_mut().enumerate().skip(37) {
        *b = ((i*31 + seq*17 + usize::from(side)*13) & 255) as u8;
    }
    data
}
async fn send(ctx: RoutingContext, remote: RouteId, token: [u8;32], side: u8) -> usize {
    let mut submitted=0;
    let end=Instant::now()+Duration::from_secs(35);
    // Warm up the sender's safety route with distinct out-of-range,
    // exact-size fixture messages. They are never counted as media.
    for i in COUNT..COUNT+4 {
        if Instant::now() >= end { return 0; }
        let _ = timeout(Duration::from_secs(4),
            ctx.app_message(Target::RouteId(remote.clone()), frame(&token, side, i))).await;
        sleep(Duration::from_millis(200)).await;
    }
    for i in 0..COUNT {
        if Instant::now() >= end { break; }
        if let Ok(Ok(())) = timeout(Duration::from_millis(800),
            ctx.app_message(Target::RouteId(remote.clone()), frame(&token,side,i))).await {
            submitted+=1;
        }
        sleep(Duration::from_millis(20)).await;
    }
    submitted
}
async fn receive(rx: &mut mpsc::Receiver<VeilidUpdate>, local: RouteId, token: [u8;32], side: u8)
    -> Result<[usize;3], Err> {
    let end = Instant::now() + WAIT;
    let mut seen = [false; COUNT];
    let mut counts = [0;3];
    loop {
        if counts.iter().sum::<usize>() == COUNT { return Ok(counts); }
        let next = match timeout(end.saturating_duration_since(Instant::now()),rx.recv()).await {
            Ok(Some(u)) => u,
            _ => return Ok(counts),
        };
        let VeilidUpdate::AppMessage(m) = next else { continue };
        let b=m.message();
        // Token has no meaning unless the callback confirms a private route.
        if b.len()<37 || b[..32]!=token { continue; }
        if m.sender().is_some() || m.route_id()!=Some(&local) {
            return Err(io::Error::other("fixture arrived without expected receiver-private route").into());
        }
        let seq=u32::from_be_bytes(b[33..37].try_into()?) as usize;
        if b[32]!=side || seq>=COUNT+4 || b!=frame(&token,side,seq) {
            return Err(io::Error::other("private datagram integrity mismatch").into());
        }
        if seq<COUNT && !seen[seq] { seen[seq]=true; counts[seq%3]+=1; }
    }
}

pub async fn check(dir: &str) -> Result<String, Err> {
    let root=Path::new(dir);
    let (a,mut arx)=node("MessengerVeilidMediaA",&root.join("media-a")).await?;
    let (b,mut brx)=match node("MessengerVeilidMediaB",&root.join("media-b")).await {
        Ok(v)=>v, Err(e)=>{a.shutdown().await;return Err(e)},
    };
    let result=async {
        let (ra,rb)=tokio::try_join!(route(&a),route(&b))?;
        let a_remote=a.import_remote_private_route(rb.blob)?;
        let b_remote=b.import_remote_private_route(ra.blob)?;
        let actx=a.routing_context()?.with_default_safety()?;
        let bctx=b.routing_context()?.with_default_safety()?;
        let mut token=[0;32];
        std::fs::File::open("/dev/urandom")?.read_exact(&mut token)?;
        let clock=Instant::now();
        let (submitted_a,submitted_b,received_a,received_b)=tokio::join!(
            send(actx,a_remote,token,0), send(bctx,b_remote,token,1),
            receive(&mut arx,ra.route_id,token,1),
            receive(&mut brx,rb.route_id,token,0),
        );
        let received_a=received_a?;
        let received_b=received_b?;
        let metrics=format!("media submitted={submitted_a}/{submitted_b} received_a={received_a:?} received_b={received_b:?} elapsed_ms={}",clock.elapsed().as_millis());
        // Require at least 15/16 intact packets of EACH size per direction,
        // not just a successful native send. Loss stays visible in metrics.
        if received_a.into_iter().chain(received_b).any(|n| n<15) {
            return Err(io::Error::other(format!("private packet delivery below gate: {metrics}")).into());
        }
        Ok(format!("ok {metrics}"))
    }.await;
    a.shutdown().await;
    b.shutdown().await;
    result
}
