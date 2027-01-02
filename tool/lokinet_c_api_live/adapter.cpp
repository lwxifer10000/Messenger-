// Real C API peer exercise (test fixtures only, never production readiness).
// One C API context per process. No TUN, SOCKS, global routes or arbitrary peers.
#include "../lokinet_c_api_lab/peer_gate.hpp"
#include <lokinet/lokinet_addr.h>
#include <lokinet/lokinet_context.h>
#include <lokinet/lokinet_misc.h>
#include <algorithm>
#include <chrono>
#include <cerrno>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <memory>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

using namespace std::chrono_literals;
namespace fs = std::filesystem;
using namespace messenger::lokinet_lab;

void require(bool ok, const char* reason) {
    if (!ok) throw std::runtime_error{reason};
}
void publish(const fs::path& path, const std::string& value) {
    auto tmp=path;tmp += ".tmp";
    {std::ofstream f{tmp}; f<<value<<"\n"; require(bool(f),"marker write");}
    fs::rename(tmp,path);
}
std::string await_file(const fs::path& path, std::chrono::seconds duration) {
    auto end=std::chrono::steady_clock::now()+duration;
    while(std::chrono::steady_clock::now()<end){
        std::ifstream f{path};std::string value;
        if(std::getline(f,value)&&!value.empty())return value;
        std::this_thread::sleep_for(100ms);
    }
    throw std::runtime_error{"peer marker timeout"};
}
std::vector<uint8_t> frame(const std::string& token, unsigned n, bool back, size_t length) {
    require(token.size()==64&&length>=70&&length<=kMaxDatagram,"frame length");
    std::vector<uint8_t> b(length);
    std::copy(token.begin(),token.end(),b.begin());
    b[64]=static_cast<uint8_t>(n>>24); b[65]=static_cast<uint8_t>(n>>16);
    b[66]=static_cast<uint8_t>(n>>8); b[67]=static_cast<uint8_t>(n);
    b[68]=back?1:0; b[69]=0x71;
    for(size_t i=70;i<b.size();++i)b[i]=static_cast<uint8_t>((i*31+n*17+(back?11:0))&255);
    return b;
}
bool same_packet(const Datagram& d,const std::vector<uint8_t>& expected) {
    return d.generation==1&&d.size==expected.size()&&
        std::equal(expected.begin(),expected.end(),d.data.begin());
}
std::vector<uint8_t> sequence_frame(const std::string& token,unsigned n,bool back) {
    return frame(token,n,back,std::array<size_t,3>{80,960,1200}[n%3]);
}

#ifdef SIMULATE_MISSING_READY
// Suppress the readiness result of only the first real router in this lab.
static unsigned starts = 0;
static auto startRouter(lokinet_context* ctx) {
    std::cerr << "lab_router_start=" << ++starts << std::endl;
    return lokinet_context_start(ctx);
}
static auto waitRouter(int timeout, lokinet_context* ctx) {
    auto rc = lokinet_wait_for_ready(timeout, ctx);
    if (starts == 1) {
        if (!rc) std::this_thread::sleep_for(100ms);
        return static_cast<decltype(rc)>(1);
    }
    return rc;
}
#define lokinet_wait_for_ready waitRouter
#define lokinet_context_start startRouter
#endif
#include "lokinet.cpp"
int main(int argc,char** argv) {
  try {
    require(argc==3,"args");
    std::string side=argv[1];
    bool sender=side=="sender";
    std::string other=sender?"receiver":"sender";
    fs::path dir=argv[2];
    auto token=await_file(dir/"token",1s);
    auto path=(dir/(sender?"home1":"home2")).string();
    uint8_t data[3072]{};
    auto op=[&](int code,int n=3072){return messenger_io(1,code,data,n,24001);};
    require(path.size()<sizeof(data),"path");
    std::copy(path.begin(),path.end(),data);
    // The test marker models the authenticated prepare hint, with no address.
    if (sender) publish(dir/"prepare","start");
    else require(await_file(dir/"prepare",10s)=="start","prepare");
    const auto started = std::chrono::steady_clock::now();
    require(op(0,path.size())==1,"start");
    auto wait=[&](int code,int expected,std::chrono::milliseconds limit){
      auto until=std::chrono::steady_clock::now()+limit;
      do {
        int n=op(code);
        if(n==expected)return true;
        if(n<0)return false;
        std::this_thread::sleep_for(25ms);
      }while(std::chrono::steady_clock::now()<until);
      return false;
    };
    const auto ready = wait(1,57,startupLimit);
    std::cerr << "ready=" << ready << " local_ms="
              << std::chrono::duration_cast<std::chrono::milliseconds>(
                     std::chrono::steady_clock::now()-started).count() << "\n";
    require(ready,"local readiness within Messenger deadline");
    publish(dir/(side+".addr"),std::string(reinterpret_cast<char*>(data),57));
    auto remote=await_file(dir/(other+".addr"),155s);
    require(canonicalPeer(remote),"address");
    std::copy(remote.begin(),remote.end(),data);
    require(op(sender ? 2 : 8,57)==1,"peer");
    auto binding=std::chrono::steady_clock::now();
    require(wait(6,1,38000ms),"peer binding within three lookup attempts");
    std::cerr<<"binding_ms="<<std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now()-binding).count()<<"\n";
    std::cerr<<"Messenger native session bound\n";
    std::cerr << "parallel_total_ms=" << std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now()-started).count() << "\n";
    unsigned next=0;
    size_t sent=0,received=0;
    auto end=std::chrono::steady_clock::now()+60s;
    auto due=std::chrono::steady_clock::now();
    auto emit=[&](unsigned seq){
      auto packet=sequence_frame(token,seq,!sender);
      std::copy(packet.begin(),packet.end(),data);
      require(op(seq%3==0?3:7,packet.size())==1,"native admission");
      sent+=packet.size();
    };
    while(std::chrono::steady_clock::now()<end) {
      if(next==12 && (sender || fs::exists(dir/(other+".done"))))break;
      if(sender && std::chrono::steady_clock::now()>=due) {
        emit(next); due=std::chrono::steady_clock::now()+1s;
      }
      int n=op(4);
      require(n>=0 && n<=1200,"poll");
      if(!n){std::this_thread::sleep_for(10ms);continue;}
      Datagram d{}; d.size=n;d.generation=1;
      std::copy_n(data,n,d.data.begin());
      unsigned seq=0;
      while(seq<12 && !same_packet(d,sequence_frame(token,seq,sender)))++seq;
      require(seq<12 && seq<=next,"unexpected bytes");
      if(!sender)emit(seq);
      if (next == 0) std::cerr << "first_verified_packet_ms="
          << std::chrono::duration_cast<std::chrono::milliseconds>(
              std::chrono::steady_clock::now()-started).count() << "\n";
      if(seq==next){++next;received+=n;due=std::chrono::steady_clock::now();}
    }
    require(next==12 && received==8960,"exchange incomplete");
    publish(dir/(side+".done"),"verified");
    require(await_file(dir/(other+".done"),10s)=="verified","receipt");
    require(op(5)==1 && op(3,80)<0 && op(7,960)<0,"revoke");
    require([]{
      for(int i=0;i<2000;++i){
        {std::lock_guard guard(owner);if(!current)return true;}
        std::this_thread::sleep_for(10ms);
      }
      return false;
    }(),"worker shutdown");
    std::cout<<"PASS Messenger adapter "<<side<<" sent="<<sent<<" received="<<received<<" packets=12 close=success\n";
    return 0;
  }catch(const std::exception& e){
    std::cerr<<"adapter failed: "<<e.what()<<std::endl;
    std::_Exit(1);
  }
}
