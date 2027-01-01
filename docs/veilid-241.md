# Messenger 0.66.241: Performance private-route candidate

## Intended versus active routing

| Profile | Intended preference (only verified providers) | Active candidate |
| --- | --- | --- |
| Performance | Veilid + SimpleX, then Lokinet + SimpleX, then Tor + SimpleX | existing Tor + SimpleX |
| Balanced | Lokinet + SimpleX, then Tor + SimpleX | existing Tor + SimpleX |
| Maximum Privacy | Tor + SimpleX only | existing Tor + SimpleX |

This is a non-release candidate. The existing Wi-Fi Direct, Bluetooth, LoRa,
message queues, XFTP, pairing, encryption, groups and file paths are not
replaced. Native overlay routes are unavailable by default. Direct online media
is now refused in all production profiles. Genuine existing offline calls
remain subject to the existing profile restrictions, as before; no remote
network socket is opened merely because nearby communication is available.

## Implemented contracts

* Separate Veilid evidence for native startup, private route, authenticated
  peer, authenticated gateway, exit, real SMP, real XFTP, mixed-profile
  signaling. Neither peer-only success nor an exit alone migrates SimpleX.
* SDK configuration for a stopped engine, generation-scoped authenticated
  loopback SOCKS, required public destinations, private SMP message routing,
  exact readback, prohibited fallback and profile scope. This is a gate, NOT
  a shipped proxy, gateway or native provider.
* Performance-only private-route offer validation, bounded opaque route
  advertisement, generation-scoped media AEAD using a distinct HKDF domain,
  direction-bound frame authentication, replay rejection, size limits and
  close semantics. This is a media wire-format candidate, NOT a running
  WebRTC/Opus/codec transport. Native import and private peer validation are
  still necessary; a route blob must never be treated as a direct NodeId.
* Lokinet is eligible as verified Performance fallback as well as Balanced.
  Maximum refuses both. Every route failure falls back privately or waits.
* Regression tests cover the full Veilid readiness bitmask, SDK scope,
  readback/revocation, authenticated media framing and mixed-profile calls.
  The isolated native SDK suite also exercises the Veilid proxy configuration
  with disposable credentials and real local SMP/XFTP servers. The fixture
  implements userspace TCP without a public Veilid route; its success proves
  SDK contract compatibility only. Existing native, offline, delivery,
  reconnection and UI suites remain intact.

## Verified earlier, not proof of production readiness

The separate lab/performance-overlay-benchmark branch used Veilid core 0.6.0
and verified private-route AppCall reception (no sender NodeId, expected route
ID) on public network infrastructure. It exercised synthetic messages, file
chunks and audio/video-sized packets, not real SimpleX server streams or live
Android calls. The receiver is an ephemeral lab fixture, not a required user
server. A live Lokinet .loki endpoint was also tested there, not a public exit
for existing SimpleX operators. The existing native C API and userspace TCP
lab tested the Android build/loopback path, not a verified Android Lokinet exit.

No maintained, authenticated, zero-configuration Veilid TCP gateway for the
existing public SMP/XFTP operators has been verified. Veilid private AppCall
does not by itself provide arbitrary TCP access. Do not invent a SOCKS port,
start an unverified public exit, require a user-operated gateway or reinterpret
a successful echo as actual SMP/XFTP delivery. A user-provided gateway is not
part of the approved design. Likewise no verified Android Lokinet exit,
full bidirectional peer media provider or leak-captured public route is
currently available. Therefore production keeps the real Tor path.

Before any activation: pin native source/dependencies, verify licenses and
Android ABI/16 KiB alignment, lifecycle and resource ownership, real operator
compatibility (including onion-only servers), actual SMP and XFTP exchange
without identity or queue migration, two-device Android/GrapheneOS tests on
Wi-Fi and cellular/CGNAT, IP/DNS egress capture, authenticated call media and
handover, battery and RF tests. No Stable build should imply operational
Veilid or Lokinet until these conditions are met.
