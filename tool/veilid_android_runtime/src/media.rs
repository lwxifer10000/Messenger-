//! Public *private-route* Android datagram fixture. No NodeId targeting,
//! direct sockets, weak key storage, messaging gateways or user secrets.
//! These are synthetic audio/video-size packets, not live calls.
use std::{io::{self, Read}, path::Path, sync::{Arc, atomic::{AtomicBool, Ordering}}, time::Duration};
use tokio::{sync::{mpsc, Semaphore, watch}, time::{sleep, timeout, Instant}};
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
/// Reusable native call-owned scope, separate from the synthetic fixture.
/// Generation is supplied only by the authenticated call coordinator.
/// No raw public destination and no direct NodeId are accepted here.
struct Scope {
    generation: [u8;16],
    live: AtomicBool,
    cancelled: watch::Sender<bool>,
}
impl Scope {
    fn new(generation: [u8;16]) -> Result<Arc<Self>, Err> {
        if generation.iter().all(|b| *b == 0) {
            return Err(io::Error::other("zero private call generation").into());
        }
        let (cancelled, _) = watch::channel(false);
        Ok(Arc::new(Self { generation, live: AtomicBool::new(true), cancelled }))
    }
    fn permits(&self, generation: &[u8;16]) -> bool {
        self.live.load(Ordering::Acquire) && self.generation == *generation
    }
    fn revoke(&self) {
        self.live.store(false, Ordering::Release);
        self.cancelled.send_replace(true);
    }
}
struct PrivateSender {
    scope: Arc<Scope>,
    ctx: RoutingContext,
    remote: RouteId,
    slots: Semaphore,
}
impl PrivateSender {
    async fn transmit(&self, generation: &[u8;16], bytes: Vec<u8>, budget: Duration) -> bool {
        let mut cancelled = self.scope.cancelled.subscribe();
        if !self.scope.permits(generation) || bytes.is_empty() || bytes.len() > 1200 {
            return false;
        }
        let Ok(_slot) = self.slots.try_acquire() else { return false };
        if !self.scope.permits(generation) { return false; }
        let result = tokio::select! {
            biased;
            _ = cancelled.changed() => return false,
            r = timeout(budget.min(Duration::from_secs(4)),
                self.ctx.app_message(Target::RouteId(self.remote.clone()), bytes)) => r,
        };
        self.scope.permits(generation) && matches!(result, Ok(Ok(())))
    }
}
struct PrivateReceiver {
    scope: Arc<Scope>,
    rx: mpsc::Receiver<VeilidUpdate>,
    local: RouteId,
}
impl PrivateReceiver {
    async fn poll(&mut self, generation: &[u8;16], budget: Duration) -> Option<Vec<u8>> {
        let mut cancelled = self.scope.cancelled.subscribe();
        if !self.scope.permits(generation) { return None; }
        let end = Instant::now() + budget;
        loop {
            let next = match tokio::select! {
                biased;
                _ = cancelled.changed() => return None,
                r = timeout(end.saturating_duration_since(Instant::now()), self.rx.recv()) => r,
            } {
                Ok(Some(u)) => u,
                _ => return None,
            };
            if !self.scope.permits(generation) { return None; }
            let VeilidUpdate::AppMessage(m) = next else { continue };
            // Native anonymity verification: route_id is the local private
            // route and there must be no disclosed sender NodeId. The
            // application separately authenticates the call AEAD.
            if m.sender().is_some() || m.route_id() != Some(&self.local) { continue; }
            let bytes = m.message();
            if !bytes.is_empty() && bytes.len() <= 1200 { return Some(bytes.to_vec()); }
        }
    }
}
fn bind(api: &VeilidAPI, local: RouteId, remote_blob: Vec<u8>,
    generation: [u8;16], rx: mpsc::Receiver<VeilidUpdate>)
    -> Result<(PrivateSender, PrivateReceiver), Err> {
    // Match the bounded canonical base64url offer field in the Dart owner.
    // Report only the size if the pinned SDK changes its route encoding.
    if remote_blob.is_empty() || remote_blob.len() > 3072 ||
        remote_blob.iter().all(|b| *b == 0) {
        return Err(io::Error::other(format!("private route blob length={}", remote_blob.len())).into());
    }
    let scope = Scope::new(generation)?;
    let remote = api.import_remote_private_route(remote_blob)?;
    if remote == local { return Err(io::Error::other("self private route").into()); }
    let ctx = api.routing_context()?.with_default_safety()?;
    Ok((PrivateSender { scope: scope.clone(), ctx, remote, slots: Semaphore::new(3) },
        PrivateReceiver { scope, rx, local }))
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
async fn send(peer: &PrivateSender, generation: &[u8;16], token: [u8;32], side: u8) -> usize {
    let mut submitted=0;
    let end=Instant::now()+Duration::from_secs(35);
    // Warm up the sender's safety route with distinct out-of-range,
    // exact-size fixture messages. They are never counted as media.
    for i in COUNT..COUNT+4 {
        if Instant::now() >= end { return 0; }
        let _ = peer.transmit(generation, frame(&token, side, i), Duration::from_secs(4)).await;
        sleep(Duration::from_millis(200)).await;
    }
    for i in 0..COUNT {
        if Instant::now() >= end { break; }
        if peer.transmit(generation, frame(&token, side, i), Duration::from_millis(800)).await {
            submitted+=1;
        }
        sleep(Duration::from_millis(20)).await;
    }
    submitted
}
async fn receive(peer: &mut PrivateReceiver, generation: &[u8;16], token: [u8;32], side: u8)
    -> Result<[usize;3], Err> {
    let end = Instant::now() + WAIT;
    let mut seen = [false; COUNT];
    let mut counts = [0;3];
    loop {
        if counts.iter().sum::<usize>() == COUNT { return Ok(counts); }
        let data = match peer.poll(generation, end.saturating_duration_since(Instant::now())).await {
            Some(data) => data,
            None => return Ok(counts),
        };
        let b = data.as_slice();
        if b.len()<37 || b[..32]!=token { continue; }
        let seq=u32::from_be_bytes(b[33..37].try_into()?) as usize;
        if b[32]!=side || seq>=COUNT+4 || b!=frame(&token,side,seq) {
            return Err(io::Error::other("private datagram integrity mismatch").into());
        }
        if seq<COUNT && !seen[seq] { seen[seq]=true; counts[seq%3]+=1; }
    }
}

pub async fn check(dir: &str) -> Result<String, Err> {
    let root=Path::new(dir);
    let (a,arx)=node("MessengerVeilidMediaA",&root.join("media-a")).await?;
    let (b,brx)=match node("MessengerVeilidMediaB",&root.join("media-b")).await {
        Ok(v)=>v, Err(e)=>{a.shutdown().await;return Err(e)},
    };
    let result=async {
        let (ra,rb)=tokio::try_join!(route(&a),route(&b))?;
        let sizes = (ra.blob.len(), rb.blob.len());
        let mut token=[0;32];
        let mut generation=[0;16];
        let mut random=std::fs::File::open("/dev/urandom")?;
        random.read_exact(&mut token)?;
        random.read_exact(&mut generation)?;
        let (asend,mut arecv)=bind(&a,ra.route_id,rb.blob,generation,arx)?;
        let (bsend,mut brecv)=bind(&b,rb.route_id,ra.blob,generation,brx)?;
        let mut stale = generation; stale[0] ^= 1;
        if asend.transmit(&stale, vec![1;80], Duration::from_millis(20)).await ||
            asend.transmit(&generation, vec![1;1201], Duration::from_millis(20)).await ||
            arecv.poll(&stale, Duration::from_millis(20)).await.is_some() {
            return Err(io::Error::other("stale generation or oversize accepted").into());
        }
        let clock=Instant::now();
        let (submitted_a,submitted_b,received_a,received_b)=tokio::join!(
            send(&asend,&generation,token,0), send(&bsend,&generation,token,1),
            receive(&mut arecv,&generation,token,1),
            receive(&mut brecv,&generation,token,0),
        );
        // A pending native poll must wake on revocation, rather than keep
        // a former generation alive until its original long deadline.
        let (_hold, empty_rx) = mpsc::channel(1);
        let scope = asend.scope.clone();
        let mut waiter = PrivateReceiver { scope: scope.clone(), rx: empty_rx, local: arecv.local.clone() };
        let revoke_start = Instant::now();
        let (late, _) = tokio::join!(waiter.poll(&generation, Duration::from_secs(10)), async {
            sleep(Duration::from_millis(40)).await;
            scope.revoke();
        });
        if late.is_some() || revoke_start.elapsed() > Duration::from_secs(2) {
            return Err(io::Error::other("native private route revocation not prompt").into());
        }
        bsend.scope.revoke();
        if asend.transmit(&generation, vec![1;80], Duration::from_millis(20)).await ||
            brecv.poll(&generation, Duration::from_millis(20)).await.is_some() {
            return Err(io::Error::other("retired generation accepted").into());
        }
        let received_a=received_a?;
        let received_b=received_b?;
        let metrics=format!("media submitted={submitted_a}/{submitted_b} received_a={received_a:?} received_b={received_b:?} elapsed_ms={} route_blob_bytes={sizes:?} generation_gate=pass",clock.elapsed().as_millis());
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
