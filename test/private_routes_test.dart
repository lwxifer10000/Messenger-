import 'dart:typed_data';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/routing/private_routes.dart';
import '../tool/private_routes/laboratory_routes.dart';

void main() {
  test('only known Nostr diagnostics reach the contact screen', () {
    expect(
      nostrFailureLabel(
        PlatformException(
          code: 'relayUnavailable',
          message: 'sensitive',
          details: [
            'timeout',
            'TLS',
            'TLS',
            1,
            'secret.example',
            'HTTP 502',
            'HTTP 504',
            'backoff',
          ],
        ),
      ),
      'HTTP 502, HTTP 504, TLS, backoff, timeout',
    );
    expect(
      nostrFailureLabel(PlatformException(code: 'other', details: ['TLS'])),
      isEmpty,
    );
    expect(
      nostrFailureLabel(
        PlatformException(code: 'relayUnavailable', details: 'sensitive'),
      ),
      isEmpty,
    );
  });
  test('Briar requires current Tor listener and successful network sync', () {
    bool ready({
      bool allowed = true,
      bool running = true,
      bool reported = true,
      int? port = 9050,
      int time = 1000,
      int next = 11000,
      int failures = 0,
    }) => torProxyReady(
      permitted: allowed,
      running: running,
      networkReported: reported,
      port: port,
      nowMs: time,
      nextCheckMs: next,
      syncFailures: failures,
    );
    expect(ready(), isTrue);
    expect(ready(allowed: false), isFalse);
    expect(ready(running: false), isFalse);
    expect(ready(reported: false), isFalse);
    expect(ready(failures: 1), isFalse);
    expect(ready(next: 0), isFalse);
    expect(ready(time: 17000), isFalse);
    for (final port in [null, 0, -1, 65536]) {
      expect(ready(port: port), isFalse);
    }
  });
  test('Briar and Nostr only, without duplicates', () {
    for (final route in [PrivateRoute.briar, PrivateRoute.nostr]) {
      expect(enabledMessengerRoutes([route]), isTrue);
      expect(enabledMessengerRoutes([route, route]), isFalse);
      expect(enabledMessengerRoutes([route, PrivateRoute.session]), isFalse);
    }
    expect(
      enabledMessengerRoutes([PrivateRoute.briar, PrivateRoute.nostr]),
      isTrue,
    );
    expect(enabledMessengerRoutes([PrivateRoute.session]), isFalse);
    expect(enabledMessengerRoutes([]), isFalse);
  });
  test(
    'idle Nostr checks slow down, traffic and reconnection wake reception',
    () {
      for (final background in [true, false]) {
        final inbox = NostrInboxSchedule();
        var now = 0;
        for (final delay
            in background ? [120, 240, 300, 300] : [30, 60, 60, 60]) {
          expect(inbox.ready(now), isTrue);
          inbox.complete(now, background: background, active: false);
          now += delay * 1000;
          expect(inbox.ready(now - 1), isFalse);
        }
        inbox.complete(now, background: background, active: true);
        expect(inbox.ready(now + (background ? 60000 : 15000)), isTrue);
        inbox.wake();
        expect(inbox.ready(now), isTrue);
      }
    },
  );
  test(
    'idle scan bounds negative lookups and invalidates on identity change',
    () {
      final scan = BriarScanCache();
      int reads = 0;
      for (int minute = 0; minute < 60; minute++) {
        for (int contact = 0; contact < 100; contact++) {
          final now = minute * 60000;
          if (scan.shouldRead('$contact', 'key', now)) {
            reads++;
            scan.missing('$contact', 'key', now);
          }
        }
      }
      expect(reads, 400);
      expect(scan.shouldRead('5', 'other', 3599999), isTrue);
      scan.invalidate('5');
      expect(scan.shouldRead('5', 'key', 3599999), isTrue);
      expect(scan.shouldRead('4', 'key', 3599999), isFalse);
      scan.invalidate(null);
      expect(scan.shouldRead('4', 'key', 3599999), isTrue);
    },
  );
  final root = 'mr1/${'0' * 64}/${'1' * 64}/';
  test('Tor outage during Nostr cooldown does not start a failed poll', () {
    final link = LaboratoryRoutes.parse('${root}nostr,briar');
    link.readFailed(PrivateRoute.nostr);
    bool direct(PrivateRoute route) => route == PrivateRoute.nostr;
    expect(link.beginPoll(true, eligible: direct), isFalse);
    expect(link.polling, isFalse);
    expect(link.pollAt, 0);
    link.wakeNostr(recovery: true);
    expect(link.beginPoll(true, eligible: direct), isTrue);
    link.endPoll(true);
    link.close();
  });
  test('only explicit unique transports and pinned loopback pairing', () {
    for (final name in [
      '',
      'briar,briar',
      'tor',
      'https://relay.example',
      'nostr,',
      'SESSION',
    ]) {
      expect(() => LaboratoryRoutes.parse('$root$name'), throwsFormatException);
    }
    for (final code in [
      'mr1/a/b/session',
      'mr2/${'a' * 64}/${'a' * 64}/session',
    ]) {
      expect(() => LaboratoryRoutes.parse(code), throwsFormatException);
    }
  });
  test(
    'no traffic on revoked consent, oversized frames or after close',
    () async {
      final link = LaboratoryRoutes.parse('${root}nostr,session,briar');
      expect(link.routes, PrivateRoute.values);
      expect(link.sameMailbox(LaboratoryRoutes.parse('${root}briar')), isTrue);
      expect(await link.submit(Uint8List(14001), () => true), isNull);
      expect(await link.submit(Uint8List(4), () => false), isNull);
      expect(link.beginPoll(false), isTrue);
      expect(link.beginPoll(false), isFalse);
      link.close();
      expect(await link.submit(Uint8List(4), () => true), isNull);
      expect(link.beginPoll(false), isFalse);
    },
  );
}
