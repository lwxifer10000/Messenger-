"""Pinned, lab-only hardening and packet-interface checks of v0.9.14."""
from pathlib import Path
import subprocess
import sys

root = Path(sys.argv[1])
expected = "90f2fde60009691cfe58eb5b8d90fc4a71c18347"
assert subprocess.check_output(["git", "-C", str(root), "rev-parse", "HEAD"], text=True).strip() == expected
src = root / "llarp/lokinet_shared.cpp"
source = src.read_text()

def replace_once(old, new):
    global source
    if source.count(old) != 1:
        raise SystemExit("Unexpected pinned upstream source; refusing patch")
    source = source.replace(old, new, 1)

# Add an explicit app-owned data directory to the C ABI. The upstream
# default derives Config::m_DataDir from process-wide current_path(), so
# HOME alone cannot isolate two identities in an embedding process.
replace_once(
    "  std::shared_ptr<llarp::Config> config = llarp::Config::EmbeddedConfig();",
    """  std::shared_ptr<llarp::Config> config = llarp::Config::EmbeddedConfig();

  lokinet_context() = default;
  explicit lokinet_context(std::shared_ptr<llarp::Config> cfg) : config{std::move(cfg)} {}""",
)
replace_once(
    "  void EXPORT\n  lokinet_context_free(struct lokinet_context* ctx)",
    """  struct lokinet_context* EXPORT
  lokinet_context_new_in_dir(const char* directory)
  {
    if (directory == nullptr || *directory == '\\0')
      return nullptr;
    try
    {
      const fs::path requested{directory};
      if (!requested.is_absolute() || !fs::is_directory(requested))
        return nullptr;
      const auto isolated = fs::canonical(requested);
      // This constructor is for the embedding app's private data, not a
      // file of manual operator overrides or arbitrary native configuration.
      if (fs::exists(isolated / "conf.d"))
        return nullptr;
      auto cfg = llarp::Config::EmbeddedConfig(isolated);
      if (fs::canonical(cfg->router.m_dataDir) != isolated)
        return nullptr;
      return new lokinet_context{std::move(cfg)};
    }
    catch (...)
    {
      return nullptr;
    }
  }

  void EXPORT
  lokinet_context_free(struct lokinet_context* ctx)""",
)
replace_once(
    "      if (auto maybe = pkt.L4Data())",
    """      // A cached flow is keyed by peer address, not source port.
      // Never deliver a packet under the cached port for a different port.
      const auto source = pkt.SrcPort();
      if (!source || ToHost(*source).h != m_FlowInfo.remote_port)
        return;
      if (auto maybe = pkt.L4Data())""",
)
replace_once(
    "      flow.m_Recv = m_Recv;\n      if (firstPacket)",
    "      flow.m_Recv = m_Recv;\n      flow.MarkActive();\n      if (firstPacket)",
)
# A bounded heap-owned completion for the asynchronous C API path lookup.
replace_once("#include <chrono>", '#include <chrono>\n#include "messenger_bounded_result.hpp"')
replace_once(
    "      std::promise<bool> gotten;\n      ctx->impl->router->loop()->call([addr = *maybe, ep, &gotten]() {\n        ep->MarkAddressOutbound(addr);\n        auto res = ep->EnsurePathTo(\n            addr, [&gotten](auto result) { gotten.set_value(result.has_value()); }, 5s);\n        if (not res)\n        {\n          gotten.set_value(false);\n        }\n      });\n      if (gotten.get_future().get())",
    "      if (!ep)\n        return EHOSTUNREACH;\n      // EnsurePathTo can queue an unresolved lookup without delivering a\n      // callback (e.g. not enough published introduction paths). A stack\n      // promise with an unbounded get() can hang the caller forever, and\n      // simply adding wait_for() would leave a dangling callback reference.\n      auto gotten = std::make_shared<messenger::lokinet_lab::BoundedResult<bool>>();\n      auto result = gotten->future();\n      try\n      {\n        ctx->impl->router->loop()->call([addr = *maybe, ep, gotten]() {\n          if (gotten->settled())\n            return;\n          try\n          {\n            ep->MarkAddressOutbound(addr);\n            auto res = ep->EnsurePathTo(\n                addr, [gotten](auto path) { gotten->finish(path.has_value()); }, 5s);\n            if (not res)\n              gotten->finish(false);\n          }\n          catch (...)\n          {\n            gotten->finish(false);\n          }\n        });\n      }\n      catch (...)\n      {\n        gotten->finish(false);\n      }\n      // Never create a UDP flow on a late or duplicate callback. Recheck a ready\n      // session halfway through the existing 5s DHT suppression interval.\n      if (result.wait_for(std::chrono::milliseconds{2500}) != std::future_status::ready)\n      {\n        gotten->finish(false);\n        return ETIMEDOUT;\n      }\n      if (result.get())",
)
lab = Path(__file__).parent
(src.parent / "messenger_bounded_result.hpp").write_text(
    (lab / "bounded_result.hpp").read_text())
# Copy the lab-only platform adapter next to the pinned source file.
(src.parent / "messenger_packet_channel.hpp").write_text(
    (lab / "packet_channel.hpp").read_text())
(src.parent / "messenger_packet_exit_policy.hpp").write_text(
    (lab / "packet_exit_policy.hpp").read_text().replace(
        '#include "packet_channel.hpp"', '#include "messenger_packet_channel.hpp"'))
src.write_text(source + "\n" + (lab / "upstream_flow_test.inc").read_text()
               + "\n" + (lab / "packet_platform_test.inc").read_text()
               + "\n" + (lab / "packet_context_test.inc").read_text())

# Only the explicit app-scoped platform opts out of upstream operating-system
# DNS. All stock Lokinet platforms retain the original behavior.
def patch_file(path, replacements):
    target = root / path
    original = target.read_text()
    for old, new in replacements:
        if original.count(old) != 1:
            raise SystemExit("Unexpected pinned source: " + path)
        original = original.replace(old, new, 1)
    target.write_text(original)

patch_file("llarp/vpn/platform.hpp", [
    ("    virtual ~Platform() = default;",
     "    virtual ~Platform() = default;\n\n"
     "    virtual bool UsesPrivatePacketDNS() const { return false; }"),
])
patch_file("llarp/handlers/tun.cpp", [
    ("    TunEndpoint::SetupDNS()\n    {",
     "    TunEndpoint::SetupDNS()\n    {\n"
     "      if (Router()->GetVPNPlatform()->UsesPrivatePacketDNS())\n"
     "        return;"),
    ("      m_IfName = m_NetIf->Info().ifname;",
     "      if (not m_NetIf)\n        return false;\n"
     "      const bool appPrivate = Router()->GetVPNPlatform()->UsesPrivatePacketDNS();\n"
     "      m_IfName = m_NetIf->Info().ifname;"),
    ("      if constexpr (not llarp::platform::is_apple)\n      {\n"
     "        if (auto maybe = m_router->Net().GetInterfaceIPv6Address(m_IfName))\n"
     "        {\n"
     "          m_OurIPv6 = *maybe;\n"
     "          LogInfo(Name(), \" has ipv6 address \", m_OurIPv6);\n"
     "        }\n"
     "      }",
     "      if constexpr (not llarp::platform::is_apple)\n      {\n"
     "        if (not appPrivate)\n"
     "        {\n"
     "          if (auto maybe = m_router->Net().GetInterfaceIPv6Address(m_IfName))\n"
     "          {\n"
     "            m_OurIPv6 = *maybe;\n"
     "            LogInfo(Name(), \" has ipv6 address \", m_OurIPv6);\n"
     "          }\n"
     "        }\n"
     "      }"),
    ("      LogInfo(Name(), \" setting up dns...\");\n"
     "      SetupDNS();\n"
     "      Loop()->call_soon([this]() { m_router->routePoker()->SetDNSMode(false); });",
     "      if (not appPrivate)\n      {\n"
     "        LogInfo(Name(), \" setting up dns...\");\n"
     "        SetupDNS();\n"
     "        Loop()->call_soon([this]() { m_router->routePoker()->SetDNSMode(false); });\n"
     "      }"),
])

# Keep stock EmbeddedConfig() and the original C ABI unchanged.
patch_file("llarp/config/config.hpp", [
    ("    EmbeddedConfig();",
     "    EmbeddedConfig();\n    static std::shared_ptr<Config>\n    EmbeddedConfig(std::optional<fs::path> datadir);"),
])
patch_file("llarp/config/config.cpp", [
    ("  Config::EmbeddedConfig()\n  {\n    auto config = std::make_shared<Config>();\n    config->Load();",
     "  Config::EmbeddedConfig()\n  {\n    return EmbeddedConfig(std::nullopt);\n  }\n\n"
     "  std::shared_ptr<Config>\n  Config::EmbeddedConfig(std::optional<fs::path> datadir)\n  {\n"
     "    auto config = std::make_shared<Config>(std::move(datadir));\n"
     "    if (!config->Load())\n      throw std::runtime_error{\"embedded config load failed\"};"),
])
patch_file("include/lokinet/lokinet_context.h", [
    ("  lokinet_context_new();",
     "  lokinet_context_new();\n\n"
     "  /// Create an isolated context in an existing app-private absolute directory.\n"
     "  /// Does not change the process current directory or expose manual overrides.\n"
     "  struct lokinet_context* EXPORT\n  lokinet_context_new_in_dir(const char* directory);"),
])

# Embedded clients cannot build a first hop via a bootstrap relay. Reserve
# bounded headroom for those sessions while they are still connected.
patch_file("llarp/config/config.cpp", [
    ("    config->bootstrap.files.clear();",
     "    config->bootstrap.files.clear();\n    config->router.m_maxConnectedRouters += 8;"),
])
patch_file("llarp/router/router.cpp", [
    ("    // find all deregistered relays",
     "    std::unordered_set<PubKey> bootstrapLinks;\n    // find all deregistered relays"),
    ("      if (session->IsRelay() and not _rcLookupHandler.SessionIsAllowed(pk))",
     "      if (not isSvcNode and session->IsRelay() and session->IsEstablished()\n"
     "          and IsBootstrapNode(pk))\n        bootstrapLinks.emplace(pk);\n"
     "      if (session->IsRelay() and not _rcLookupHandler.SessionIsAllowed(pk))"),
    ("    if (strictConnect > 0 && connectToNum > strictConnect)",
     "    if (not isSvcNode and strictConnect == 0 and m_Config->network.m_endpointType == \"null\")\n"
     "    {\n      connectToNum += std::min<size_t>(6, bootstrapLinks.size());\n      // Cover two pending handshakes only while first hops are scarce.\n      if (NumberOfConnectedRouters() < bootstrapLinks.size() + 2)\n        connectToNum += 2;\n    }\n"
     "    if (strictConnect > 0 && connectToNum > strictConnect)"),
])


# Reuse a live return path for this exact remote service during simultaneous
# opens. Never displace a ready path with a missing one. UDP admission,
# address checks, call ownership and reciprocal media proof remain mandatory.
patch_file("llarp/service/endpoint.cpp", [
    ("              if (path == nullptr)\n              {\n                ret = tag;\n                continue;",
     "              if (path == nullptr)\n              {\n                if (!ret) ret = tag;\n                continue;"),
    ("        return EnsurePathToService(\n            *ptr,",
     "        for (const auto& [tag, session] : Sessions())\n"
     "        {\n"
     "          if (!session.inbound || tag.IsZero() || !(session.remote.Addr() == *ptr)) continue;\n"
     "          auto inbound = GetPathByRouter(session.replyIntro.router);\n"
     "          if (inbound && inbound->IsReady() && !session.replyIntro.ExpiresSoon(Now()))\n"
     "          {\n"
     "            hook(tag);\n"
     "            return true;\n"
     "          }\n"
     "        }\n"
     "        return EnsurePathToService(\n            *ptr,"),
])

# A sparse initial contact list can stop discovery before there is a usable
# first hop. While below the four-client target keep existing discovery cadence.
patch_file("llarp/router/rc_lookup_handler.cpp", [
    ("    else if (known <= _bootstrapRCList.size())",
     "    else if (known <= _bootstrapRCList.size() ||\n"
     "             (!useWhitelist && !_dht->impl->GetRouter()->IsServiceNode()\n"
     "              && known < _bootstrapRCList.size() + 4))"),
])
# In simultaneous opens SendToOrQueue(Address) uses the inbound reply
# router when there is an inbound conversation. Never select an outbound
# tag over a ready inbound reply path merely because of its estimated RTT.
patch_file("llarp/service/endpoint.cpp", [
    ("        llarp_time_t rtt = 30s;\n        std::optional<ConvoTag> ret = std::nullopt;",
     "        llarp_time_t rtt = 30s;\n        bool haveReplyPath = false;\n"
     "        std::optional<ConvoTag> ret = std::nullopt;"),
    ("                if (rttEstimate < rtt)\n                {\n                  ret = tag;",
     "                if ((!haveReplyPath || rttEstimate < rtt) && !session.replyIntro.ExpiresSoon(Now()))\n"
     "                {\n                  haveReplyPath = true;\n                  ret = tag;"),
    ("                  if (itr->second->estimatedRTT < rtt)",
     "                  if (!haveReplyPath && itr->second->estimatedRTT < rtt)"),
])
