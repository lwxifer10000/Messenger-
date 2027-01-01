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
src.write_text(source + "\n" + (lab / "upstream_flow_test.inc").read_text()
               + "\n" + (lab / "packet_platform_test.inc").read_text())
