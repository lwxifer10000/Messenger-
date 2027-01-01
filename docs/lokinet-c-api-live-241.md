# Native Lokinet public peer lab (not production)

This is the pinned stable C ABI lab with an additional actual network
exercise. Each process owns its own isolated HOME and embedded context,
uses built-in signed router contacts, never creates a TUN or OS VPN, and
has an externally bounded lifetime. The CI runner prevents direct
underlay packets between the two independent network namespaces.

The worker starts a real context, waits for public paths, exchanges exact
canonical .loki identities through local fixture markers, registers its
native UDP callbacks, and establishes the caller's outbound flow. The peer
guard checks socket, generation, canonical address and remote port.
Callbacks only enqueue bounded datagrams, then each owner worker sends
and receives 12 synthetic packets (80, 960, 1200 bytes), validates every
byte, confirms completion and closes both the socket and context.
No C API call that blocks on the event loop occurs in a callback. The
test token and endpoint exchange are disposable fixture authorization,
not Messenger's actual authenticated call negotiation.

This is a live embedded peer test, not a public exit, Android runtime
test, real audio/video call or production capability. A timeout/failure
must not enable the route. No changes to the Stable release.
