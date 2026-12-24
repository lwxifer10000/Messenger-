import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/services/chat_bubbles.dart';
import '../support/fixtures.dart';

void main() {
  for (final group in [false, true]) {
    test('bubble access is rechecked before a reply, group=$group', () async {
      final sc = scene(group ? 'chat-group' : 'chat-messages');
      final id = sc.id!;
      final s = sc.state;
      s.devCrypto = false;
      s.settings['appLock'] = false;
      s.settings['privateAlerts'] = false;
      final chat = s.chats.firstWhere((c) => c.id == id);
      if (!group) s.contact(id)!.remove('request');
      final guard = ChangeNotifier();
      addTearDown(guard.dispose);
      bool locked = false;
      final sent = <String>[];
      final pending = Completer<Msg>();
      final bubbles = ChatBubbles(s, guard, () => locked, (peer, body) {
        expect(peer, id);
        sent.add(body);
        return pending.future;
      });
      expect(bubbles.snapshot(id)?.name, chat.name);
      expect(bubbles.snapshot(id)?.preview, chat.lastText);
      expect(bubbles.snapshot('invalid'), isNull);
      for (final flag in ['privateAlerts', 'appLock']) {
        s.settings[flag] = true;
        expect(bubbles.snapshot(id), isNull);
        expect(await bubbles.reply(id, 'blocked'), isFalse);
        s.settings[flag] = false;
      }
      locked = true;
      expect(await bubbles.reply(id, 'blocked'), isFalse);
      locked = false;
      chat['vaultHidden'] = true;
      expect(bubbles.eligible(id), isFalse);
      expect(await bubbles.reply(id, 'blocked'), isFalse);
      chat['vaultHidden'] = false;
      chat['alerts'] = 'off';
      expect(bubbles.eligible(id), isFalse);
      chat.remove('alerts');
      if (group) {
        chat['recoverAuthority'] = true;
        expect(await bubbles.reply(id, 'blocked'), isFalse);
        chat.remove('recoverAuthority');
      } else {
        s.contact(id)!['conflict'] = true;
        expect(await bubbles.reply(id, 'blocked'), isFalse);
        s.contact(id)!.remove('conflict');
      }
      expect(sent, isEmpty);
      final first = bubbles.reply(id, 'Salut');
      expect(await bubbles.reply(id, 'duplicate'), isFalse);
      pending.complete(Msg(s.map({'status': 'encrypting'})));
      expect(await first, isTrue);
      expect(sent, ['Salut']);
    });
  }
}
