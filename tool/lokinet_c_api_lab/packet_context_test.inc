// Pinned TunEndpoint configuration and actual llarp::Context platform injection.
// This is preparation, NOT a start API. No router/event loop is set up or run
// until signed bootstrap + public exit + lifecycle validation is implemented.
#include <llarp/util/service_manager.hpp>

namespace messenger::lokinet_lab {
std::shared_ptr<llarp::Config> makePacketConfig(const fs::path& dataDir,
    const std::string& exitIdentity, const PacketExitPolicy& policy) {
    // A dedicated, empty, app-owned generation directory only. Default
    // config loading otherwise reads overrides from conf.d and bootstrap
    // files from disk. No paths or config files supplied by the UI.
    if (!dataDir.is_absolute() || !fs::is_directory(dataDir) ||
        fs::canonical(dataDir)!=dataDir || !fs::is_empty(dataDir))
        throw std::invalid_argument("not an empty private generation directory");
    llarp::service::Address exit;
    if (!exit.FromString(exitIdentity) || exit.IsZero() || exit.ToString()!=exitIdentity)
        throw std::invalid_argument("canonical pinned exit identity required");
    auto cfg=std::make_shared<llarp::Config>(dataDir);
    if (!cfg->LoadString("",false)) throw std::runtime_error("cannot set private defaults");
    cfg->logging.m_logLevel=llarp::log::Level::off;
    cfg->api.m_enableRPCServer=false;
    cfg->network.m_endpointType="tun";
    cfg->network.m_ifname="messenger-lab";
    cfg->network.m_ifaddr=llarp::IPRange::FromIPv4(10,77,0,2,24);
    cfg->network.m_baseV6Address.reset();
    cfg->network.m_EnableRoutePoker=false;
    cfg->network.m_BlackholeRoutes=false;
    cfg->network.m_AllowExit=false;
    cfg->network.m_reachable=false;
    cfg->network.m_saveProfiles=false;
    cfg->network.m_AddrMapPersistFile.reset();
    cfg->dns.m_raw_dns=false;
    cfg->dns.m_bind.clear();
    cfg->dns.m_upstreamDNS.clear();
    cfg->dns.m_hostfiles.clear();
    cfg->dns.m_QueryBind.reset();
    cfg->dns.m_ExtraOpts.clear();
    cfg->bootstrap.files.clear();
    cfg->bootstrap.routers.clear();
    cfg->connect.routers.clear();
    cfg->links.InboundListenAddrs.clear();
    // Exactly one cryptographic peer and one /32 per approved IP.
    // No default exit route, name-service lookup or unverified exit substitution.
    std::set<uint32_t> addresses;
    for(const auto& t:policy.targets()){
        if(!addresses.insert(t.ip).second)continue;
        auto range=llarp::IPRange::FromIPv4(
            static_cast<uint8_t>(t.ip>>24),static_cast<uint8_t>(t.ip>>16),
            static_cast<uint8_t>(t.ip>>8),static_cast<uint8_t>(t.ip),32);
        cfg->network.m_ExitMap.Insert(range,exit);
    }
    return cfg;
}

class AppPacketContext final : public llarp::Context {
    std::shared_ptr<AppPacketPlatform> platform_;
public:
    explicit AppPacketContext(std::shared_ptr<AppPacketPlatform> platform)
        : platform_{std::move(platform)} {
        if(!platform_ || !platform_->UsesPrivatePacketDNS())
            throw std::invalid_argument("private packet platform required");
    }
    std::shared_ptr<llarp::vpn::Platform> makeVPNPlatform() override { return platform_; }
    // No persistent router contact database in an embedded generation.
    std::shared_ptr<llarp::NodeDB> makeNodeDB() override {
        return std::make_shared<llarp::NodeDB>();
    }
    ~AppPacketContext() override {
        // Only the offline, single-context probe uses this class today.
        llarp::sys::service_manager->give_context(nullptr);
    }
};
}

extern "C" int EXPORT messenger_lokinet_lab_packet_context_test(const char* directory) {
    using namespace messenger::lokinet_lab;
    try {
        if(!directory)return 1;
        auto ch=std::make_shared<PacketChannel>();
        auto policy=std::make_shared<PacketExitPolicy>(
            std::vector<RelayTarget>{{0x09090909u,853},{0x09090909u,5223},{0x08080808u,5233}});
        // Synthetic identity (never published or contacted).
        llarp::service::Address identity;
        identity[0]=42;
        auto cfg=makePacketConfig(fs::path{directory},identity.ToString(),*policy);
        if(cfg->api.m_enableRPCServer || cfg->network.m_EnableRoutePoker ||
           cfg->network.m_BlackholeRoutes || cfg->network.m_AllowExit ||
           cfg->network.m_reachable || cfg->network.m_endpointType!="tun" ||
           cfg->network.m_baseV6Address || cfg->dns.m_raw_dns ||
           !cfg->dns.m_bind.empty() || !cfg->dns.m_upstreamDNS.empty() ||
           !cfg->bootstrap.files.empty() || !cfg->bootstrap.routers.empty() ||
           !cfg->network.m_LNSExitMap.Empty())return 2;
        size_t count=0;bool valid=true;
        cfg->network.m_ExitMap.ForEachEntry([&](const auto& range,const auto& peer){
            ++count;if(!range.IsV4() || range.HostmaskBits()!=32 || peer!=identity)valid=false;
        });
        if(!valid || count!=2)return 3;
        try{(void)makePacketConfig(fs::path{directory},"exit.loki",*policy);return 4;}
        catch(const std::invalid_argument&){}
        auto platform=std::make_shared<AppPacketPlatform>(ch,policy);
        AppPacketContext ctx{platform};
        ctx.Configure(cfg);
        if(ctx.IsUp() || ctx.router || ctx.loop ||
           ctx.makeVPNPlatform().get()!=platform.get())return 5;
        auto plat=ctx.makeVPNPlatform();
        llarp::vpn::InterfaceInfo info{};
        // A missing/mismatched virtual address must not acquire the endpoint.
        if(plat->CreateInterface(info,nullptr))return 6;
        info.addrs.emplace_back(llarp::IPRange::FromIPv4(10,77,0,2,24));
        auto netif=plat->CreateInterface(info,nullptr);
        if(!netif||!plat->UsesPrivatePacketDNS()||netif->Info().index!=0||
           plat->CreateInterface(info,nullptr))return 7;
        // An actual native interface object must drop the earlier UDP fixture,
        // even though the underlying packet channel accepts its structure.
        const char payload[]="DNS!";
        auto pkt=llarp::net::IPPacket::UDP(llarp::nuint32_t{0},
            llarp::net::port_t::from_host(uint16_t{24001}),llarp::nuint32_t{0},
            llarp::net::port_t::from_host(uint16_t{53}),
            llarp_buffer_t{reinterpret_cast<const uint8_t*>(payload),4});
        if(ch->send(PacketSide::stack,pkt.data(),pkt.size())!=PacketResult::ok||
           !netif->ReadNextPacket().empty() || netif->WritePacket(std::move(pkt)))return 8;
        netif->Stop();
        return 0;
    } catch(...) {return 99;}
}
