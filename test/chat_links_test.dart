import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/services/chat_links.dart';
import 'package:ripplo/ui/components/chat_links.dart';
import 'package:ripplo/translations.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  const yt = 'jNQXAC9IVRw';
  const tt = '7331234567890123456';
  test('handles Romanian punctuation and several links', () {
    final links = ChatLink.scan(
      'Uite (https://exemplu.ro/Cluj_(oraș)), apoi www.example.org/test!',
    ).toList();
    expect(links.length, 2);
    expect(links.first.link.title, 'Cluj (oraș)');
    expect(links.last.link.uri.toString(), 'https://www.example.org/test');
  });
  test('classifies video forms without confusing lookalike domains', () {
    for (final prefix in [
      'youtu.be/',
      'https://youtube.com/watch?v=',
      'www.youtube.com/shorts/',
      'https://m.youtube.com/live/',
      'https://www.youtube-nocookie.com/embed/',
    ]) {
      final link = ChatLink.scan(
        '$prefix$yt&t=6'.replaceFirst(
          '&t=',
          prefix.contains('?') ? '&t=' : '?t=',
        ),
      ).single.link;
      expect(link.id, yt);
      expect(link.provider, 'youtube');
    }
    expect(
      ChatLink.scan(
        'https://www.tiktok.com/@user/video/$tt?lang=ro',
      ).single.link.id,
      tt,
    );
    expect(
      ChatLink.scan('https://vm.tiktok.com/ZMfoo32/').single.link.provider,
      'tiktok',
    );
    expect(
      ChatLink.scan('https://www.tiktok.com/t/ZMcode/').single.link.provider,
      'tiktok',
    );
    expect(
      ChatLink.scan(
        'https://youtube.com.example.org/watch?v=$yt',
      ).single.link.provider,
      isNull,
    );
    expect(
      ChatLink.scan(
        'https://www.tiktok.com.example.org/@user/video/$tt',
      ).single.link.provider,
      isNull,
    );
    for (final v in [
      'javascript:alert(1)',
      'file:///tmp/abc',
      'http://localhost/',
      'https://user:test@example.org',
      'https://127.0.0.1/foo',
      'https://example.org:8080/a',
      'https://local.lan',
      'https://example.org\\@test.net/',
    ]) {
      expect(ChatLink.scan(v), isEmpty, reason: v);
    }
  });
  test('previews reject local addresses and relative links are resolved', () {
    for (final ip in [
      '127.0.0.1',
      '10.0.1.1',
      '169.254.169.254',
      '100.64.1.2',
      '192.168.3.2',
      '172.17.1.5',
      '::1',
      '::ffff:192.168.1.1',
      'fe80::a',
      'fd12::a',
      '2001:db8::1',
    ]) {
      expect(publicAddress(InternetAddress(ip)), isFalse, reason: ip);
    }
    expect(publicAddress(InternetAddress('1.1.1.1')), isTrue);
    final parsed = parseLinkDetails((
      '<title>Title</title><meta property="og:title" content="Apus &amp; munte">'
          '<meta property="og:image" content="/cover.jpg"><meta name="description" content="Salut!">',
      Uri.parse('https://exemplu.ro/stiri/'),
    ));
    expect(parsed.title, 'Apus & munte');
    expect(parsed.description, 'Salut!');
    expect(parsed.image.toString(), 'https://exemplu.ro/cover.jpg');
  });
  testWidgets('in-app video player gets only a provider and ID after tap', (
    tester,
  ) async {
    locale.value = 'ro';
    final calls = <MethodCall>[];
    final platform =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('messenger/player');
    platform.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => platform.setMockMethodCallHandler(channel, null));
    await pumpScreen(
      tester,
      Center(
        child: SizedBox(
          width: 288,
          child: IntrinsicWidth(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final message in [
                  'Uite ce am găsit! https://youtu.be/$yt?si=private',
                  'https://www.tiktok.com/@user/video/$tt',
                  'https://exemplu.ro/drumetie-la-munte',
                ])
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      color: const Color(0xff1f1f21),
                    ),
                    child: LinkedMessage(message, const Color(0xfff0f2f5)),
                  ),
              ],
            ),
          ),
        ),
      ),
      theme: Brightness.dark,
    );
    expect(calls, isEmpty);
    expect(find.text(t('linkLoad')), findsNWidgets(3));
    expect(tester.takeException(), isNull);
    await expectGolden(tester, 'messenger', 'links67', Brightness.dark);
    await tester.tap(find.text('YouTube'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TikTok'));
    await tester.pumpAndSettle();
    expect(calls.map((c) => c.arguments['id']), [yt, tt]);
    expect(calls.map((c) => c.method), ['play', 'play']);
    expect(calls.first.arguments.toString(), isNot(contains('private')));
    expect(tester.takeException(), isNull);
  });
}
