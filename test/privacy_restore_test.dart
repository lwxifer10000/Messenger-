import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/crypto/contact_card_codec.dart';
import 'package:ripplo/util/byte_encoding.dart';
import 'core_profile_test.dart' show nodes, PMesh, user, timing, codeOf;

class _RetryMesh extends PMesh {
  bool fail = true;
  int seals = 0;
  int attempts = 0;

  @override
  Future<void> signalForget(String tag) async {
    attempts++;
    if (fail) throw StateError('unavailable');
    await super.signalForget(tag);
  }

  @override
  Future<Uint8List> signalSeal(String tag, Uint8List msg) {
    seals++;
    return super.signalSeal(tag, msg);
  }
}

void main() {
  setUp(nodes.clear);
  for (final restart in [true, false]) {
    test(
      'a failed restore reset blocks sealing and retries on ${restart ? 'restart' : 'send'}',
      () async {
        final a = await user('Ana');
        final b = await user('Bob');
        final raw = MemoryRawStore();
        final mesh = _RetryMesh()..restoreHook = (_) async => {};
        Core start() => Core(
          mesh: mesh,
          dbName: 'retry',
          notifier: (_) {},
          timing: timing,
          raw: raw,
        );
        final before = start();
        await before.init();
        await before.createProfile('Carol');
        await before.addContactFromLink(a.link);
        await before.restoreBackup('1' * 30);
        await before.close();

        final after = start();
        await after.init();
        final peer = after.state.contact(a.id)!;
        final marker = 'resetPeer/${a.id}';
        expect(await after.db.get('kv', marker), isTrue);
        expect(await after.db.get('kv', 'needsSessionReset'), isNull);
        final sealed = mesh.seals;
        expect(
          await codeOf(after.buildPacket(peer, {'t': 'reset'})),
          'no_session',
        );
        expect(mesh.seals, sealed);
        expect(await after.db.get('kv', marker), isTrue);
        mesh.fail = false;
        if (restart) {
          await after.close();
          final retry = start();
          await retry.init();
          expect(await retry.db.get('kv', marker), isNull);
          expect(mesh.forgotten, contains(hex(parseLink(a.link).tag)));
          await retry.close();
        } else {
          final valid = peer.card;
          peer.card = b64(parseLink(b.link).card);
          expect(
            await codeOf(after.buildPacket(peer, {'t': 'reset'})),
            'no_session',
          );
          expect(await after.db.get('kv', marker), isTrue);
          expect(mesh.seals, sealed);
          peer.card = valid;
          final attempts = mesh.attempts;
          await Future.wait([
            after.buildPacket(peer, {'t': 'reset'}),
            after.buildPacket(peer, {'t': 'reset'}),
          ]);
          expect(mesh.attempts, attempts + 1);
          expect(await after.db.get('kv', marker), isNull);
          await after.close();
        }
        await a.core.close();
        await b.core.close();
      },
    );
  }
}
