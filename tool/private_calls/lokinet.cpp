// Per-call Lokinet worker. The UI only interacts with bounded mailboxes.
#include "peer_gate.hpp"
#include <lokinet/lokinet_addr.h>
#include <lokinet/lokinet_context.h>
#include <lokinet/lokinet_misc.h>
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdlib>
#include <cerrno>
#include <condition_variable>
#include <deque>
#include <memory>
#include <string>
#include <thread>
#include <vector>

namespace {
using namespace messenger::lokinet_lab;
using namespace std::chrono_literals;
constexpr auto startupLimit = 150s;
struct Session {
    uint64_t id;
    PeerGate gate;
    CallbackLease lease;
    std::mutex lock;
    std::atomic<bool> stop{false}, bound{false}, peerSeen{false};
    std::string local, remote;
    uint16_t port = 0;
    bool listenFirst = false;
    std::deque<std::vector<uint8_t>> urgent, video;
    std::condition_variable wake;
    explicit Session(uint64_t n) : id(n), lease{gate,n} {}
    template<class Clock = std::chrono::steady_clock>
    void run(const std::string& path) {
        auto release = [](lokinet_context* p){ lokinet_context_free(p); };
        const auto start = Clock::now();
        const auto until = start + startupLimit;
        const auto retryAt = start + 15s;
        std::unique_ptr<lokinet_context, decltype(release)> ctx(nullptr, release);
        auto launch = [&] {
            // Release all router state before reusing the private directory.
            ctx.reset();
            if (stop || Clock::now() >= until) return false;
            ctx.reset(lokinet_context_new_in_dir(path.c_str()));
            return ctx && !stop && !lokinet_context_start(ctx.get());
        };
        if (!launch()) return;
        bool retried = false;
        while (!stop) {
            if (Clock::now() >= until) return;
            if (lokinet_wait_for_ready(100,ctx.get())) {
                // A single new bootstrap attempt before publishing any local
                // address. Never restart a bound session or extend the deadline.
                if (!retried && Clock::now() >= retryAt) {
                    retried = true;
                    if (!launch()) return;
                }
                continue;
            }
            const auto status = lokinet_status(ctx.get());
            if (!status) break;
            if (status != -1) return;
            std::this_thread::sleep_for(20ms);
        }
        if (stop || Clock::now() >= until) return;
        std::unique_ptr<char, decltype(&std::free)> addr(lokinet_address(ctx.get()),&std::free);
        if (!addr || !canonicalPeer(addr.get())) return;
        lokinet_udp_bind_result socket{};
        if (lokinet_udp_bind(24001,kFilter,kReceive,kExpire,&lease,&socket,ctx.get())
            || socket.socket_id<=0) return;
        { std::lock_guard guard(lock); local=addr.get(); }
        lokinet_udp_flowinfo peer{};
        {
            std::unique_lock guard(lock);
            wake.wait(guard,[this]{ return stop || !remote.empty(); });
            if (!stop) {
                if (!gate.open(Profile::balanced,true,true,id,remote,port,socket.socket_id)) return;
                std::copy(remote.begin(),remote.end(),peer.remote_host);
                peer.remote_port=port;
                peer.socket_id=socket.socket_id;
            }
        }
        // The answering peer can open first. Reuse its exact filtered
        // flow without consuming the initial encrypted proof. If nothing
        // arrives, fall back to normal outbound establishment.
        if (listenFirst) {
            const auto limit = std::chrono::steady_clock::now() + 2500ms;
            while (!stop && std::chrono::steady_clock::now() < limit &&
                   !gate.queued(id)) std::this_thread::sleep_for(25ms);
        }
        while (!stop) {
            const auto rc=lokinet_udp_establish(kCreate,&lease,&peer,ctx.get());
            if (!rc || rc==EADDRINUSE) {bound=true; break;}
            std::this_thread::sleep_for(250ms);
        }
        // Binding can finish on the other phone several seconds later.
        // Allow only fresh probes during that skew. The Dart proof watchdog
        // still owns acceptance, and the first inbound packet ends grace.
        const auto graceEnd = std::chrono::steady_clock::now() + 14s;
        unsigned losses = 0;
        while (!stop) {
            std::vector<uint8_t> data;
            {
                std::unique_lock guard(lock);
                wake.wait(guard,[this]{ return stop || !urgent.empty() || !video.empty(); });
                if (stop) break;
                auto& queue = urgent.empty() ? video : urgent;
                data=std::move(queue.front());
                queue.pop_front();
            }
            if (stop) break;
            const auto sent = lokinet_udp_flow_send(&peer,data.data(),data.size(),ctx.get());
            if (!sent) { losses=0; continue; }
            // An introduction can turn over while the socket stays valid.
            // Never replay stale media or bypass the peer proof on a miss.
            if (sent!=ENETUNREACH) break;
            const bool probing = !peerSeen && std::chrono::steady_clock::now() < graceEnd;
            if (++losses >= (probing ? 16u : 3u)) break;
        }
        gate.close(id);
        lokinet_udp_close(socket.socket_id,ctx.get());
    }
};
std::mutex owner;
std::shared_ptr<Session> current;
}
extern "C" int messenger_io(uint64_t id,int op,uint8_t* buf,int size,int port) noexcept {
    try {
        std::lock_guard guard(owner);
        if (!id || !buf || size<0 || size>3072) return -1;
        if (op==0) {
            if (!size || *buf!='/' || std::memchr(buf,0,size)) return -1;
            // A revoked router can still be releasing the private directory.
            // Report only that specific race as retryable to the new call.
            if (current) return current->stop && current->id!=id ? 0 : -1;
            auto s=std::make_shared<Session>(id);
            std::string path(reinterpret_cast<char*>(buf),size);
            std::thread([s,path]{
                try { s->run(path); } catch (...) {}
                s->stop=true;
                std::lock_guard done(owner);
                if (current==s) current.reset();
            }).detach();
            current=s;
            return 1;
        }
        auto s=current;
        if (!s || s->id!=id || s->stop) return -1;
        if (op==5) {
            {
                std::lock_guard lock(s->lock);
                s->stop=true;
            }
            s->wake.notify_one();
            s->gate.close(id);
            return 1;
        }
        std::lock_guard lock(s->lock);
        if (op==1 && size>=57) {
            std::copy(s->local.begin(),s->local.end(),buf);
            return int(s->local.size());
        }
        if ((op==2 || op==8) && s->remote.empty() && !s->local.empty() && port>0 && port<=65535) {
            std::string name(reinterpret_cast<char*>(buf),size);
            if (!canonicalPeer(name) || name==s->local) return -1;
            s->listenFirst=op==8;
            s->remote=name; s->port=uint16_t(port);
            s->wake.notify_one();
            return 1;
        }
        if (op==6) return s->bound ? 1 : 0;
        if (!s->bound) return -1;
        if ((op==3 || op==7) && size && size<=1200) {
            // Video must leave space for audio and proof/control datagrams.
            const size_t limit = op==7 ? 8 : 16;
            if (s->urgent.size()+s->video.size()>=limit) return 0;
            auto& queue = op==7 ? s->video : s->urgent;
            queue.emplace_back(buf,buf+size);
            s->wake.notify_one();
            return 1;
        }
        if (op==4 && size>=1200) {
            Datagram data{};
            if (!s->gate.pop(id,data)) return 0;
            s->peerSeen=true;
            std::copy_n(data.data.begin(),data.size,buf); return int(data.size);
        }
    } catch (...) {}
    return -1;
}
