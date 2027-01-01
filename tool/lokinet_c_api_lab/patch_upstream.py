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
lab = Path(__file__).parent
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
