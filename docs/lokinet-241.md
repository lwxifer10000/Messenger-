# Messenger 0.66.241: privacy transport candidate

This is a non-release development candidate based on the verified v0.66.240 tag.
The existing SimpleX/Tor engine, keys, contact associations, durable queues and
XFTP paths remain unchanged.

## Current effective policy

* Balanced and Maximum Privacy: online individual and group media must use the
  authenticated Tor reserve while Lokinet is unavailable. Direct ICE is refused.
  Balanced still permits existing local/offline calls. Maximum never uses LAN
  for calls. Performance retains the existing explicit direct consent.
* SimpleX signaling, SMP and XFTP continue through the existing Tor gateway.
* The transport policy models independent Lokinet native, exit and peer
  readiness. Maximum never selects Lokinet. An unavailable anonymous route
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

### Native link follow-up (isolated PIC probe)

The corrected ABI build (`53078099151`, x86_64) passed GMP and compiled the
embedded objects, then failed linking libevent because its static archive was
not built as position-independent code. The isolated `lab/messenger-lokinet-embedded-pic`
branch adds an exact-match, build-only PIC patch to the pinned Lokinet and
oxen-libquic dependency configuration. No runtime source, library version,
privacy requirement, or release configuration changes. This permits testing the
native link without cancelling the main Messenger 241 communication tests.

### Android zstd cross-compile follow-up

The ARM64 attempt (`53078099151`) reached the final shared-library link but
failed because zstd's nested CMake configuration selected Linux host GNU
13.3.0 rather than the Android NDK Clang toolchain. The experimental probe
now passes the pinned NDK toolchain, ABI, platform, PIC and flexible page-size
settings explicitly to zstd. It checks every zstd archive object's ELF machine
before linking the full probe. This does not activate Lokinet in the APK.

### Offline Android native loader eligibility

The PIC + Android-zstd x86_64 probe passed all ELF/link/alignment checks in
run `53079685738`. An isolated instrumentation APK now tests Bionic's loader
and a pure JNI marker in a disposable x86_64 Android 35 emulator. The lab APK
has no declared permissions (also checked after installation), no activities,
no account, no VPN, and uses an ephemeral lab key. It is not Messenger, has no
release or artifact upload step, and never invokes the Lokinet context or
network APIs. The emulator's radios are disabled. The ARM64 build still needs
a physical-device/ARM64 loader check; x86_64 loading is not ARM64 runtime proof.

Source review of the pinned embedded session confirms that incoming UDP from
an unknown remote source port or unmapped pseudo destination port is dropped
(`llarp/session/session.cpp`, `handle_udp_from_remote`). The state for a return
flow is created by a locally initiated `setup_udp_mapping`. The client contact
for an embedded session does not advertise full IP/exit support
(`llarp/handlers/session.cpp`, `SessionEndpoint` constructor). Thus proving
Android loading does not prove a two-phone incoming media endpoint or a
SimpleX exit. Continue to require a fully authenticated bidirectional private
runtime, actual exit compatibility and leak validation before enabling Lokinet.

### ARM64 download retry

Run `53079685738` successfully cross-compiled zstd with Android Clang and
passed the archive ABI check for ARM64. The remaining build failed before
linking because all GMP 6.3.0 downloads from gmplib.org timed out. Use the
official GNU mirror first while preserving the original pinned GMP version,
upstream SHA512 and original source as fallback. No runtime source changes
or approval.
