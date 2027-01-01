use std::{io, sync::Arc, time::Duration};
use tokio::{io::{AsyncReadExt,AsyncWriteExt},net::TcpListener,sync::{mpsc,Mutex,Semaphore},time::{sleep,timeout,Instant}};
use veilid_core::{VeilidAPI,VeilidConfig,VeilidUpdate,Target,RouteBlob,api_startup_json};
type Err = Box<dyn std::error::Error + Send + Sync>;
async fn node(name:&str,dir:&str)->Result<(VeilidAPI,mpsc::Receiver<VeilidUpdate>),Err>{
    let mut cfg=VeilidConfig::new(name,"messengerlab","org",Some(dir),None);
    // Only ephemeral test identities; no user's keys or data on the runner.
    cfg.protected_store.always_use_insecure_storage=true;
    let (tx,rx)=mpsc::channel(256);
    let api=api_startup_json(Arc::new(move|u|{if matches!(u,VeilidUpdate::AppCall(_)){let _=tx.try_send(u);}}),
        serde_json::to_string(&cfg)?).await?;
    api.attach().await?;
    Ok((api,rx))
}
async fn route(api:&VeilidAPI)->Result<RouteBlob,Err>{
    let end=Instant::now()+Duration::from_secs(180);
    while Instant::now()<end{
        if let Ok(Ok(route))=timeout(Duration::from_secs(20),api.new_private_route()).await{
            return Ok(route)
        }
        sleep(Duration::from_secs(5)).await;
    }
    Err(io::Error::other("no public private route after 180s").into())
}
#[tokio::main]
async fn main()->Result<(),Err>{
    let root=std::env::var("BENCH_DIR")?;
    let token=hex::decode(std::env::var("BENCH_TOKEN")?)?;
    assert_eq!(token.len(),16);
    let (server,mut rx)=node("MessengerBenchReceiver",&format!("{root}/receiver")).await?;
    let (client,_crx)=node("MessengerBenchSender",&format!("{root}/sender")).await?;
    println!("Veilid core attached; attempting private route (no direct fallback)");
    let local=route(&server).await?;
    let remote=client.import_remote_private_route(local.blob)?;
    let server_id=local.route_id;
    let server_clone=server.clone();
    tokio::spawn(async move{
        let mut bytes=0usize;
        while let Some(update)=rx.recv().await{
            if let VeilidUpdate::AppCall(call)=update{
                let b=call.message();
                if call.sender().is_some() || call.route_id()!=Some(&server_id) ||
                    b.len()<24 || b.len()>32768 || !b.starts_with(&token) ||
                    bytes+b.len()>4*1024*1024 { continue; }
                bytes+=b.len();
                let _=server_clone.app_call_reply(call.id(),b.to_vec()).await;
            }
        }
    });
    let ctx=client.routing_context()?.with_default_safety()?;
    let listener=TcpListener::bind("127.0.0.1:19377").await?;
    println!("private bridge ready");
    loop{
        let (socket,_)=listener.accept().await?;
        let (mut reader,writer)=socket.into_split();
        let writer=Arc::new(Mutex::new(writer));
        let slots=Arc::new(Semaphore::new(32));
        let ctx=ctx.clone();
        let remote=remote.clone();
        tokio::spawn(async move{
            loop{
                let Ok(n)=reader.read_u32().await else {break};
                if !(24..=32768).contains(&n){break}
                let mut b=vec![0u8;n as usize];
                if reader.read_exact(&mut b).await.is_err(){break}
                let Ok(permit)=slots.clone().acquire_owned().await else {break};
                let (ctx,remote,writer)=(ctx.clone(),remote.clone(),writer.clone());
                tokio::spawn(async move{
                    let _permit=permit;
                    // Real private-route RPC, NOT a direct NodeId or a local echo.
                    if let Ok(Ok(reply))=timeout(Duration::from_secs(5),ctx.app_call(Target::RouteId(remote),b)).await{
                        let mut w=writer.lock().await;
                        let _=w.write_u32(reply.len() as u32).await;
                        let _=w.write_all(&reply).await;
                    }
                });
            }
        });
    }
}
