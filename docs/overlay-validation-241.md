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
