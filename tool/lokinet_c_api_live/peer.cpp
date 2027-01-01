// Real C API peer exercise (test fixtures only, never production readiness).
// One C API context per process. No TUN, SOCKS, global routes or arbitrary peers.
#include "../lokinet_c_api_lab/peer_gate.hpp"
#include <lokinet/lokinet_addr.h>
#include <lokinet/lokinet_context.h>
#include <lokinet/lokinet_misc.h>
#include <algorithm>
#include <chrono>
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
Datagram await_packet(PeerGate& gate, std::chrono::seconds duration) {
    auto end=std::chrono::steady_clock::now()+duration;
    Datagram d;
    while(std::chrono::steady_clock::now()<end){
        if(gate.pop(1,d))return d;
        std::this_thread::sleep_for(2ms);
    }
    throw std::runtime_error{"private UDP receive timeout"};
}
void check(const Datagram& d,const std::vector<uint8_t>& expected){
    require(d.generation==1&&d.size==expected.size()&&
        std::equal(expected.begin(),expected.end(),d.data.begin()),"peer payload mismatch");
}
struct ContextDelete{
    void operator()(lokinet_context* ctx)const noexcept {if(ctx)lokinet_context_free(ctx);}
};

int main(int argc,char** argv){
    try{
        require(argc==3,"usage: peer sender|receiver directory");
        const std::string side=argv[1];
        const bool sender=side=="sender";
        require(sender||side=="receiver","invalid participant");
        const std::string other=sender?"receiver":"sender";
        const fs::path dir=argv[2];
        const auto token=await_file(dir/"token",1s);
        require(token.size()==64,"invalid fixture token");
        require(lokinet_log_level("warn")==0,"log setup");
        // Callback storage outlives native context and guaranteed close attempt.
        PeerGate gate;
        CallbackLease lease{gate,1};
        std::unique_ptr<lokinet_context, ContextDelete> ctx{lokinet_context_new()};
        require(bool(ctx),"context allocation");
        // Refresh from the same authorized official signed bootstrap used by
        // the successful private TCP experiment. The C API verifies every
        // router signature itself; an invalid refresh is never accepted.
        if (fs::exists(dir/"mainnet.signed")) {
            std::ifstream f{dir/"mainnet.signed",std::ios::binary};
            std::vector<char> data{std::istreambuf_iterator<char>{f},{}};
            require(!data.empty()&&data.size()<1048576,"bootstrap size");
            require(lokinet_add_bootstrap_rc(data.data(),data.size(),ctx.get())==0,
                "signed bootstrap verification");
            std::cerr<<"verified official bootstrap refresh\n";
        } else std::cerr<<"using built-in signed bootstrap\n";
        // Default config/data paths are isolated to each fresh private HOME.
        std::cerr<<"starting embedded context\n";
        require(lokinet_context_start(ctx.get())==0,"context startup");
        std::cerr<<"context started\n";
        // v0.9.14's wait implementation uses ms/10 both for the sleep and
        // the iteration count. A 15000 argument can block for 2250 seconds!
        // With a 100ms argument the wait is actually 100ms. Bound total
        // readiness by a monotonic wall-clock deadline, never a long call.
        const auto deadline=std::chrono::steady_clock::now()+180s;
        auto nextLog=std::chrono::steady_clock::now()+15s;
        bool ready=false;
        while(!ready&&std::chrono::steady_clock::now()<deadline){
            ready=lokinet_wait_for_ready(100,ctx.get())==0;
            if(!ready&&std::chrono::steady_clock::now()>=nextLog){
                std::cerr<<"waiting for signed network paths; status="<<lokinet_status(ctx.get())<<"\n";
                nextLog+=15s;
            }
        }
        require(ready&&lokinet_status(ctx.get())==0,"public path readiness");
        std::cerr<<"public private paths ready\n";
        std::unique_ptr<char, decltype(&std::free)> local{lokinet_address(ctx.get()),&std::free};
        require(local&&canonicalPeer(local.get()),"invalid local overlay identity");
        publish(dir/(side+".addr"),local.get());
        const auto remote=await_file(dir/(other+".addr"),180s);
        require(canonicalPeer(remote)&&remote!=local.get(),"wrong remote overlay identity");
        uint16_t sourcePort=sender?24001:24002;
        uint16_t remotePort=sender?24002:24001;
        lokinet_udp_bind_result bound{};
        require(lokinet_udp_bind(sourcePort,kFilter,kReceive,kExpire,&lease,&bound,ctx.get())==0
            &&bound.socket_id>0,"native bind");
        // Ephemeral identities exchanged through the CI fixture only. In the
        // app this authorization must originate from authenticated call signaling.
        require(gate.open(Profile::balanced,true,true,1,remote,remotePort,bound.socket_id),"generation gate");
        lokinet_udp_flowinfo peer{};
        std::copy(remote.begin(),remote.end(),peer.remote_host);
        peer.remote_port=remotePort;
        peer.socket_id=bound.socket_id;
        publish(dir/(side+".armed"),"armed");
        require(await_file(dir/(other+".armed"),30s)=="armed","remote gate");
        if(sender){
            bool established=false;
            for(int i=0;i<8&&!established;++i){
                established=lokinet_udp_establish(kCreate,&lease,&peer,ctx.get())==0;
                if(!established)std::this_thread::sleep_for(1s);
            }
            require(established,"native outbound flow");
        }
        size_t sent=0,received=0;
        for(unsigned n=0;n<12;++n){
            const size_t size=std::array<size_t,3>{80,960,1200}[n%3];
            const auto payload=frame(token,n,!sender,size);
            const auto expected=frame(token,n,sender,size);
            if(sender){
                require(lokinet_udp_flow_send(&peer,payload.data(),payload.size(),ctx.get())==0,"outbound data");
                sent+=payload.size();
                check(await_packet(gate,8s),expected);
                received+=expected.size();
            }else{
                check(await_packet(gate,15s),expected);
                received+=expected.size();
                // IMPORTANT: sending is on the owner worker, not a native callback.
                require(lokinet_udp_flow_send(&peer,payload.data(),payload.size(),ctx.get())==0,"return data");
                sent+=payload.size();
            }
        }
        publish(dir/(side+".done"),"verified");
        require(await_file(dir/(other+".done"),20s)=="verified","peer final receipt");
        gate.close(1);
        lokinet_udp_close(bound.socket_id,ctx.get());
        ctx.reset();
        std::cout<<"PASS real native C API private UDP peer "<<side
            <<" sent="<<sent<<" received="<<received<<" packets=12 close=success\n";
        return 0;
    }catch(const std::exception& e){
        std::cerr<<"native peer test failed: "<<e.what()<<"\n";
        return 1;
    }
}
