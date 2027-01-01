"""Pinned, lab-only hardening of the real v0.9.14 UDP implementation."""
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
src.write_text(source + "\n" + Path(__file__).with_name("upstream_flow_test.inc").read_text())
