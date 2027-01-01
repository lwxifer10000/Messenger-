#!/usr/bin/env python3
"""Synthetic, authenticated echo workloads. Not actual SMP/XFTP or media."""
import asyncio, json, os, struct, sys, time, math, ipaddress
from pathlib import Path
TOKEN = bytes.fromhex(os.environ["BENCH_TOKEN"])
assert len(TOKEN) == 16
PORT = 19377
LIMIT = 32768
def frame(b): return struct.pack("!I", len(b)) + b
async def read_frame(r):
    n = struct.unpack("!I", await r.readexactly(4))[0]
    if not 24 <= n <= LIMIT: raise ValueError("invalid frame size")
    return await r.readexactly(n)
def result(**x): print("BENCH " + json.dumps(x, sort_keys=True), flush=True)
async def server(bind):
    count = 0
    async def echo(r,w):
        nonlocal count
        try:
            while True:
                b = await asyncio.wait_for(read_frame(r), 30)
                if b[:16] != TOKEN or count + len(b) > 4*1024*1024: break
                count += len(b)
                w.write(frame(b)); await w.drain()
        except (asyncio.IncompleteReadError, ConnectionError, asyncio.TimeoutError, ValueError): pass
        finally:
            w.close()
    s = await asyncio.start_server(echo, bind, PORT)
    print("echo ready", flush=True)
    async with s: await s.serve_forever()
async def open_tor(dest):
    if len(dest) != 62 or not dest.endswith(".onion"): raise ValueError("not a v3 onion")
    r,w = await asyncio.open_connection("127.0.0.1",19050)
    try:
        w.write(b"\x05\x01\x00"); await w.drain()
        if await r.readexactly(2) != b"\x05\x00": raise ValueError("SOCKS negotiation")
        host=dest.encode("ascii")
        w.write(b"\x05\x01\x00\x03"+bytes([len(host)])+host+struct.pack("!H",PORT)); await w.drain()
        v,rep,z,at = await r.readexactly(4)
        if (v,rep,z) != (5,0,0): raise ConnectionError("onion connect failed")
        n = {1:4,4:16}.get(at)
        if at==3: n=(await r.readexactly(1))[0]
        if n is None: raise ValueError("SOCKS address")
        await r.readexactly(n+2)
        return r,w
    except BaseException:
        w.close(); raise
async def open_transport(mode,dest):
    if mode=="tor": return await asyncio.wait_for(open_tor(dest),25)
    if mode=="lokinet":
        if ipaddress.ip_address(dest) not in ipaddress.ip_network("10.77.0.0/16") or dest=="10.77.0.1":
            raise ValueError("not remote virtual overlay")
        return await asyncio.wait_for(asyncio.open_connection(dest,PORT,local_addr=("10.77.0.1",0)),20)
    if mode in ("veilid","selftest") and dest=="127.0.0.1":
        return await asyncio.wait_for(asyncio.open_connection(dest,PORT),10)
    raise ValueError("No direct fallback")
async def bench(mode,dest):
    start=time.monotonic()
    for _ in range(10):
        try:
            r,w=await open_transport(mode,dest)
            # Authenticated warmup also proves actual round-trip before numbers
            warm=TOKEN+struct.pack("!Q",0)+os.urandom(128)
            w.write(frame(warm)); await w.drain()
            if await asyncio.wait_for(read_frame(r),10)!=warm: raise ValueError("bad echo")
            break
        except (OSError,ValueError,asyncio.TimeoutError,asyncio.IncompleteReadError):
            if "w" in locals(): w.close()
            if time.monotonic()-start>170: raise RuntimeError("no verified route")
            await asyncio.sleep(4)
    else: raise RuntimeError("no verified route")
    result(transport=mode,phase="route",status="verified",setup_s=round(time.monotonic()-start,3))
    pending={}
    async def receive():
        try:
            while True:
                packet=await read_frame(r)
                seq=struct.unpack("!Q",packet[16:24])[0]
                slot=pending.get(seq)
                if slot and not slot[1].done():
                    expected,fut=slot
                    if packet==expected: fut.set_result(time.monotonic())
                    else: fut.set_exception(ValueError("integrity mismatch"))
        except (OSError,ValueError,asyncio.IncompleteReadError):
            for _,fut in list(pending.values()):
                if not fut.done(): fut.cancel()
    receiver=asyncio.create_task(receive())
    next_seq=0
    async def phase(name,count,size,rate,window,deadline):
        nonlocal next_seq
        begin=time.monotonic(); sem=asyncio.Semaphore(window); stats=[]; scheduled=[]
        async def sample(i,seq):
            target=begin+(i/rate if rate else 0)
            if rate: await asyncio.sleep(max(0,target-time.monotonic()))
            async with sem:
                if rate and time.monotonic()-target>deadline:
                    return
                b=TOKEN+struct.pack("!Q",seq)+os.urandom(size)
                f=asyncio.get_running_loop().create_future()
                pending[seq]=(b,f)
                t=time.monotonic()
                try:
                    w.write(frame(b)); await asyncio.wait_for(w.drain(),5)
                    received=await asyncio.wait_for(f,5)
                    stats.append((received-t)*1000)
                    scheduled.append((received-target)*1000 if rate else (received-t)*1000)
                except (OSError,ValueError,asyncio.TimeoutError,asyncio.CancelledError): pass
                finally: pending.pop(seq,None)
        indices=list(range(next_seq+1,next_seq+count+1)); next_seq+=count
        await asyncio.gather(*(sample(i,seq) for i,seq in enumerate(indices)))
        elapsed=time.monotonic()-begin
        def pct(values,p):
            if not values: return None
            return round(sorted(values)[max(0,math.ceil(p*len(values))-1)],2)
        result(transport=mode,phase=name,requested=count,echoed=len(stats),payload_bytes=size,
               elapsed_s=round(elapsed,3),rtt_p50_ms=pct(stats,.5),rtt_p95_ms=pct(stats,.95),
               deadline_ms=deadline*1000,on_time=sum(x<=deadline*1000 for x in scheduled),
               goodput_mbit_s=round(len(stats)*size*8/max(elapsed,0.001)/1e6,3))
        return len(stats)==count
    try:
        checks=[]
        checks.append(await phase("messages",20,128,0,1,1))
        checks.append(await phase("file_echo",32,16384,0,8,5))
        checks.append(await phase("audio_echo",150,160,50,32,.25))
        checks.append(await phase("video_echo",120,1100,40,32,.4))
        result(transport=mode,phase="complete",all_echoed=all(checks),note="synthetic echo; not SMP/XFTP or codec")
    finally:
        receiver.cancel(); w.close()
        await asyncio.gather(receiver,return_exceptions=True)
if __name__=="__main__":
    if len(sys.argv)!=3: raise SystemExit("server bind | transport destination")
    if sys.argv[1]=="server": asyncio.run(server(sys.argv[2]))
    else: asyncio.run(bench(sys.argv[1],sys.argv[2]))
