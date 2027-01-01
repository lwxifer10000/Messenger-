// Lab-only app-scoped packet platform. This is the real upstream
// llarp::vpn::Platform/NetworkInterface contract; it never creates an OS
// interface, sets routes, binds an internet socket or starts a context.
#include "messenger_packet_channel.hpp"
#include "messenger_packet_exit_policy.hpp"
#include <llarp/vpn/platform.hpp>

namespace messenger::lokinet_lab {
class AppPacketInterface final : public llarp::vpn::NetworkInterface {
    std::shared_ptr<PacketChannel> channel_;
    std::shared_ptr<const PacketExitPolicy> policy_;
public:
    AppPacketInterface(llarp::vpn::InterfaceInfo info, std::shared_ptr<PacketChannel> ch,
                       std::shared_ptr<const PacketExitPolicy> policy)
        : llarp::vpn::NetworkInterface{std::move(info)}, channel_{std::move(ch)}, policy_{std::move(policy)} {}
    int PollFD() const override { return channel_->pollFd(PacketSide::router); }
    llarp::net::IPPacket ReadNextPacket() override {
        PacketBuffer packet;
        if (channel_->receive(PacketSide::router, packet) != PacketResult::ok) return {};
        if (policy_ && !policy_->permits(packet.data.data(),packet.size,true)) return {};
        return llarp::net::IPPacket{std::vector<uint8_t>(
            packet.data.begin(), packet.data.begin()+packet.size)};
    }
    bool WritePacket(llarp::net::IPPacket packet) override {
        if (policy_ && !policy_->permits(packet.data(),packet.size(),false)) return false;
        return channel_->send(PacketSide::router, packet.data(), packet.size()) == PacketResult::ok;
    }
};

class AppOnlyRoutes final : public llarp::vpn::IRouteManager {
public:
    void AddRoute(llarp::net::ipaddr_t, llarp::net::ipaddr_t) override {}
    void DelRoute(llarp::net::ipaddr_t, llarp::net::ipaddr_t) override {}
    void AddDefaultRouteViaInterface(llarp::vpn::NetworkInterface&) override {}
    void DelDefaultRouteViaInterface(llarp::vpn::NetworkInterface&) override {}
    void AddRouteViaInterface(llarp::vpn::NetworkInterface&, llarp::IPRange) override {}
    void DelRouteViaInterface(llarp::vpn::NetworkInterface&, llarp::IPRange) override {}
    std::vector<llarp::net::ipaddr_t>
    GetGatewaysNotOnInterface(llarp::vpn::NetworkInterface&) override { return {}; }
};

class AppPacketPlatform final : public llarp::vpn::Platform {
    std::shared_ptr<PacketChannel> channel_;
    AppOnlyRoutes routes_;
    std::shared_ptr<const PacketExitPolicy> policy_;
    bool obtained_ = false;
protected:
    std::shared_ptr<llarp::vpn::NetworkInterface>
    ObtainInterface(llarp::vpn::InterfaceInfo info, llarp::AbstractRouter*) override {
        if (obtained_ || !channel_ || !channel_->ready()) return nullptr;
        if (policy_ && (info.addrs.size()!=1 ||
            info.addrs[0].fam!=AF_INET ||
            !(info.addrs[0].range==llarp::IPRange::FromIPv4(10,77,0,2,24)))) return nullptr;
        obtained_ = true;
        // Never expose or claim an existing physical interface index.
        info.ifname = "messenger-lab";
        info.index = 0;
        info.dnsaddr = llarp::huint32_t{0};
        return std::make_shared<AppPacketInterface>(std::move(info),channel_,policy_);
    }
public:
    explicit AppPacketPlatform(std::shared_ptr<PacketChannel> ch,
                               std::shared_ptr<const PacketExitPolicy> policy={})
        : channel_{std::move(ch)},policy_{std::move(policy)} {}
    bool UsesPrivatePacketDNS() const override { return bool(policy_); }
    llarp::vpn::IRouteManager& RouteManager() override { return routes_; }
};
} // namespace messenger::lokinet_lab

extern "C" int EXPORT messenger_lokinet_lab_packet_platform_test() {
    using namespace messenger::lokinet_lab;
    auto ch=std::make_shared<PacketChannel>();
    if (!ch->ready()) return 1;
    AppPacketPlatform platform{ch};
    llarp::vpn::InterfaceInfo info{};
    auto netif=platform.CreateInterface(info,nullptr);
    if (!netif || netif->Info().index != 0 || netif->Info().ifname != "messenger-lab" ||
        netif->PollFD()!=ch->pollFd(PacketSide::router) ||
        platform.CreateInterface(info,nullptr)) return 2;
    if (!netif->ReadNextPacket().empty()) return 3;
    const char payload[]="SMP!";
    auto pkt=llarp::net::IPPacket::UDP(
        llarp::nuint32_t{0}, llarp::net::port_t::from_host(uint16_t{24001}),
        llarp::nuint32_t{0}, llarp::net::port_t::from_host(uint16_t{24002}),
        llarp_buffer_t{reinterpret_cast<const uint8_t*>(payload),4});
    if (pkt.empty() || !validPacket(pkt.data(),pkt.size())) return 4;
    if (ch->send(PacketSide::stack,pkt.data(),pkt.size()) != PacketResult::ok) return 5;
    auto decoded=netif->ReadNextPacket();
    if (decoded.size()!=pkt.size() || std::memcmp(decoded.data(),pkt.data(),pkt.size())) return 6;
    auto data=decoded.L4Data();
    if (!data || data->second!=4 || std::memcmp(data->first,payload,4)) return 7;
    // Send through the upstream NetworkInterface interface, not a mock.
    if (!netif->WritePacket(std::move(decoded))) return 8;
    PacketBuffer returned;
    if (ch->receive(PacketSide::stack,returned)!=PacketResult::ok ||
        returned.size!=pkt.size() || std::memcmp(returned.data.data(),pkt.data(),pkt.size())) return 9;
    if (ch->receive(PacketSide::stack,returned)!=PacketResult::wouldBlock) return 10;
    if (netif->WritePacket(llarp::net::IPPacket{})) return 11;
    netif->Stop();
    return 0;
}


// Test the real native NetworkInterface contract with an external userspace
// TCP stack. Both ends are private AF_UNIX packet channels. The callback
// owns only duplicates of the supplied stack-side descriptors. No router,
// bootstrap, exit mapping, external socket or VPN service starts here.
#include <atomic>
#include <poll.h>
#include <thread>
extern "C" int EXPORT messenger_lokinet_lab_netstack_bridge_test(int (*check)(int,int)) {
    using namespace messenger::lokinet_lab;
    if (!check) return 1;
    auto a=std::make_shared<PacketChannel>();
    auto b=std::make_shared<PacketChannel>();
    if (!a->ready() || !b->ready()) return 2;
    AppPacketPlatform pa{a},pb{b};
    llarp::vpn::InterfaceInfo info{};
    auto left=pa.CreateInterface(info,nullptr);
    auto right=pb.CreateInterface(info,nullptr);
    if (!left || !right) return 3;
    std::atomic<bool> stop{false};
    uint64_t forwarded[2]{};
    int failure=0;
    std::thread pump([&] {
        try {
            pollfd ready[2]{{left->PollFD(),POLLIN,0},{right->PollFD(),POLLIN,0}};
            while (!stop.load()) {
                const int n=::poll(ready,2,20);
                if (n<0) {if (errno==EINTR) continue; failure=4; return;}
                if (!n) continue;
                for (int i=0;i<2;++i) {
                    if (ready[i].revents&(POLLERR|POLLNVAL|POLLHUP)) {failure=5;return;}
                    if (!(ready[i].revents&POLLIN)) continue;
                    auto src=i?right:left;
                    auto dst=i?left:right;
                    for (int j=0;j<32 && !stop.load();++j) {
                        auto packet=src->ReadNextPacket();
                        if (packet.empty()) break;
                        if (!dst->WritePacket(std::move(packet))) {failure=6;return;}
                        ++forwarded[i];
                    }
                }
            }
        } catch (...) {failure=7;}
    });
    int code=0;
    try {code=check(a->pollFd(PacketSide::stack),b->pollFd(PacketSide::stack));}
    catch (...) {code=99;}
    stop.store(true);
    pump.join();
    left->Stop();
    right->Stop();
    if (failure) return failure;
    if (code) return 100+code;
    if (!forwarded[0] || !forwarded[1]) return 8;
    return 0;
}
