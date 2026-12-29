import 'dart:convert' as convert;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/crypto/contact_card_codec.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/util/byte_encoding.dart';

import 'core_msgs_test.dart' hide main;
import 'internet_routes_test.dart' show StableMesh;
import 'simplex_test.dart' show Mailbox, phone, localPolicy;

// The bridge is a spy for the Dart guards only. Native tests exercise the
// actual libsignal handshake, key consumption, restart and delayed packets.
class _UpgradeSpy extends StableMesh implements SignalSessionUpgrade {
  @override
  bool get devCrypto => false;
  // Only this test double wraps the in-memory frames for the native
  // dispatcher. Never allow development packets in production.
  @override
  Future<Uint8List> signalSeal(String tag, Uint8List plaintext) async {
    final frame = await super.signalSeal(tag, plaintext);
    return Uint8List.fromList([1, ...frame]);
  }

  @override
  Future<({String tag, Uint8List ik, Uint8List plaintext})> signalOpen(
    Uint8List payload,
  ) => super.signalOpen(payload.sublist(1));

  final calls = <String>[];
  @override
  Future<bool> signalSingle(Uint8List peer) async => false;
  @override
  Future<({String step, Uint8List data})?> signalUpgrade(
    Uint8List peer,
    String step,
    Uint8List data,
  ) async {
    calls.add(step);
    return null;
  }
}

void main() {
  setUp(nodes.clear);
  test('206 automatic pairing negotiates the pinned peer capability without a new text', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final left = _UpgradeSpy(), right = _UpgradeSpy();
    final a = await phone('Ada', x, device: left, legacy: false);
    final b = await phone('Dan', y, device: right, legacy: false);
    await a.core.addContactFromLink(b.link);
    await b.core.addContactFromLink(a.link);
    await a.core.setVerified(b.id, 'manual');
    await b.core.setVerified(a.id, 'manual');
    await Future.wait([a.core.mobile.enable(localPolicy), b.core.mobile.enable(localPolicy)]);
    connect(left, right);
    await waitFor(() => a.core.mobile.available(b.id) &&
        b.core.mobile.available(a.id), 18000);
    await waitFor(() => left.calls.contains('hint') && right.calls.contains('hint'));
    expect(await a.core.singleUsed(b.id), false);
    expect(await b.core.singleUsed(a.id), false);
  });

  test('only an eligible pinned peer may send a session control', () async {
    final device = _UpgradeSpy();
    final a = await phone('Ada', Mailbox(), device: device);
    final b = await phone('Dan', Mailbox());
    final ik = (await b.mesh.signalInit()).ik;
    final tag = hex(deriveIds(ik).tag);
    Future<void> control(String step, String data, {String? from}) =>
        a.core.processOpened((
          ik: ik,
          tag: from ?? tag,
          plaintext: convert.utf8.encode(
            convert.jsonEncode({'t': 'pqUpgrade1', 'step': step, 'data': data}),
          ),
        ), false);
    await control('ready', '');
    expect(a.core.contactOf(b.id), isNull);
    await a.core.addContactFromLink(b.link);
    final peer = a.core.contactOf(b.id)!;
    connect(a.mesh, b.mesh);
    await waitFor(() => a.state.neighbors.any((n) => n['card'] != null));
    await control('hint', '');
    await control('offer', b64(random(16)));
    await control('request', '!' * 24);
    await control('ready', '', from: '00');
    peer.conflict = true;
    await control('ready', '');
    peer.conflict = false;
    peer.request = 'in';
    await control('ready', '');
    peer.request = null;
    a.core.fromLora = true;
    await control('ready', '');
    a.core.fromLora = false;
    expect(device.calls, isEmpty);
    await control('ready', '');
    await control('ready', '');
    await control('request', b64(random(16)));
    expect(device.calls, ['ready', 'request']);
    expect(a.state.msgs(b.id) ?? [], isEmpty);
    expect(a.state.outbox, isEmpty);
  });
}
