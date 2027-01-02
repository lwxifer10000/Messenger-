# Messenger 0.66.242+6842 validation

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
