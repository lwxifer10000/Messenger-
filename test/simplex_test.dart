import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/simplex/chat.dart';
import 'package:ripplo/simplex/native.dart';
import 'package:ripplo/util/byte_encoding.dart' show hex, random;

import 'core_msgs_test.dart' hide main;
import 'internet_routes_test.dart' show StableMesh;

const localPolicy = (
  id: 1,
  text: 'local test',
  providers: 'localhost',
  requiredIds: <int>[],
);

class Mailbox implements SimplexChat {
  late Mailbox other;
  final frames = <String>[];
  bool linked = false;
  @override
  bool running = false;
  @override
  String? name;
  @override
  Future<SxPolicy> prepare() async => localPolicy;
  @override
  Future<void> accept(SxPolicy policy) async {}
  @override
  Future<void> create(String alias) async {
    name = alias;
  }

  @override
  Future<void> start() async {
    running = true;
  }

  @override
  Future<void> stop() async {
    running = false;
  }

  @override
  Future<bool> changed() async => true;
  @override
  Future<({int connection, String link})> invite() async =>
      (connection: 1, link: 'simplex:/invitation#test');
  @override
  Future<int> join(String link) async {
    other.linked = linked = true;
    return 1;
  }

  @override
  Future<List<SxContact>> contacts() async => [
    if (linked)
      (id: 3, connection: 1, latest: frames.length, name: '', unread: 0),
  ];
  @override
  Future<({int cursor, List<String> frames})> packets(
    int id,
    int after,
  ) async => (
    cursor: frames.length,
    frames: [for (final f in frames.skip(after)) f.substring(3)],
  );
  @override
  Future<void> send(int id, String text) async {
    if (!running || id != 3 || !text.startsWith('M1.')) {
      throw StateError('bad packet');
    }
    other.frames.add(text);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// Native integration uses a private loopback broker exclusively.
class LocalEngine extends SimplexChat {
  LocalEngine(this.native, this.smp) : super(native);
  final NativeSimplex native;
  final String smp;
  bool configured = false;
  @override
  Future<SxPolicy> prepare() async {
    await super.prepare();
    return localPolicy;
  }

  @override
  Future<void> start() async {
    await super.start();
    if (configured) return;
    final groups =
        (await native.command('/_servers 1'))['result']['userServers'] as List;
    for (final group in groups) {
      for (final server in group['smpServers']) {
        server['enabled'] = false;
      }
    }
    groups.singleWhere((g) => g['operator'] == null)['smpServers'] = [
      {
        'server': smp,
        'preset': false,
        'enabled': true,
        'roles': {},
        'deleted': false,
      },
    ];
    final setup = await native.command('/_servers 1 ${jsonEncode(groups)}');
    if (setup['result']?['type'] != 'cmdOk') {
      throw StateError('Server setup failed');
    }
    configured = true;
  }
}

void path(User u, String name, int gen) =>
    u.mesh.emit('networkRoute', {'kind': name, 'generation': gen});
Future<User> phone(String name, SimplexChat client) async {
  final mesh = StableMesh();
  final core = Core(
    mesh: mesh,
    raw: MemoryRawStore(),
    timing: {...timing, 'smpPoll': 120, 'localAck': 500, 'resend': 1200},
    mobileFactory: () async => client,
    notifier: (_) {},
  );
  await core.init();
  addTearDown(core.close);
  await core.createProfile(name);
  final u = User(mesh, core, core.state.profile!.ripploId, core.myInviteLink());
  path(u, 'mobile', 1);
  return u;
}

Future<(User, User)> pair(SimplexChat one, SimplexChat two) async {
  final a = await phone('Ana', one);
  final b = await phone('Ion', two);
  await a.core.addContactFromLink(b.link);
  await unlock(a, b);
  connect(a.mesh, b.mesh);
  await waitFor(() => a.state.neighbors.any((n) => n['card'] != null));
  expect(one.running || two.running, false);
  final both = [a, b]..sort((x, y) => x.id.compareTo(y.id));
  for (final u in both) {
    await u.core.mobile.enable(await u.core.mobile.policy());
  }
  await waitFor(
    () => a.core.mobile.available(b.id) && b.core.mobile.available(a.id),
    18000,
  );
  return (a, b);
}

Future<void> offline(SimplexChat one, SimplexChat two) async {
  final (a, b) = await pair(one, two);
  final local = await a.core.sendText(b.id, 'aproape');
  await waitFor(() => local.status == 'delivered');
  if (two is Mailbox) expect(two.frames, isEmpty);
  a.mesh.offline = b.mesh.offline = true;
  path(b, 'none', 2);
  await waitFor(() => !two.running);
  final msg = await a.core.sendText(b.id, 'Fără Wi-Fi 👋');
  await waitFor(() => msg['smpAt'] != null);
  await waitFor(() => msg.awaitingRelay);
  expect(msg.status, isNot('delivered'));
  expect(a.state.outbox.containsKey(msg.id), true);
  if (one is LocalEngine) {
    await waitForNativeSend(one);
  }
  path(a, 'none', 2);
  await waitFor(() => !one.running);
  path(b, 'mobile', 3);
  await waitFor(() => b.state.msgs(a.id)?.any((m) => m.text == msg.text));
  expect(msg.status, isNot('delivered'));
  path(a, 'mobile', 3);
  await waitFor(() => msg.status == 'delivered');
  expect(a.state.outbox.containsKey(msg.id), false);
  expect(b.state.msgs(a.id)!.where((m) => m.text == msg.text), hasLength(1));
  expect(
    b.state.msgs(a.id)!.where((m) => m.text?.startsWith('M1.') == true),
    isEmpty,
  );
}

Future<void> waitForNativeSend(LocalEngine engine) async {
  final id = (await engine.contacts()).single.id;
  for (int n = 0; n < 100; n++) {
    if ((await engine.history(
      id,
    )).any((m) => m.mine && m.status == 'sndSent')) {
      return;
    }
    await pause(120);
  }
  fail('No SMP send confirmation');
}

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
    if (cmd == '/_connect 7 incognito=on') {
      return ok('invitation', {
        'connLinkInvitation': {'connFullLink': invitation},
      });
    }
    if (cmd == '/_connect 7 incognito=on $invitation') {
      return ok('sentConfirmation', {
        'connection': {'pccConnId': 42},
      });
    }
    return {
      'error': {'type': 'error'},
    };
  }
}

void main() {
  late _Local local;
  late SimplexChat client;
  setUp(() {
    local = _Local();
    client = SimplexChat(local);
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
    expect(local.calls.last, '/_connect 7 incognito=on ${_Local.invitation}');
  });
  test('message text is encoded as JSON and cannot become commands', () async {
    const body = 'Bună 👋\n/_stop "șț"';
    await client.send(5, body);
    final data = jsonDecode(local.calls.single.split(' json ').last);
    expect(data.single['msgContent']['text'], body);
    expect(local.calls.single, isNot(contains('\n')));
    await expectLater(client.send(5, 'a' * 12001), throwsA(isA<SxException>()));
    expect(local.calls.length, 1);
  });

  setUp(nodes.clear);
  test(
    'Messenger receives offline text once and confirms only after saving',
    () async {
      final a = Mailbox(), b = Mailbox();
      a.other = b;
      b.other = a;
      await offline(a, b);
    },
  );
  test(
    'Failed LAN tries LoRa before mobile, and a radio ACK stops fallback',
    () async {
      final x = Mailbox(), y = Mailbox();
      x.other = y;
      y.other = x;
      final (a, b) = await pair(x, y);
      final mesh = a.mesh as StableMesh;
      mesh.emit('neighbor', {'node': 'radio', 'medium': 'lora', 'up': true});
      await waitFor(() => a.state.neighbors.any((n) => n.lora));
      mesh.vias.clear();
      mesh.sendHook = (_) async => mesh.vias.last == 'radio' ? null : 0;
      final first = await a.core.sendText(b.id, 'prin radio');
      await waitFor(() => first.status == 'delivered');
      expect(mesh.vias, containsAllInOrder([b.mesh.node, 'radio']));
      expect(y.frames, isEmpty);
      mesh.vias.clear();
      mesh.offline = true;
      final second = await a.core.sendText(b.id, 'prin date');
      await waitFor(() => second.status == 'delivered');
      expect(mesh.vias, containsAllInOrder([b.mesh.node, 'radio']));
      expect(y.frames, hasLength(1));
    },
  );
  test('Offline outbox drains automatically on cellular recovery', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final (a, b) = await pair(x, y);
    a.mesh.offline = b.mesh.offline = true;
    path(a, 'none', 2);
    a.mesh.emit('neighbor', {'node': b.mesh.node, 'up': false});
    await waitFor(() => !x.running && a.state.neighbors.isEmpty);
    final first = await a.core.sendText(b.id, 'unu');
    final second = await a.core.sendText(b.id, 'doi');
    await waitFor(() => first.waiting && second.waiting);
    expect(y.frames, isEmpty);
    path(a, 'mobile', 3);
    await waitFor(
      () => first.status == 'delivered' && second.status == 'delivered',
    );
    expect(y.frames, hasLength(2));
    expect(
      b.state.msgs(a.id)!.map((m) => m.text),
      containsAllInOrder(['unu', 'doi']),
    );
  });
  test('Radio only and opt-out both stop transport', () async {
    final x = Mailbox(), y = Mailbox();
    x.other = y;
    y.other = x;
    final (a, b) = await pair(x, y);
    a.mesh.emit('radioOnly', {'enabled': true});
    await waitFor(() => !x.running);
    a.mesh.offline = true;
    await a.core.sendText(b.id, 'radio');
    expect(y.frames, isEmpty);
    await a.core.mobile.disable();
    a.mesh.emit('radioOnly', {'enabled': false});
    await pause(300);
    expect(x.running, false);
    expect(a.core.mobile.available(b.id), false);
  });
  final library = Platform.environment['TEST_SIMPLEX_LIB'];
  if (library != null) {
    test('Messenger through native SimpleX and private SMP', () async {
      final smp = File(
        Platform.environment['TEST_SMP_FILE']!,
      ).readAsStringSync().trim();
      if (!RegExp(r'^smp://[^@]+@127\.0\.0\.1:[0-9]+$').hasMatch(smp)) {
        throw StateError('Local SMP only');
      }
      final dir = await Directory.systemTemp.createTemp('test-mobile');
      addTearDown(() => dir.delete(recursive: true));
      Future<LocalEngine> make(String name) async => LocalEngine(
        await NativeSimplex.open(
          '${dir.path}/$name',
          hex(random(32)),
          library: library,
        ),
        smp,
      );
      await offline(await make('a'), await make('b'));
    }, timeout: const Timeout(Duration(seconds: 90)));
  }
}
