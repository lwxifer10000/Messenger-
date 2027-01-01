# Balanced Lokinet + SimpleX exit packet-stack lab

This disposable host prototype does NOT initialize Lokinet or WireGuard,
create a TUN device, allow public DNS/routes or change the Messenger APK.
It tests the missing userspace TCP/IP stage against actual SimpleX SDK traffic.
The native app packet platform is being validated independently on the
`lab/messenger-lokinet-c-api` branch.

GVisor Netstack version v0.0.0-20250503011706-39ed1f5ac29c is pinned using the
version and cryptographic Go module checksums in WireGuard-go commit
436f7fdc1670df26eee958de464cf5cb0385abec (https://github.com/WireGuard/wireguard-go).
Only the Netstack dependency is used, not WireGuard routing or its device/UDP
network implementation. Review all licenses/transitive dependencies before
Android distribution. Host test uses two independent in-process TCP/IP stacks
with IPv4 link endpoints, a bounded AF_UNIX datagram socketpair, nonblocking I/O
and no Internet sockets. It verifies a 544 KiB byte-for-byte virtual TCP
roundtrip, evidence of packets traversing the wire, and public SOCKS destination
rejection.

The extended native loopback fixture runs ONLY inside a no-route network
namespace. It accepts the existing SDK's loopback SOCKS connections; the client
uses virtual TCP to the simulated remote exit, which has a fixed loopback-only
forwarding map for the existing native SMP/XFTP servers. The existing suite
exercises text, file byte integrity, handover, inbox/receipt recovery and
authenticated call signaling. A successful fixture requires real bidirectional
packet and SMP/XFTP byte counters. This is not a real Lokinet exit, DNS, a
production SOCKS server or proof of IP anonymity; the default Tor path and
normal tests are unchanged. Test SOCKS auth only emulates SDK session isolation;
real authentication and app access control require independent validation.

Remaining: Android NDK/Go integration, FD ownership and actual exit
context, relay DNS through verified overlay only, per-destination policy and
TLS verification, cancellation, route failover, privacy leak and real-device
connectivity tests.

First run 53085356705: the 557,056-byte TCP echo in both directions and
public destination rejection passed. Actual SDK association timed out and
no packets reached the virtual stack. Match the existing Python fixture's
RFC1929 session-isolation handling (including empty credentials accepted by
that fixture), add diagnostic counters and a fixture compatibility test. This
is not acceptable production authentication and is confined to the isolated
loopback test. Re-run the real SMP/XFTP suite, not just the virtual echo.
