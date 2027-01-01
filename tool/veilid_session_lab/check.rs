
// The production ABI owns one session. The reference peer runs separately
// from that singleton and only receives datagrams over its own private route.
fn command(id:u64, op:i32, buf:&mut [u8]) -> i32 {
    unsafe { messenger_io(id,op,buf.as_mut_ptr(),buf.len() as i32,0) }
}
async fn local_route() -> Result<Vec<u8>,Err> {
    let mut buf=vec![0;3072];
    let end=Instant::now()+Duration::from_secs(90);
    while Instant::now()<end {
        let n=command(1,1,&mut buf);
        if n<0 {return Err(io::Error::other("session startup failed").into());}
        if n>0 {buf.truncate(n as usize);return Ok(buf);}
        sleep(Duration::from_millis(100)).await;
    }
    Err(io::Error::other("Messenger route deadline").into())
}
pub async fn check(dir:&str) -> Result<String,Err> {
    let root=Path::new(dir);
    let mut path=root.join("app-session").to_string_lossy().as_bytes().to_vec();
    let (api,rx)=node("MessengerReferencePeer",&root.join("reference")).await?;
    if command(1,0,&mut path)!=1 {
        api.shutdown().await;
        return Err(io::Error::other("session refused").into());
    }
    let result=async {
        let (local,mut r)=tokio::try_join!(local_route(),route(&api))?;
        let generation=1u128.to_be_bytes();
        let (tx,mut incoming)=bind(&api,r.route_id,local,generation,rx)?;
        if command(1,2,&mut r.blob)!=1 {return Err(io::Error::other("remote rejected").into());}
        let mut buf=vec![0;3072];
        let end=Instant::now()+Duration::from_millis(12500);
        loop {
            let n=command(1,6,&mut buf);
            if n==1 {break;}
            if n<0 || Instant::now()>=end {return Err(io::Error::other("binding deadline").into());}
            sleep(Duration::from_millis(25)).await;
        }
        if command(2,7,&mut buf[..80])>=0 || command(1,7,&mut buf[..1201])>=0 {
            return Err(io::Error::other("foreign session or oversized video accepted").into());
        }
        let mut token=[0;32];
        std::fs::File::open("/dev/urandom")?.read_exact(&mut token)?;
        let mut sent=0;
        let mut count=0;
        let end=Instant::now()+Duration::from_secs(90);
        for seq in 0..12 {
            let mut request=frame(&token,0,seq);
            let reply=frame(&token,1,seq);
            let op=if seq%3==0 {3} else {7};
            let mut due=Instant::now();
            loop {
                if Instant::now()>=end {return Err(io::Error::other(format!("exchange deadline after {count}")).into());}
                if Instant::now()>=due {
                    if command(1,op,&mut request)!=1 {return Err(io::Error::other("send rejected").into());}
                    sent+=1;
                    due=Instant::now()+Duration::from_secs(1);
                }
                if let Some(data)=incoming.poll(&generation,Duration::from_millis(20)).await {
                    if data==request {
                        let _=tx.transmit(&generation,reply.clone(),Duration::from_secs(2)).await;
                    }
                }
                let n=command(1,4,&mut buf);
                if n<0 {return Err(io::Error::other("session stopped").into());}
                if n>0 && buf[..n as usize]==reply[..] {count+=1;break;}
            }
        }
        Ok::<String,Err>(format!("ok media submitted={sent} exact_round_trips={count} revoked=true"))
    }.await;
    let mut b=[0;80];
    let closed=command(1,5,&mut b)==1 && command(1,7,&mut b)<0 && command(1,3,&mut b)<0;
    api.shutdown().await;
    let metrics=result?;
    if !closed {return Err(io::Error::other("revocation failed").into());}
    for _ in 0..200 {
        if OWNER.lock().unwrap().is_none(){return Ok(metrics);}
        sleep(Duration::from_millis(100)).await;
    }
    Err(io::Error::other("session worker did not retire").into())
}
