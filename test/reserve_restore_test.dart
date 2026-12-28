import 'package:ripplo/core/messenger_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'simplex_test.dart' show MailboxGateway, Mailbox, phone, path;
import 'internet_routes_test.dart' show StableMesh;
import 'core_msgs_test.dart' hide main;

class _VerifiedMesh extends StableMesh {
  @override
  bool get devCrypto => false;
  @override
  Future<Uint8List> signalSeal(String tag, Uint8List plaintext) async {
    final b = await super.signalSeal(tag, plaintext);
    b[0] = 1;
    return b;
  }

  @override
  Future<({String tag, Uint8List ik, Uint8List plaintext})> signalOpen(
    Uint8List payload,
  ) => super.signalOpen(Uint8List.fromList(payload)..[0] = 0xee);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(nodes.clear);
  for (final grouped in [false, true]) {
    for (final partial in [false, if (grouped) true]) {
      for (final media in [
        null,
        if (!grouped) 'hedge',
        if (!partial) ...['image', 'voice', 'file', 'video'],
      ]) {
        test(
          media == 'hedge'
              ? 'retry during a Tor outage cannot use retired relays'
              : media == null
              ? 'group=$grouped partial=$partial Tor outage cannot fall back to Nostr'
              : 'media=$media group=$grouped media stays queued without Tor',
          () async {
            const channel = MethodChannel('messenger/nativeRoutes');
            final binary = TestDefaultBinaryMessengerBinding
                .instance
                .defaultBinaryMessenger;
            final attempts = <String>[];
            binary.setMockMethodCallHandler(channel, (call) async {
              attempts.add(call.method);
              return null;
            });
            addTearDown(() => binary.setMockMethodCallHandler(channel, null));
            final x = Mailbox(), y = Mailbox();
            x.other = y;
            y.other = x;
            final gateway = MailboxGateway()..online = false;
            final a = await phone(
              'Ana',
              x,
              device: _VerifiedMesh(),
              legacy: false,
              gateway: gateway,
            );
            final b = await phone(
              'Dan',
              y,
              device: _VerifiedMesh(),
              legacy: false,
            );
            connect(a.mesh, b.mesh);
            await a.core.addContactFromLink(b.link);
            await unlock(a, b);
            final c = partial
                ? await phone('Eva', Mailbox(), device: _VerifiedMesh())
                : null;
            if (c != null) {
              connect(a.mesh, c.mesh);
              await a.core.addContactFromLink(c.link);
              await unlock(a, c);
            }
            final chat = grouped
                ? (await a.core.createGroup('Test', [
                    b.id,
                    if (c != null) c.id,
                  ])).id
                : b.id;
            if (grouped) await waitFor(() => b.core.chatOf(chat) != null);
            if (c != null) {
              await waitFor(() => c.core.chatOf(chat) != null);
              c.mesh.offline = true;
            }
            a.mesh.offline = b.mesh.offline = true;
            a.state.neighbors.clear();
            x.linked = y.linked = true;
            await a.core.db.put('kv', 'smpFallback/${a.id}/${b.id}', {
              'conn': 1,
            });
            await a.core.setVerified(b.id, 'manual');
            final mobile = a.core.mobile;
            await expectLater(
              mobile.setTransports(nostr: true),
              throwsStateError,
            );
            await expectLater(
              mobile.connectNostr(
                b.id,
                'a' * 64,
                'wss://relay.invalid',
                'b' * 64,
                false,
                () => true,
              ),
              throwsStateError,
            );
            await mobile.enable(await mobile.policy());
            final m = media == null || media == 'hedge'
                ? await a.core.sendText(chat, 'protected')
                : await a.core.sendAttachment(
                    chat,
                    file(Uint8List(29540), 'application/octet-stream'),
                    media,
                    name: 'test.bin',
                  );
            if (media == 'hedge') {
              m['adaptiveAt'] = 1;
              a.core.resendFor(b.id);
            }
            path(a, 'mobile', 2);
            await pause(500);
            await waitFor(() => m.waiting, 10000);
            expect(mobile.torReady, false);
            expect(mobile.privateRoutes(b.id), isNull);
            expect(attempts, isEmpty);
            expect(y.frames, isEmpty);
          },
        );
      }
    }
  }
}
