# Performance transport benchmark (not a release)
This branch runs three independent Ubuntu CI jobs concurrently, using the
actual public overlays if they bootstrap successfully. No paid accounts,
permanent hosts, user data or external relay services are provisioned.
Do not interpret the loopback selftest as a network result.

* Tor: independent Tor processes, disposable version-3 onion service, SOCKS
  request to its onion name, no public Internet exit. Only local echo server.
* Lokinet: pinned release 0.9.14 and verified SHA256, two disposable network
  namespaces with separate app interfaces, only .loki DNS, no exit node or
  OS DNS configuration. Verify remote address on private interface. No direct
  fallback. Runner-only IPv4 forwarding/NAT are restored during cleanup.
* Veilid: pinned core 0.6.0, ephemeral keys/storage, a private route and safe
  routing context, actual AppCall and authenticated receiver-side route check.
  The loopback bridge is only the Python benchmark's entry to the Veilid API.
  No NodeId direct routing is permitted. No production service or relay.

The identical workload is 20 x 128-byte acknowledged messages; 512 KiB echoed
in 16 KiB blocks (window 8); 150 x 160-byte packets scheduled at 50/s and
120 x 1100-byte packets at 40/s (window 32, deadlines 250/400 ms respectively).
Each payload has a one-run random 128-bit token, sequence and random bytes;
only exact echoed bytes count. File goodput counts one direction of verified
payload divided by end-to-end echo duration. Median/p95 RTT, deadline successes
and verified delivery counts only; no fabricated bitrate, FPS, loss rates or
claims about real media codecs. Bound test traffic, time and queue sizes.
These are synthetic transport tests, **not** tests of SMP or XFTP servers or
actual WebRTC calls. They do not measure physical Android battery/CGNAT, verify
IP/DNS leak absence, or establish that Veilid has a public exit usable by
SimpleX. A bootstrap failure means no comparative measurement for that network,
not that the network is slower. All results are single short runs; a real
Performance decision needs repeated physical Android tests and working
SimpleX SMP/XFTP and media integration. Stable code and release unchanged.

Retry: refresh official signed bootstrap, if available; report DNS response and actual router diagnostics without treating an unverified local address as reachability. Repeat Tor and Veilid under the same workload to check run-to-run variation.

Third Lokinet-only diagnostic: reject an official seed response that is not even a bencoded RouterContact/list before invoking the pinned binary; retain its built-in bootstrap rather than weakening verification. The second run failed to decode the refreshed response.
