import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/services/chat_bubbles.dart';
import '../support/fixtures.dart';

void main() {
  testWidgets('a bubble follows the lock and stops listening on close', (
    tester,
  ) async {
    final sceneData = scene('chat-messages');
    final state = sceneData.state;
    final id = sceneData.id!;
    state.devCrypto = false;
    state.settings['appLock'] = false;
    state.settings['privateAlerts'] = false;
    state.contact(id)!.remove('request');
    final lock = ValueNotifier(false);
    final sent = <String>[];
    final seen = <String>{};
    final quoted = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    final methods = <String>[];
    messenger.setMockMethodCallHandler(bubbleChannel, (call) async {
      methods.add(call.method);
      return null;
    });
    ChatBubbles(
      state,
      lock,
      () => lock.value,
      (peer, text) async {
        sent.add(text);
        return Msg(state.map({'status': 'encrypting'}));
      },
      onSeen: (peer, ids) => seen.addAll(ids),
      quote: (peer, text, mid) async {
        quoted.add(mid);
        return Msg(state.map({'status': 'encrypting'}));
      },
    ).start();
    addTearDown(() {
      bubbleChannel.setMethodCallHandler(null);
      messenger.setMockMethodCallHandler(bubbleChannel, null);
      lock.dispose();
    });
    Future<Object?> invoke(
      String method, [
      String? peer,
      Map<String, Object> args = const {},
    ]) async {
      Object? response;
      await messenger.handlePlatformMessage(
        bubbleChannel.name,
        bubbleChannel.codec.encodeMethodCall(
          MethodCall(method, {'id': peer ?? id, 'text': 'Salut', ...args}),
        ),
        (bytes) => response = bubbleChannel.codec.decodeEnvelope(bytes!),
      );
      return response;
    }

    expect(await invoke('candidates'), contains(id));
    expect(await invoke('reply'), isNot(true));
    expect(await invoke('read'), isA<Map>());
    expect(await invoke('reply', 'other'), isNot(true));
    state.contact(id)!.avatar = 'one';
    await tester.pump();
    expect((await invoke('read') as Map)['avatar'], 'one');
    state.contact(id)!.avatar = 'two';
    await tester.pump();
    expect((await invoke('read') as Map)['avatar'], 'two');
    state.settings['privateAlerts'] = true;
    await tester.pump();
    expect(await invoke('candidates'), isEmpty);
    expect(await invoke('read'), isNull);
    state.contact(id)!.avatar = null;
    state.settings['privateAlerts'] = false;
    await tester.pump();
    expect(await invoke('read'), isNot(contains('avatar')));
    expect(methods, List.filled(4, 'refresh'));
    state.settings['privateAlerts'] = true;
    state.settings['expandedChat'] = true;
    state.contact(id)!.avatar = 'portrait';
    await tester.pump();
    final data = await invoke('read') as Map;
    expect(data['history'], isNotEmpty);
    final mid = (data['history'] as List).first['id'] as String;
    expect(await invoke('reply', id, {'replyTo': 'unknown'}), false);
    expect(await invoke('reply', id, {'replyTo': mid}), true);
    expect(quoted, [mid]);
    state
        .msgs(id)!
        .add(
          Msg(
            state.map({
              'id': 'visible',
              'from': id,
              'chatId': id,
              'text': 'test',
              'status': 'received',
            }),
          ),
        );
    await tester.pump();
    await invoke('read');
    expect(
      await invoke('visible', id, {
        'ids': ['visible', 'unknown'],
      }),
      true,
    );
    expect(seen, {'visible'});
    seen.clear();
    expect(data['avatar'], 'portrait');
    expect(data['canReply'], true);
    expect(await invoke('reply'), true);
    sent.clear();
    lock.value = true;
    await tester.pump();
    expect(await invoke('read'), isNull);
    expect(await invoke('reply'), false);
    expect(
      await invoke('visible', id, {
        'ids': ['visible'],
      }),
      isNot(true),
    );
    expect(seen, isEmpty);
    lock.value = false;
    state.settings['expandedChat'] = false;
    state.settings['privateAlerts'] = false;
    await tester.pump();
    await invoke('read');
    methods.clear();
    lock.value = true;
    await tester.pump();
    expect(methods, ['refresh']);
    expect(await invoke('read'), isNull);
    expect(await invoke('reply'), isFalse);
    lock.value = false;
    await tester.pump();
    expect(methods, ['refresh', 'refresh']);
    expect(await invoke('read'), isA<Map>());
    expect(await invoke('reply'), isTrue);
    await invoke('close');
    expect(await invoke('reply'), isNot(true));
    lock.value = true;
    await tester.pump();
    expect(methods, ['refresh', 'refresh']);
    expect(sent, ['Salut']);
  });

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
      if (group) {
        chat['groupPhoto'] = 'groupImage';
      } else {
        s.contact(id)!['avatar'] = 'contactImage';
      }
      expect(
        bubbles.snapshot(id)?.avatar,
        group ? 'groupImage' : 'contactImage',
      );
      expect(bubbles.snapshot(id)?.name, chat.name);
      final prior = chat.lastText;
      chat.lastText = 'text';
      expect(bubbles.snapshot(id)?.preview, 'text');
      chat.lastText = '';
      for (final kind in ['image', 'file', 'voice', 'video']) {
        chat['lastKind'] = kind;
        expect(bubbles.snapshot(id)?.preview, isNotEmpty);
      }
      chat.remove('lastKind');
      chat.lastText = prior;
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
