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
        // The pinned C API used process-wide current_path(), not HOME.
        // Test the additive explicit-directory constructor while both CI
        // processes still start in the same repository working directory.
        const auto privateDir = dir / (sender ? "home1" : "home2");
        require(fs::is_directory(privateDir) && privateDir.is_absolute(), "private data directory");
        require(lokinet_context_new_in_dir(nullptr)==nullptr, "missing private directory accepted");
        require(lokinet_context_new_in_dir("relative")==nullptr, "relative private directory accepted");
        const auto cwd = fs::current_path();
        std::unique_ptr<lokinet_context, ContextDelete> ctx{
            lokinet_context_new_in_dir(privateDir.c_str())};
        require(bool(ctx) && fs::current_path()==cwd,"explicit private context allocation");
        std::cerr<<"explicit isolated native data directory selected; process cwd unchanged\n";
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
        // The explicit C API owns each fresh private directory; HOME is not relied on.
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
        // A ready local path is not a verified remote introduction. Keep
        // trying establishment with bounded backoff; once established, a
        // successful local send is still not proof of receipt.
        const auto exchangeEnd=std::chrono::steady_clock::now()+180s;
        size_t sent=0,received=0;
        unsigned next=0;
        auto nextSend=std::chrono::steady_clock::now();
        auto exchangeLog=nextSend+15s;
        bool established=!sender;
        while(next<12 && std::chrono::steady_clock::now()<exchangeEnd) {
            const auto now=std::chrono::steady_clock::now();
            if(sender && now>=nextSend) {
                if(!established) {
                    const int rc=lokinet_udp_establish(kCreate,&lease,&peer,ctx.get());
                    established=rc==0||rc==EADDRINUSE;
                    if(!established) std::cerr<<"private path establish did not complete; rc="<<rc<<"\n";
                    if(established)std::cerr<<"outbound private path established (awaiting authenticated reply)\n";
                }
                if(established) {
                    const auto payload=sequence_frame(token,next,false);
                    const int rc=lokinet_udp_flow_send(&peer,payload.data(),payload.size(),ctx.get());
                    if(rc==0)sent+=payload.size();
                    if(rc==ENETUNREACH||rc==EHOSTUNREACH)established=false;
                    else require(rc==0,"outbound data rejected");
                }
                nextSend=std::chrono::steady_clock::now()+1000ms;
            }
            Datagram d;
            if(gate.pop(1,d)) {
                if(sender) {
                    if(same_packet(d,sequence_frame(token,next,true))) {
                        received+=d.size;
                        ++next;
                        nextSend=std::chrono::steady_clock::now();
                    } else {
                        // Only the exact previously acknowledged fixture frames
                        // may be ignored as old retransmissions.
                        bool duplicate=false;
                        for(unsigned old=0;old<next;++old)
                            duplicate|=same_packet(d,sequence_frame(token,old,true));
                        require(duplicate,"unexpected authenticated reply");
                    }
                } else {
                    unsigned matched=12;
                    for(unsigned candidate=0;candidate<=next;++candidate)
                        if(same_packet(d,sequence_frame(token,candidate,false))) {matched=candidate;break;}
                    require(matched<12,"unexpected authenticated request");
                    const auto reply=sequence_frame(token,matched,true);
                    const int rc=lokinet_udp_flow_send(&peer,reply.data(),reply.size(),ctx.get());
                    if(rc==0) {
                        sent+=reply.size();
                        if(matched==next){received+=d.size;++next;}
                    } else require(rc==ENETUNREACH||rc==EHOSTUNREACH,"return data rejected");
                }
            } else std::this_thread::sleep_for(10ms);
            if(now>=exchangeLog) {
                std::cerr<<"authenticated exchanges "<<next<<"/12\n";
                exchangeLog=now+15s;
            }
        }
        require(next==12,"private UDP authenticated exchange deadline");
        // Keep the receiver's final reply recoverable until the sender has
        // seen it, without granting an unauthenticated packet any authority.
        if(!sender){
            const auto until=std::chrono::steady_clock::now()+30s;
            while(!fs::exists(dir/(other+".done"))&&std::chrono::steady_clock::now()<until){
                Datagram d;
                if(gate.pop(1,d)) {
                    unsigned matched=12;
                    for(unsigned candidate=0;candidate<12;++candidate)
                        if(same_packet(d,sequence_frame(token,candidate,false))){matched=candidate;break;}
                    require(matched<12,"unexpected final packet");
                    const auto reply=sequence_frame(token,matched,true);
                    lokinet_udp_flow_send(&peer,reply.data(),reply.size(),ctx.get());
                }else std::this_thread::sleep_for(10ms);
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
