#include "../lokinet.cpp"
#include <cassert>
int main(){
 uint8_t b[3072]="/tmp";
 auto cmd=[&](int op,int n=3072){return messenger_io(1,op,b,n,24001);};
 assert(cmd(0,4)==1); assert(cmd(0,4)<0);
 assert(messenger_io(2,5,b,0,0)<0);
 for(int i=0;i<100 && cmd(1)==0;i++)std::this_thread::sleep_for(2ms);
 assert(cmd(1)==57);assert(cmd(2,57)<0);
 assert(cmd(2,12)<0); b[0]='d';assert(cmd(2,57)==1);
 for(int i=0;i<100 && cmd(6)==0;i++)std::this_thread::sleep_for(2ms);
 assert(cmd(6)==1);assert(cmd(3,1201)<0);
 b[0]=42;assert(cmd(3,1200)==1); b[0]=0;
 int n=0;
 for(int i=0;i<100 && !n;i++){n=cmd(4);std::this_thread::sleep_for(2ms);}
 assert(n==1200 && b[0]==42);
 // Hold the worker in a send while filling the exact native mailbox.
 block_send=true;
 assert(cmd(7,1201)<0 && cmd(7,0)<0);
 assert(cmd(7,1200)==1);
 for(int i=0;i<200 && !sending;i++)std::this_thread::sleep_for(2ms);
 assert(sending);
 for(int i=0;i<8;i++)assert(cmd(7,1200)==1);
 assert(cmd(7,1200)==0);
 for(int i=0;i<8;i++)assert(cmd(3,80)==1);
 assert(cmd(3,80)==0 && cmd(7,1200)==0);
 assert(cmd(5)==1);
 assert(cmd(7,1200)<0);
 block_send=false;assert(cmd(3,10)<0);
 std::this_thread::sleep_for(50ms);
}
