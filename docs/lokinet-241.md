# Messenger 0.66.241: privacy transport candidate

This is a non-release development candidate based on the verified v0.66.240 tag.
The existing SimpleX/Tor engine, keys, contact associations, durable queues and
XFTP paths remain unchanged.

## Current effective policy

* All three profiles: online individual and group media must use the
  authenticated Tor reserve while native overlays are unavailable. Direct ICE
  is refused even in Performance. Performance and Balanced retain existing
  local/offline calls. Maximum retains its established restrictions.
* Current runtime: SimpleX signaling, SMP and XFTP continue through the existing Tor gateway.
  Target Performance policy: Veilid + SimpleX, with verified Lokinet then Tor
  as private fallbacks. Target Balanced: Lokinet + SimpleX with Tor fallback.
  Target Maximum: Tor only. All three SimpleX purposes must migrate as one
  verified engine route. No new user-operated server or public direct fallback.
* The transport policy models independent Lokinet and Veilid native, exit and peer
  readiness. Maximum never selects either overlay. An unavailable anonymous route
  means wait/queue rather than a direct Internet connection.
* The SimpleX network-config builder preserves existing Tor behavior and
  specifies the future Lokinet proxy policy explicitly: SOCKS always,
  public hosts required, private SMP message routing always, direct
  fallback prohibited. It is unit tested but not applied to production
  until a real verified native exit provider is available.
* Tor bitrate is stepped up only with measured recent authenticated audio
  RTT and jitter, and reduced upon congestion. The existing video priority,
  camera/codec behavior and E2EE frame format are retained. For healthy Tor
  voice paths only, standards-compliant Opus packet length quantization
  reduces exact size variation by adding at most 15 bytes per frame.
  This is not constant-rate traffic or protection against timing correlation.

## Blocking conditions before enabling Lokinet

Upstream stable v0.9.14 at
90f2fde60009691cfe58eb5b8d90fc4a71c18347 documents Android as unsupported;
its latest published release asset is for Linux amd64 only. The development
branch has an embedded API, but the ABI and Android route implementation are
not validated. No native binary or external provider is bundled by this
candidate; there is no user-entered port or DNS override that could pretend
to be Lokinet.

The next implementation stage must pin and build the native runtime, verify
its transitive licenses/source and 16 KiB alignment, and establish a private
in-app network interface with a fail-closed socket factory. SMP/XFTP must use
the same entries/contact database, authenticated loopback proxy and SDK
readback, with no public DNS or direct socket. Enable private SMP message
routing only after checking actual server compatibility. Public exit
availability and credentials must be verified; onion-only servers stay on Tor.
For real-time calls, authenticate per-session .loki endpoint and transport
capability inside the existing Signal-encrypted offer; only send media
through the verified embedded transport. On loss, negotiate Tor on both
endpoints, never direct, without replaying or resending acknowledged messages.
No change to the Tor-only profile is permitted.

The Android native build probe is independent of the Messenger APK, does not
publish an artifact, and cannot authorize the runtime even if it builds.
Real GrapheneOS/Android 17 Wi-Fi, cellular, CGNAT, IP/DNS leak capture, mixed
profile/device, background, media quality and battery tests remain required.
Full traffic-shape padding, UDP media, FEC negotiation, new Lokinet codec/bitrate
targets and automated live failover are not implemented in this candidate.

## Follow-up: embedded API eligibility, 2027-01-01

The v0.9.14 Android JNI build succeeded for arm64-v8a and x86_64 at Messenger
commit `c1cf7f4` (Actions run `53072528764`). A successful native build is not a
working route. Source review found that its sample `LokinetDaemon` starts a VPN
with an IPv4 default route, `exit.loki`, and DNS `1.1.1.1` (Cloudflare); IPv6 is
left as a TODO. It also ignores the results of native Configure and socket protect
before running its loop. This is incompatible with Messenger's no-Cloudflare,
app-scoped, fail-closed requirements. Do not copy or start that service.

The pinned experimental development revision
`50054886959ba43d8f8647b923b18df23c98b60a` contains a C++ `lokinet::Lokinet`
embedded client with asynchronous UDP tunnel establishment and connection
callbacks. Its checked-in older C API headers do not establish that the C API
has working implementations, and the reviewed C++ API does not expose a
public Internet exit/SOCKS proxy or a complete incoming-call interface. It
cannot be substituted for SMP/XFTP or authenticated bidirectional media yet.

The isolated `lokinet-embedded-probe.yml` now builds a link-only probe for both
Android ABIs against that exact revision with full VPN and daemon disabled. It
checks real C++ API link dependencies, ELF architecture and 16 KiB alignment.
It does not package, start or publish Lokinet; a green run would only establish
native link eligibility. Production readiness remains false. If the probe fails,
record the concrete upstream/native dependency failure rather than adding an
unverified binary to the app.

A live runtime prototype still needs authenticated endpoint discovery and
receiving media, explicit private return routes, timeout and shutdown ownership,
network handover and IP/DNS traffic capture on real Android. Keep signaling,
messages and files on the verified Tor route unless a safe bidirectional exit
provider is separately implemented and verified. Maximum Privacy remains Tor
only. Stable is unchanged.

### Embedded build follow-up

Run `53077153090` reached dependency compilation on x86_64 but GMP rejected
`ABI=x86_64` (GMP expects a numeric ABI). The probe now exports `TARGET_ABI`
for the Android matrix and removes the unrelated `ABI` environment variable
before invoking CMake. The target architecture, pinned source, privacy gates
and page alignment checks remain unchanged. No change to Messenger runtime.

### Mixed-profile call continuity

An authenticated Tor-only reserve proposal now pins the call to Tor for the
entire session even when the caller uses Performance. The receiving Performance
phone can answer a Tor-only invitation without the unrelated consent to reveal
its IP; ordinary accept/decline and identity checks remain mandatory. Added
four simulated mixed-profile direction tests (Performance with Balanced and
Maximum Privacy), retaining the two existing protected-profile tests. Runtime
Lokinet is still disabled.

### Tor-only media recovery follow-up

The enhanced audio path already enables recovery when it opens. The reserve
proposal now advertises the negotiated resume capability explicitly. During an
active Tor-only call, a half-open audio channel is retired after the existing
network-change/silence grace period; a replacement that never connects is
retired after 15 seconds. The original 30-second recovery budget remains
unchanged, with no attempt to use direct ICE. Added complete private audio/video
transport-loss tests in both protected/protected and Performance/protected
calls, checking restoration of the same call ID, two-way voice, video route,
SMP delivery and no direct RTC. The stress workflow explicitly selects 241 tests.

### Strengthened full-media recovery verification

The candidate `cb2b3c52` passed all five principal Android/native/communication
workflows, including 2,283 sharded Flutter tests, 84 targeted, 15 direct RTC
and 30 stress checks, plus Android emulator instrumentation. The follow-up
makes the existing two 241 complete media fault simulations more demanding:
one cuts both tunnels with both cameras sending real test frames; the other
blackholes all existing sockets without delivering a TCP EOF. New connections
remain usable. It checks the original call ID, two-way recovered audio, actual
fresh two-way video frames after explicit camera action, no unsolicited camera
activation, no new direct ICE or consent, and private message delivery. These
are simulator assertions, not a physical-device or public-network guarantee.

## Balanced: Lokinet + SimpleX for messages and files (confirmed requirement)

Balanced must prioritize Lokinet for the existing SimpleX SMP messages and
XFTP file upload/download, as well as native Lokinet media where independently
verified. Because call signaling shares the SimpleX SDK networking configuration,
only migrate the engine together after authenticated signaling interoperation
with Tor-only peers is established. Performance keeps Tor for SimpleX and
explicitly consented direct media with Tor reserve; Maximum Privacy stays Tor
for all online traffic. Do not remove the existing Tor route or force a direct
connection when a protected path fails. Preserve server descriptors/fingerprints,
contact identity, persistent queue state, E2EE, receipts and pending file parts.

The pinned stable C ABI additionally exposes `lokinet_outbound_stream` and
`lokinet_close_stream` in include/lokinet/lokinet_stream.h. The implementation
uses a QUIC tunnel to a Lokinet identity/ONS name and a local TCP listening
socket (upstream llarp/quic/tunnel.cpp). The returned listening socket does not
prove the overlay path is ready; this does not accept arbitrary public SMP or
XFTP hostnames as Internet exit destinations. The default embedded NullEndpoint
is not an Internet exit IP stack. Public Lokinet exit operation is documented
separately (https://lokinet.org/faq); its availability, protocol compatibility,
DNS, ports and access policy on Android remain unverified. A native app-scoped
SOCKS route to an eligible public exit, or a separately verified overlay-accessible
relay, is required. No manual relay configuration, global VPN, self-hosted server,
subscription, API key, Cloudflare DNS or automatic relay descriptor rewrite.

The C stream implementation also captures a caller-owned promise and result
pointer across an event-loop dispatch with a 10-second wait; a late completion
may access expired state. Review/correct cancellation and loopback binding before
using it, plus inbound stream cleanup and local listener access controls.

Independent eligibility inputs: linked/native runtime, verified app-scoped exit,
actual authenticated SMP roundtrip, actual XFTP upload/download and mixed-profile
signaling. All are required to choose Lokinet for the shared SDK configuration.
If any is false, prefer verified Tor or hold data offline. Media approval remains
separate. Unit tests exercise synthetic readiness and do not establish any live
network property. The production SDK configuration remains Tor-only until the
real route and protocol tests have passed.

## Protected SDK activation and UDP media candidate
The isolated SDK integration now verifies fixed RFC 1929 credentials for real
SimpleX 7.1.7 SMP and XFTP, with the exact public-host and private-routing policy
readback. The gateway session owns a duplicate of the native packet FD, explicit
DoT CA and relay-specific IPv4 allowlists. One generation at a time; shutdown
closes active proxy sockets, then the virtual packet pump and netstack. Its C
ABI listener address alone does not establish a healthy public route. The SDK
activation method requires stopped engine, Balanced, complete readiness and a
current generation before and after each readback; revocation blocks stale
completion. No production provider calls it yet. The media candidate derives a
separate per-call/per-generation HKDF key from the existing authenticated call
secret, uses the existing AES-GCM frame format and validates replay, direction,
canonical overlay identity and 1200-byte datagram limit. No live UDP, frame
fragmentation or adaptive codec changes are claimed. Stable remains unchanged.
