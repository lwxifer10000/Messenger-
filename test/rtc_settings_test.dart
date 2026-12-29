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
      final config = RtcOptions.turn(host, 'user', 'secret');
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
          expect(c.arguments.containsKey('stun'), false);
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
      );
      expect(await AndroidRtcLink.checkRelay(config), false);
      candidate = 'relay';
      expect(await AndroidRtcLink.checkRelay(config), true);
      expect(ops, ['start', 'close', 'start', 'close']);
    },
  );
  test('legacy relay-only profiles cannot silently opt into direct calls', () {
    expect(
      () => RtcOptions.fromStored({'mode': 'turn', 'user': 'private'}),
      throwsFormatException,
    );
    expect(
      () => RtcOptions.fromStored({'mode': 'direct'}),
      throwsFormatException,
    );
    final upgraded = RtcOptions.fromStored({
      'mode': 'auto',
      'stun': true,
      'relayOnly': false,
      'server': 'relay.example.org:443',
      'user': 'u',
      'password': 'p',
      'wifiHandover': false,
    });
    expect(upgraded.toStored()['mode'], 'turn');
    expect(upgraded.wifiHandover, isFalse);
    expect(upgraded.values.containsKey('stun'), isFalse);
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
      expect(prior.values.containsKey('stun'), isFalse);
      for (final config in [
        prior,
        RtcOptions.turn(prior.server, prior.user, prior.password),
      ]) {
        expect(RtcOptions.fromStored(config.toStored()).values, config.values);
      }
      expect(
        () => RtcOptions.fromStored({...prior.toStored(), 'mode': 'unknown'}),
        throwsFormatException,
      );
    },
  );
  test('session descriptions only allow UDP TURN candidates', () {
    const base =
        'v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 01:02\r\na=candidate:1 1 UDP 1 2001:db8::1 10001 typ ';
    expect(validRtcSdp('${base}relay'), true);
    for (final type in ['host', 'srflx', 'prflx', 'host raddr 10.1.1.1']) {
      expect(validRtcSdp('$base$type'), false);
    }
  });
  for (final theme in Brightness.values) {
    testWidgets('WebRTC status has no setup fields or disable switch $theme', (
      tester,
    ) async {
      locale.value = 'ro';
      await pumpScreen(
        tester,
        RtcSettings(options: RtcOptions.direct()),
        theme: theme,
      );
      expect(find.byType(EditableText), findsNothing);
      expect(find.byType(RSwitch), findsNothing);
      expect(find.text(t('rtcStop')), findsNothing);
      expect(find.textContaining('TURN'), findsNothing);
      expect(find.text(t('directCallShort')), findsOneWidget);
      expect(find.text(t('directCallExplain')), findsOneWidget);
      expect(find.textContaining('TURN'), findsNothing);
      expect(tester.takeException(), isNull);
    });
    testWidgets('Legacy relays stay disabled and never expose credentials $theme', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        RtcSettings(
          options: RtcOptions.turn('relay.example.org:443', 'test', 'secret'),
        ),
        theme: theme,
      );
      expect(find.textContaining('TURN'), findsNothing);
      expect(find.text(t('rtcOff')), findsOneWidget);
      expect(find.text(t('directCallShort')), findsNothing);
      expect(find.textContaining('secret'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
