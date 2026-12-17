import 'package:flutter/services.dart'
    show MethodChannel, MethodCall, StandardMethodCodec;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/simplex/rtc.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/rtc_settings.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  test('TURN transport must be explicit, saved profiles keep TLS', () {
    for (final host in [
      'turns:relay.example.org:443',
      'relay.example.org:443',
      'turn:relay.example.org:3478',
    ]) {
      final config = RtcOptions.turn(host, 'user', 'secret', relayOnly: false);
      expect(config.plainTurn, host.startsWith('turn:'));
      expect(RtcOptions.fromStored(config.toStored()).address, config.address);
      expect(
        config.server,
        host.split(':').skip(host.startsWith('turn') ? 1 : 0).join(':'),
      );
    }
    for (final address in [
      'turn:relay.example.org:0',
      'turn:bad',
      'turns://user@host.example:443',
      'turn:relay.example.org:3478?transport=tcp',
    ]) {
      expect(
        () => RtcOptions.turn(address, 'user', 'secret'),
        throwsFormatException,
      );
    }
  });
  testWidgets(
    'TURN test forces a separate relay allocation, rejects host-only SDP and always closes',
    (tester) async {
      const channel = MethodChannel('messenger/simplexRtc');
      const codec = StandardMethodCodec();
      final bridge = tester.binding.defaultBinaryMessenger;
      final ops = <String>[];
      var candidate = 'host';
      bridge.setMockMethodCallHandler(channel, (c) async {
        ops.add(c.method);
        if (c.method == 'start') {
          expect(c.arguments['probe'], true);
          expect(c.arguments['stun'], false);
          expect(c.arguments['relayOnly'], true);
          expect(c.arguments['offer'], null);
          final data = codec.encodeMethodCall(
            MethodCall('description', {
              'token': c.arguments['token'],
              'value':
                  'v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 01:02\r\na=candidate:1 1 UDP 1 2001:db8::1 10001 typ $candidate\r\n',
            }),
          );
          await bridge.handlePlatformMessage(channel.name, data, (_) {});
        }
        return true;
      });
      addTearDown(() => bridge.setMockMethodCallHandler(channel, null));
      final config = RtcOptions.turn(
        'turn:relay.example.org:3478',
        'user',
        'secret',
        relayOnly: false,
      );
      expect(await AndroidRtcLink.checkRelay(config), false);
      candidate = 'relay';
      expect(await AndroidRtcLink.checkRelay(config), true);
      expect(ops, ['start', 'close', 'start', 'close']);
    },
  );
  testWidgets(
    'STUN check uses a fresh probe and distinguishes local and mapped addresses',
    (tester) async {
      const channel = MethodChannel('messenger/simplexRtc');
      const codec = StandardMethodCodec();
      final bridge = tester.binding.defaultBinaryMessenger;
      var candidate = 'host';
      final tokens = <String>{};
      int closes = 0;
      bridge.setMockMethodCallHandler(channel, (c) async {
        if (c.method == 'close') {
          closes++;
          return true;
        }
        expect(c.method, 'start');
        expect(c.arguments['probe'], true);
        expect(c.arguments['stun'], true);
        expect(c.arguments.containsKey('password'), false);
        expect(c.arguments['offer'], null);
        tokens.add(c.arguments['token']);
        final failed = candidate == 'stun';
        final data = codec.encodeMethodCall(
          MethodCall(failed ? 'failed' : 'description', {
            'token': c.arguments['token'],
            'value': failed
                ? 'stun'
                : 'v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 01:02\r\na=candidate:1 1 UDP 1 2001:db8::1 10001 typ $candidate\r\n',
          }),
        );
        await bridge.handlePlatformMessage(channel.name, data, (_) {});
        return true;
      });
      addTearDown(() => bridge.setMockMethodCallHandler(channel, null));
      expect(await AndroidRtcLink.checkStun(), 'rtcStunHost');
      candidate = 'srflx';
      expect(await AndroidRtcLink.checkStun(), 'rtcStunOk');
      candidate = 'stun';
      expect(await AndroidRtcLink.checkStun(), 'rtcStunFailed');
      expect(tokens.length, 3);
      expect(closes, 3);
    },
  );
  test('legacy relay-only profiles cannot silently opt into direct calls', () {
    expect(
      () => RtcOptions.fromStored({'mode': 'turn', 'user': 'private'}),
      throwsFormatException,
    );
    expect(RtcOptions.fromStored({'mode': 'direct'}).wifiHandover, isTrue);
    final off = RtcOptions.fromStored({
      'mode': 'direct',
      'wifiHandover': false,
      'password': 'obsolete',
    });
    expect(off.toStored(), {
      'mode': 'direct',
      'v': 1,
      'wifiHandover': false,
      'stun': true,
    });
  });
  test(
    'TURN-only settings stay private after upgrade and automatic backup is opt-in',
    () {
      final prior = RtcOptions.fromStored({
        'mode': 'turn',
        'server': 'turn.example.org:5349',
        'user': 'login',
        'password': 'secret',
      });
      expect(prior.relayOnly, isTrue);
      expect(prior.stun, isFalse);
      for (final config in [
        prior,
        const RtcOptions.direct(stun: false),
        RtcOptions.turn(
          prior.server,
          prior.user,
          prior.password,
          relayOnly: false,
        ),
      ]) {
        expect(RtcOptions.fromStored(config.toStored()).values, config.values);
      }
      expect(
        () => RtcOptions.fromStored({...prior.toStored(), 'mode': 'unknown'}),
        throwsFormatException,
      );
    },
  );
  test('session descriptions allow UDP host, STUN and TURN candidates', () {
    const base =
        'v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 01:02\r\na=candidate:1 1 UDP 1 2001:db8::1 10001 typ ';
    expect(validRtcSdp('${base}host'), true);
    for (final type in ['relay', 'srflx']) {
      expect(validRtcSdp('$base$type raddr 192.168.1.5 rport 50000'), true);
    }
    for (final type in ['prflx', 'host raddr 10.1.1.1']) {
      expect(validRtcSdp('$base$type'), false);
    }
  });
  testWidgets('direct permission does not require credentials', (tester) async {
    locale.value = 'ro';
    RtcOptions? selected;
    await pumpScreen(
      tester,
      Builder(
        builder: (context) => Center(
          child: RBtn(
            text: 'Open',
            onTap: () => showGeneralDialog<void>(
              context: context,
              transitionDuration: Duration.zero,
              pageBuilder: (context, _, _) => RtcSettings(
                initial: null,
                apply: (v) async {
                  selected = v;
                },
              ),
            ),
          ),
        ),
      ),
      theme: Brightness.dark,
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text(t('rtcDirectHint')), findsOneWidget);
    expect(tester.widget<RSwitch>(find.byType(RSwitch).last).value, true);
    expect(find.byType(EditableText), findsNothing);
    final external = find.byWidgetPredicate(
      (w) => w is RSwitch && w.label == t('rtcExternal'),
    );
    await tester.ensureVisible(external);
    await tester.tap(external);
    await tester.pumpAndSettle();
    final only = find.byWidgetPredicate(
      (w) => w is RSwitch && w.label == t('rtcTurn'),
    );
    expect(tester.widget<RSwitch>(only).value, isTrue);
    expect(find.text(t('rtcStun')), findsNothing);
    expect(find.text(t('rtcPrivacyHint')), findsOneWidget);
    await tester.ensureVisible(external);
    await tester.tap(external);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(t('mobileOn')));
    await tester.tap(find.text(t('mobileOn')));
    await tester.pumpAndSettle();
    expect(selected?.wifiHandover, isTrue);
    expect(tester.takeException(), isNull);
  });
  for (final theme in Brightness.values) {
    testWidgets(
      'Wi-Fi handover starts on and allows opting out on a small screen ($theme)',
      (tester) async {
        locale.value = 'ro';
        RtcOptions? selected;
        await pumpScreen(
          tester,
          Builder(
            builder: (context) => Center(
              child: RBtn(
                text: 'Open',
                onTap: () => showGeneralDialog<void>(
                  context: context,
                  transitionDuration: Duration.zero,
                  pageBuilder: (context, _, _) => RtcSettings(
                    initial: const RtcOptions.direct(),
                    apply: (v) async {
                      selected = v;
                    },
                  ),
                ),
              ),
            ),
          ),
          theme: theme,
        );
        tester.view.physicalSize = const Size(640, 1360);
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        final handover = find.byType(RSwitch).last;
        expect(tester.widget<RSwitch>(handover).value, isTrue);
        await tester.ensureVisible(handover);
        await tester.tap(handover);
        await tester.pumpAndSettle();
        expect(tester.widget<RSwitch>(handover).value, isFalse);
        await tester.ensureVisible(find.text(t('save')));
        await tester.tap(find.text(t('save')));
        await tester.pumpAndSettle();
        expect(selected?.wifiHandover, false);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
