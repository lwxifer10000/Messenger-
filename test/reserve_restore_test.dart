import 'package:flutter/services.dart';
import 'package:ripplo/routing/delivery_speed.dart';
import 'package:ripplo/core/app_state.dart' show Neighbor;
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/routing/private_routes.dart';
import 'simplex_test.dart' show Mailbox, phone, path;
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
              ? 'Delayed SMP confirmation permits exactly one alternate submission'
              : media == null
              ? 'group=$grouped partial=$partial SimpleX rejection falls back to Nostr and waits for proof'
              : 'media=$media group=$grouped Nostr resumes after a reordered window and saves exact bytes',
          () async {
            const channel = MethodChannel('messenger/nativeRoutes');
            final binary = TestDefaultBinaryMessengerBinding
                .instance
                .defaultBinaryMessenger;
            final frames = <Uint8List>[], receipts = <Uint8List>[];
            var allowAck = media == null || media == 'hedge';
            binary.setMockMethodCallHandler(channel, (call) async {
              switch (call.method) {
                case 'open':
                  return call.arguments['own'];
                case 'read':
                  if (!allowAck && call.arguments['handle'] == 'b' * 64) {
                    return <Uint8List>[];
                  }
                  return [
                    ...(call.arguments['handle'] == 'b' * 64
                        ? receipts
                        : frames),
                  ];
                case 'consume':
                  (call.arguments['handle'] == 'b' * 64 ? receipts : frames)
                      .removeAt(0);
                  return true;
                case 'close':
                  return null;
                case 'send':
                  (call.arguments['handle'] == 'b' * 64 ? frames : receipts)
                      .add(call.arguments['frame'] as Uint8List);
                  return true;
                default:
                  throw StateError(call.method);
              }
            });
            addTearDown(() => binary.setMockMethodCallHandler(channel, null));
            final x = Mailbox(), y = Mailbox();
            x.other = y;
            y.other = x;
            final a = await phone('Ana', x, device: _VerifiedMesh());
            final b = await phone('Dan', y, device: _VerifiedMesh());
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
            await a.core.mobile.setTransports(bramble: false);
            await b.core.mobile.setTransports(bramble: false);
            await a.core.mobile.enable(await a.core.mobile.policy());
            await waitFor(() => a.core.mobile.available(b.id));
            await a.core.setVerified(b.id, 'manual');
            await a.core.mobile.connectNostr(
              b.id,
              'b' * 64,
              'wss://relay.invalid',
              'c' * 64,
              true,
              () => true,
            );
            if (grouped) await a.core.mobile.setNostrGroups(b.id, true);
            await b.core.mobile.enable(await b.core.mobile.policy());
            await b.core.setVerified(a.id, 'manual');
            await b.core.mobile.connectNostr(
              a.id,
              'c' * 64,
              'wss://relay.invalid',
              'b' * 64,
              true,
              () => true,
            );
            if (grouped) {
              await b.core.mobile.setNostrGroups(a.id, true);
            }
            b.mesh.emit('relayVisibility', {'background': true});
            if (media == 'hedge') {
              x.hold = true;
              final m = await a.core.sendText(chat, 'one logical message');
              await waitFor(() => m['adaptiveAt'] is int && m.waiting);
              expect(frames, isEmpty);
              expect(m['hedged'], isNull);
              m['adaptiveAt'] = 1;
              a.core.resendFor(b.id);
              await waitFor(() => frames.isNotEmpty);
              expect(m['hedged'], true);
              a.core.resendFor(b.id);
              await pause(250);
              expect(frames, hasLength(1));
              path(b, 'mobile', 2);
              await waitFor(() => receipts.isNotEmpty, 5000);
              path(a, 'mobile', 2);
              await waitFor(() => m.status == 'delivered', 5000);
              expect(m['deliveryRoute'], 'nostr');
              expect(m['deliveredViaTor'], isNot(true));
              expect(
                b.state.msgs(a.id)!.where((row) => row.text == m.text),
                hasLength(1),
              );
              return;
            }
            if (media != null) {
              // Exercise the Nostr-only path including its consent gate.
              await a.core.mobile.configureProfile(
                a.state.settings.profile,
                path: DeliveryPath.simplex,
                on: false,
              );
              final data = Uint8List.fromList(
                List.generate(29540, (i) => i % 251),
              );
              final m = await a.core.sendAttachment(
                chat,
                file(data, 'application/octet-stream'),
                media,
                name: 'test.bin',
              );
              await waitFor(() => m.waiting);
              expect(frames, isEmpty);
              await b.core.mobile.setNostrMedia(a.id, true);
              await a.core.mobile.setNostrMedia(b.id, true);
              Future<void> check(String step, bool Function() predicate) async {
                try {
                  await waitFor(predicate, 4000);
                } catch (_) {
                  fail(
                    '$step frames=${frames.length} acks=${receipts.length} pending=${b.core.pending.length} status=${m.status} state=${m["nrFiles"]}',
                  );
                }
              }

              await check('stage 0', () => frames.length == 4);
              expect(frames.every((f) => f.length <= 14000), isTrue);
              final last = frames.removeLast();
              frames.insert(0, last);
              path(b, 'mobile', 2);
              await check('stage 1', () => receipts.isNotEmpty);
              expect(await a.core.db.isQueued(m.id), isTrue);
              expect(await b.core.db.hasMsg('${a.id}.${m.id}'), isFalse);
              allowAck = true;
              path(a, 'mobile', 2);
              await check('stage 2', () => frames.length == 1);
              allowAck = false;
              if (media == 'file') {
                // Lose the last fragment after the first window was committed.
                frames.clear();
                await a.core.mobile.setNostrMedia(b.id, false);
                final checkpoint = (m['nrFiles'] as Map)[b.id] as Map;
                expect(checkpoint['next'], 4);
                checkpoint['due'] = 1;
                a.core.resendFor(b.id);
                await pause(120);
                expect(frames, isEmpty);
                await a.core.mobile.setNostrMedia(b.id, true);
                await check(
                  'only last fragment resumes',
                  () => frames.length == 1,
                );
              }
              path(b, 'wifi', 3);
              await check('stage 3', () => receipts.isNotEmpty);
              allowAck = true;
              path(a, 'wifi', 3);
              await check('stage 4', () => m.status == 'delivered');
              expect(m['nrFiles'], isNull);
              expect(m['deliveryRoute'], 'nostr');
              final row =
                  await b.core.db.get('messages', '${a.id}.${m.id}') as Map;
              expect(row['chatId'], grouped ? chat : a.id);
              expect(
                await b.core.db.getBin('blobs', row['att']['attId']),
                data,
              );
              return;
            }
            x.failUpload = true;
            final m = await a.core.sendText(chat, 'mesaj');
            await waitFor(
              () => grouped
                  ? ((m['nostrGroupAt'] as Map?)?[b.id] as int? ?? 0) > 0
                  : m.privateSubmitted,
              4000,
            );
            x.failUpload = false;
            a.state.neighbors.add(
              Neighbor(
                a.state.map({'node': a.core.nodeOf(b.id), 'medium': 'lan'}),
              ),
            );
            a.core.resendFor(b.id);
            await pause(900);
            expect(y.frames, isEmpty);
            a.state.neighbors.clear();
            expect(frames, hasLength(1));
            expect(x.submissions, hasLength(1));
            expect(m.status, isNot('delivered'));
            expect(await a.core.db.isQueued(m.id), isTrue);
            path(b, 'mobile', 2);
            await waitFor(() => receipts.isNotEmpty, 4000);
            expect(
              b.state
                  .msgs(grouped ? chat : a.id)!
                  .where((row) => row.text == m.text),
              hasLength(1),
            );
            expect(await b.core.db.hasMsg('${a.id}.${m.id}'), isTrue);
            path(a, 'mobile', 2);
            if (c != null) {
              await waitFor(() => m.delivered == 1, 4000);
              expect(m.undelivered, [c.id]);
              expect(await a.core.db.isQueued(m.id), isTrue);
              expect(m.status, isNot('delivered'));
              expect(m['deliveryRoute'], 'nostr');
              return;
            }
            await waitFor(() => m.status == 'delivered', 4000);
            expect(await a.core.db.isQueued(m.id), isFalse);
            expect(m['deliveryRoute'], 'nostr');
            expect(m['nostrRetryAt'], isNull);
            expect(m['nostrGroupAt'], isNull);
          },
        );
      }
    }
    test(
      'group=$grouped Nostr restart preserves retry deadline until expiry and disconnect revokes opt-in',
      () async {
        const channel = MethodChannel('messenger/nativeRoutes');
        final binary =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final opens = <Map>[];
        final sends = <Uint8List>[];
        binary.setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'open':
              opens.add(call.arguments as Map);
              return 'handle-${opens.length}';
            case 'send':
              sends.add(call.arguments['frame'] as Uint8List);
              return true;
            case 'read':
              return <Uint8List>[];
            case 'close':
              return null;
            default:
              throw StateError(call.method);
          }
        });
        addTearDown(() => binary.setMockMethodCallHandler(channel, null));
        final store = MemoryRawStore(),
            mesh = _VerifiedMesh(),
            x = Mailbox(),
            y = Mailbox();
        x.other = y;
        y.other = x;
        Core start() => Core(
          mesh: mesh,
          raw: store,
          timing: timing,
          mobileFactory: () async => x,
          notifier: (_) {},
        );
        final first = start();
        await first.init();
        await first.createProfile('Ana');
        final id = first.state.profile!.ripploId;
        User user(Core core) => User(mesh, core, id, core.myInviteLink());
        final a = user(first);
        path(a, 'wifi', 1);
        final b = await phone('Dan', y, device: _VerifiedMesh());
        connect(a.mesh, b.mesh);
        await first.addContactFromLink(b.link);
        await unlock(a, b);
        final chat = grouped
            ? (await a.core.createGroup('Test', [b.id])).id
            : b.id;
        if (grouped) await waitFor(() => b.core.chatOf(chat) != null);
        await first.mobile.enable(await first.mobile.policy());
        await first.setVerified(b.id, 'manual');
        expect(first.state.contact(b.id)!.identityVerified, isTrue);
        await first.mobile.setTransports(nostr: true, bramble: false);
        await first.mobile.connectNostr(
          b.id,
          'b' * 64,
          'wss://relay.damus.io;wss://nos.lol',
          'c' * 64,
          false,
          () => true,
          automatic: true,
        );
        expect(first.mobile.privateRoutes(b.id), 'nostr');
        expect(
          await first.db.keysByPrefix('kv', 'nostr-reserve-v1'),
          hasLength(1),
        );
        a.mesh.offline = b.mesh.offline = true;
        a.state.neighbors.clear();
        final pending = await first.sendText(chat, 'pending before restart');
        if (grouped) {
          await pause(300);
          expect(sends, isEmpty);
          await first.mobile.setNostrGroups(b.id, true);
        }
        await waitFor(
          () => grouped
              ? pending['nostrGroupAt'] is Map
              : pending.privateSubmitted,
        );
        await waitFor(() => pending.status == 'out_of_range');
        expect(sends, hasLength(1));
        await first.mobile.setNostrMedia(b.id, true);
        final media = await first.sendAttachment(
          chat,
          file(Uint8List(7234), 'application/octet-stream'),
          'file',
          name: 'restart.bin',
        );
        await waitFor(() => sends.length == 3 && media.waiting);
        final encrypted = await first.db.getBin(
          'transfers',
          'send/${media.id}',
        );
        expect(encrypted, isNotNull);
        sends.clear();
        await first.close();
        final next = start();
        await next.init();
        addTearDown(next.close);
        path(user(next), 'mobile', 2);
        await waitFor(() => next.mobile.privateRoutes(b.id) == 'nostr');
        expect(next.mobile.nostrEnabled, isTrue);
        expect(next.mobile.brambleEnabled, isFalse);
        expect(opens, hasLength(2));
        expect(opens.last, opens.first);
        await waitFor(
          () => grouped
              ? (next.state.outbox[pending.id]!['nostrGroupAt'] is Map)
              : next.state.outbox[pending.id]?.privateSubmitted == true,
        );
        next.resendFor(b.id);
        path(user(next), 'wifi', 3);
        await pause(700);
        expect(sends, isEmpty);
        expect(next.mobile.nostrMedia(b.id), isTrue);
        final restoredMedia = next.state.outbox[media.id]!;
        ((restoredMedia['nrFiles'] as Map)[b.id] as Map)['due'] = 1;
        expect(await next.db.isQueued(pending.id), isTrue);
        final restored = next.state.outbox[pending.id]!;
        if (grouped) {
          expect(next.mobile.nostrGroups(b.id), isTrue);
          restored['nostrGroupAt'] = {b.id: 1};
        } else {
          expect(restored['nostrRetryAt'], isA<int>());
          restored['nostrRetryAt'] = 1;
        }
        mesh.emit('relayVisibility', {'background': true});
        if (grouped) {
          path(user(next), 'mobile', 4);
        } else {
          mesh.emit('relayVisibility', {'background': false});
        }
        await waitFor(() => sends.length == 3, 4000);
        expect(
          await next.db.getBin('transfers', 'send/${media.id}'),
          encrypted,
        );
        expect(await next.db.isQueued(media.id), isTrue);
        expect(await next.db.isQueued(pending.id), isTrue);
        if (grouped) {
          await next.mobile.setNostrGroups(b.id, false);
          expect(next.mobile.nostrGroups(b.id), isFalse);
          expect(next.mobile.privateRoutes(b.id), 'nostr');
          final held = await next.sendText(chat, 'no group fallback');
          path(user(next), 'wifi', 5);
          await pause(500);
          expect(await next.db.isQueued(held.id), isTrue);
          expect(sends, hasLength(3));
        }
        await next.mobile.disconnectRoute(b.id, PrivateRoute.nostr);
        next.mobile.clearPrivateRoutes();
        await next.mobile.sync();
        expect(next.mobile.privateRoutes(b.id), isNull);
        expect(await next.db.keysByPrefix('kv', 'nostr-reserve-v1'), isEmpty);
        expect(opens, hasLength(2));
      },
    );
  }
}
