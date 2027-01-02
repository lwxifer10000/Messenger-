import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show SecretKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/simplex/android_call_provider.dart' show startLokinetRouter;
import 'package:ripplo/simplex/overlay_call_negotiation.dart';
import 'package:ripplo/simplex/overlay_media_link.dart';
import 'package:ripplo/simplex/transport_policy.dart';

const generation = '0123456789abcdef0123456789abcdef';
final lok = OverlayCallEndpoint.parse({'route': 'lokinet',
  'endpoint': '${List.filled(51, 'y').join()}o.loki', 'port': 1234})!;
final veil = OverlayCallEndpoint.parse({'route': 'veilid',
  'endpoint': List.filled(32, 'B').join()})!;

class Wire implements OverlayMediaDatagrams {
  Wire(this.transport);
  @override final PrivateTransport transport;
  @override bool live = true;
  Stream<Uint8List>? input;
  void Function(Uint8List)? deliver;
  @override Stream<Uint8List> get packets => input ?? const Stream.empty();
  @override Future<bool> send(Uint8List datagram) async {
    if (live) deliver?.call(Uint8List.fromList(datagram));
    return live;
  }
  @override void revoke() { live = false; }
}
class Reservation implements ReturnPathReservation {
  int listeners = 0;
  @override Future<OverlayMediaDatagrams?> listenFirst(OverlayCallEndpoint remote) {
    listeners++;
    return connect(remote);
  }
  Reservation(this.endpoint);
  @override final OverlayCallEndpoint endpoint;
  @override bool live = true;
  Wire? wire;
  int connects = 0;
  Completer<OverlayMediaDatagrams?>? barrier;
  @override Future<OverlayMediaDatagrams?> connect(OverlayCallEndpoint remote) async {
    connects++;
    if (!live || endpoint.transport != remote.transport) return null;
    if (barrier != null) return barrier!.future;
    return wire = Wire(endpoint.transport);
  }
  @override void revoke() { live = false; wire?.revoke(); }
}
class Provider implements OverlayCallProvider {
  final reservations = <Reservation>[];
  final unavailable = <PrivateTransport>{};
  Completer<OverlayCallReservation?>? barrier;
  @override bool ready(PrivateTransport transport) => !unavailable.contains(transport);
  @override Future<OverlayCallReservation?> reserve(PrivateTransport transport, {
    required String callId, required String peer, required String generation,
  }) async {
    expect(callId, 'call'); expect(peer, 'peer');
    expect(generation, hasLength(32));
    final r = Reservation(transport == PrivateTransport.lokinet ? lok : veil);
    reservations.add(r);
    if (barrier != null) return barrier!.future;
    return r;
  }
}
OverlayCallNegotiation negotiation(Provider p, TransportProfile profile, bool caller,
    {bool Function()? current, Duration timeout = const Duration(seconds: 1)}) =>
  OverlayCallNegotiation(provider: p, profile: profile, callId: 'call', peer: 'peer',
    caller: caller, current: current ?? () => true, timeout: timeout);

class Pending extends Provider implements PendingCallProvider {
  final cancelled = <String>[];
  @override
  void cancelPending(String callId, String peer, String generation) {
    cancelled.add('$callId/$peer/$generation');
  }
}

class DelayedBackup extends Pending {
  final backup = Completer<OverlayCallReservation?>();
  final requested = <PrivateTransport>[];

  @override
  Future<OverlayCallReservation?> reserve(PrivateTransport transport, {
    required String callId, required String peer, required String generation,
  }) async {
    requested.add(transport);
    if (transport == PrivateTransport.lokinet) return backup.future;
    return Reservation(veil);
  }
}

void main() {
  for (final profile in TransportProfile.values) {
    test('242 Android primary only ${profile.name} leaves Tor as reserve', () async {
      final provider = Pending();
      final n = OverlayCallNegotiation(provider: provider, profile: profile,
          callId: 'call', peer: 'peer', caller: true, profileOnly: true,
          current: () => true);
      addTearDown(n.close);
      final offer = await n.offer(generation);
      final expected = switch (profile) {
        TransportProfile.balanced => [PrivateTransport.lokinet],
        TransportProfile.performance => [PrivateTransport.veilid],
        TransportProfile.maximum => <PrivateTransport>[],
      };
      expect(provider.reservations.map((r) => r.endpoint.transport), expected);
      expect(offer == null, expected.isEmpty);
    });
  }
  test('242 Performance does not await a slow Lokinet backup', () async {
    final p = DelayedBackup();
    final n = OverlayCallNegotiation(provider: p, profile: TransportProfile.performance,
        callId: 'call', peer: 'peer', caller: false, profileOnly: true,
        current: () => true);
    addTearDown(n.close);
    n.prepareLokinet(generation);
    expect(await n.answer({'generation': generation, 'routes': [lok.frame]}), isNull);
    expect(p.requested, isEmpty);
  });

  test('242 scheduling memory is local to a proven Balanced network', () {
    final history = LokinetWarmupHistory();
    bool may({int epoch = 5, bool accepted = true, bool power = false,
        bool ringing = true, TransportProfile profile = TransportProfile.balanced}) =>
        history.mayPrepare(epoch: epoch, profile: profile, acceptedHere: accepted,
            lowPower: power, outgoingRinging: ringing);
    expect(may(), isFalse);
    expect(may(ringing: false), isTrue);
    history.verified(5);
    expect(may(), isTrue);
    expect(may(epoch: 6), isFalse);
    expect(may(accepted: false), isFalse);
    expect(may(power: true), isFalse);
    expect(may(profile: TransportProfile.maximum), isFalse);
    expect(may(profile: TransportProfile.performance), isFalse);
  });

  test('one-way Lokinet loss allows one fresh caller proof per network', () async {
    final key = SecretKey(List.filled(32, 7));
    final id = Uint8List.fromList(List.generate(8, (i) => i + 1));
    Future<void> waitFor(bool Function() check, int seconds) async {
      final watch = Stopwatch()..start();
      while (!check() && watch.elapsed < Duration(seconds: seconds)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(check(), isTrue);
    }
    Future<(OverlayCallNegotiation, OverlayCallNegotiation, Wire)> pair(
        String nonce) async {
      final a = Pending(), b = Pending();
      final left = negotiation(a, TransportProfile.balanced, true);
      final right = negotiation(b, TransportProfile.balanced, false);
      addTearDown(left.close);
      addTearDown(right.close);
      final offer = await left.offer(nonce);
      final answer = await right.answer(offer!);
      expect(await left.accept(answer!), isTrue);
      final x = a.reservations.single.wire!, y = b.reservations.single.wire!;
      final incoming = StreamController<Uint8List>.broadcast();
      final outgoing = StreamController<Uint8List>.broadcast();
      addTearDown(incoming.close);
      addTearDown(outgoing.close);
      x..input = incoming.stream..deliver = outgoing.add;
      y..input = outgoing.stream..deliver = incoming.add;
      for (final (role, side) in [left, right].indexed) {
        expect(await side.startMedia(callKey: key, callId: id, role: role,
            liveCall: () => true, packet: (_, _) {}, changed: (_) {}), isTrue);
      }
      await waitFor(() => left.media?.ready == true && right.media?.ready == true, 6);
      return (left, right, y);
    }
    final (first, peer, returnPath) = await pair(generation);
    returnPath.deliver = null;
    await waitFor(() => first.retired && peer.retired, 9);
    bool eligible(OverlayCallNegotiation side, {String active = generation,
        int? used, bool power = false}) => side.canRecoverLokinet(
          active: active, epoch: 5, recoveredEpoch: used, lowPower: power);
    expect(first.setupExpired(3600, 420), isFalse);
    expect(eligible(first), isTrue);
    expect(eligible(first, used: 5), isFalse);
    expect(eligible(first, used: 4), isTrue);
    expect(eligible(first, power: true), isFalse);
    expect(eligible(peer), isFalse);
    final fresh = 'a' * 32;
    expect(eligible(first, active: fresh), isFalse);
    final (second, other, _) = await pair(fresh);
    expect(second.media?.ready, isTrue);
    second.close();
    other.close();
    expect(eligible(second, active: fresh), isFalse);
  });

  test('Lokinet waits only for a retiring native owner', () async {
    var attempts = 0;
    expect(await startLokinetRouter(() => ++attempts == 2 ? 1 : 0), isTrue);
    expect(attempts, 2);
    attempts = 0;
    expect(await startLokinetRouter(() { attempts++; return -1; }), isFalse);
    expect(attempts, 1);
    attempts = 0;
    expect(await startLokinetRouter(() { attempts++; return 0; }), isFalse);
    expect(attempts, 31);
  });
  test('242 only the caller waits for an incoming Lokinet path', () async {
    final a = Pending(), b = Pending();
    final caller = negotiation(a, TransportProfile.balanced, true);
    final answerer = negotiation(b, TransportProfile.balanced, false);
    expect(caller.setupExpired(419, 420), isFalse);
    expect(caller.setupExpired(420, 420), isTrue);
    final offer = await caller.offer(generation);
    final answer = await answerer.answer(offer!);
    expect(b.reservations.single.listeners, 0);
    expect(await caller.accept(answer!), isTrue);
    expect(a.reservations.single.listeners, 1);
    expect(caller.mediaStarted, isFalse);
    caller.close();
    answerer.close();
  });

  test('242 private handover rejects old, conflicting and repeated generations', () {
    final fresh = 'b' * 32;
    final old = 'a' * 32;
    bool refresh({bool caller = false, bool request = false, String? prior,
        String? next, int? elapsed}) => OverlayCallNegotiation.mayRefresh(
            caller: caller, request: request, active: old, previous: prior,
            next: next, elapsedMs: elapsed);
    expect(refresh(prior: old, next: fresh), isTrue);
    expect(refresh(prior: old, next: fresh, elapsed: 7999), isFalse);
    expect(refresh(prior: old, next: fresh, elapsed: 8000), isTrue);
    expect(refresh(prior: old, next: old), isFalse);
    expect(refresh(prior: fresh, next: old), isFalse);
    expect(refresh(prior: old, next: 'bad'), isFalse);
    expect(refresh(prior: old, request: true), isFalse);
    expect(refresh(prior: old, caller: true, request: true), isTrue);
    expect(refresh(prior: old, caller: true, request: true, next: fresh), isFalse);
  });

  test('parallel bind overlaps native lookup but waits for exact final answer', () async {
    final p = Pending();
    final n = negotiation(p, TransportProfile.balanced, true);
    await n.offer(generation);
    final r = p.reservations.single;
    final remote = {...lok.frame, 'endpoint': 'b${lok.value.substring(1)}'};
    final hint = {'generation': generation, 'selected': remote};
    n.prepareBind({...hint, 'generation': 'a' * 32});
    n.prepareBind({'generation': generation, 'selected': veil.frame});
    expect(r.connects, 0);
    n.prepareBind(hint);
    n.prepareBind(hint);
    await Future<void>.delayed(Duration.zero);
    expect(r.connects, 1);
    expect(r.listeners, 1);
    expect(n.boundTransport, isNull);
    expect(n.mediaStarted, isFalse);
    expect(await n.accept({...hint, 'selected': {...remote, 'port': 9999}}), isFalse);
    expect(await n.accept(hint), isTrue);
    expect(r.connects, 1);
    expect(n.boundTransport, PrivateTransport.lokinet);
    n.close();
    expect(r.wire!.live, isFalse);
  });

  test('late parallel bind is revoked when a call ends', () async {
    final p = Pending();
    final n = negotiation(p, TransportProfile.balanced, true);
    await n.offer(generation);
    final r = p.reservations.single;
    final barrier = r.barrier = Completer<OverlayMediaDatagrams?>();
    n.prepareBind({'generation': generation,
      'selected': {...lok.frame, 'endpoint': 'b${lok.value.substring(1)}'}});
    n.close();
    final late = Wire(PrivateTransport.lokinet);
    barrier.complete(late);
    await Future<void>.delayed(Duration.zero);
    expect(late.live, isFalse);
  });

  test('authenticated prepare overlaps publication without binding or duplicating', () async {
    final p = DelayedBackup();
    final n = negotiation(p, TransportProfile.balanced, false);
    n.prepareLokinet('bad');
    expect(p.requested, isEmpty);
    n.prepareLokinet(generation);
    n.prepareLokinet(generation);
    expect(p.requested, [PrivateTransport.lokinet]);
    expect(n.boundTransport, isNull);
    expect(await n.answer({'generation': 'a' * 32, 'routes': [lok.frame]}), isNull);
    final answer = n.answer({'generation': generation, 'routes': [lok.frame]});
    p.backup.complete(Reservation(lok));
    expect((await answer)?['selected'], lok.frame);
    expect(p.requested, hasLength(1));
    n.close();
  });

  test('no preparation on Maximum or caller and no revival after hangup', () async {
    final p = DelayedBackup();
    negotiation(p, TransportProfile.maximum, false).prepareLokinet(generation);
    negotiation(p, TransportProfile.balanced, true).prepareLokinet(generation);
    expect(p.requested, isEmpty);
    final n = negotiation(p, TransportProfile.balanced, false);
    n.prepareLokinet(generation);
    n.close();
    final late = Reservation(lok);
    p.backup.complete(late);
    await Future<void>.delayed(Duration.zero);
    expect(late.live, isFalse);
    expect(p.cancelled, ['call/peer/$generation']);
  });

  test('two cold starts and both Lokinet binds fit the caller guard', () {
    final startup = OverlayCallNegotiation.startupBudget(PrivateTransport.lokinet);
    final bind = OverlayCallNegotiation.bindBudget(PrivateTransport.lokinet);
    expect(startup, const Duration(seconds: 150));
    expect(OverlayCallNegotiation.startupBudget(PrivateTransport.veilid),
        const Duration(seconds: 90));
    expect(OverlayCallNegotiation.nativeReservation, greaterThan(startup));
    expect(OverlayCallNegotiation.negotiationBudget(caller: true),
        greaterThan((startup + bind) * 2));
    expect(OverlayCallNegotiation.negotiationBudget(caller: false),
        greaterThan(startup + bind));
  });

  test('preferred answer cancels parallel backup and revokes late result', () async {
    final p = DelayedBackup();
    final n = negotiation(p, TransportProfile.performance, false);
    final answer = await n.answer({'generation': generation, 'routes': [veil.frame, lok.frame]});
    expect(answer?['selected'], veil.frame);
    expect(p.requested, [PrivateTransport.veilid, PrivateTransport.lokinet]);
    expect(p.cancelled, ['call/peer/$generation']);
    final late = Reservation(lok);
    p.backup.complete(late);
    await Future<void>.delayed(Duration.zero);
    expect(late.live, isFalse);
    expect(n.boundTransport, PrivateTransport.veilid);
    n.close();
  });

  test('Balanced reserves only a common Lokinet route', () async {
    final p = DelayedBackup();
    final n = negotiation(p, TransportProfile.balanced, false);
    p.backup.complete(Reservation(lok));
    final answer = await n.answer({'generation': generation, 'routes': [veil.frame, lok.frame]});
    expect(answer?['selected'], lok.frame);
    expect(p.requested, [PrivateTransport.lokinet]);
    n.close();
  });

  test('Lokinet allows three bounded lookups while Tor remains available', () {
    const route = PrivateTransport.lokinet;
    final limit = OverlayCallNegotiation.bindBudget(route);
    expect(limit.inMilliseconds, inInclusiveRange(36500, 38000));
    expect(OverlayCallNegotiation.proofBudget(route, caller: false),
        limit + const Duration(seconds: 14));
    expect(OverlayCallNegotiation.proofBudget(route, caller: true),
        const Duration(seconds: 14));
    expect(OverlayCallNegotiation.bindBudget(PrivateTransport.veilid),
        const Duration(milliseconds: 12500));
    expect(OverlayCallNegotiation.proofBudget(PrivateTransport.veilid, caller: false),
        const Duration(seconds: 14));
  });
  test('closing during parallel native startup cancels only this call', () async {
    final p = Pending()..barrier = Completer<OverlayCallReservation?>();
    final n = negotiation(p, TransportProfile.performance, true);
    final offer = n.offer(generation);
    await Future<void>.delayed(Duration.zero);
    expect(p.reservations, hasLength(2));
    n.close();
    n.close();
    expect(p.cancelled, ['call/peer/$generation']);
    p.barrier!.complete(null);
    expect(await offer, isNull);
  });
  test('private endpoint descriptors reject direct, port and ambiguous forms', () {
    expect(lok.transport, PrivateTransport.lokinet);
    expect(veil.transport, PrivateTransport.veilid);
    for (final item in [
      {'route':'lokinet','endpoint':'127.0.0.1','port':1234},
      {'route':'lokinet','endpoint':'${List.filled(52, 'y').join()}.loki','port':1234},
      {'route':'veilid','endpoint':List.filled(32, 'A').join()},
      {'route':'lokinet','endpoint':lok.value,'port':0},
      {'route':'lokinet','endpoint':lok.value,'port':65536},
      {'route':'veilid','endpoint':veil.value,'port':1},
      {'route':'veilid','endpoint':'https://example.com'},
      {'route':'veilid','endpoint':'${veil.value}='},
      {'route':'veilid','endpoint':List.filled(4097,'B').join()},
      {'route':'direct','endpoint':lok.value,'port':1234},
    ]) { expect(OverlayCallEndpoint.parse(item), isNull); }
  });
  test('real-sized private route descriptors round-trip within a hard limit', () {
    for (final size in [1780, 3072, 3073]) {
      final endpoint = base64Url.encode(List<int>.filled(size, 7)).replaceAll('=', '');
      final parsed = OverlayCallEndpoint.parse({'route':'veilid', 'endpoint':endpoint});
      if (size > 3072) {
        expect(parsed, isNull);
      } else {
        expect(parsed?.value, endpoint);
        expect(OverlayCallEndpoint.parse(parsed!.frame)?.value, endpoint);
      }
    }
  });
  for (final (ap,bp,expected) in [
    (TransportProfile.performance, TransportProfile.performance, PrivateTransport.veilid),
    (TransportProfile.performance, TransportProfile.balanced, PrivateTransport.lokinet),
    (TransportProfile.balanced, TransportProfile.performance, PrivateTransport.lokinet),
    (TransportProfile.balanced, TransportProfile.balanced, PrivateTransport.lokinet),
  ]) {
    test('profile intersection ${ap.name}/${bp.name} selects ${expected.name}', () async {
      final a = Provider(), b = Provider();
      final c = negotiation(a, ap, true), d = negotiation(b, bp, false);
      addTearDown(c.close); addTearDown(d.close);
      final offer = (await c.offer(generation))!;
      expect(await c.offer(generation), isNull);
      final answer = (await d.answer(offer))!;
      expect(await d.answer(offer), isNull);
      expect(await c.accept({...answer,'generation':'ffffffffffffffffffffffffffffffff'}), false);
      expect(await c.accept(answer), true);
      expect(await c.accept(answer), false);
      expect(c.boundTransport, expected); expect(d.boundTransport, expected);
      expect(a.reservations.where((r) => r.live), hasLength(1));
      expect(b.reservations.where((r) => r.live), hasLength(1));
      c.close(); d.close();
      expect(a.reservations.every((r) => !r.live), true);
      expect(b.reservations.every((r) => !r.live), true);
    });
  }
  test('maximum privacy never reserves or answers with an overlay', () async {
    final a = Provider(), b = Provider();
    final maxCaller = negotiation(a, TransportProfile.maximum, true);
    final maxPeer = negotiation(b, TransportProfile.maximum, false);
    expect(await maxCaller.offer(generation), isNull);
    expect(await maxPeer.answer({'generation':generation,'routes':[veil.frame,lok.frame]}), isNull);
    expect(a.reservations, isEmpty); expect(b.reservations, isEmpty);
  });
  test('unavailable Veilid selects Lokinet without exposing direct route', () async {
    final a = Provider(), b = Provider()..unavailable.add(PrivateTransport.veilid);
    final c = negotiation(a, TransportProfile.performance, true);
    final d = negotiation(b, TransportProfile.performance, false);
    addTearDown(c.close); addTearDown(d.close);
    final answer = (await d.answer((await c.offer(generation))!))!;
    expect(await c.accept(answer), true);
    expect(c.boundTransport, PrivateTransport.lokinet);
  });
  test('invalid or duplicate remote endpoint cannot allocate native resources', () async {
    final p = Provider(); final n = negotiation(p, TransportProfile.performance, false);
    expect(await n.answer({'generation':generation,'routes':[veil.frame,veil.frame]}), isNull);
    expect(await n.answer({'generation':generation,'routes':[{'route':'direct'}]}), isNull);
    expect(await n.answer({'generation':'bad','routes':[veil.frame]}), isNull);
    expect(p.reservations, isEmpty);
  });
  test('network or identity change during binding revokes a late native wire', () async {
    var current = true;
    final p = Provider();
    final n = negotiation(p, TransportProfile.balanced, true, current: () => current);
    expect(await n.offer(generation), isNotNull);
    p.reservations.single.barrier = Completer<OverlayMediaDatagrams?>();
    final pending = n.accept({'generation':generation,'selected':lok.frame});
    await Future<void>.delayed(Duration.zero);
    current = false;
    final wire = Wire(PrivateTransport.lokinet);
    p.reservations.single.barrier!.complete(wire);
    expect(await pending, false); expect(wire.live, false);
    expect(n.boundTransport, isNull); expect(p.reservations.single.live, false);
  });
  test('timeout revokes a native reservation even if completed later', () async {
    final p = Provider()..barrier = Completer<OverlayCallReservation?>();
    final n = negotiation(p, TransportProfile.balanced, true,
      timeout: const Duration(milliseconds: 5));
    expect(await n.offer(generation), isNull);
    final r = p.reservations.single;
    p.barrier!.complete(r);
    await Future<void>.delayed(Duration.zero);
    expect(r.live, false); expect(n.boundTransport, isNull);
  });
}
