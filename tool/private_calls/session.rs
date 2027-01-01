// Compiled inside media.rs to reuse the private-route checks.
use std::sync::Mutex;
use std::collections::VecDeque;
static OWNER: Mutex<Option<Arc<Session>>> = Mutex::new(None);
// Order only waiting packets. Preserve FIFO within each class.
#[derive(Default)]
struct Outbox {
    urgent: VecDeque<Vec<u8>>,
    video: VecDeque<Vec<u8>>,
}
impl Outbox {
    fn push(&mut self, video: bool, bytes: &[u8]) -> bool {
        let limit = if video { 8 } else { 16 };
        if self.urgent.len() + self.video.len() >= limit { return false; }
        let queue = if video { &mut self.video } else { &mut self.urgent };
        queue.push_back(bytes.to_vec());
        true
    }
    fn pop(&mut self) -> Option<Vec<u8>> {
        self.urgent.pop_front().or_else(|| self.video.pop_front())
    }
}
#[test]
fn voice_before_waiting_video() {
    let mut q = Outbox::default();
    for i in 0..8 { assert!(q.push(true, &[i])); }
    assert!(!q.push(true, &[99]));
    for i in 8..16 { assert!(q.push(false, &[i])); }
    assert!(!q.push(false, &[99]));
    for i in (8..16).chain(0..8) { assert_eq!(q.pop(), Some(vec![i])); }
    assert!(q.pop().is_none());
}
// A failed AppMessage can mean an uncertain delivery. Do not retry
// ciphertext. Let the existing media proof watchdog decide liveness too.
#[derive(Default)]
struct SendHealth(u8);
impl SendHealth {
    fn keep(&mut self, permitted: bool, sent: bool) -> bool {
        if !permitted || self.0 >= 3 { return false; }
        self.0 = if sent { 0 } else { self.0 + 1 };
        self.0 < 3
    }
}
#[test]
fn tolerate_isolated_loss_only() {
    let mut health = SendHealth::default();
    for sent in [true,false,false,true,false,false] {
        assert!(health.keep(true,sent));
    }
    assert!(!health.keep(true,false));
    assert!(!health.keep(true,true));
    assert!(!SendHealth::default().keep(false,true));
}
// Claim exactly one peer, including the interval after take and before ready.
#[derive(Default)]
struct RemoteRoute {
    claimed: bool,
    blob: Option<Vec<u8>>,
}
impl RemoteRoute {
    fn offer(&mut self, data: &[u8]) -> bool {
        if self.claimed || data.is_empty() || data.len() > 3072 { return false; }
        self.claimed = true;
        self.blob = Some(data.to_vec());
        true
    }
}
#[test]
fn one_route_even_during_bind() {
    let mut r = RemoteRoute::default();
    assert!(!r.offer(&[]));
    assert!(!r.offer(&[0;3073]));
    assert!(r.offer(&[42]));
    assert!(!r.offer(&[17]));
    assert_eq!(r.blob.take(), Some(vec![42]));
    assert!(!r.offer(&[17]));
    assert!(r.blob.is_none());
}
struct Session {
    id: u64,
    stop: AtomicBool,
    ready: AtomicBool,
    local: Mutex<Vec<u8>>,
    remote: Mutex<RemoteRoute>,
    outbox: Mutex<Outbox>,
    wake: tokio::sync::Notify,
    cancelled: tokio::sync::Notify,
    inbox: Mutex<VecDeque<Vec<u8>>>,
}
impl Session {
    async fn run(&self, path: &str) -> Result<(),Err> {
        let (api,rx)=node("MessengerCall", Path::new(path)).await?;
        let work = async {
            let r=route(&api).await?;
            if r.blob.is_empty() || r.blob.len()>3072 { return Err(io::Error::other("route size").into()); }
            *self.local.lock().unwrap()=r.blob;
            let blob=loop {
                if let Some(b)=self.remote.lock().unwrap().blob.take(){break b;}
                // notify_one retains the permit if a peer arrived before await.
                self.wake.notified().await;
            };
            let generation=(self.id as u128).to_be_bytes();
            let (sender,mut receiver)=bind(&api,r.route_id,blob,generation,rx)?;
            self.ready.store(true,Ordering::Release);
            let send_loop=async {
                let mut health = SendHealth::default();
                while !self.stop.load(Ordering::Acquire) {
                    let next = self.outbox.lock().unwrap().pop();
                    let Some(bytes) = next else {
                        // A single consumer drains the queue before sleeping.
                        self.wake.notified().await;
                        continue;
                    };
                    if self.stop.load(Ordering::Acquire) || !sender.scope.permits(&generation) {break;}
                    let sent = sender.transmit(&generation,bytes,Duration::from_secs(2)).await;
                    if !health.keep(sender.scope.permits(&generation),sent) {break;}
                }
            };
            let receive_loop=async {
                while !self.stop.load(Ordering::Acquire) {
                    if let Some(bytes)=receiver.poll(&generation, Duration::from_secs(1)).await {
                        let mut q=self.inbox.lock().unwrap();
                        if q.len()<32 { q.push_back(bytes); }
                    } else {sleep(Duration::from_millis(10)).await;}
                }
            };
            tokio::select! { _=send_loop=>{}, _=receive_loop=>{} }
            sender.scope.revoke();
            Ok::<(),Err>(())
        };
        let cancel=async {
            if !self.stop.load(Ordering::Acquire) { self.cancelled.notified().await; }
        };
        let result=tokio::select! { _=cancel=>Ok(()), r=work=>r };
        self.stop.store(true,Ordering::Release);
        api.shutdown().await;
        result
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn messenger_io(id:u64,op:i32,ptr:*mut u8,len:i32,_port:i32)->i32 {
    if !super::INITIALIZED.load(Ordering::Acquire) || id==0 || ptr.is_null() || !(0..=3072).contains(&len) {return -1;}
    let buf=unsafe{std::slice::from_raw_parts_mut(ptr,len as usize)};
    let Ok(mut owner)=OWNER.lock() else { return -1 };
    if op==0 {
        if owner.is_some() || !buf.starts_with(b"/") || buf.contains(&0) {return -1;}
        let Ok(path)=String::from_utf8(buf.to_vec()) else {return -1};
        let s=Arc::new(Session{id,outbox:Mutex::new(Outbox::default()),
            wake:tokio::sync::Notify::new(),cancelled:tokio::sync::Notify::new(),
            stop:AtomicBool::new(false),ready:AtomicBool::new(false),
            local:Mutex::new(vec![]),remote:Mutex::new(RemoteRoute::default()),inbox:Mutex::new(VecDeque::new())});
        let worker=s.clone();
        if std::thread::Builder::new().spawn(move || {
            let _=std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                if let Ok(rt)=tokio::runtime::Builder::new_multi_thread().worker_threads(2).enable_all().build() {
                    let _=rt.block_on(worker.run(&path));
                }
            }));
            worker.stop.store(true,Ordering::Release);
            if let Ok(mut slot)=OWNER.lock(){*slot=None;}
        }).is_err(){return -1;}
        *owner=Some(s);
        return 1;
    }
    let Some(s)=owner.as_ref() else {return -1};
    if s.id!=id || s.stop.load(Ordering::Acquire) {return -1;}
    let ready=s.ready.load(Ordering::Acquire);
    match op {
        1 => {
            let Ok(v)=s.local.lock() else {return -1};
            if v.len()>buf.len(){return -1;}
            buf[..v.len()].copy_from_slice(&v); v.len() as i32
        }
        2 if !ready && !buf.is_empty() => {
            let Ok(mut remote)=s.remote.lock() else {return -1};
            if !remote.offer(buf) { return -1; }
            drop(remote);
            s.wake.notify_one();
            1
        }
        3 | 7 if ready && (1..=1200).contains(&len) => {
            let Ok(mut q) = s.outbox.lock() else { return -1 };
            if !q.push(op==7, buf) { return 0; }
            drop(q);
            s.wake.notify_one();
            1
        },
        4 if ready && len>=1200 => {
            let Ok(mut q)=s.inbox.lock() else {return -1};
            let Some(v)=q.pop_front() else {return 0};
            buf[..v.len()].copy_from_slice(&v); v.len() as i32
        }
        5 => {
            s.stop.store(true,Ordering::Release);
            s.cancelled.notify_one();
            1
        }
        6 => i32::from(ready),
        _ => -1,
    }
}
