# Messenger 0.66.241: public-overlay validation ledger

This is a non-release engineering candidate. The existing app routes remain
fail-closed: SimpleX through Tor for all profiles until an actual compatible
production provider has been authenticated and verified. Do not equate any
lab result with an authorization to change the app's shared SDK proxy.

## Reproducible successful evidence (2027-01-01)

App baseline `2fd6a4d27650edb4a138314e252b2d5d1a43060d`: all five Actions
workflows completed successfully (communication, Android emulator,
ARM64 compile, native SMP/XFTP and native Lokinet build eligibility).
This commit is unchanged by the following independent laboratory experiments.

### Real SMP and XFTP through the public private networks

Lab commit `c34ec364f7dc6a94a081830406296a7696d5008a`, Actions run
[53132911134](https://github.com/lwxifer10000/Messenger-/actions/runs/53132911134).
Both native tests passed with the real pinned SimpleX SDK and real disposable
SMP/XFTP server processes, including offline delivery, receipts and
byte-for-byte XFTP verification of a fixture of 525,481 plaintext-equivalent bytes.

| Overlay | SMP upstream / downstream bytes | XFTP upstream / downstream bytes | Result |
| --- | ---: | ---: | --- |
| Veilid 0.6.0 | 1,825,604 / 2,101,694 | 913,808 / 794,298 | PASS |
| Lokinet v0.9.14 | 1,857,519 / 2,057,186 | 773,959 / 776,208 | PASS |

The SDK client namespace had only loopback, no default route and no direct
TCP access to the actual fixture servers. Wrong proxy credentials, arbitrary
public destinations and direct server bypass were rejected in both tests.
Veilid used a real private route (sender NodeId not exposed to the receiver)
with a bounded authenticated stream bridge. Lokinet used two separate public
router namespaces and a verified .loki mapping; overlay TCP was bound to the
private interface and direct inter-node underlay forwarding was forbidden.
The counters are wire/transport bytes, **not** payload bandwidth benchmarks.
The ephemeral gateway accepts only the two known fixture service destinations;
it is not a public exit, an existing commercial operator or a service
that Messenger users are expected to run.

Both Veilid Android targets (arm64-v8a and x86_64) cross-linked the real
provider executable and cdylib; 16 KiB ELF load segment checks passed.
This tests native link eligibility, not integration into the production APK.

## Further experiments and exact remaining gates

* Separate C API Lokinet branch
  [lab/messenger-241-lokinet-live](https://github.com/lwxifer10000/Messenger-/tree/lab/messenger-241-lokinet-live)
  compiles the embedded C API from pinned upstream and tests two native
  contexts (no system VPN). Its live result is recorded in
  [run 53132919842](https://github.com/lwxifer10000/Messenger-/actions/runs/53132919842).
* Separate Veilid Android runtime branch
  [lab/messenger-241-veilid-android-runtime](https://github.com/lwxifer10000/Messenger-/tree/lab/messenger-241-veilid-android-runtime)
  uses the exact upstream JNI setup function and explicitly prohibits
  insecure protected-store fallback. The first APK built and installed, but
  the first protected-store test failed; detailed diagnostics and a new test
  are in [run 53134008152](https://github.com/lwxifer10000/Messenger-/actions/runs/53134008152).
  This is strictly not an enabled provider.
* No tested existing public SimpleX SMP/XFTP operator is accessible through
  the newly demonstrated private fixture. Veilid private routes are peer
  RPC, not an arbitrary TCP exit; an authorized compatible gateway is required
  for that approach. Lokinet's .loki peer is not evidence that an automatically
  configured trusted public exit is available. Preserve existing queue
  addresses and keys. No user-hosted servers, manual relay configuration,
  public direct fallback, or new public operator have been added.
* Real Android/GrapheneOS peer media, lifecycle/network handover, actual
  existing public SMP/XFTP operators, mixed-profile call signaling, capture of
  IP/DNS egress, battery, RF and performance remain required before activation.
  Existing Wi-Fi Direct, Bluetooth and LoRa are not replaced. No Stable build
  or key change is authorized by this ledger.

Target only after these gates: Performance Veilid + SimpleX, with verified
Lokinet and Tor fallback; Balanced Lokinet + SimpleX with private Tor fallback;
Maximum Privacy Tor + SimpleX only. If all private routes fail, queue/hold
rather than opening a direct internet connection.


## Integration update: 2027-01-01

### Actual application source

The development branch contains the application SDK coordinator
(`140bf6cd48b2eb61d77849b6e4a4c91869a42340`), not just an isolated proxy
configuration. It owns a generation-scoped authenticated loopback lease,
checks exact SDK readback, revokes command authorization before retiring
a native listener, and refuses to start another SDK session until an
uncertain native start has been stopped and acknowledged. It retains the
same SDK database and verified Tor reserve. Unavailable overlays do not
become direct Internet connections.

The current candidate adds bounded, separately keyed media datagram
framing and reassembly (`ad6ce618b940620e8c7daa93033fe8b07300f33b`,
strict-lint correction `c92f275a41dafdbfbe192d87d7f937670b167787`).
It validates accepted authenticated private peer leases, fragments up to
60,030-byte existing encrypted video frames into at most 1,200-byte
datagrams, separates audio/video/control slots, bounds reassembly and
rejects stale/replayed ciphertext. It is an adapter for a native call
provider; it is **not wired to the active call negotiation** yet.
The monitor distinguishes an actually verified SMP overlay from the Tor
reserve. The default application provider remains absent and production
online traffic stays on the established SimpleX/Tor path.

### SDK coordinator verified on both actual networks

[Run 53137362415](https://github.com/lwxifer10000/Messenger-/actions/runs/53137362415),
lab commit `e8bba32379fd90067a438ef7cb4ef451a09ba4ac`, passed the two
real SDK tests plus both Android native link jobs. The actual Messenger
coordinator was selected at both endpoints. Performance deliberately kept
local Wi-Fi delivery available; with local radios disabled, both directions
were delivered via SMP after a Wi-Fi/mobile rebind. XFTP content was verified
byte-for-byte, including offline delivery and receipts.

| Overlay | SMP upstream / downstream bytes | XFTP upstream / downstream bytes |
| --- | ---: | ---: |
| Veilid | 1,282,738 / 1,407,290 | 773,977 / 776,162 |
| Lokinet | 1,939,640 / 2,173,272 | 773,911 / 776,162 |

These were private routes to the exact disposable fixture servers only.
Wrong credentials, arbitrary public destinations, direct underlay paths
and direct server connections were rejected. Wire byte counters are not
throughput benchmarks.

Mixed-profile test setup was added in `2f00253b1a01806ed4e79f8cd81ea223979ef34a`:
two different native overlays simultaneously reach the same isolated
SMP/XFTP server; the file test reverses the profile assignment to verify
both directions on each overlay. [Run 53138319468](https://github.com/lwxifer10000/Messenger-/actions/runs/53138319468)
reconfirmed standalone Veilid; the mixed test stopped before SDK data
transfer because Lokinet could not resolve the remote private address.
The next run improves the bounded introset wait and diagnostics without
weakening network isolation.

### Android native Veilid secure storage and datagrams

[Run 53136891899](https://github.com/lwxifer10000/Messenger-/actions/runs/53136891899)
passed three independent secure-storage process phases after the pinned
`keyring-manager 0.10.0` encrypted preference writes/deletes were changed
from asynchronous apply() to checked synchronous commit(). No insecure
fallback was permitted.

[Run 53137637808](https://github.com/lwxifer10000/Messenger-/actions/runs/53137637808),
commit `ffcb23d9397f46716251488fe6e675e89ebf7352`, repeated secure-storage
verification and then attached two real Veilid nodes on Android. Both
directions used imported private RouteId targets with default sender
safety, verified local private route callbacks, exact fixture contents,
and no NodeId/direct target. 48/48 packets delivered in each direction
(16 each of 80, 960 and 1,200 bytes), 96/96 total, over a synthetic burst
including warmup of 2,445 ms. This is **not** a call quality, latency or
physical-device benchmark.

### Lokinet C API isolation

Prior public UDP tests did not pass. Pinned upstream Config::Config uses
fs::current_path() by default; the original fixture only isolated HOME,
so both worker processes could share router runtime data. An additive
explicit-directory constructor, `lokinet_context_new_in_dir`, was applied
on the C API test branch (`622d971d483892964756b8be2097aeb30ca4fc50`) to
isolate the native identity without changing global working directory.
The stock C ABI and default route privacy are preserved. The new
public-peer test [53138618456](https://github.com/lwxifer10000/Messenger-/actions/runs/53138618456)
passed: both real Linux native contexts established a private route, sent and received 8,960 fixture bytes each, checked all 12 datagrams in each direction and closed successfully. This confirms the C API peer exchange on Linux, not Android or production calls.

### Release gate remains closed

The newly tested private fixture is not the existing public SimpleX
operator infrastructure. There is still no verified automatically
configured authorized Veilid gateway or Lokinet exit for all current SMP
and XFTP server/queue addresses; do not silently substitute operators or
introduce a user-managed server. Actual Android peer media negotiation,
mixed-profile signaling, real device calls, IP/DNS egress, battery and
recovery must be verified before an overlay becomes an active route.
Production Tor fallback, Wi-Fi Direct, Bluetooth and LoRa are preserved.
No Stable publication, signing key change, new account, or user-hosted
infrastructure is authorized.


### Current application verification

Code commit `c92f275a41dafdbfbe192d87d7f937670b167787` completed all five
application workflows successfully:

* [Communication suite 53138705796](https://github.com/lwxifer10000/Messenger-/actions/runs/53138705796):
  zero static analysis issues, 2,309 tests across four Flutter shards
  (602 + 603 + 560 + 544), plus the separate stress subsets.
* [Android emulator 53138705827](https://github.com/lwxifer10000/Messenger-/actions/runs/53138705827):
  10 native instrumentation tests passed.
* [ARM64 53138705799](https://github.com/lwxifer10000/Messenger-/actions/runs/53138705799):
  unsigned full release compile succeeded; no Stable release or signing.
* [Native SimpleX 53138705788](https://github.com/lwxifer10000/Messenger-/actions/runs/53138705788):
  real local native SMP/XFTP and the protected packet stack passed.
* [Lokinet Android eligibility 53138705798](https://github.com/lwxifer10000/Messenger-/actions/runs/53138705798):
  the existing separately-built native library checks passed for both ABIs.

The newer explicit-directory C API patch was not part of that existing
Android eligibility probe. A separate [Android C API run 53139827049](https://github.com/lwxifer10000/Messenger-/actions/runs/53139827049)
is testing the corrected source on both ABIs and will attempt a real
private peer exchange on the Android emulator (native shell processes,
not the Messenger APK). Do not report its result until it completes.

Latest live-overlay mixed retry:
[53139200020](https://github.com/lwxifer10000/Messenger-/actions/runs/53139200020).
Read the actual job conclusions, including any public-route failures,
rather than treating a started run as evidence.


### Call negotiation integration — 2027-01-01

The actual application call owner now has optional `OverlayCallProvider`
injection and authenticated `overlayOffer241` / `overlayAnswer241` negotiation
(commit `5f0506ed7ebc9013952270381a5b816504ce32fb`). Negotiation is confined
to an accepted, connected, current protected Tor call, and cannot initiate
ICE. It selects a common private endpoint (Performance prefers Veilid;
Balanced can only use Lokinet; Maximum never allocates either), validates
bounded endpoint descriptors and a random call-generation token, and
revokes unused, late or stale native reservations. No raw public IP or
arbitrary destination is accepted; Veilid blobs still require independent
native RouteId import validation. The provisional candidate is not yet a
verified media path: encrypted bidirectional peer challenge, media-owner
handoff, feedback, fallback and native Android provider packaging remain.
Tor continues carrying the call. A provider is not bundled or enabled.
New focused tests cover combinations, malformed descriptors, wrong/stale
generation, late wire revocation, and timeout. The full application run is
[53140910085](https://github.com/lwxifer10000/Messenger-/actions/runs/53140910085);
only completed successful jobs count as test evidence.

Mixed run [53139200020](https://github.com/lwxifer10000/Messenger-/actions/runs/53139200020)
passed standalone Veilid and Lokinet jobs, mixed text, Wi-Fi/mobile rebind,
receipts and one XFTP direction. A third, independent association for the
reverse XFTP transfer timed out before the second file; no full mixed-job
pass is claimed. The next fixture uses both directions of the *same*
authenticated pairing and checks only inbound file messages
(`ab16c0e364765d641ad4dd35dc3152670ec26793`, run
[53140566297](https://github.com/lwxifer10000/Messenger-/actions/runs/53140566297)).

The explicit-directory C API patch was independently retested on Linux
[53139827116](https://github.com/lwxifer10000/Messenger-/actions/runs/53139827116):
12 verified datagrams each direction; 8,960 bytes sent and received per
peer; native close successful. The ARM64 Android job of
[53139827049](https://github.com/lwxifer10000/Messenger-/actions/runs/53139827049)
passed cross-compilation, C ABI symbol and 16 KiB alignment for both
library and executable. This architecture did **not** run an emulator.
The x86_64 job separately attempts actual emulator runtime exchange.


### Follow-up of the pending jobs

* On 53140910085 Flutter analysis found four issues, all in the new
  negotiation file: unused import, null-aware map value lint, and two
  multiline conditional brace lints. They were corrected in
  `38635468b1e84261741d776e9326caebb2b86056` and
  `354f5b9a0e5e6287cac99dbab16c3242f3de29ad`. Full fresh CI:
  [communication 53141411859](https://github.com/lwxifer10000/Messenger-/actions/runs/53141411859),
  [ARM64 53141411949](https://github.com/lwxifer10000/Messenger-/actions/runs/53141411949),
  [emulator regressions 53141412030](https://github.com/lwxifer10000/Messenger-/actions/runs/53141412030),
  [native SMP/XFTP 53141411815](https://github.com/lwxifer10000/Messenger-/actions/runs/53141411815),
  [Lokinet eligibility 53141411783](https://github.com/lwxifer10000/Messenger-/actions/runs/53141411783).
  These are not completed results yet.
* Android C API x86_64 on 53139827049 built and started both isolated
  embedded contexts, but neither established signed public path readiness
  within the existing 180-second deadline. Android runtime is **not**
  verified. ARM64 cross-compilation is green, not a runtime test. Added
  bounded network readiness diagnostics, bootstrap format reporting and
  emulator-only log capture in `f5942ab2c8e3d044d92228cb28683a7eada379a4`;
  [rerun 53141479910](https://github.com/lwxifer10000/Messenger-/actions/runs/53141479910).
  No changes to routing trust or direct fallback.
* 53140566297: Veilid standalone passed again. Lokinet standalone did not
  resolve the remote .loki address in the bounded window. Mixed text and
  receipts passed again, and both XFTP transfers reached the byte check
  and delivered receipt in the same authenticated pairing. The final
  duplicate-count test mistakenly counted both the old outgoing file and
  new incoming file on the original sender. Independently counted private
  bytes: Veilid SMP 970434/1027420, XFTP 773911/776162;
  Lokinet SMP 838548/866572, XFTP 757065/758201. Overall mixed test still
  failed; corrected its duplicate count to only incoming XFTP records
  (`28dc32a0e315dd76dbb135fac45c477916f22dd9`), without changing the exact
  byte/receipt assertions. [Rerun 53141551786](https://github.com/lwxifer10000/Messenger-/actions/runs/53141551786).
  Runtime route reliability and production gateway availability remain
  activation blockers.


### 2027-01-01: application media owner and final mixed SDK results

[53141551786](https://github.com/lwxifer10000/Messenger-/actions/runs/53141551786)
passed all five jobs, including actual isolated Veilid and Lokinet SMP/XFTP
and both mixed file directions in the same authenticated pairing. The
mixed text, offline delivery, acknowledgements, Wi-Fi/mobile rebind and
exact file-byte checks passed. Both transports independently exceeded
verification thresholds: Veilid SMP 887766/1024840, XFTP 773933/776162;
Lokinet SMP 887766/896488, XFTP 757043/758267. This is still a controlled
fixture with temporary infrastructure, not an existing operator gateway
or production availability claim.

Application negotiation commit `354f5b9a0e5e6287cac99dbab16c3242f3de29ad`
passed all five workflows (2319 primary Flutter tests, 129 stress
subsets, 10 Android instrumentation tests, zero analyzer issues, full
ARM64 unsigned release compile, real SMP/XFTP and native link checks).

New actual application commit `2bb3aa60b1e0b1491c1782997123654475527092`
connects the protected call owner's existing encrypted audio, video and
feedback to an optional native-provider candidate. It derives media keys
inside the accepted call owner; no raw call key is exported to native
signaling. Reciprocal fresh encrypted challenges, explicit peer readiness
and monotonic liveness deadlines gate every outgoing media frame. The
call owner keeps both Tor reserve channels; declined/stale/lost candidates
cannot start direct ICE. Existing media replay checks, camera consent,
feedback and video congestion window remain in use. No provider is bundled.
Five focused simulated datagram tests cover real outer encryption, both
transport policies, wrong call key, stale generation and asymmetric loss.
[Communication 53147866911](https://github.com/lwxifer10000/Messenger-/actions/runs/53147866911)
passed 2324 main tests (606+607+564+547), all 129 stress subsets, and zero
static analysis issues. [ARM64 53147866994](https://github.com/lwxifer10000/Messenger-/actions/runs/53147866994)
built the unsigned 74 MB full APK; [Android 53147866943](https://github.com/lwxifer10000/Messenger-/actions/runs/53147866943)
passed 10 instrumentation tests; [SMP/XFTP 53147866977](https://github.com/lwxifer10000/Messenger-/actions/runs/53147866977)
passed all three jobs. [Native eligibility 53147866944](https://github.com/lwxifer10000/Messenger-/actions/runs/53147866944)
was started for both ABIs; x86_64 passed, ARM64 still running at this entry.

A separate lab branch `lab/messenger-241-call-media`, commit
`d429727b0c70a51c0112d309d8a9cc9632aa2c9e`, exercises actual two-phone
Messenger call signaling, audio playback, camera frames, verified candidate
counters, asymmetric loss and Tor fallback with native-provider contract
fixtures (not actual overlay nodes). [Run 53148477995](https://github.com/lwxifer10000/Messenger-/actions/runs/53148477995).
Do not confuse this with physical phone or public overlay call evidence.

Android Lokinet diagnostic 53141479910 showed both native contexts reach
local readiness but introduction publication failed whenever fewer than
two required paths existed; the sender's upstream C API path establishment
could then wait indefinitely for a missing lookup callback. The signed path
and introset redundancy requirements remain unchanged. The native patch
`18941d9098b63efd01989923244b1fc629df5fc5` replaces its stack promise with
heap-owned single-completion state and a 12-second wait; late callbacks
cannot establish flows. Deterministic C++ tests passed locally and in CI.
[Real Linux rerun 53148133966](https://github.com/lwxifer10000/Messenger-/actions/runs/53148133966)
observed a bounded ETIMEDOUT (rc=110), then succeeded with 12 verified
packets and 8960 exact bytes each direction, native close success.
[Android rerun 53148133978](https://github.com/lwxifer10000/Messenger-/actions/runs/53148133978)
is pending. This does not change or bypass native anonymity thresholds.

Veilid native Android runtime commit `b09d762b8e04dbcec4f88150cc36cf5c46dc092c`
converts the synthetic private-route probe into a reusable generation-scoped
sender/receiver with bounded native send slots, exact private RouteId imports,
local RouteId and anonymous sender callback verification, stale generation
and oversize rejection, and revocation that wakes a waiting poll. It also
checks whether real native route blobs fit the application's 2048-character
base64url signaling envelope. [Android run 53148840632](https://github.com/lwxifer10000/Messenger-/actions/runs/53148840632)
is pending; the JNI production bridge is not yet packaged. No Stable release.


Targeted actual call-owner fixture run 53148477995 completed successfully:
zero analyzer issues; 21 focused overlay tests and 2 actual call-manager
integration tests passed. Performance/Performance selected Veilid;
Performance/Balanced selected Lokinet. Tests observed actual played audio,
received camera frames and overlay counters on both sides, then blackholed
the simulated overlay and verified audio on the still-warm Tor path without
changing the call ID, reconnecting ICE or losing SMP messaging. These are
native contract fixtures, not a physical or public-network call. Integrated
these exact regression tests in the development branch
`7170dd6f342d513437105a1604650c2ec1a8a196` (test-only commit). Five full
workflows rerun on this final test-only change, including
[53149086248](https://github.com/lwxifer10000/Messenger-/actions/runs/53149086248).
The earlier production code commit's native eligibility run 53147866944
also completed successfully for both ABIs; the separately built native
library is not included in the Messenger APK.


[Android Lokinet x86_64 job 164580953056](https://github.com/lwxifer10000/Messenger-/actions/runs/53148133978/job/164580953056)
completed successfully after the bounded path completion patch. Both real
embedded Android native shell contexts established signed private paths,
exchanged all 12 exact UDP datagrams in each direction (8960 bytes per
peer, 24 total datagrams) and closed successfully. 16 KiB ELF validation
and the deterministic bounded-result test also passed. This is actual
Android emulator native exchange, not an APK or physical ARM64 call.
The ARM64 cross-build is pending at this entry. The local C++ callback
unit also passed AddressSanitizer/UndefinedBehaviorSanitizer with leak
checking disabled because LeakSanitizer could not run under the executor's
ptrace restrictions; no leak check success is claimed.

The separate Lokinet ARM64 cross-build [job 164580953363](https://github.com/lwxifer10000/Messenger-/actions/runs/53148133978/job/164580953363) also passed. It is not a physical ARM64 runtime test.

Veilid [53148840632](https://github.com/lwxifer10000/Messenger-/actions/runs/53148840632) passed the secure store and restart phases, but the new native generation gate deliberately rejected an actual 1780-byte private route blob instead of silently exceeding the previous 1536-byte import limit (2048 base64url characters). This is a measured regression failure, not a proof of native media delivery in that run. Native import remains exact private RouteId, anonymous callback and strict generation/size scoped. The limit is now 3072 bytes in native code (commit `82f989dfd25fab2cc5a443f9e90a13956492ad35`), 4096 unpadded canonical base64url characters in Dart (commit `cc2800f68f5543362ea25082b509b766fb5fa1f5`); 3073 raw bytes are rejected. The SMP text/control limit is 12000 characters. Regression fixtures now negotiate 1780-byte private descriptors through the actual authenticated call signaling, rather than a 24-byte placeholder. Native retest [53149841853](https://github.com/lwxifer10000/Messenger-/actions/runs/53149841853), focused authenticated call signaling [53149814553](https://github.com/lwxifer10000/Messenger-/actions/runs/53149814553), full app regression [53149812182](https://github.com/lwxifer10000/Messenger-/actions/runs/53149812182), ARM64 package [53149812151](https://github.com/lwxifer10000/Messenger-/actions/runs/53149812151), Android [53149812150](https://github.com/lwxifer10000/Messenger-/actions/runs/53149812150), native SMP/XFTP [53149812184](https://github.com/lwxifer10000/Messenger-/actions/runs/53149812184) and native eligibility [53149812945](https://github.com/lwxifer10000/Messenger-/actions/runs/53149812945) started.

Added isolated lab workflow for real ARM64 Veilid JNI compilation (pinned NDK, Rust, and keyring patch), verifying the architecture, all load-segment alignment at least 16 KiB, JNI exports and the ABI-specific debug lab APK. Commit `9dd4ecd2c8779deb14247d8abcf17f057daab436`, [ARM64 53150052185](https://github.com/lwxifer10000/Messenger-/actions/runs/53150052185) and [x86_64 lifecycle rerun 53150052139](https://github.com/lwxifer10000/Messenger-/actions/runs/53150052139). No production native library is bundled in Messenger and no Stable release was made. Existing Tor availability remains the fail-closed production behavior; public SimpleX operator gateway eligibility and physical device tests remain unverified.

Focused regression [53149814553](https://github.com/lwxifer10000/Messenger-/actions/runs/53149814553) completed successfully: zero analyzer issues, 22 unit/contract tests (including 1780 and 3072 bytes accepted, 3073 rejected), and both actual Messenger call-owner integration cases passed with real-sized native descriptors through authenticated SMP signaling and simulated media transports. This is not a native Android call.


### Android private call candidate, 2027-01-01

Development commit `dc625430704ca372619ef70511b560f520273147` includes priority
queues for voice and control on both native adapters. Under contention an
already submitted datagram finishes first. Each class keeps FIFO order.
The Lokinet worker now tolerates transient loss between the upstream ready
and status checks. Android reserves up to 150 s for Lokinet and 90 s for
Veilid. The answerer prepares authenticated common transports concurrently,
cancels the unused reservation, and revokes late results. Both ends retain
Tor through negotiation and media proof.

[Android session run 53166054640](https://github.com/lwxifer10000/Messenger-/actions/runs/53166054640)
at lab commit `a5eccda424890e779685cd20f5db23ed6d84113f` used two separate emulator
processes, sequential cold starts, the APK's pinned native bootstrap and
synthetic address markers. The two local readiness times were 63,866 and
64,298 ms. Binding took 16,234 and 14,250 ms. Each endpoint sent 9,040
bytes and verified 8,960 bytes across 12 packets before successful close.
The previous workflow 53161436143 missed the 90 s startup deadline on
both attempts. Both new startup measurements were below 90 s, so this
success does not establish that the longer window fixed network reliability.
The [Veilid Android session](https://github.com/lwxifer10000/Messenger-/actions/runs/53161432486)
at the earlier queue change verified 12 exact round trips and revocation.

[Communication tests](https://github.com/lwxifer10000/Messenger-/actions/runs/53166017713)
finished green with 2,338 primary tests (566 + 611 + 552 + 609), 131
separate regression/stress cases and clean analysis. The initial 609-test
shard hit ECONNRESET on loopback in AudioProxy._run during hotOneSided.
The unchanged rerun passed, so retain this as a possible intermittent issue.
[Android instrumentation](https://github.com/lwxifer10000/Messenger-/actions/runs/53166017796)
passed 10 tests. [SMP and XFTP](https://github.com/lwxifer10000/Messenger-/actions/runs/53166017736)
passed the isolated fixture tests.

[Private ARM64 build](https://github.com/lwxifer10000/Messenger-/actions/runs/53166017695)
verified the 93 MB Dev APK archive and presence of both call adapters,
Lokinet, Tor and SimpleX. SHA-256 for that CI build was
`84eabfdd86908411ae6ade76e3066c707a4dcfaa1211577803fa4c4b729bb6ce`.
This workflow only checks the APK in the runner. No Stable release.
Physical Android calls through the app, IP/DNS egress, battery,
handover and compatible public SimpleX operator gateways remain unverified.


### Public operator interoperability and overlapping Lokinet startup

Application `78f1df790ed9f93e53ba632900f6786faee433e6`. An authenticated preparation
hint on an accepted Tor call now lets the other side start local Lokinet
publication while the first side is still starting. It carries no address,
cannot bind a peer, and cannot start media. The validated offer, matching
generation and existing two-way proof remain mandatory. Maximum Privacy
does not participate. Legacy peers can still start from the full offer.

[Android session timing](https://github.com/lwxifer10000/Messenger-/actions/runs/53172062054)
used two emulator processes and a local test marker in place of signaling.
The two private bindings completed at 81.913 s and 68.416 s respectively
including local readiness (62.344 s and 63.869 s). Each side verified all
12 datagrams and closed. The earlier sequential estimate from the component
times is about 144 s. The runs used different live routes, so this is not
a controlled benchmark or a measured time to first audio.

[Communication suite](https://github.com/lwxifer10000/Messenger-/actions/runs/53172701921)
passed 2,343 primary tests, 131 additional stress/regression cases and
static analysis. [Instrumentation](https://github.com/lwxifer10000/Messenger-/actions/runs/53172701971)
passed 10 tests. [ARM64 Dev](https://github.com/lwxifer10000/Messenger-/actions/runs/53172701889)
built the 93 MB APK with both native call providers, Tor and SimpleX.

The public SDK lease now requires current coverage for 20 SMP and 12 XFTP
preset records, including legacy queue destinations. Public tests only
contact the 29 enabled services. Disabled SMP 4/5/6 are excluded. The relay
catalog does not grant operator consent, change the SDK pool or rewrite queues.
A temporary CI gateway connects only to pinned operator onion addresses
via Tor. The isolated client validates the exact operator CA fingerprint
and chain and requires HTTP/2 for XFTP. One-use service tickets and a
maximum of two transport retries are enforced. No public SDK queue creation,
messages or file operations were performed on these operators.

[Public TLS run](https://github.com/lwxifer10000/Messenger-/actions/runs/53176420159)
at `2513de4e2d0c96ed7530321b643b3541d9f71f82` remains red. Lokinet initially failed
private address resolution and then passed 29/29. Veilid passed 28/29
on each attempt. The first attempt missed smp10.simplex.im and the next
missed smp5.simplexonflux.com. Cumulative coverage is not simultaneous
availability. No production gateway is provisioned or enabled.

[Separate SDK tests](https://github.com/lwxifer10000/Messenger-/actions/runs/53176420088)
against disposable SMP and XFTP servers passed after a mixed-profile
receipt timeout on the first attempt. The unchanged rerun verified both
file directions, bytes and receipts. These are isolated functional tests.
Public message and file delivery remains on the existing Tor path.
Physical-device calls, battery and IP/DNS egress remain unverified.


### 2027-01-01 — Local Tor access, Veilid recovery and concurrent Lokinet binding

App commit `afbf8842842b8c8bfbee9f99b8e738700d7038b9`. The server-free client design
uses the embedded Tor SOCKS client to access public operators, independent
of a contact's availability. It does not depend on running any CI gateway.
Verified overlay media can run independently. No persistent third-party
Veilid/Lokinet gateway was identified or enabled. The public SDK fallback
checks current Tor configuration before and after starting. An intermediate
change broke pairing for private pools by requiring Tor readback on those
adapters. Scoping that check to public operators restored pairing.

* [Local operator test 53183497879](https://github.com/lwxifer10000/Messenger-/actions/runs/53183497879)
  verified the catalog from the app on Linux with isolated client networking
  and a local Tor Unix socket. All 29 enabled onion endpoints passed CA and
  chain checks. One needed two retries. This does not test the Android Tor binary.
* [Private route lab 53183083527](https://github.com/lwxifer10000/Messenger-/actions/runs/53183083527)
  at `015effe3d7545eb8379153f978c4f64b642276ab` verified 29/29 via Veilid
  and 29/29 via Lokinet after the latter first timed out on two Flux services.
  Both still used temporary private gateways and a Tor final hop. No public
  messages, files or queues were created. Veilid now caches the last reply per
  direction and retries lost RPC responses once. The stream test verifies
  duplicate writes and reads, changed payload rejection and closed IDs.
* [SDK lab 53183083551](https://github.com/lwxifer10000/Messenger-/actions/runs/53183083551)
  passed Veilid, Lokinet and mixed tests with disposable SMP/XFTP servers.
  Lokinet initially failed private address resolution and passed on rerun.
* [Android Veilid 53183370301](https://github.com/lwxifer10000/Messenger-/actions/runs/53183370301)
  completed 12 exact round trips and revocation. Both native media senders
  tolerate isolated send losses without retransmitting stale ciphertext.
* [Android Lokinet 53185314066](https://github.com/lwxifer10000/Messenger-/actions/runs/53185314066)
  verified 12 packets each direction on the final adapter. Local readiness
  took 63.590/63.335 s and parallel totals were 80.228/68.262 s. The previous
  81.913 s measurement also used parallel native processes. No robust latency
  improvement can be inferred from these samples. Older run 53183362613
  failed during polling and then at the startup deadline. App signaling now
  starts the second bind before the first completes, while still requiring
  a matching final answer and reciprocal encrypted proof. Marker-based native
  timing excludes real SimpleX signaling and is not time to first audio.

[Communication 53185307675](https://github.com/lwxifer10000/Messenger-/actions/runs/53185307675)
passed 2,346 primary tests, 131 additional checks and clean analysis.
[Instrumentation 53185307615](https://github.com/lwxifer10000/Messenger-/actions/runs/53185307615)
passed 10 tests. [ARM64 Dev 53185307669](https://github.com/lwxifer10000/Messenger-/actions/runs/53185307669)
verified the 93 MB APK with both native call adapters, Tor and SimpleX.
SHA-256 `3e817b28ada2cf98651ad579f561d54decec56c6e6d158c46335bffa9d5fce3f`.
No physical-device calls, battery measurements or Stable publication.

## Cold start and operator continuity, 2027-01-01

Dev commit 0782f731f39fc98370c7781e7f4ac97e24551e86 uses the embedded
Lokinet patch at 0539f3b2b1859363d56170e7223476ae99c3aea6. The router
reserves up to six additional slots for established bootstrap peers that
cannot serve as first hops. This keeps path selection unchanged. Measure
radio use and battery cost on hardware before release.

[Initial Android test](https://github.com/lwxifer10000/Messenger-/actions/runs/53189508488)
reached both binds in 19.089 s. [Two repeats](https://github.com/lwxifer10000/Messenger-/actions/runs/53190332658)
failed during packet polling after 43.851 and 90.176 s to bind. A bind alone
is insufficient. The final adapter tolerates up to 15 consecutive transient
send misses during the first 14 seconds before receiving any peer packet.
It never resends stale media. The first inbound packet ends that grace.
Proof of an authenticated peer remains mandatory. The harness now supports
Wi-Fi-only emulators and checks shell syntax before building.

[Final Android trials](https://github.com/lwxifer10000/Messenger-/actions/runs/53192256064)
ran on separate x86_64 emulators with two processes per emulator.

| Trial | Local ready, sender / receiver (s) | Both bound (s) | Exact packets each way |
| --- | --- | --- | --- |
| 1 | 1.764 / 4.311 | 20.697 | 12 / 12 |
| 2 | 3.018 / 3.522 | 20.977 | 12 / 12 |
| 3 | 3.512 / 4.023 | 21.970 | 12 / 12 |

The larger of the two per-process parallel totals approximates time to
both binds. Median 20.977 s versus the single 80.228 s reference. The
test uses file markers for signaling. These are not first-audio times,
a service guarantee, or measurements on two physical phones.

[Veilid on Android](https://github.com/lwxifer10000/Messenger-/actions/runs/53189779101)
verified 12 exact round trips and revocation with the single-claim route
adapter. [Operator test](https://github.com/lwxifer10000/Messenger-/actions/runs/53189723701)
verified all 17 active SMP and 12 XFTP TLS identities via local Tor in
an isolated Linux network namespace. The three historical queue addresses
were excluded. Neither test sends user messages or hosts a persistent exit.
Until operators provide compatible verified ingress, keep public queues,
files and signaling on local Tor. Only live peer media uses the overlay.
A public SDK start with uncertain outcome now requires a confirmed stop
before a new route can be configured.

[Communication](https://github.com/lwxifer10000/Messenger-/actions/runs/53192200719)
passed 2,349 primary tests, 131 additional checks and static analysis.
[Android regression](https://github.com/lwxifer10000/Messenger-/actions/runs/53192200754)
passed 10 tests. [SMP/XFTP loopback](https://github.com/lwxifer10000/Messenger-/actions/runs/53192200839)
and [native Android probes](https://github.com/lwxifer10000/Messenger-/actions/runs/53192256036)
passed.
[ARM64 Dev](https://github.com/lwxifer10000/Messenger-/actions/runs/53192200747)
built and checked the 93 MB APK with both private adapters.
SHA-256 `890742b925c11c6dd1df591609608d4f1c34eef6c08b34ec687e7f9560703c26`.
No Stable release.
