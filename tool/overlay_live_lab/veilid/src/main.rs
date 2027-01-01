//! Restricted test gateway; only two fixed Unix sockets in a disposable CI
//! directory can be opened. No public destination, arbitrary host, or exit.
use std::{collections::HashMap, io, path::{Path, PathBuf}, sync::{Arc, atomic::{AtomicU64, Ordering}}, time::Duration};
use messenger_private_stream_lab::{Err, start_lab_node, new_private_route, private_call};
use tokio::{io::{AsyncReadExt, AsyncWriteExt}, net::{UnixListener, UnixStream, unix::{OwnedReadHalf, OwnedWriteHalf}}, sync::{Mutex, Semaphore}, time::{sleep, timeout}};
use veilid_core::{VeilidAPI, VeilidUpdate, RouteId, RoutingContext};

const HDR: usize = 49;
const CHUNK: usize = 24 * 1024;
const MAX_STREAMS: usize = 32;
const MAX_BYTES: u64 = 64 * 1024 * 1024;
const OPEN: u8 = 1;
const PUSH: u8 = 2;
const PULL: u8 = 3;
const CLOSE: u8 = 4;
const OK: u8 = 0;
const WAIT: u8 = 1;
const EOF: u8 = 2;
const REJECT: u8 = 3;

fn invalid() -> io::Error { io::Error::other("invalid private stream request") }

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Header { id: u64, seq: u32, op: u8 }
impl Header {
    fn encode(self, token: &[u8;32], payload: &[u8]) -> Vec<u8> {
        let mut b = Vec::with_capacity(HDR + payload.len());
        b.extend_from_slice(b"MLV1");
        b.extend_from_slice(token);
        b.extend_from_slice(&self.id.to_be_bytes());
        b.extend_from_slice(&self.seq.to_be_bytes());
        b.push(self.op);
        b.extend_from_slice(payload);
        b
    }
    fn parse<'a>(b: &'a [u8], token: &[u8;32]) -> Option<(Self, &'a [u8])> {
        if !(HDR..=HDR + CHUNK + 1).contains(&b.len()) || &b[..4] != b"MLV1" ||
            b[4..36] != token[..] { return None }
        let h = Self { id: u64::from_be_bytes(b[36..44].try_into().ok()?),
            seq: u32::from_be_bytes(b[44..48].try_into().ok()?), op: b[48] };
        if h.id == 0 { return None }
        Some((h, &b[HDR..]))
    }
}

struct Flow {
    port: u16,
    reader: Mutex<(OwnedReadHalf,u32,Option<(u8,Vec<u8>)>)>,
    writer: Mutex<(OwnedWriteHalf,u32,Vec<u8>)>,
}
#[derive(Default)]
struct Stats { smp_up: AtomicU64, smp_down: AtomicU64, xftp_up: AtomicU64, xftp_down: AtomicU64 }
impl Stats {
    fn count(&self, port: u16, up: bool, n: usize) -> bool {
        let c = match (port,up) {
            (5223,true) => &self.smp_up, (5223,false) => &self.smp_down,
            (5233,true) => &self.xftp_up, (5233,false) => &self.xftp_down,
            _ => return false,
        };
        c.fetch_update(Ordering::Relaxed,Ordering::Relaxed, |old|
            old.checked_add(n as u64).filter(|x| *x <= MAX_BYTES)).is_ok()
    }
    fn print(&self) {
        println!("private_bytes smp_up={} smp_down={} xftp_up={} xftp_down={}",
            self.smp_up.load(Ordering::Relaxed), self.smp_down.load(Ordering::Relaxed),
            self.xftp_up.load(Ordering::Relaxed), self.xftp_down.load(Ordering::Relaxed));
    }
}
struct Gateway {
    root: PathBuf,
    flows: Mutex<HashMap<u64,Arc<Flow>>>,
    // Never reopen a closed stream from a delayed duplicate OPEN.
    opened: Mutex<std::collections::HashSet<u64>>,
    stats: Stats,
}
fn service_path(root: &Path, port: u16) -> Option<PathBuf> {
    Some(root.join(match port { 5223 => "smp.sock", 5233 => "xftp.sock", _ => return None }))
}
impl Gateway {
    async fn dispatch(&self, h: Header, data: &[u8]) -> Result<(u8,Vec<u8>),Err> {
        if h.op == OPEN {
            if h.seq != 0 || data.len()!=2 { return Err(invalid().into()) }
            let port = u16::from_be_bytes(data.try_into()?);
            let path = service_path(&self.root,port).ok_or_else(invalid)?;
            let mut flows = self.flows.lock().await;
            if let Some(existing) = flows.get(&h.id) {
                if existing.port != port { return Err(invalid().into()); }
                return Ok((OK,vec![]));
            }
            let mut opened = self.opened.lock().await;
            if flows.len() >= MAX_STREAMS || opened.len() >= 4096 || !opened.insert(h.id) {
                return Err(invalid().into());
            }
            drop(opened);
            let socket = timeout(Duration::from_secs(3),UnixStream::connect(path)).await??;
            let (r,w) = socket.into_split();
            flows.insert(h.id,Arc::new(Flow {port,reader:Mutex::new((r,0,None)),writer:Mutex::new((w,0,vec![]))}));
            return Ok((OK,vec![]));
        }
        if h.op == CLOSE {
            if h.seq!=0 || !data.is_empty() { return Err(invalid().into()) }
            self.flows.lock().await.remove(&h.id);
            return Ok((OK,vec![]))
        }
        let flow = self.flows.lock().await.get(&h.id).cloned().ok_or_else(invalid)?;
        match h.op {
            PUSH => {
                if data.is_empty() || data.len()>CHUNK { return Err(invalid().into()) }
                let mut w=flow.writer.lock().await;
                // Lost ACK: compare the full previous chunk while holding
                // the stream lock. An uncertain write is never reissued.
                if w.1.checked_sub(1) == Some(h.seq) && w.2.as_slice() == data {
                    return Ok((OK,vec![]));
                }
                if w.1 == u32::MAX || w.1 != h.seq || !self.stats.count(flow.port,true,data.len()) {
                    return Err(invalid().into())
                }
                if !matches!(timeout(Duration::from_secs(5),w.0.write_all(data)).await, Ok(Ok(()))) {
                    // Poison the writer before releasing its lock.
                    w.1 = u32::MAX;
                    w.2.clear();
                    return Err(invalid().into());
                }
                w.2 = data.to_vec();
                w.1=w.1.checked_add(1).ok_or_else(invalid)?;
                Ok((OK,vec![]))
            }
            PULL => {
                if !data.is_empty() { return Err(invalid().into()) }
                let mut r=flow.reader.lock().await;
                if r.1.checked_sub(1) == Some(h.seq) {
                    return r.2.clone().ok_or_else(|| invalid().into());
                }
                if r.1!=h.seq { return Err(invalid().into()) }
                let mut b=vec![0;CHUNK];
                let reply = match timeout(Duration::from_millis(250),r.0.read(&mut b)).await {
                    Err(_) => (WAIT,vec![]),
                    Ok(Ok(0)) => (EOF,vec![]),
                    Ok(Ok(n)) => {
                        if !self.stats.count(flow.port,false,n) { return Err(invalid().into()) }
                        b.truncate(n);
                        (OK,b)
                    }
                    Ok(Err(e)) => return Err(e.into())
                };
                r.1=r.1.checked_add(1).ok_or_else(invalid)?;
                r.2 = Some(reply.clone());
                Ok(reply)
            }
            _ => Err(invalid().into())
        }
    }
}

#[derive(Clone)]
struct Client {
    ctx: RoutingContext,
    route: RouteId,
    token: [u8;32],
    credentials: Arc<(Vec<u8>,Vec<u8>)>,
    next: Arc<AtomicU64>,
}
impl Client {
    async fn rpc(&self,h:Header,data:&[u8])->Result<(u8,Vec<u8>),Err>{
        let packet = h.encode(&self.token,data);
        let send = || private_call(&self.ctx,self.route.clone(),packet.clone());
        let reply = match send().await {
            Ok(reply) => reply,
            Err(_) if h.op != CLOSE => {
                sleep(Duration::from_millis(120)).await;
                send().await?
            }
            Err(error) => return Err(error),
        };
        let (actual,payload)=Header::parse(&reply,&self.token).ok_or_else(invalid)?;
        if actual!=h || payload.is_empty() || payload[0]>REJECT ||
            payload.len()-1>CHUNK || (payload[0]!=OK && payload.len()!=1) {
            return Err(invalid().into())
        }
        Ok((payload[0],payload[1..].to_vec()))
    }
    async fn serve(&self, mut s: UnixStream) -> Result<(),Err> {
        let port=timeout(Duration::from_secs(8),socks_auth(&mut s,&self.credentials)).await??;
        let id=self.next.fetch_add(1,Ordering::Relaxed);
        if id==0 || id==u64::MAX { return Err(invalid().into()) }
        let (status,reply)=self.rpc(Header{id,seq:0,op:OPEN},&port.to_be_bytes()).await?;
        if status != OK || !reply.is_empty() { return Err(invalid().into()) }
        if s.write_all(&[5,0,0,1,127,0,0,1,0,0]).await.is_err() {
            let _=self.rpc(Header{id,seq:0,op:CLOSE},&[]).await;
            return Err(invalid().into())
        }
        let (mut reader,mut writer)=s.into_split();
        let push=async {
            let mut seq=0u32;
            let mut b=vec![0;CHUNK];
            loop {
                let n=reader.read(&mut b).await?;
                if n==0 { return Ok::<(),Err>(()) }
                let (code,body)=self.rpc(Header{id,seq,op:PUSH},&b[..n]).await?;
                if code!=OK || !body.is_empty() { return Err(invalid().into()) }
                seq=seq.checked_add(1).ok_or_else(invalid)?;
            }
        };
        let pull=async {
            let mut seq=0u32;
            loop {
                let (code,body)=self.rpc(Header{id,seq,op:PULL},&[]).await?;
                seq=seq.checked_add(1).ok_or_else(invalid)?;
                match code {
                    OK if !body.is_empty() => writer.write_all(&body).await?,
                    WAIT => sleep(Duration::from_millis(50)).await,
                    EOF => return Ok::<(),Err>(()),
                    _ => return Err(invalid().into())
                }
            }
        };
        let result=tokio::select! { result=push => result, result=pull => result };
        let _=self.rpc(Header{id,seq:0,op:CLOSE},&[]).await;
        result
    }
}
async fn sized(s:&mut UnixStream)->Result<Vec<u8>,Err>{
    let n=s.read_u8().await? as usize;
    if n==0 { return Err(invalid().into()) }
    let mut data=vec![0;n];s.read_exact(&mut data).await?;Ok(data)
}
async fn socks_auth(s:&mut UnixStream,creds:&(Vec<u8>,Vec<u8>))->Result<u16,Err>{
    if s.read_u8().await?!=5 || !sized(s).await?.contains(&2) { return Err(invalid().into()) }
    s.write_all(&[5,2]).await?;
    if s.read_u8().await?!=1 { return Err(invalid().into()) }
    let u=sized(s).await?;let p=sized(s).await?;
    if u!=creds.0 || p!=creds.1 { s.write_all(&[1,1]).await?;return Err(invalid().into()) }
    s.write_all(&[1,0]).await?;
    let mut h=[0;4];s.read_exact(&mut h).await?;
    if h[..3]!=[5,1,0] { return Err(invalid().into()) }
    let allowed=match h[3]{
        1=>{let mut b=[0;4];s.read_exact(&mut b).await?;b==[127,0,0,1]},
        3=>sized(s).await?==b"127.0.0.1",
        _=>false,
    };
    if !allowed { return Err(invalid().into()) }
    let port=s.read_u16().await?;
    if ![5223,5233].contains(&port){return Err(invalid().into())}
    Ok(port)
}

#[tokio::main]
async fn main()->Result<(),Err>{
    let root=PathBuf::from(std::env::var("OVERLAY_LAB_ROOT")?);
    let token:[u8;32]=hex::decode(std::env::var("OVERLAY_LAB_TOKEN")?)?
        .try_into().map_err(|_|invalid())?;
    let creds=Arc::new((std::env::var("MESSENGER_LAB_AUTH_USER")?.into_bytes(),
        std::env::var("MESSENGER_LAB_AUTH_PASS")?.into_bytes()));
    if creds.0.len()!=32 || creds.1.len()!=32 {return Err(invalid().into())}
    // Separate nodes and a receiver private route; public network actual AppCall.
    let (server,mut rx)=start_lab_node("StreamReceiver",root.join("receiver").to_str().ok_or_else(invalid)?).await?;
    let (client,_crx)=start_lab_node("StreamSender",root.join("sender").to_str().ok_or_else(invalid)?).await?;
    let local=new_private_route(&server).await?;
    let remote=client.import_remote_private_route(local.blob)?;
    let server_id=local.route_id;
    let gateway=Arc::new(Gateway{root:root.clone(),flows:Mutex::new(HashMap::new()),opened:Mutex::default(),stats:Stats::default()});
    let gateway_stats=gateway.clone();
    tokio::spawn(async move{loop{sleep(Duration::from_secs(3)).await;gateway_stats.stats.print();}});
    let dispatch_slots=Arc::new(Semaphore::new(64));
    let api:VeilidAPI=server.clone();
    tokio::spawn(async move {
        while let Some(update)=rx.recv().await{
            if let VeilidUpdate::AppCall(call)=update{
                if call.sender().is_some() || call.route_id()!=Some(&server_id) {continue}
                let Some((h,body))=Header::parse(call.message(),&token)else{continue};
                let Ok(permit)=dispatch_slots.clone().try_acquire_owned()else{continue};
                let body=body.to_vec();let g=gateway.clone();let api=api.clone();
                let call_id=call.id();
                tokio::spawn(async move{
                    let _permit=permit;
                    let result=g.dispatch(h,&body).await;
                    let (status,mut bytes)=match result {
                        Ok(x)=>x,Err(_)=> {
                            // Fail closed; do not retry an uncertain stream write.
                            if h.op!=OPEN {g.flows.lock().await.remove(&h.id);}
                            (REJECT,vec![])
                        }
                    };
                    bytes.insert(0,status);
                    let _=api.app_call_reply(call_id,h.encode(&token,&bytes)).await;
                });
            }
        }
    });
    let ctx=client.routing_context()?.with_default_safety()?;
    let bridge=Client{ctx,route:remote,token,credentials:creds,next:Arc::new(AtomicU64::new(1))};
    let socket=std::env::var("OVERLAY_LAB_SOCKET").unwrap_or_else(|_|"client.sock".to_string());
    if !["client.sock","veilid.sock"].contains(&socket.as_str()) {return Err(invalid().into())}
    let listener=UnixListener::bind(root.join(socket))?;
    let slots=Arc::new(Semaphore::new(MAX_STREAMS));
    println!("verified private stream bridge ready");
    loop {
        let (s,_)=listener.accept().await?;
        if let Ok(permit)=slots.clone().try_acquire_owned(){
            let bridge=bridge.clone();
            tokio::spawn(async move{let _permit=permit;let _=bridge.serve(s).await;});
        }
    }
}

#[cfg(test)]
mod tests{
    use super::*;
    #[tokio::test]
    async fn lost_replies_never_duplicate_or_skip_stream_bytes() {
        let root = std::env::temp_dir().join(format!("veilid-ack-{}",std::process::id()));
        std::fs::create_dir(&root).unwrap();
        let listener = UnixListener::bind(root.join("smp.sock")).unwrap();
        let g = Gateway{root:root.clone(),flows:Mutex::default(),opened:Mutex::default(),stats:Stats::default()};
        let open = Header{id:1,seq:0,op:OPEN};
        let port = 5223u16.to_be_bytes();
        g.dispatch(open,&port).await.unwrap();
        g.dispatch(open,&port).await.unwrap();
        let (mut peer,_) = listener.accept().await.unwrap();
        let push = Header{op:PUSH,..open};
        let (a,b) = tokio::join!(g.dispatch(push,b"one"), g.dispatch(push,b"one"));
        assert_eq!(a.unwrap(), b.unwrap());
        assert!(g.dispatch(push,b"two").await.is_err());
        g.dispatch(Header{seq:1,..push},b"two").await.unwrap();
        let mut buf = [0;6];
        peer.read_exact(&mut buf).await.unwrap();
        assert_eq!(&buf,b"onetwo");
        let pull = Header{op:PULL,..open};
        peer.write_all(b"first").await.unwrap();
        let reply = g.dispatch(pull,&[]).await.unwrap();
        assert_eq!(reply,(OK,b"first".to_vec()));
        peer.write_all(b"next").await.unwrap();
        assert_eq!(g.dispatch(pull,&[]).await.unwrap(),reply);
        assert_eq!(g.dispatch(Header{seq:1,..pull},&[]).await.unwrap(),(OK,b"next".to_vec()));
        assert_eq!(g.stats.smp_up.load(Ordering::Relaxed),6);
        assert_eq!(g.stats.smp_down.load(Ordering::Relaxed),9);
        g.dispatch(Header{op:CLOSE,..open},&[]).await.unwrap();
        assert!(g.dispatch(open,&port).await.is_err());
        std::fs::remove_dir_all(root).unwrap();
    }
    #[test] fn strict_frame(){
        let token=[9;32];let h=Header{id:3,seq:4,op:PUSH};
        let b=h.encode(&token,b"data");
        assert_eq!(Header::parse(&b,&token),Some((h,&b"data"[..])));
        assert!(Header::parse(&b,&[8;32]).is_none());
        assert!(Header::parse(&b[..HDR-1],&token).is_none());
        assert!(Header::parse(&h.encode(&token,&vec![0;CHUNK+2]),&token).is_none());
        assert!(Header::parse(&Header{id:0,..h}.encode(&token,&[]),&token).is_none());
    }
    #[test]fn only_fixture_services(){
        let root=Path::new("/test");
        assert_eq!(service_path(root,5223),Some(root.join("smp.sock")));
        assert_eq!(service_path(root,5233),Some(root.join("xftp.sock")));
        assert!(service_path(root,443).is_none());
        assert!(service_path(root,53).is_none());
    }
}
