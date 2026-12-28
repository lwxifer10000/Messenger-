# SimpleX operator review for Messenger Android

Reviewed 28 December 2026 on the 0.66.188 development branch. This is a technical review of the public presets. It does not certify third-party services, the behaviour of users or the contents of a signed APK.

## Operators and scope

[Conditions of use](https://simplex.chat/privacy/) apply to SimpleX Chat and [Flux](https://simplex.chat/blog/20241210-simplex-network-v6-2-servers-by-flux-business-chats.html). The application loads the operator list and full conditions locally from the pinned SDK. Read the actual settings on each device. Roles may differ from defaults. [Presets for v7.1.7](https://github.com/simplex-chat/simplex-chat/blob/v7.1.7/src/Simplex/Chat/Operators/Presets.hs) and v7.1.10 are identical. By default Flux handles SMP proxy and names, not SMP storage, and both operators support XFTP.

- Keep private servers separate. Allocate standby queues only on enabled storage servers. Never re-enable a disabled preset. Former builds may already have saved changed flags. Existing queues and short links must remain usable. Check the persisted configuration on upgrade, including SMP 4, 5 and 6.
- Check terms before network startup and before acceptance. Keep the existing contact selection on renewal. The conditions require age 13 or older, parental approval where applicable and lawful use. They prohibit spam, disruption, tracking, unauthorized use, impersonation and resale. No age or identity data is collected for this notice. Users remain responsible for legal use, local data, backups, connectivity costs and access to emergency services.
- Offer source from Settings and the consent sheet. Retain the AGPLv3 licence, attribution, reproducible source references and the independent Messenger identity. Keep non-communication network requests opt-in. The stable GitHub build passes its commit identifier at build time.
- [Fair use](https://simplex.chat/vouchers/) describes 128 undelivered messages per contact for private chats and small groups. Count outstanding Messenger messages per recipient across SMP routes, including concurrent submissions. Excess messages wait locally. The SDK and operator enforce actual wire limits, which include protocol traffic. Local counters cannot establish the exact server queue depth. Do not retry quota warnings as transport failures on another server.
- [Retention](https://simplex.chat/privacy/) is up to 21 days for undelivered messages and 48 hours for ordinary XFTP files. Local history is independent. Check the encrypted file against the standard 1 GB allowance before upload. No paid badge entitlement is assumed. The local 12,000-byte escaped message budget leaves room for protocol data. Native encoding enforces final limits.
- Call invitations may travel as encrypted messages. Public operator TURN access for an independent client, large groups and specialized application traffic must not be inferred from these messaging terms. No hosted SimpleX TURN credentials are bundled by this change.

## Before each release

Compare upstream [operator definitions](https://github.com/simplex-chat/simplex-chat/blob/v7.1.7/src/Simplex/Chat/Operators.hs), terms, protocol age (at most one year), enabled storage pool, group rules, quotas and file limits against the exact SDK in smp.sh. Refresh the pinned hashes and tests when they change. Check for changes to terms within the published 30-day window. Ensure the source link opens the exact public commit. Review dependency and network behaviour for new analytics or unsolicited requests.

Run the Android build, communication suite and native loopback tests. On two Android devices verify cancellation, changed terms, upgrade from 0.66.187, private and public routing, quota recovery, offline delivery, calls and file transfers. Inspect network activity before opt-in. Never fill public queues or send unsolicited test traffic. Record unverified cases separately from passing tests.
