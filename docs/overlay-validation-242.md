# Messenger 0.66.242+6842 validation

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
