import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/simplex/chat.dart';
import 'package:ripplo/simplex/native.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/views/simplex_view.dart';
import 'support/pump_screen.dart';

class _Local implements SimplexTransport {
  final calls = <String>[];
  static const invitation = 'simplex:/invitation#/?v=6-8&smp=test';
  bool known = false;
  @override
  Future<bool> drain() async => false;
  @override
  Future<Map> command(String cmd) async {
    calls.add(cmd);
    Map ok(String type, [Map extra = const {}]) => {
      'result': {'type': type, ...extra},
    };
    if (cmd == '/u') {
      return {
        'error': {
          'errorType': {'type': 'noActiveUser'},
        },
      };
    }
    if (cmd == '/_operators') {
      return ok('serverOperatorConditions', {
        'conditions': {
          'serverOperators': [
            for (final i in [1, 2])
              {
                'operatorId': i,
                'enabled': true,
                'tradeName': i == 1 ? 'SimpleX Chat' : 'Flux',
                'conditionsAcceptance': {'type': 'required'},
              },
            {'enabled': false, 'operatorId': 3},
          ],
        },
      });
    }
    if (cmd == '/_conditions') {
      return ok('usageConditions', {
        'usageConditions': {'conditionsId': 2},
        'conditionsText': 'Terms',
      });
    }
    if (cmd.startsWith('/_create user ')) {
      return ok('activeUser', {
        'user': {'localDisplayName': 'Ana', 'userId': 7},
      });
    }
    if (cmd == '/_accept_conditions 2 1,2') {
      return ok('serverOperatorConditions');
    }
    if (cmd == '/_start main=on') return ok('chatStarted');
    if (cmd == '/_stop') return ok('chatStopped');
    if (cmd.startsWith('/_get chats')) {
      return ok('apiChats', {
        'chats': [
          {
            'chatInfo': {'type': 'group'},
          },
          {
            'chatInfo': {
              'type': 'direct',
              'contact': {
                'contactId': 5,
                'activeConn': {},
                'localDisplayName': 'Mara',
              },
            },
            'chatStats': {'unreadCount': 1},
          },
        ],
      });
    }
    if (cmd.startsWith('/_get chat @5')) {
      return ok('apiChat', {
        'chat': {
          'chatItems': [
            {
              'content': {'type': 'chatBanner'},
            },
            for (final i in [1, 2])
              {
                'content': {
                  'type': i == 1 ? 'rcvMsgContent' : 'sndMsgContent',
                  'msgContent': {
                    'type': 'text',
                    'text': i == 1 ? 'Ai ajuns la cabană?' : 'Da, sunt aici 👋',
                  },
                },
                'meta': {
                  'itemId': i,
                  'itemStatus': {'type': i == 1 ? 'rcvNew' : 'sndSent'},
                  'itemTs': '2026-01-03T11:04:00Z',
                },
              },
          ],
        },
      });
    }
    if (cmd.startsWith('/_read chat items ')) return ok('itemsReadForChat');
    if (cmd.startsWith('/_send ')) return ok('newChatItems');
    if (cmd.startsWith('/_connect plan')) {
      return ok('connectionPlan', {
        'connectionPlan': {
          'type': 'invitationLink',
          'invitationLinkPlan': {'type': known ? 'known' : 'ok'},
        },
        'connLink': {'connFullLink': invitation},
      });
    }
    if (cmd == '/_connect 7 incognito=off') {
      return ok('invitation', {
        'connLinkInvitation': {'connFullLink': invitation},
      });
    }
    if (cmd == '/_connect 7 incognito=off $invitation') {
      return ok('sentConfirmation');
    }
    return {
      'error': {'type': 'error'},
    };
  }
}

void main() {
  setUpAll(setUpGoldens);
  late _Local local;
  late SimplexChat client;
  setUp(() {
    local = _Local();
    client = SimplexChat(local);
    locale.value = 'ro';
  });

  test('opening the local store neither accepts terms nor connects', () async {
    final rules = await client.prepare();
    expect(rules.providers, 'SimpleX Chat, Flux');
    expect(rules.requiredIds, [1, 2]);
    expect(local.calls, ['/u', '/_conditions', '/_operators']);
    expect(client.running, isFalse);
  });
  test('only one-time links with a valid plan can connect', () async {
    await client.create('Ana');
    for (final input in [
      'https://example.com',
      'simplex:/contact#data',
      'simplex:/invitation#hello\n/_stop',
      'simplex:/invitation#foo bar',
    ]) {
      await expectLater(client.join(input), throwsA(isA<SxException>()));
    }
    expect(local.calls.length, 1);
    local.known = true;
    await expectLater(
      client.join(_Local.invitation),
      throwsA(isA<SxException>()),
    );
    expect(local.calls.last, startsWith('/_connect plan'));
    local.known = false;
    await client.join('https://smp.example.org/i#short');
    expect(local.calls.last, '/_connect 7 incognito=off ${_Local.invitation}');
  });
  test('message text is encoded as JSON and cannot become commands', () async {
    const body = 'Bună 👋\n/_stop "șț"';
    await client.send(5, body);
    final data = jsonDecode(local.calls.single.split(' json ').last);
    expect(data.single['msgContent']['text'], body);
    expect(local.calls.single, isNot(contains('\n')));
    await expectLater(client.send(5, 'a' * 1001), throwsA(isA<SxException>()));
    expect(local.calls.length, 1);
  });

  testWidgets(
    'Romanian opt-in, chat, encrypted relay status and stop on exit',
    (tester) async {
      await pumpScreen(
        tester,
        SimplexView(onBack: () {}, open: () async => client),
        theme: Brightness.dark,
      );
      await tester.pumpAndSettle();
      expect(find.text('Mesaje SimpleX'), findsOneWidget);
      expect(client.running, isFalse);
      await tester.enterText(find.byType(EditableText).first, 'Ana');
      final button = find.text('Accept termenii și mă conectez');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(local.calls, contains('/_accept_conditions 2 1,2'));
      expect(client.running, isTrue);
      await tester.tap(find.text('Mara'));
      await tester.pumpAndSettle();
      expect(find.text('Ai ajuns la cabană?'), findsOneWidget);
      expect(find.textContaining('Trimis releului'), findsOneWidget);
      expect(local.calls, contains('/_read chat items @5 1'));
      tester.view.physicalSize = const Size(640, 1280);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(local.calls.last, '/_stop');
    },
  );
}
