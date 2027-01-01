// Compiled inside media.rs to reuse the private-route checks.
use std::sync::Mutex;
use std::collections::VecDeque;
static OWNER: Mutex<Option<Arc<Session>>> = Mutex::new(None);
struct Session {
    id: u64,
    stop: AtomicBool,
    ready: AtomicBool,
    local: Mutex<Vec<u8>>,
    remote: Mutex<Option<Vec<u8>>>,
    tx: mpsc::Sender<Vec<u8>>,
    inbox: Mutex<VecDeque<Vec<u8>>>,
}
impl Session {
    async fn run(&self, path: &str, mut outgoing: mpsc::Receiver<Vec<u8>>) -> Result<(),Err> {
        let (api,rx)=node("MessengerCall", Path::new(path)).await?;
        let work = async {
            let r=route(&api).await?;
            if r.blob.is_empty() || r.blob.len()>3072 { return Err(io::Error::other("route size").into()); }
            *self.local.lock().unwrap()=r.blob;
            let blob=loop {
                if let Some(b)=self.remote.lock().unwrap().take(){break b;}
                sleep(Duration::from_millis(10)).await;
            };
            let generation=(self.id as u128).to_be_bytes();
            let (sender,mut receiver)=bind(&api,r.route_id,blob,generation,rx)?;
            self.ready.store(true,Ordering::Release);
            let send_loop=async {
                while let Some(bytes)=outgoing.recv().await {
                    if self.stop.load(Ordering::Acquire) ||
                        !sender.transmit(&generation,bytes,Duration::from_secs(2)).await {break;}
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
            while !self.stop.load(Ordering::Acquire) {sleep(Duration::from_millis(10)).await;}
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
        let (tx,rx)=mpsc::channel(16);
        let s=Arc::new(Session{id,tx,stop:AtomicBool::new(false),ready:AtomicBool::new(false),
            local:Mutex::new(vec![]),remote:Mutex::new(None),inbox:Mutex::new(VecDeque::new())});
        let worker=s.clone();
        if std::thread::Builder::new().spawn(move || {
            let _=std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                if let Ok(rt)=tokio::runtime::Builder::new_multi_thread().worker_threads(2).enable_all().build() {
                    let _=rt.block_on(worker.run(&path,rx));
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
            if remote.is_some(){return -1;}
            *remote=Some(buf.to_vec()); 1
        }
        3 | 7 if ready && (1..=1200).contains(&len) => {
            // OWNER serializes producers. The worker can only free more slots.
            if op==7 && s.tx.capacity()<=8 {return 0;}
            match s.tx.try_send(buf.to_vec()) {
                Ok(()) => 1,
                Err(mpsc::error::TrySendError::Full(_)) => 0,
                Err(mpsc::error::TrySendError::Closed(_)) => -1,
            }
        },
        4 if ready && len>=1200 => {
            let Ok(mut q)=s.inbox.lock() else {return -1};
            let Some(v)=q.pop_front() else {return 0};
            buf[..v.len()].copy_from_slice(&v); v.len() as i32
        }
        5 => {s.stop.store(true,Ordering::Release); 1}
        6 => i32::from(ready),
        _ => -1,
    }
}
