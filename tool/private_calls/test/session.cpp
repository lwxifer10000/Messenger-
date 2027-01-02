#include "../lokinet.cpp"
#include <cassert>
struct FakeClock {
 static inline std::chrono::seconds elapsed{0};
 static auto now(){return elapsed;}
};
int main(){
 onWait=[] { FakeClock::elapsed+=1s; };
 Session stuck(88);
 stuck.run<FakeClock>("/tmp");
 assert(starts==2 && contexts==0 && FakeClock::elapsed==150s && stuck.local.empty());
 starts=0; FakeClock::elapsed=0s;
 // Stop at the retry boundary. No second context may start.
 Session cancelled(89);
 static Session* retiring=&cancelled;
 onWait=[] { FakeClock::elapsed+=15s; retiring->stop=true; };
 cancelled.run<FakeClock>("/tmp");
 assert(starts==1 && contexts==0);
 starts=0; FakeClock::elapsed=0s;
 // The replacement publishes normally and remains revocable.
 Session recovered(90);
 onWait=[] { FakeClock::elapsed+=1s; if(FakeClock::elapsed==15s) onWait=nullptr; };
 std::thread worker([&]{recovered.run<FakeClock>("/tmp");});
 for(int i=0;i<500;i++){
   {std::lock_guard guard(recovered.lock); if(!recovered.local.empty())break;}
   std::this_thread::sleep_for(1ms);
 }
 {
   std::lock_guard guard(recovered.lock);
   assert(recovered.local.size()==57 && starts==2 && contexts==1);
   recovered.stop=true;
 }
 recovered.wake.notify_one();
 worker.join();
 assert(contexts==0);
 starts=0;
 uint8_t b[3072]="/tmp";
 auto cmd=[&](int op,int n=3072){return messenger_io(1,op,b,n,24001);};
 // A ready signal followed by a transient loss must not retire the call.
 transient_status=-1;
 assert(cmd(0,4)==1); assert(cmd(0,4)<0);
 assert(messenger_io(2,5,b,0,0)<0);
 for(int i=0;i<100 && cmd(1)==0;i++)std::this_thread::sleep_for(2ms);
 assert(transient_status==0 && starts==1);
 assert(cmd(1)==57);assert(cmd(2,57)<0);
 assert(cmd(2,12)<0); b[0]='d';assert(cmd(2,57)==1);
 for(int i=0;i<100 && cmd(6)==0;i++)std::this_thread::sleep_for(2ms);
 assert(cmd(6)==1);assert(cmd(3,1201)<0);
 // Four lost probes are disposable. Only the next fresh packet may arrive.
 transient_send=4;
 for(int i=0;i<2;i++)assert(cmd(3,80)==1);
 b[0]=17;
 assert(cmd(3,80)==1);
 assert(cmd(3,80)==1);
 b[0]=42;assert(cmd(3,1200)==1); b[0]=0;
 // The real callback uses try_lock. Wait for this synthetic burst to
 // finish before asserting exact queue order without competing for its lock.
 auto drained=[](int count){
   for(int i=0;i<500 && callbacks<count;i++)std::this_thread::sleep_for(1ms);
   assert(callbacks==count);
 };
 drained(1);
 int n=0;
 for(int i=0;i<100 && !n;i++){n=cmd(4);std::this_thread::sleep_for(2ms);}
 assert(n==1200 && b[0]==42);
 // Hold the worker in a send while filling the exact native mailbox.
 block_send=true;
 assert(cmd(7,1201)<0 && cmd(7,0)<0);
 assert(cmd(7,1200)==1);
 for(int i=0;i<200 && !sending;i++)std::this_thread::sleep_for(2ms);
 assert(sending);
 for(int i=0;i<8;i++){b[0]=10+i;assert(cmd(7,1200)==1);}
 assert(cmd(7,1200)==0);
 for(int i=0;i<8;i++){b[0]=20+i;assert(cmd(3,80)==1);}
 assert(cmd(3,80)==0 && cmd(7,1200)==0);
 block_send=false;
 drained(18);
 // The in-flight datagram finishes first, then voice/control, then video.
 for(int i=-1;i<16;++i){
   int bytes=0;
   for(int j=0;j<200 && !bytes;j++){
     bytes=cmd(4);
     if(!bytes) std::this_thread::sleep_for(2ms);
   }
   if(i<0){assert(bytes==1200 && b[0]==42);}
   else if(i<8){assert(bytes==80 && b[0]==20+i);}
   else {assert(bytes==1200 && b[0]==10+i-8);}
 }
 sending=false;
 block_send=true;
 assert(cmd(7,1200)==1);
 for(int i=0;i<200 && !sending;i++)std::this_thread::sleep_for(2ms);
 assert(sending && cmd(3,80)==1);
 assert(cmd(5)==1);
 uint8_t directory[]="/tmp";
 assert(messenger_io(2,0,directory,4,0)==0);
 assert(messenger_io(1,0,directory,4,0)<0);
 assert(messenger_io(2,0,directory,0,0)<0);
 block_send=false;
 assert(cmd(7,1200)<0);
 assert(cmd(3,10)<0);
 auto retired=[]{
   for(int i=0;i<500;i++){
     { std::lock_guard guard(owner); if(!current)return true; }
     std::this_thread::sleep_for(2ms);
   }
   return false;
 };
 assert(retired());
 // A third consecutive miss retires the worker and rejects new media.
 std::memcpy(b,"/tmp",4);
 auto next=[&](int op,int n=3072){return messenger_io(2,op,b,n,24001);};
 assert(next(0,4)==1);
 for(int i=0;i<100 && next(1)==0;i++)std::this_thread::sleep_for(2ms);
 assert(next(1)==57 && cmd(5)<0);
 b[0]='d';
 assert(next(2,57)==1);
 for(int i=0;i<100 && next(6)==0;i++)std::this_thread::sleep_for(2ms);
 assert(next(6)==1);
 callbacks=0;
 assert(next(3,80)==1);
 drained(1);
 assert(next(4)==80);
 transient_send=3;
 for(int i=0;i<3;i++)assert(next(3,80)==1);
 assert(retired() && transient_send==0 && next(3,80)<0);

 // A passive open accepts only the expected flow and preserves its first packet.
 std::memcpy(b,"/tmp",4);
 auto passive=[&](int op,int n=3072){return messenger_io(3,op,b,n,24001);};
 assert(passive(0,4)==1);
 for(int i=0;i<100 && passive(1)==0;i++)std::this_thread::sleep_for(2ms);
 assert(passive(1)==57);
 b[0]='d';
 lokinet_udp_flowinfo peer{};
 std::memcpy(peer.remote_host,b,57);
 peer.socket_id=3; peer.remote_port=24001;
 assert(passive(8,57)==1 && passive(2,57)<0);
 auto* lease=static_cast<CallbackLease*>(arg);
 for(int i=0;i<200 && !lease->gate.accepts(3,&peer);i++)std::this_thread::sleep_for(2ms);
 assert(lease->gate.accepts(3,&peer));
 peer.remote_port=24002;
 receive_cb(&peer,"x",1,arg);
 assert(!lease->gate.queued(3) && passive(6)==0);
 peer.remote_port=24001;
 receive_cb(&peer,"y",1,arg);
 for(int i=0;i<200 && passive(6)==0;i++)std::this_thread::sleep_for(2ms);
 assert(passive(6)==1 && passive(4)==1 && b[0]=='y');
 assert(passive(5)==1 && retired());
}
