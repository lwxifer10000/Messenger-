# Lokinet stable embedded C API lab

Pinned upstream v0.9.14 commit `90f2fde60009691cfe58eb5b8d90fc4a71c18347`.

This is a distinct option from the old Android sample VPN and the newer,
outbound-only experimental C++ wrapper. Upstream `llarp/lokinet_shared.cpp`
implements lifecycle, address, inbound UDP bind, outbound UDP establishment,
send and close. Its `Config::EmbeddedConfig()` (`llarp/config/config.cpp`)
sets endpoint type to `null`, disables RPC and saved profiles, and clears
bootstrap file paths. `llarp/handlers/null.hpp` implements a packet router
for authenticated incoming overlay packets instead of creating a TUN
interface. These are source observations, not live routing evidence.

The existing v0.9.14 Android JNI probe deliberately set
`BUILD_LIBLOKINET=OFF`; it compiled the different `lokinet-android` target.
This lab enables `BUILD_LIBLOKINET=ON` and explicitly builds
`lokinet-shared` instead. It verifies the actual exported lifecycle and
bidirectional UDP symbols, target ELF ABI and 16 KiB load segment alignment
on both Android ABIs. It never runs a Lokinet context, uses live user data, or modifies the
Messenger APK. The x86_64 lab job builds a disposable offline test APK
with both actual native libraries, no permissions and airplane mode;
no APK or library is published.

Important prerequisites: the legacy network must still accept this
protocol and signed bootstraps; source existence alone cannot establish
that. The upstream calls use blocking waits, promises, locks and worker
threads. In particular do not echo packets by calling blocking
`lokinet_udp_flow_send` from its event-loop callback: schedule outbound
work on a bounded separate worker and guard every incoming flow by the
authenticated call's expected remote overlay identity, port, session and
transport keys. Verify teardown/cancellation, duplicate starts, stale
callbacks, memory limits, no RPC/TUN creation, no system DNS, and endpoint
IP exposure on actual Android before any use. The C API's null endpoint
does not by itself provide a verified public Internet exit for SimpleX
SMP/XFTP. Keep messaging/files on Tor, Maximum Privacy Tor-only, and
Balanced Tor-only until a real eligible private media route is proven.

No stable release configuration is touched.

## Bidirectional flow guard, offline eligibility checks

- Exact pinned source patch: on each cached flow packet verify its actual
  source port (upstream keys flows by remote overlay address); initialize
  expiry at outbound flow insertion, even before the first packet.
- Real upstream UDP handler self-test verifies inbound rejection, valid
  inbound delivery, rejection of a wrong port on an existing flow, correct
  port recovery, outbound insertion lifecycle and flow expiry/cleanup API.
- C ABI callback guard validates canonical .loki identities, exact socket,
  expected port, nonzero increasing generation, and synthetic authorization
  (Balanced only). The non-blocking callback only copies into a fixed
  32-datagram queue with 1200-byte maximum per datagram. The host suite
  checks 20 cases; the Android emulator calls the same suite and the
  actual upstream UDP handler self-test via JNI.
- This is not a transport implementation. Real consent and authenticated
  signaling, AEAD/replay protection, callback lifetime/teardown, serialized
  native operations, concurrent establish/bind/close semantics, bootstrap
  validation, live routing, MTU and congestion control remain necessary.
  The 1200-byte bound is an experimental limit, not a proven live MTU.
  No changes to the production app, advertised capabilities or stable
  release; no network or endpoint-IP privacy guarantee from this lab.

## App-scoped exit packet interface (Balanced SMP/XFTP work)

The first hardening build (53083394817) failed during the lab test compilation
on both ABIs: a templated port constructor requires uint16_t, not an int.
Use an explicitly typed literal without weakening compiler diagnostics.

The pinned stable upstream's `vpn::Platform` and `NetworkInterface` abstractions
allow an in-process packet interface. `TunEndpoint::HandleGotUserPacket` can
route packets toward an authenticated mapped Lokinet exit, and the C ABI's
NullEndpoint/TCP stream mapping alone cannot provide arbitrary public IP exit
routing. Review `llarp/handlers/tun.cpp`, `llarp/vpn/platform.hpp`, and
`llarp/context.cpp` at the pinned revision. The alternative investigated here
is a userspace TCP/IP stack connected to a private packet channel, not an OS
TUN or a third-party SOCKS service. Current work is only the channel/interface:

- Nonblocking AF_UNIX datagram socketpair, bounded kernel buffer, no public IP
  socket, no DNS, no global VPN, no file persistence; close-on-exec and RAII.
- 1500-byte structural limit, unfragmented IPv4 only, basic TCP/UDP/ICMP length
  checks, discard malformed/truncated datagrams on either direction. Checksums,
  relay destination authorization, source binding and live path MTU must be
  enforced by the future IP stack and route gateway.
- A concrete `NetworkInterface` and `Platform` subclass, single acquisition,
  private channel, route manager with no system route changes. Test the actual
  upstream IPPacket serialization in both directions. No context is started.
- 19 host packet-channel checks (also invoked by Android instrumentation),
  11 actual upstream packet-platform checks, stream C ABI exported symbols and
  safe null-context rejection. The stream check cannot establish a tunnel.

Next prerequisites: integrate the selected userspace TCP/IP stack (reliable
TCP, backpressure, DNS exclusively via the private exit, no OS dialer), pin
and verify an eligible public exit, configure a separate lab context with
this platform instead of the native VPN platform, disable upstream system
DNS and validate every actual socket/route, authenticated SOCKS/SDK connection,
SMP delivery/receipt, XFTP upload/download integrity, mixed-profile signaling,
recovery and no direct leak. Neither an AF_UNIX channel nor stream ABI symbols
prove Internet reachability; the real runtime stays Tor-only for now.

## Android C++ and Go interoperability stage

The prior C ABI build (53084945532) passed ARM64 and x86_64 native compilation,
16 KiB ELF checks and offline Android test without INTERNET permission. The
separate real SDK packet-stack test (53085685436) passed SMP and XFTP.

This revision additionally checks out the exact pinned repository commit
43e07cb8e95eb0f50b6465b35a737a2d9ba9e292 for the userspace stack source. Go is cross-built into a lab-only JNI-linked
shared library for both ABIs and checked for 16 KiB alignment. Android
instrumentation passes the two native PacketChannel stack descriptors to two
actual Go virtual TCP/IP stacks. The native worker transfers every packet
between two real upstream NetworkInterface implementations; the Go side
validates a bidirectional TCP payload and both external-FD packet counters.
The APK continues to have no INTERNET permission, no network context is started,
and no artifacts are published. ARM64 is compile/link eligibility only;
x86_64 is runtime-tested in the offline emulator. No public Lokinet exit
or DNS provider is configured, and no Android production route is enabled.

## App-scoped exit context preparation
The explicit app platform now uses an immutable IPv4/TCP destination allowlist
and private 10.77.0.2 source binding. The patched upstream TunEndpoint skips
its OS-facing DNS setup and IPv6 interface lookup only for this opt-in platform.
The real Context subclass returns this platform instead of MakeNativePlatform.
Configuration uses a fresh empty app-owned directory, disabled RPC, no global
route operations, exact /32 exit mappings and a canonical cryptographic .loki
identity; no ONS short names or default route. The offline JNI probe configures
but never calls Context::Setup/Run, and checks the actual private interface.
No live bootstrap or exit is provided: public protocol availability, signed
bootstrap policy, robust worker lifecycle, exit IP/port and live DNS must
still be validated. No production binary or Stable change.

### Gateway C ABI follow-up
The Android cross-build pins `d327e49205f63fabc94f934325b1b0707a338c92` and checks exported open/close ABI
symbols in addition to the prior virtual TCP roundtrip. The offline loader
checks invalid configuration and stale close rejection. No listener or Internet
connection is opened in that no-permission APK. The Linux namespace tests
exercise real loopback authentication, per-relay IP isolation and FD ownership.
Both native channel buffers request a bounded kernel allocation to absorb
short bursts; no additional unbounded queues or blocking event-loop writes.
