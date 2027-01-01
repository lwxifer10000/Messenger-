# Performance overlay comparison — 2027-01-01

## Method and limitations
Independent Ubuntu 24.04 CI runners, public network endpoints, synthetic
authenticated echo only. Tor 0.4.9.11, Veilid core 0.6.0 and Lokinet 0.9.14.
20 x 128-byte messages, 32 x 16384-byte file blocks (window 8),
150 x 160-byte audio-shaped packets at 50/s, 120 x 1100-byte video-shaped
packets at 40/s. Media RTT deadlines 250 and 400 ms. Exact echo bytes
verified. RTT is round-trip, not one-way latency. File goodput counts one
direction of acknowledged payload, not the aggregate wire bandwidth.
Same Python workload, different transport adapters (Tor onion TCP, Lokinet
private IP TCP, Veilid private-route RPC); no actual SMP/XFTP/codec calls,
native Lokinet UDP benchmark, physical Android/CGNAT/battery tests, or
comprehensive IP/DNS leak audit. No production transport changed.

| Transport / run | Message p50 RTT ms | File goodput Mbps | Audio p50 RTT ms | Audio returned | Video p50 RTT ms | Video returned | Video deadline met |
|---|---:|---:|---:|---:|---:|---:|---:|
| Tor 1 |439.96|1.125|647.02|150/150|550.13|120/120|0/120|
| Tor 2 |333.62|1.475|572.40|150/150|484.45|120/120|1/120|
| Veilid 1 |420.79|1.444|360.08|150/150|350.36|120/120|116/120|
| Veilid 2 |373.64|1.488|574.51|147/150|450.35|120/120|26/120|
| Lokinet 3 |754.64|0.370|757.94|131/150|1028.60|107/120|0/120|

All successful route runs returned 20/20 messages and 32/32 file blocks.
No media-shaped audio echo met the selected 250 ms RTT deadline in any run.
Lokinet initially could not resolve remote .loki destination within the
deadline. The second probe failed to decode the refreshed official bootstrap
response; the third rejected the invalid format, used the built-in bootstrap,
then eventually resolved a remote virtual address and verified a real echo
on the private interface. The first two failures produce no RTT/throughput
measurements and must not be assigned zero speed.

## Decision
Veilid is the promising **research candidate** for Performance media,
not proven faster in every category (Tor mean message median 386.79 ms versus
Veilid 397.215 ms; two runs). No supported verified public Veilid exit to
existing SimpleX SMP/XFTP servers was identified; native private-route RPC
does not by itself provide that compatibility. Keep production private
transport until live SMP/XFTP plus actual call compatibility, Android
network handover, and leak prevention are proven. No direct fallbacks.
Do not declare the profile ready or modify Stable based on this study.

Runs:
- https://github.com/lwxifer10000/Messenger-/actions/runs/53126193228
- https://github.com/lwxifer10000/Messenger-/actions/runs/53126651568
- https://github.com/lwxifer10000/Messenger-/actions/runs/53126982185
