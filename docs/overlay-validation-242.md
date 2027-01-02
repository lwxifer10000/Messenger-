# Messenger 0.66.242+6842 validation

## Profile negotiation and 60 cold starts

[Candidate 9ddbba4](https://github.com/lwxifer10000/Messenger-/tree/9ddbba4011f4fda6ee31dd1d23ed57b9fbbe997e) is unsigned. No Stable release was made.

- New peers exchange an authenticated capability mask. Performance pairs choose Veilid. Balanced and mixed Performance/Balanced pairs use Lokinet. Maximum Privacy keeps Tor. Older peers retain descriptor negotiation. Tor carries the call during proof and after proof loss.
- An accepted Balanced recipient can prepare its local endpoint during signaling. Following verified Lokinet media on the same network the initiating phone may prepare during ringing for 15 minutes. Only the network generation and elapsed time are held in memory. No remote binding until authenticated negotiation. Low power suppresses warming. Unclaimed handles expire after 30 seconds.
- The mobile owner rechecks a running public Tor configuration during handover and after five minutes on an existing online sync. Mismatched host policy, proxy port, fallback or SOCKS mode, malformed replies and timeouts invalidate command access. A stale completion cannot retire a replacement generation.
- The earlier strict single-profile attempt broke the mixed-profile integration test. The final candidate passes the original integration test without modifying its expectations.

### Operator and privacy scope

[Temporary Linux bridges](https://github.com/lwxifer10000/Messenger-/actions/runs/53299114703) verified TLS for 17 SMP and 12 XFTP entries via Veilid and via Lokinet, with a final Tor hop. Lokinet needed a rerun after failing before operator verification. The active hostname, onion alias and certificate pin tuples matched the app catalog. Legacy disabled entries were excluded. The tests did not send private messages or files. The app still uses embedded Tor for public SimpleX messaging, files and signaling. No independent permanent public Veilid or Lokinet gateway was verified or provisioned.

### Regression scope

[Communications](https://github.com/lwxifer10000/Messenger-/actions/runs/53300465331) passed analysis and 2,369 sharded Flutter executions plus 132 stress executions. The 1,000 simulated handovers took 143.372 s with zero queued messages. Coverage included media fallback, video codecs, transfer recovery, offline route selection, Bluetooth, Wi-Fi Direct, LoRa, Briar and settings. [Android instrumentation](https://github.com/lwxifer10000/Messenger-/actions/runs/53300465374) passed 10 checks including camera, WebRTC, storage, notifications and files. [Loopback](https://github.com/lwxifer10000/Messenger-/actions/runs/53300465333) passed two jobs with one skipped. [Standard ARM64](https://github.com/lwxifer10000/Messenger-/actions/runs/53300465352) passed the JNI/WebRTC smoke test.

Physical devices are still needed for battery and thermal measurements, real radio transfers, IP/DNS capture, cellular handovers, two-way rendering and synchronization, and a complete manual settings audit. Policy and simulated tests cannot establish those results.

[Private calls ARM64](https://github.com/lwxifer10000/Messenger-/actions/runs/53300465394) passed transport packaging, archive integrity and version checks. Unsigned 93 MB APK SHA-256 `65eebddb792755619d9e002ce747b10912282d01cc58008a71262508b011522d`.

### Timing protocol

[Series A](https://github.com/lwxifer10000/Messenger-/actions/runs/53298911638) used a 1 s passive window and native lookup recheck. [Series B](https://github.com/lwxifer10000/Messenger-/actions/runs/53300481216) tested the candidate with 2.5 s for both. Both retry once after 15 s without local readiness. Each series used six emulator jobs with five fresh process pairs and distinct private directories per job. Trials within a job share an emulator and network. These are native tests, excluding app prewarming, signaling, full call renegotiation and rendering. The network varies between jobs.

Each successful trial passed all 12 synthetic packets in both directions and session shutdown. Each column uses the slower endpoint. Failed trials count in the denominator, never in the latency medians. A one-way receipt does not count as a verified exchange.

| Series | Complete | Median bind | Median two-way | Bound by 10 s and complete | Two-way by 10 s and complete |
| --- | ---: | ---: | ---: | ---: | ---: |
| A | 24/30 | 11.889 s | 12.662 s | 5/30 | 5/30 |
| B | 25/30 | 11.996 s | 12.859 s | 5/30 | 2/30 |

The time objective remains open. Series B retained the longer window with one more completion, which is not sufficient to establish superiority. The native harness does not run the app's recovery loop. Both lab workflows failed overall.

| Batch.trial | Both local (ms) | Both bound (ms) | Two-way (ms) | Result |
| --- | ---: | ---: | ---: | --- |
| A1.1 | 3338 | 7179 | 9061 | 12 each way |
| A1.2 | 17524 | 25391 | 26222 | 12 each way |
| A1.3 | 21483 | 28748 | — | poll/poll |
| A1.4 | 4017 | 12029 | 12686 | 12 each way |
| A1.5 | 19684 | 23451 | 24077 | 12 each way |
| A2.1 | 2538 | 11927 | 12929 | 12 each way |
| A2.2 | 2769 | 10779 | 11285 | 12 each way |
| A2.3 | 5039 | 15449 | 16296 | 12 each way |
| A2.4 | 3773 | 13093 | 13922 | 12 each way |
| A2.5 | 18180 | 22951 | 23665 | 12 each way |
| A3.1 | 18196 | 22969 | — | poll/poll |
| A3.2 | 3264 | 7992 | 9920 | 12 each way |
| A3.3 | 4024 | 7233 | 7660 | 12 each way |
| A3.4 | 2010 | 10273 | 10819 | 12 each way |
| A3.5 | timeout | — | — | local readiness within Messenger deadline/peer marker timeout |
| A4.1 | 19517 | 28814 | 29800 | 12 each way |
| A4.2 | 2025 | 10598 | 11255 | 12 each way |
| A4.3 | 16675 | 21223 | — | poll/poll |
| A4.4 | 3013 | 6530 | — | poll/poll |
| A4.5 | 2511 | 11850 | 12638 | 12 each way |
| A5.1 | 3297 | 12468 | 13294 | 12 each way |
| A5.2 | 2028 | 10478 | 11056 | 12 each way |
| A5.3 | 3029 | 11328 | 12172 | 12 each way |
| A5.4 | 2259 | 11832 | 12257 | 12 each way |
| A5.5 | 1783 | 5650 | 6277 | 12 each way |
| A6.1 | 3026 | 12667 | 13406 | 12 each way |
| A6.2 | 3767 | 13039 | 13673 | 12 each way |
| A6.3 | 3779 | 7284 | — | poll/poll |
| A6.4 | 2759 | 7578 | 8089 | 12 each way |
| A6.5 | 18019 | 22119 | 22816 | 12 each way |
| B1.1 | 2774 | 8068 | — | poll/poll |
| B1.2 | 3269 | 14001 | — | poll/poll |
| B1.3 | 3517 | 8742 | 9296 | 12 each way |
| B1.4 | 2764 | 12437 | 12872 | 12 each way |
| B1.5 | 3266 | 11809 | 12458 | 12 each way |
| B2.1 | 3528 | 13260 | 14128 | 12 each way |
| B2.2 | 2784 | 8074 | — | poll/poll |
| B2.3 | 19187 | 24460 | 25411 | 12 each way |
| B2.4 | 2259 | 11960 | 12592 | 12 each way |
| B2.5 | 2511 | 11173 | 11992 | 12 each way |
| B3.1 | 2794 | 12276 | 12859 | 12 each way |
| B3.2 | 3511 | 13517 | 14347 | 12 each way |
| B3.3 | 3020 | 11996 | 12917 | 12 each way |
| B3.4 | 3763 | 9800 | 10792 | 12 each way |
| B3.5 | 3013 | 14117 | 15180 | 12 each way |
| B4.1 | 17747 | 20075 | 20582 | 12 each way |
| B4.2 | 3029 | 11659 | 12257 | 12 each way |
| B4.3 | 2266 | 11915 | 12623 | 12 each way |
| B4.4 | 3018 | 12438 | 12893 | 12 each way |
| B4.5 | 3264 | 14009 | 14666 | 12 each way |
| B5.1 | 3016 | 8329 | — | poll/poll |
| B5.2 | 2268 | 9927 | 10547 | 12 each way |
| B5.3 | 3269 | 7966 | 8379 | 12 each way |
| B5.4 | 4269 | 9640 | 10803 | 12 each way |
| B5.5 | 19203 | 29257 | 30036 | 12 each way |
| B6.1 | 2060 | 10842 | 11482 | 12 each way |
| B6.2 | 3262 | 8546 | — | poll/poll |
| B6.3 | 44445 | 54553 | 55098 | 12 each way |
| B6.4 | 3011 | 15136 | 15783 | 12 each way |
| B6.5 | 2510 | 11625 | 12221 | 12 each way |

## Follow-up · One-way media loss and inbound wait

[Candidate 93d0866](https://github.com/lwxifer10000/Messenger-/tree/93d0866dbb23ccde78f985920827eb6e857dc8b9) keeps the local bootstrap retry at 40 seconds. The caller waits up to 2.5 seconds for a filtered return path before dialing. When an active Balanced call loses the Lokinet proof, the caller may negotiate one new generation per network epoch while Tor is available. The recovery guard excludes low power, explicit retirement and obsolete generations. A fresh bidirectional proof is required again.

[Series A](https://github.com/lwxifer10000/Messenger-/actions/runs/53281998890) used the same native adapter at 7a7811e. [Series B](https://github.com/lwxifer10000/Messenger-/actions/runs/53283273844) used the final candidate. All six Android emulator runs verified 12 synthetic packets in each direction and closed both sessions. Values in seconds are the slower of the two endpoints per column. Times exclude SimpleX signaling, actual audio and video.

| Job | Local ready | Both bound | Both received verified traffic |
| --- | ---: | ---: | ---: |
| A1 | 3.121 | 12.250 | 13.049 |
| A2 | 3.301 | 12.744 | 13.288 |
| A3 | 3.566 | 13.053 | 13.599 |
| B5 | 43.504 | 48.727 | 49.143 |
| B6 | 42.242 | 47.766 | 48.437 |
| B7 | 4.330 | 9.445 | 10.172 |

Median binding was 12.899 s and median first verified traffic was 13.444 s, rounded to milliseconds. Only one binding and zero bidirectional exchanges met 10 s. This sample does not establish a reliability guarantee.

[Separate 10 s bootstrap experiment](https://github.com/lwxifer10000/Messenger-/actions/runs/53284740719) passed three regular trials with first verified traffic at 22.415, 12.922 and 13.374 s. Forced suppression of the first router's readiness produced a poll failure after one-sided delivery. The harness exercises native sessions without Dart renegotiation. The cause was not isolated and the experimental threshold was not promoted.

[Communication suite](https://github.com/lwxifer10000/Messenger-/actions/runs/53283259680) passed 2,355 sharded and 132 stress executions. The synthetic handover test completed 1,000 cycles with an empty queue. The one-way test cuts a return path, checks retirement and caller eligibility, then manually creates a replacement pair and verifies fresh proof. Automatic signaling on physical devices remains untested. [Android instrumentation](https://github.com/lwxifer10000/Messenger-/actions/runs/53283259731) passed 10 tests. [Loopback](https://github.com/lwxifer10000/Messenger-/actions/runs/53283259734) ran two successful jobs and skipped one. [Standard ARM64](https://github.com/lwxifer10000/Messenger-/actions/runs/53283259739) passed its smoke test. [Private calls ARM64](https://github.com/lwxifer10000/Messenger-/actions/runs/53283259690) built an unsigned 93 MB APK with SHA-256 `136624d940fa221c61008e0af50819d963d6e3ef26b5f772dbcf270bfbfcadad`.

Public SimpleX operator routing is unchanged. An independent permanent gateway remains open.

## Follow-up · Lokinet startup recovery

[Updated candidate](https://github.com/lwxifer10000/Messenger-/tree/6edf73dc2b49f53cb3929ba41a9fc40556ee84a1) · [Android network trials](https://github.com/lwxifer10000/Messenger-/actions/runs/53278936475)

The worker retries bootstrap once after 40 s without local readiness. It frees the first router before starting another and keeps the original 150 s total deadline. It does not restart published endpoints. The final candidate also allows up to 1.5 s for a revoked previous owner to release the directory and checks early readiness every 50 ms for 10 s.

The network harness used native revision b6f8e41451a804acc10394e0bc90932ab07c7494 before the separate owner-retirement and Dart polling adjustments. It exercised the same startup recovery code. Each measurement uses the slower endpoint. Trial 4 suppressed the first router's readiness on both sides and is excluded from normal cold starts.

| Trial | Both bound (s) | First verified on both (s) | Result |
| --- | ---: | ---: | --- |
| 1 | 53.764 | 54.640 | 12 packets each direction |
| 2 | 6.550 | 6.904 | 12 packets each direction |
| 3 | 13.362 | — | Poll failed on both sides after one-way delivery |
| 4, forced fault | 47.245 | 47.699 | Second router on both sides, 12 packets each direction |

The lab workflow failed overall. One of three normal trials met 10 s. Trial 3 logged a half-open path. The exact cause is unresolved. A local bootstrap retry cannot repair an already published path. Tor remains available during setup. The permanent independent gateway and physical-device tests below remain open.

The final native session fixture passed 100 consecutive local ASan/UBSan runs with leak detection disabled. [Communication tests](https://github.com/lwxifer10000/Messenger-/actions/runs/53279062119) passed 2,354 sharded executions plus 132 stress executions with zero messages queued after 1,000 simulated handovers. [Android instrumentation](https://github.com/lwxifer10000/Messenger-/actions/runs/53279062088) passed 10 tests. [Loopback](https://github.com/lwxifer10000/Messenger-/actions/runs/53279062175) passed two jobs with one skipped. [Standard ARM64](https://github.com/lwxifer10000/Messenger-/actions/runs/53279062143) passed the JNI/WebRTC smoke test.

[Private calls ARM64](https://github.com/lwxifer10000/Messenger-/actions/runs/53279062141) passed packaging checks. Unsigned 93 MB APK SHA-256 `2bf4f10eb70c4aa7c0b4d26f8292eda1eb59dec1c4a28541549c36618bab8518`.

## Earlier candidate

[Android candidate](https://github.com/lwxifer10000/Messenger-/tree/0418ae3b438846ba468de41961c6c10a0de3508a) · [Lokinet lab input](https://github.com/lwxifer10000/Messenger-/tree/5b0562135f3ec939c2c6eb5bad1a5c8b273ddb74)

## Acceptance status

The app can use existing public SimpleX operators through the embedded Tor client without the user hosting a server. Veilid (Performance) and Lokinet (Balanced) are private call media options. Maximum Privacy keeps Tor. Messages, attachments and call signaling still use Tor for the public catalog. This catalog did not supply a verified permanent gateway for either overlay. Do not treat the lab gateways as deployed infrastructure or ship their addresses.

The 5–10 s cold-start objective is **open**. Keep the Tor call available during private route setup. Only count the private route as carrying media when authenticated frames arrive.

## Lokinet on Android

[Trials 1–3](https://github.com/lwxifer10000/Messenger-/actions/runs/53219799566) and [trials 4–6](https://github.com/lwxifer10000/Messenger-/actions/runs/53221155190). Two x86_64 Android emulator endpoints per trial. Each column takes the slower endpoint's native elapsed time from the parallel start marker. The measurement excludes SimpleX call setup, microphone capture, playback and rendering. Successful runs verified 12 synthetic packets in each direction.

| Cold start | Both bound (s) | First verified packet on both sides (s) |
| --- | ---: | ---: |
| 1 | 6.492 | 7.207 |
| 2 | Local readiness timeout at 150.015 | — |
| 3 | Local readiness timeout at 150.012 | — |
| 4 | 32.976 | 33.119 |
| 5 | 9.734 | 10.534 |
| 6 | 13.086 | 13.808 |

Four out of six completed. Median among completions only was 11.410 s for binding and 12.171 s for first verified traffic. Two out of six bound by 10 s and one out of six exchanged verified traffic by 10 s. In both failures one endpoint never obtained a local route within the lab deadline. The 150 s cutoff applies to the isolated harness.

## Component and operator checks

- [Veilid Android](https://github.com/lwxifer10000/Messenger-/actions/runs/53215568932) verified 12/12 synthetic round trips and revocation.
- [Tor operator probe](https://github.com/lwxifer10000/Messenger-/actions/runs/53212806503) reached 17 SMP and 12 XFTP endpoints after a rerun following a timeout at smp18.simplex.im.
- [Temporary two-node probes](https://github.com/lwxifer10000/Messenger-/actions/runs/53212806444) reached the same 29 endpoints over Lokinet and 29 over Veilid, each with a Tor last leg. Veilid needed a retry for xftp2.simplexonflux.com. These Linux TLS checks excluded disabled entries and sent no user messages. They establish reachability only.

## Candidate checks

- [Communication regression suite](https://github.com/lwxifer10000/Messenger-/actions/runs/53221498672) passed static analysis and 2,353 sharded test executions plus 132 stress-suite executions. The 1,000 simulated network handovers took 143.056 s and ended with zero queued messages.
- [Android regressions](https://github.com/lwxifer10000/Messenger-/actions/runs/53221498632) passed 10 instrumentation tests.
- [SMP and XFTP loopback](https://github.com/lwxifer10000/Messenger-/actions/runs/53221498651) passed both executed jobs. One job was skipped.
- [Standard ARM64 build](https://github.com/lwxifer10000/Messenger-/actions/runs/53221498661) passed the minified APK JNI/WebRTC offer smoke test on an emulator. Standard APK SHA-256 `1f5da4b480a6a106fa42d6498bdeb35381b7c5251c4b8e795dd5c511a2df565e`.
- [Private calls ARM64 build](https://github.com/lwxifer10000/Messenger-/actions/runs/53221498693) passed native tests, transport packaging, archive integrity and version checks. Unsigned 93.0 MB APK SHA-256 `f61f9b15627e196b22059d025678a60bc8d3261987c9916e7a89566e05a4ee89`. The two builds are distinct. Neither was published as a release in this validation.

## Remaining device checks

Two physical phones are still needed to measure call setup through first rendered audio/video, synchronization, actual cellular and Wi-Fi transitions, screen-off power use and IP/DNS traffic on each profile. No physical-device coverage or guarantee of a regression-free release is implied.
