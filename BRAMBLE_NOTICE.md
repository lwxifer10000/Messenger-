# Bramble source notice

The files under android/app/src/main/java/org/briarproject/bramble are adapted
from the bramble-api and bramble-core Java sources of the Briar project.

- Source https://code.briarproject.org/briar/briar/-/archive/master/briar-master.tar.gz
- SHA-256 of the reviewed archive 93c17460e4132bab5fb2bd29b2f8db9692aaa368a0a6d6975d6ae0ef081aa62b
- Copyright (C) 2011-2014 Sublime Software Ltd and Briar contributors.
- GPL-3.0-or-later. See BRAMBLE_LICENSE.txt for upstream notice and license.
- Modifications for Messenger after 0.66.114 include removal of injection,
  thread-safety and nullability annotations, constructor and class visibility
  changes and extraction of the upstream CryptoComponentImpl.hash implementation
  into MessageFactoryImpl. Only the required record, synchronization and stream
  classes are included. Bouncy Castle provides the cryptographic primitives.
  No Briar Android application, account database or external service is bundled.

Historical Session RPC framing in test fixtures follows Session Android commit
ee191ded962dca67fde47938a60e841bc18f37a6 in
https://github.com/session-foundation/session-android and its onion, swarm and snode packages.
Earlier builds used libsession-util-android 1.3.0 from
https://github.com/session-foundation/libsession-util-android (GPLv3).
The Android app no longer includes this SDK. See commit 22be7a0 for historical checksums. Distribution
requires a review of corresponding source and notices for all native components.

BrambleHandshake.kt adapts the version 0.1 record sequence, key agreement,
ownership proofs and header derivation in HandshakeManagerImpl, HandshakeCryptoImpl,
CryptoComponentImpl and ContactExchangeCryptoImpl from the archive above.
It omits legacy v0.0 negotiation and uses a Messenger mutual TLS transport.

BramblePending.kt adapts the Briar pending-link format and the key and stream
logic in PendingContactFactoryImpl, TransportCryptoImpl, RendezvousCryptoImpl,
KeyMaterialSourceImpl, TorRendezvousCryptoImpl, TorPlugin, IncomingHandshakeConnection
and OutgoingHandshakeConnection from the same GPL-3.0-or-later archive.
The probe deliberately stops before author exchange and sync.

BrambleBdf, BrambleContact and BrambleChat implement the contact and text
subset based on Bramble ContactExchangeManagerImpl, ContactExchangeCryptoImpl,
AuthorFactoryImpl, ContactGroupFactoryImpl, GroupFactoryImpl, TransportCryptoImpl,
ClientVersioningManagerImpl, Types, BdfReaderImpl, BdfWriterImpl, Briar
PrivateMessageFactoryImpl and PrivateMessageValidator in the archive above.
CheckBriarWire uses upstream BDF classes in the test environment only.

BrambleResume integrates the existing Bramble transport stream classes,
transport rotation labels and stream numbering for local session recovery.
The encrypted persistence format and retry policy are Messenger-specific.

CheckBriarSync exercises the upstream SyncRecordReaderImpl and SyncRecordWriterImpl in a separate package during JVM tests. The test script removes annotation dependencies in a temporary directory. No additional upstream code is bundled in the APK.

BrambleMedia follows the attachment and timer structures in Briar PrivateMessageFactoryImpl, PrivateMessageValidator, MessagingConstants, MediaConstants and AutoDeleteConstants in the upstream archive identified above.

Private group interoperability work references the same archive, specifically
briar-api privategroup constants, briar-core PrivateGroupFactoryImpl,
GroupMessageFactoryImpl, GroupMessageValidator and invitation MessageEncoderImpl,
GroupInvitationFactoryImpl and protocol engines. The separate Messenger chunk
client is not an upstream Briar feature.
