import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/mesh/dev/desktop_loopback_mesh.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'core_contacts_test.dart' as ct hide main;

const codec = JSONMethodCodec();
const channel = MethodChannel('ripplo/mesh', codec);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  Object? Function(MethodCall) handler = (_) => null;

  setUp(() {
    calls.clear();
    handler = (_) => null;
    messenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c);
      final r = handler(c);
      if (r is Exception) throw r;
      return r;
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'Meshtastic preserves unsigned radio IDs and propagates rejection',
    () async {
      final bridge = MeshBridge();
      handler = (_) => {
        'state': 'connected',
        'meshtastic': {
          'session': 'A',
          'self': 42,
          'enabled': true,
          'channels': [
            {'index': 0, 'name': '', 'primary': true},
          ],
          'nodes': {
            '4294967294': {'name': 'Alex'},
          },
          'messages': [
            {
              'channel': 0,
              'from': 4294967294,
              'to': 4294967295,
              'state': 'rx',
              'time': 1000,
              'text': 'Bună!',
            },
          ],
        },
      };
      final radio = (await bridge.loraInfo()).radio!;
      expect(radio.nodes[4294967294]!.label, 'Alex · !fffffffe');
      expect(radio.messages.single.to, 4294967295);
      expect(radio.channels.single.label, '#0');
      handler = (_) => null;
      await bridge.sendRadioText(radio.session, 0, 4294967294, 'Salut!');
      expect(calls.last.method, 'meshtasticText');
      expect(calls.last.arguments, {
        'session': 'A',
        'channel': '0',
        'to': '4294967294',
        'text': 'Salut!',
      });
      handler = (_) => PlatformException(code: 'radio_unavailable');
      await expectLater(
        bridge.sendRadioText('old', 0, 4294967295, 'Salut!'),
        throwsA(isA<MeshError>()),
      );
      expect(calls, hasLength(3));
    },
  );

  test(
    'channel changes use only the selected session and explicit options',
    () async {
      handler = (_) => {'status': 'verified'};
      expect(
        await MeshBridge().editChannel('test', 1, 'Vârf', true),
        'verified',
      );
      expect(calls.single.method, 'editChannel');
      expect(calls.single.arguments, {
        'session': 'test',
        'channel': '1',
        'name': 'Vârf',
        'stopUplink': true,
      });
      handler = (_) => <String, Object?>{};
      expect(
        await MeshBridge().editChannel('test', 1, 'Vârf', false),
        'unverified',
      );
    },
  );

  test(
    'radio archive, retries and position use distinct native commands',
    () async {
      final bridge = MeshBridge();
      handler = (_) => <String, Object?>{};
      await bridge.radioArchive();
      await bridge.radioArchive(42);
      await bridge.clearRadioArchive(42);
      await bridge.retryRadioText('s', 0, 4294967294, 4294967293);
      await bridge.sendRadioPoint('s', 2, 4294967295, 456789000, -123456000);
      expect(calls.map((c) => c.method), [
        'radioArchive',
        'radioArchive',
        'clearRadioArchive',
        'radioRetry',
        'radioPoint',
      ]);
      expect(calls[3].arguments, {
        'session': 's',
        'channel': '0',
        'to': '4294967294',
        'id': '4294967293',
      });
      expect(calls[4].arguments, {
        'session': 's',
        'channel': '2',
        'to': '4294967295',
        'lat': '456789000',
        'lon': '-123456000',
      });
    },
  );

  test(
    'radio retry is distinct from text retransmission and rejects stale tickets',
    () async {
      final bridge = MeshBridge();
      handler = (call) => {'accepted': call.arguments['ticket'] == '12'};
      expect(await bridge.retryConnection('12'), isTrue);
      expect(await bridge.retryConnection('11'), isFalse);
      handler = (_) => PlatformException(code: 'offline');
      expect(await bridge.retryConnection('10'), isFalse);
      expect(calls.map((c) => c.method), everyElement('loraRetryConnection'));
      expect(calls.first.arguments, {'ticket': '12'});
    },
  );

  test('older and malformed recovery data do not enable retries', () {
    final old = LoraStatus.fromJson({'state': 'off'});
    expect(old.health.ticket, isEmpty);
    final data = LoraStatus.fromJson({
      'selected': true,
      'recovery': {
        'ticket': false,
        'drops': -1,
        'failures': '2',
        'retryAt': 99999999999999999,
      },
    });
    expect(data.selected, isTrue);
    expect(data.health.ticket, isEmpty);
    expect(data.health.drops, 0);
    expect(data.health.failures, 0);
    expect(data.health.retryAt, 0);
  });

  test('offline map snapshot and local picker never call radio send', () async {
    final bridge = MeshBridge();
    handler = (_) => {
      'session': 'abc',
      'self': 42,
      'enabled': true,
      'nodes': {
        '123': {
          'name': 'Cabana',
          'geo': 'geo:45,25',
          'temperature': -2.5,
          'samples': [
            [1000, -100, 4.0],
          ],
        },
      },
      'channels': [],
      'messages': [],
    };
    final snapshot = await bridge.radioAtlas();
    expect(snapshot!.nodes[123]!.samples.single.rssi, -100);
    expect(snapshot.nodes[123]!.temperature, -2.5);
    expect(snapshot.nodes[123]!.geo, 'geo:45,25');
    handler = (_) => <String, Object?>{};
    expect(await bridge.radioAtlas(), isNull);
    handler = (_) => null;
    expect(await bridge.pickGeoJson(), isNull);
    handler = (_) => {'geojson': '{}'};
    expect(await bridge.pickGeoJson(), '{}');
    expect(calls.map((c) => c.method), [
      'loraAtlas',
      'loraAtlas',
      'pickGeoJson',
      'pickGeoJson',
    ]);
  });

  test('loraStatus parses', () async {
    handler = (_) => {
      'state': 'connected',
      'radio': {'id': 'a', 'name': 'Radio'},
      'link': 'tcp',
      'own': true,
      'auto': false,
      'hopLimit': 5,
      'nearby': 3,
      'surveyAt': 1700000000000,
    };
    final s = await MeshBridge().loraStatus();
    expect(s.state, 'connected');
    expect(s.radioName, 'Radio');
    expect(s.link, 'tcp');
    expect(s.own, isTrue);
    expect(s.auto, isFalse);
    expect(s.hopLimit, 5);
    expect(s.nearby, 3);
    expect(s.surveyAt, 1700000000000);
    expect(calls.single.method, 'loraStatus');
  });

  test('loraScan parses and sends nothing else', () async {
    handler = (_) => {
      'radios': [
        {'id': 'a', 'name': 'R1', 'link': 'ble'},
        {'id': 'b', 'name': 'R2', 'link': 'tcp'},
      ],
    };
    final r = await MeshBridge().loraScan();
    expect(r.map((e) => e.id), ['a', 'b']);
    expect(r[1].link, 'tcp');
  });

  test('errors fall back to off and empty', () async {
    handler = (_) => PlatformException(code: 'x');
    expect((await MeshBridge().loraStatus()).state, 'off');
    expect(await MeshBridge().loraScan(), isEmpty);
  });

  test('loraInfo parses and falls back to empty', () async {
    handler = (_) => {
      'state': 'scanning',
      'permitted': true,
      'scannedAt': 1700000000000,
      'seen': [
        {'id': 'a', 'name': 'R1', 'link': 'ble'},
      ],
      'error': 'boom',
      'tx': 3,
      'rx': 4,
    };
    final i = await MeshBridge().loraInfo();
    expect(calls.single.method, 'loraInfo');
    expect(i.state, 'scanning');
    expect(i.permitted, isTrue);
    expect(i.scannedAt, 1700000000000);
    expect(i.seen.single.name, 'R1');
    expect(i.error, 'boom');
    expect(i.tx, 3);
    expect(i.rx, 4);
    handler = (_) => PlatformException(code: 'x');
    final e = await MeshBridge().loraInfo();
    expect(e.state, 'off');
    expect(e.seen, isEmpty);
    expect(e.scannedAt, 0);
  });

  test('lora neighbor is a bridge-like relay and gets no hello', () async {
    ct.nodes.clear();
    final a = await ct.user('Alice');
    final radio = ct.FakeMesh();
    final sent = <String>[];
    a.mesh.sendAppHook = (node, payload, orig) async => sent.add(node);
    a.mesh.emit('neighbor', {
      'node': radio.node,
      'up': true,
      'medium': 'lora',
      'kbps': 1,
      'name': 'Meshtastic_ab12',
    });
    await ct.waitFor(() => a.state.neighbors.length == 1);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final n = a.state.neighbors.first;
    expect(n.bridge, isTrue);
    expect(n.lora, isTrue);
    expect(n.loraName, 'Meshtastic_ab12');
    expect(n['card'], isNull);
    expect(sent, isEmpty);
  });

  test('ack over lora marks the contact as reachable via lora', () async {
    ct.nodes.clear();
    final a = await ct.user('Alice');
    final b = await ct.user('Bob');
    await a.core.addContactFromLink(b.link);
    expect(a.contact(b.id)!.loraAt, 0);
    a.mesh.emit('loraReach', {'dest': 'ff' * 16});
    expect(a.contact(b.id)!.loraAt, 0);
    a.mesh.emit('loraReach', {'dest': a.core.nodeOf(b.id)});
    await ct.waitFor(() => a.contact(b.id)!.loraAt > 0 ? true : null);
  });

  test('commands send arguments', () async {
    final b = MeshBridge();
    await b.loraConnect('a');
    await b.loraDisconnect();
    await b.loraAuto(false);
    expect(calls.map((c) => c.method), [
      'loraConnect',
      'loraDisconnect',
      'loraAuto',
    ]);
    expect(calls[0].arguments, {'id': 'a'});
    expect(calls[2].arguments, {'enabled': false});
  });

  test('lora-only toggle round-trips on DevMesh', () async {
    final m = DevMesh.memory(DevHub());
    expect(await m.loraOnly(), isFalse);
    await m.setLoraOnly(true);
    expect(await m.loraOnly(), isTrue);
    await m.setLoraOnly(false);
    expect(await m.loraOnly(), isFalse);
  });

  test('DevMesh lora flow', () async {
    final m = DevMesh.memory(DevHub());
    final events = <Map<String, Object?>>[];
    m.on('lora', events.add);
    expect((await m.loraStatus()).state, 'off');
    final radios = await m.loraScan();
    expect(radios.single.name, 'Meshtastic_dev');
    await m.loraConnect(radios.single.id);
    var s = await m.loraStatus();
    expect(s.state, 'connected');
    expect(s.own, isTrue);
    expect(s.hopLimit, 5);
    await m.loraAuto(false);
    s = await m.loraStatus();
    expect(s.auto, isFalse);
    expect(s.state, 'connected');
    await m.loraDisconnect();
    s = await m.loraStatus();
    expect(s.state, 'off');
    expect(s.auto, isFalse);
    expect(events.length, 4);
    expect(events.first['nearby'], 1);
    expect(events[1]['state'], 'connected');
  });
}
