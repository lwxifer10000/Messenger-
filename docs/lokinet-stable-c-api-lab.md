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
