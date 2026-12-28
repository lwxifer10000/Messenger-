# Messenger TURN service

This integration is staged. No account or service is provisioned by this repository.

The app operator needs a Cloudflare Realtime TURN key and a Worker with the
TURN_KEY_ID and TURN_KEY_API_TOKEN secrets. Never put either value in a build
variable, GitHub source, or APK. Use the Worker HTTPS URL ending in /v1/turn
as the GitHub Actions repository variable MESSENGER_TURN_BROKER.
Run node --test tool/turn/worker.test.mjs to test with mock credentials.

The endpoint is anonymous. Its per-IP limit is not authentication or a global
spending cap. Before public deployment establish abuse controls, billing limits
and monitoring with the provider. The provider can see IPs and timing. A lease
is valid for four hours. Test longer calls separately. No contact identifier,
profile, address book, offer or media is sent to the broker.

Do not release an unprovisioned build. Verify relay allocation on two paired
devices and test voice, video, group, Wi-Fi to mobile handover and loss of
service. Verify a failed allocation never enables public STUN or direct ICE.
