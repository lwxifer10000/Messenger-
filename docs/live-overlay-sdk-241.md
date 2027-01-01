# Real private overlays + SimpleX native SDK lab (0.66.241)

Non-release lab only; based on the verified 0.66.241 candidate. This is not
a shipped proxy or a public Internet exit. Existing production SimpleX/Tor,
Wi-Fi Direct, Bluetooth and LoRa are unchanged.

The actual pinned SimpleX native SDK and its SMP/XFTP servers run in two
different network namespaces, each with loopback only. They cannot reach
one another directly or dial the Internet. A Unix socket handoff admits only
the two disposable services. The SOCKS bridge authenticates disposable
credentials, accepts only the exact 127.0.0.1 service destinations and rejects
arbitrary Internet hosts. No user account, server, custom relay or paid service
is required to run the real app. The CI fixture is not a production dependency.

* Veilid 0.6.0: bounded ordered duplex TCP-like streams over actual private
  AppCall with sender safety, expected receiver route ID, authentication,
  separate read/write sequence checks and fixed fixture Unix endpoints.
  No direct NodeId path or OS Internet destination dialer. A failed
  operation closes the flow rather than retrying an uncertain write.
* Lokinet v0.9.14: real private .loki mapping between two isolated
  overlay nodes; underlay traffic between nodes is prohibited. SOCKS
  sockets bind to the private overlay interface and fixed mapped peer
  destination. No public exit, DNS fallback or arbitrary forwarding.
* Real SDK test: pairing, bidirectional messages, offline delivery and
  receipts; upload, recipient offline/online transition, XFTP download,
  byte-for-byte comparison, final delivery receipt. Both directions of
  both services must show meaningful actual overlay byte counts.
* Default test thresholds stay unmodified; only the network-isolated
  live experiment uses a larger latency budget.
* Android jobs independently cross-link real Veilid network code for
  ARM64 and x86_64 with 16 KiB ELF alignment verification. No Android
  runtime initialization or production packaging is inferred from linking.

A successful fixture would prove real SDK stream interoperability across
live private peer routes, not a maintained anonymous public SMP/XFTP
gateway. The fixture server is ephemeral; it must not be used by Messenger
in production. Until there is verified zero-configuration operator
compatibility (and real Android lifecycle, public-network IP/DNS egress
tests, authenticated native media, handover, background/battery and RF
checks), the prior fail-closed provider gating remains unchanged.
