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

## Confirmed loopback result and next integration stage
Run 53085685436 passed all SDK loopback scenarios using the private TCP packet
wire: 33 SOCKS connections (31 SMP/2 XFTP), 38,413 emitted and received packets
and zero reported packet drops; 20 simulated handovers, 40 messages and receipts
and 40 reads. Separately run 53084945532 passed native builds and offline Android
instrumentation.

The new protected DNS prototype uses only the userspace TCP dialer, an explicit
resolver IPv4 address, explicit CA trust and checked TLS hostname. It performs
length-bounded DNS-over-TLS queries, rejects mismatched responses and follows
only bounded CNAME chains for the authorized name. The relay dialer refuses
unknown host/port pairs and any disallowed returned address, with no system DNS,
IP socket fallback or direct route. Synthetic resolver and relay test use a
private certificate and documentation IP addresses; no production DNS/exit
provider is selected. An external file-descriptor adapter accepts only an
unnamed connected nonblocking Unix datagram socketpair, duplicates the descriptor
with CLOEXEC, and owns only that duplicate. Tests check the actual virtual DNS
and relay TCP path via attached FDs and rejection of other socket types.

An Android-only cgo export provides a bounded TCP echo over externally supplied
packet descriptors without starting a network or VPN context. It is for a
native offline instrumentation check, never included in the Messenger APK.

## Authenticated gateway candidate
The protected SOCKS5 path now requires a random 128-bit username and password
per generation, rejects anonymous authentication, CONNECTs only explicitly
permitted DNS host/port pairs through the virtual stack, rejects special-use
IPv4 addresses, caps active clients and closes active sockets on cancellation.
The SDK's experimental Lokinet policy now requires the matching credential
encoding and rejects unauthenticated configuration readback. No credential is
persisted by the gateway. The non-production fixture retains its original
loopback-only behavior. Tests exercise RFC 1929 and actual private DoT + relay
TCP using the synthetic virtual relay. Not proof of a functioning public exit.
