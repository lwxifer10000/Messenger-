import 'support/fixtures.dart' show fixturePng;
import 'package:ripplo/core/app_instances.dart' as api;
import 'dart:async';
import 'dart:io';
import 'package:ripplo/data/attachment_file_cache.dart' show revokePlayback;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/services/chat_links.dart';
import 'package:ripplo/services/link_guard.dart';
import 'package:ripplo/ui/components/chat_links.dart';
import 'package:ripplo/translations.dart';
import 'support/pump_screen.dart';

class _SlowLink extends LinkReader {
  final answer = Completer<String?>();
  int closes = 0;

  @override
  Future<String?> resolveTikTok(ChatLink link) => answer.future;

  @override
  void close() {
    closes++;
    super.close();
  }
}

void main() {
  const yt = 'jNQXAC9IVRw';
  test('Meta embeds accept only known hosts and canonical video IDs', () {
    for (final url in [
      'https://www.facebook.com/reel/123456789/',
      'https://m.facebook.com/watch/?v=123456789',
      'facebook.com/user/videos/123456789/',
    ]) {
      final link = ChatLink.parse(url)!;
      expect(link.provider, 'facebook');
      expect(link.id, '123456789');
      expect(link.supportsVideoPreview, isFalse);
    }
    final reel = ChatLink.parse(
      'https://www.instagram.com/reel/Abc_12-xy/?igsh=abc',
    )!;
    expect(reel.provider, 'instagram');
    expect(reel.id, 'Abc_12-xy');
    expect(reel.supportsVideoPreview, isFalse);
    for (final url in [
      'instagram.com.invalid/reel/Abc_12-xy/',
      'facebook.com/watch?v=12345%26extra',
      'instagram.com/reel/Abc%2F123',
      'facebook.com/share/r/abcdef',
    ]) {
      expect(ChatLink.parse(url)?.video, isFalse);
    }
  });
  setUp(() {
    // Existing playback tests exercise an explicit opt-in.
    api.state.settings['askVideo'] = false;
  });
  testWidgets('a failed poster can be retried from the same message', (
    tester,
  ) async {
    var attempts = 0;
    final pool = VideoPreviewPool((link) async {
      attempts++;
      return (
        (title: 'Clip', description: '', image: null),
        attempts == 1
            ? null
            : attempts == 2
            ? Uint8List(0)
            : fixturePng(90, 60),
      );
    });
    await pumpScreen(
      tester,
      SizedBox(
        width: 280,
        child: LinkedMessage(
          'https://youtu.be/$yt',
          const Color(0xffffffff),
          pool: pool,
        ),
      ),
      theme: Brightness.dark,
    );
    await tester.tap(find.text(t('linkLoad')));
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      expect(find.text('Clip'), findsOneWidget);
      expect(find.textContaining(t('posterFailed')), findsOneWidget);
      await tester.tap(find.textContaining(t('retry')));
      await tester.pumpAndSettle();
    }
    expect(attempts, 3);
    expect(find.text('Clip'), findsOneWidget);
    expect(find.byType(Image), findsWidgets);
  });
  testWidgets('privacy prompt blocks automatic and cancelled online previews', (
    tester,
  ) async {
    api.state.settings['askVideo'] = true;
    final calls = <String>[];
    final pool = VideoPreviewPool((link) async {
      calls.add('metadata');
      throw const FormatException();
    });
    final platform =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('messenger/player');
    platform.setMockMethodCallHandler(channel, (_) async {
      calls.add('player');
      return true;
    });
    addTearDown(() => platform.setMockMethodCallHandler(channel, null));
    await pumpScreen(
      tester,
      SizedBox(
        width: 290,
        child: LinkedMessage(
          'https://youtu.be/$yt',
          const Color(0xffffffff),
          autoVideo: true,
          pool: pool,
        ),
      ),
      theme: Brightness.dark,
      settle: false,
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(calls, isEmpty);
    await tester.tap(find.text(t('linkLoad')));
    await tester.pumpAndSettle();
    expect(find.text(t('videoNotice')), findsOneWidget);
    await tester.tap(find.text(t('cancel')));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.text('YouTube'));
    await tester.pumpAndSettle();
    expect(find.text(t('videoNotice')), findsNothing);
    expect(calls, ['player']);
  });
  setUpAll(setUpGoldens);
  const tt = '7331234567890123456';
  test('offline warnings use the destination and decoded filename', () {
    for (final (url, warning) in [
      (
        'https://example.org/?next=%252F%252Fother.example%252Flogin',
        LinkWarning.redirect,
      ),
      ('https://example.org/?url=https://other.example/', LinkWarning.redirect),
      ('https://example.org/?filename=patch.APK', LinkWarning.executable),
      ('https://example.org/photo.jpg%252Eapk', LinkWarning.disguisedDownload),
      ('https://example.org/a%25E2%2580%25AEb', LinkWarning.hiddenCharacters),
      ('http://example.org/', LinkWarning.insecure),
      ('https://xn--bcher-kva.example/', LinkWarning.international),
      ('https://www.youtube.com.other.example/', LinkWarning.disguisedHost),
      ('https://example.org/a%EF%BB%BFb', LinkWarning.hiddenCharacters),
      (
        'https://example.org/photo.jpg%2EAPK?q=ok',
        LinkWarning.disguisedDownload,
      ),
    ]) {
      expect(inspectChatLink(Uri.parse(url)), {warning});
    }
    for (final url in [
      'https://m.youtube.com/',
      'https://example.org/a.pdf?x=paypal.com.tld',
      'https://example.org/?next=/settings',
      'https://example.org/?next=https://example.org/login',
    ]) {
      expect(inspectChatLink(Uri.parse(url)), isEmpty);
    }
  });

  testWidgets(
    'suspicious video never auto-loads and cancel keeps the URL private',
    (tester) async {
      const raw = 'https://youtu.be/dQw4w9WgXcQ?secret=private%E2%80%AE';
      var loads = 0;
      final pool = VideoPreviewPool((link) async {
        loads++;
        throw const FormatException();
      });
      await pumpScreen(tester, const SizedBox.shrink(), theme: Brightness.dark);
      await pumpScreen(
        tester,
        LinkedMessage(
          raw,
          const Color(0xffffffff),
          autoVideo: true,
          pool: pool,
        ),
        theme: Brightness.dark,
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(loads, 0);
      await tester.tap(find.text(t('linkLoad')));
      await tester.pumpAndSettle();
      expect(
        find.text([t('guardCheck'), 'youtu.be', t('guardHidden')].join('\n\n')),
        findsOneWidget,
      );
      await tester.tap(find.text(t('cancel')));
      await tester.pumpAndSettle();
      expect(loads, 0);
    },
  );

  testWidgets(
    'Maximum Privacy stops external previews even after prior video consent',
    (tester) async {
      final settings = api.state.settings;
      final previous = settings['securityProfile'];
      settings['securityProfile'] = 'maximum';
      addTearDown(() => settings.put('securityProfile', previous));
      const raw = 'https://youtu.be/dQw4w9WgXcQ';
      var loads = 0;
      final pool = VideoPreviewPool((link) async {
        loads++;
        throw const FormatException();
      });
      await pumpScreen(tester, const SizedBox.shrink(), theme: Brightness.dark);
      await pumpScreen(
        tester,
        LinkedMessage(
          raw,
          const Color(0xffffffff),
          autoVideo: true,
          pool: pool,
        ),
        theme: Brightness.dark,
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(loads, 0);
      await tester.tap(find.text(t('linkLoad')));
      await tester.pumpAndSettle();
      expect(
        find.text([t('guardExternal'), 'youtu.be'].join('\n\n')),
        findsOneWidget,
      );
      await tester.tap(find.text(t('cancel')));
      await tester.pumpAndSettle();
      expect(loads, 0);
    },
  );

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
  test(
    'signed thumbnail is not truncated and TikTok short pages accept og:url',
    () {
      final url =
          'https://preview.cdninstagram.com/p.jpg?signature=${'a' * 340}&expires=123';
      final meta = parseLinkDetails((
        '<meta property="og:image" content="$url">',
        Uri.parse('https://www.instagram.com/'),
      ));
      expect(meta.image.toString(), url);
      expect(videoHost('instagram', meta.image!.host, true), isTrue);
      expect(videoHost('facebook', 'example.fbcdn.net.invalid', true), isFalse);
      expect(
        tikTokPageLink(
          '<meta property="og:url" content="https://www.tiktok.com/@demo/video/7341234567890123456">',
        )?.id,
        '7341234567890123456',
      );
      expect(
        tikTokPageLink(
          '<meta property="og:url" content="https://youtu.be/$yt">',
        ),
        isNull,
      );
    },
  );
  test('video preview removes trackers and restricts thumbnail redirects', () {
    final youtube = ChatLink.parse('https://youtu.be/$yt?si=private')!;
    expect(
      videoCanonical(youtube).toString(),
      'https://www.youtube.com/watch?v=$yt',
    );
    final tiktok = ChatLink.parse(
      'https://www.tiktok.com/@test/video/$tt?tracking=abc',
    )!;
    expect(
      videoCanonical(tiktok).toString(),
      'https://www.tiktok.com/@test/video/$tt',
    );
    expect(videoHost('youtube', 'i.ytimg.com', true), isTrue);
    expect(videoHost('youtube', 'i.ytimg.com.example.org', true), isFalse);
    expect(videoHost('tiktok', 'p16-sign.tiktokcdn-us.com', true), isTrue);
    expect(videoHost('tiktok', 'tracking.example.org', true), isFalse);
    expect(videoHost('tiktok', 'faketiktok.com', true), isFalse);
  });
  test('retry is possible after a synchronous thumbnail error', () async {
    var attempts = 0;
    final pool = VideoPreviewPool((link) {
      if (++attempts == 1) throw const FormatException('bad thumbnail');
      return Future.value((
        (title: 'ok', description: '', image: null),
        Uint8List(20),
      ));
    });
    final url = ChatLink.parse('https://youtu.be/$yt')!;
    await expectLater(pool.load(url), throwsFormatException);
    expect((await pool.load(url)).$1.title, 'ok');
    expect(attempts, 2);
  });

  for (final queued in [false, true]) {
    testWidgets(
      'auto preview waits for visible chat before network access (queued: $queued)',
      (tester) async {
        final busy = Completer<VideoDetails>();
        final requests = <String>[];
        final pool = VideoPreviewPool((link) async {
          requests.add(link.id!);
          if (link.id != yt) return busy.future;
          return (
            (title: 'Ready', description: '', image: null),
            fixturePng(90, 60),
          );
        });
        final pending = [
          if (queued)
            for (final id in ['aaaaaaaaaaa', 'bbbbbbbbbbb'])
              pool.load(ChatLink.parse('https://youtu.be/$id')!),
        ];
        void lifecycle(AppLifecycleState state) =>
            tester.binding.handleAppLifecycleStateChanged(state);
        addTearDown(() => lifecycle(AppLifecycleState.resumed));
        await pumpScreen(
          tester,
          SizedBox(
            width: 280,
            child: LinkedMessage(
              'https://youtu.be/$yt',
              const Color(0xffffffff),
              autoVideo: true,
              pool: pool,
            ),
          ),
          theme: Brightness.dark,
          settle: false,
        );
        if (queued) {
          await tester.pump(const Duration(milliseconds: 260));
          await tester.pump();
          expect(find.text(t('linkLoading')), findsOneWidget);
        }
        lifecycle(AppLifecycleState.inactive);
        busy.complete(((title: 'Busy', description: '', image: null), null));
        await Future.wait(pending);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        expect(requests, isNot(contains(yt)));
        lifecycle(AppLifecycleState.resumed);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(requests.where((id) => id == yt), hasLength(1));
        expect(find.text('Ready'), findsOneWidget);
      },
    );
  }
  testWidgets(
    'covered chat waits for return and does not retry failed metadata on each resume',
    (tester) async {
      var attempts = 0;
      final pool = VideoPreviewPool((link) async {
        attempts++;
        throw const FormatException();
      });
      final key = GlobalKey();
      await pumpScreen(
        tester,
        SizedBox(
          key: key,
          width: 280,
          child: LinkedMessage(
            'https://youtu.be/$yt',
            const Color(0xffffffff),
            autoVideo: true,
            pool: pool,
          ),
        ),
        theme: Brightness.dark,
        settle: false,
      );
      final nav = Navigator.of(key.currentContext!);
      unawaited(
        nav.push<void>(
          MaterialPageRoute(builder: (_) => const SizedBox.shrink()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(attempts, 0);
      nav.pop();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(attempts, 1);
      for (var i = 0; i < 5; i++) {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump(const Duration(seconds: 1));
      }
      expect(attempts, 1);
    },
  );
  testWidgets(
    'queued automatic thumbnail never contacts provider after leaving chat',
    (tester) async {
      final busy = Completer<VideoDetails>();
      final requests = <String>[];
      final pool = VideoPreviewPool((link) {
        requests.add(link.id!);
        return busy.future;
      });
      final pending = [
        for (final id in ['aaaaaaaaaaa', 'bbbbbbbbbbb'])
          pool.load(ChatLink.parse('https://youtu.be/$id')!),
      ];
      await pumpScreen(
        tester,
        SizedBox(
          width: 280,
          child: LinkedMessage(
            'https://youtu.be/$yt',
            const Color(0xffffffff),
            autoVideo: true,
            pool: pool,
          ),
        ),
        theme: Brightness.dark,
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.text(t('linkLoading')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      busy.complete((
        (title: 'demo', description: '', image: null),
        Uint8List(10),
      ));
      await Future.wait(pending);
      await tester.pumpAndSettle();
      expect(requests, ['aaaaaaaaaaa', 'bbbbbbbbbbb']);
    },
  );

  test('a second visible card can keep a shared preview alive', () async {
    var count = 0;
    final pool = VideoPreviewPool((link) async {
      count++;
      return ((title: 'Shared', description: '', image: null), Uint8List(20));
    });
    final url = ChatLink.parse('https://youtu.be/$yt')!;
    final first = pool.load(url, canStart: () => false);
    final second = pool.load(url, canStart: () => true);
    expect(await first, await second);
    expect(count, 1);
  });

  test('automatic video lookup coalesces URLs and uses memory again', () async {
    var count = 0;
    final pool = VideoPreviewPool((link) async {
      count++;
      return ((title: 'Demo', description: '', image: null), Uint8List(15));
    });
    final url = ChatLink.parse('https://youtu.be/$yt')!;
    await Future.wait([
      pool.load(url),
      pool.load(ChatLink.parse('https://www.youtube.com/watch?v=$yt')!),
    ]);
    expect((await pool.load(url)).$1.title, 'Demo');
    expect(count, 1);
  });
  testWidgets(
    'auto previews only fetch video metadata, stop after removal and never start playback',
    (tester) async {
      final lookups = <String>[];
      final pool = VideoPreviewPool((link) async {
        lookups.add(link.provider!);
        throw const FormatException();
      });
      Widget message(String text) => SizedBox(
        width: 280,
        child: LinkedMessage(
          text,
          const Color(0xffffffff),
          autoVideo: true,
          pool: pool,
        ),
      );
      await pumpScreen(
        tester,
        message('https://www.tiktok.com/@user/video/$tt'),
        theme: Brightness.dark,
        settle: false,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 260));
      expect(lookups, isEmpty);
      await pumpScreen(
        tester,
        message('https://youtu.be/$yt https://example.org'),
        theme: Brightness.dark,
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pump();
      expect(lookups, ['youtube']);
      expect(find.text(t('linkLoad')), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );
  for (final action in [
    'resolve',
    'leave chat',
    'background',
    'lock',
    'another clip',
  ]) {
    testWidgets('delayed TikTok link handles $action', (tester) async {
      final platform =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('messenger/player');
      final ids = <String>[];
      platform.setMockMethodCallHandler(channel, (call) async {
        ids.add(call.arguments['id'] as String);
        return true;
      });
      addTearDown(() => platform.setMockMethodCallHandler(channel, null));
      const key = ValueKey('message');
      await pumpScreen(
        tester,
        const SizedBox(key: key),
        theme: Brightness.dark,
      );
      final context = tester.element(find.byKey(key));
      final slow = _SlowLink();
      final pending = openChatLink(
        context,
        ChatLink.parse('https://vm.tiktok.com/Ab3456/')!,
        createReader: () => slow,
      );
      await tester.pump();
      expect(ids, isEmpty);
      switch (action) {
        case 'leave chat':
          await tester.pumpWidget(const SizedBox.shrink());
        case 'background':
          for (final s in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(s);
          }
        case 'lock':
          await revokePlayback();
        case 'another clip':
          await openChatLink(context, ChatLink.parse('https://youtu.be/$yt')!);
      }
      if (['lock', 'background', 'another clip'].contains(action)) {
        expect(slow.closes, 1);
      }
      slow.answer.complete(tt);
      await pending;
      await tester.pump();
      expect(slow.closes, 1);
      expect(ids, [
        if (action == 'another clip') yt,
        if (action == 'resolve') tt,
      ]);
      expect(tester.takeException(), isNull);
    });
  }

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
    expect(calls.first.arguments['close'], 'Înapoi');
    expect(calls.first.arguments['page'], 'Pagină video');
    expect(calls.first.arguments.toString(), isNot(contains('private')));
    expect(tester.takeException(), isNull);
  });
}
