import 'dart:async';
import 'package:flutter/foundation.dart' show debugPrint;
import 'dart:convert';
import 'package:ripplo/mesh/mesh_packet.dart';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/simplex/chat.dart';
import 'core_msgs_test.dart' hide main;
import 'internet_routes_test.dart' show StableMesh;
import 'simplex_test.dart' hide main;

class _Storage extends MemoryRawStore {
  final failures = <String>[];
  bool block = false;
  bool denyRecovery = false;
  bool denyCleanup = false;
  bool denyDisable = false;
  int failMark = 0, marks = 0;
  bool denyOverwrite = false;
  int interrupt = 0;
  bool denyPrimary = false;
  @override
  Future<void> del(String store, String key) async {
    if (store == 'messages' && interrupt > 0) {
      interrupt--;
      throw StateError('interrupted');
    }
    if (denyCleanup &&
        store == 'kv' &&
        (key.contains('/inbox/') || key.contains('/recovery/'))) {
      throw StateError('cleanup failed');
    }
    if (denyDisable && store == 'kv' && key.startsWith('smpFallback/')) {
      throw StateError('disk');
    }
    return super.del(store, key);
  }

  bool blockReceipts = false;
  int journalFailuresLeft = 0;
  @override
  Future<void> put(
    String store,
    String key,
    Uint8List value, {
    String? idx,
  }) async {
    if (key.startsWith('smpFallback/deletedText/') && ++marks == failMark) {
      throw StateError('marker write refused');
    }
    if (denyPrimary && key.contains('/inbox/')) {
      throw StateError('read only journal');
    }
    if (denyOverwrite && key.startsWith('smpFallback/')) {
      throw StateError('write');
    }
    if (denyRecovery && store == 'kv' && key.contains('/recovery/')) {
      throw StateError('recovery unavailable');
    }
    if (journalFailuresLeft > 0 &&
        store == 'kv' &&
        (key.contains('/inbox/') || key.contains('/overflow/'))) {
      journalFailuresLeft--;
      failures.add(key);
      throw StateError('journal unavailable');
    }
    if ((store == 'messages' && block) ||
        (blockReceipts && store == 'kv' && key.startsWith('smpReceipts/'))) {
      failures.add(key);
      throw StateError('disk unavailable');
    }
    await super.put(store, key, value, idx: idx);
  }
}

class _Route extends DualMailbox {
  Completer<void>? gateAccept;
  bool accepting = false;
  @override
  Future<void> accept(SxPolicy policy) async {
    accepting = true;
    await gateAccept?.future;
    accepting = false;
  }

  bool silent = false;
  int preparations = 0;
  Completer<void>? stallPrepare;
  @override
  Future<SxPolicy> prepare() async {
    preparations++;
    final gate = stallPrepare;
    stallPrepare = null;
    if (gate != null) await gate.future;
    return super.prepare();
  }

  int onlineDelay = 0;
  Completer<void>? stallNetwork;
  bool freshInvite = false;
  @override
  Future<({int connection, String link})> invite({String? host}) async =>
      freshInvite
      ? (connection: 88, link: 'simplex:/invitation#test')
      : await super.invite(host: host);
  int snapshots = 0;
  @override
  Future<void> network(String transport, {required bool online}) async {
    await super.network(transport, online: online);
    if (online && onlineDelay > 0) await pause(onlineDelay);
    final wait = stallNetwork;
    stallNetwork = null;
    if (wait != null) await wait.future;
  }

  bool splitPages = false;
  int reads = 0;
  Completer<void>? stallContacts;

  @override
  Future<List<SxContact>> contacts() async {
    snapshots++;
    final stall = stallContacts;
    stallContacts = null;
    if (stall != null) await stall.future;
    return super.contacts();
  }

  int polls = 0;
  bool drainError = false;
  int drainErrors = 0;
  @override
  Future<bool> changed() async {
    polls++;
    if (drainError) {
      drainErrors++;
      throw const SxException('sxRequestFailed');
    }
    if (silent) return false;
    return super.changed();
  }

  bool subscribed = true;
  bool broken = false;
  int checks = 0;
  bool restore = true;
  final waiting = <String>[];
  @override
  Future<bool?> subscription(int id, int conn) async {
    checks++;
    return subscribed;
  }

  @override
  Future<void> reconnect() async {
    await super.reconnect();
    if (restore) {
      subscribed = true;
      frames.addAll(waiting);
      waiting.clear();
    }
  }

  @override
  Future<({int cursor, List<String> frames})> packets(int id, int after) async {
    if (id == 3 && splitPages) {
      reads++;
      final page = await super.packets(id, after);
      if (page.frames.isNotEmpty) {
        return (cursor: after + 1, frames: [page.frames.first]);
      }
      return page;
    }
    if (id == 3 && broken) throw const SxException('sxRequestFailed');
    return super.packets(id, after);
  }

  @override
  Future<int> send(int id, String text) async {
    if (id == 3 && !(other as _Route).subscribed) {
      (other as _Route).waiting.add(text);
      final item = submissions.length + 1;
      submissions[item] = 'sndSent';
      return item;
    }
    return super.send(id, text);
  }
}

// The in-memory DevSignal test transport prefixes JSON with a marker
// and 33 identity bytes. A receipt for the setup exchange is not a copy.
int _wireCopies(Iterable<String> frames, String id) {
  return frames.where((frame) {
    if (!frame.startsWith('M1.')) return false;
    final bytes = base64Decode(frame.substring(3));
    expect(bytes.first, 0xee);
    final body = jsonDecode(utf8.decode(bytes.sublist(34)));
    return body['t'] == 'msg' && body['id'] == id;
  }).length;
}

void main() {
  late _Route x, y;
  late User a, b;
  late _Storage disk;
  late List<Notice> alerts;
  Future<void> setup({
    bool spare = false,
    Stream<void>? activity,
    bool drainHandshake = false,
  }) async {
    nodes.clear();
    x = _Route();
    y = _Route()..activity = activity;
    x.other = y;
    y.other = x;
    disk = _Storage();
    alerts = [];
    a = await phone('A', x);
    final mesh = StableMesh();
    final engine = Core(
      mesh: mesh,
      raw: disk,
      timing: {
        ...timing,
        'smpPoll': 70,
        'smpReview': 200,
        'smpReceiptCheck': 200,
        'smpHealth': 160,
        'smpRebindGap': 150,
      },
      mobileFactory: () async => y,
      torGateway: MailboxGateway(),
      notifier: alerts.add,
    );
    await engine.init();
    addTearDown(engine.close);
    await engine.createProfile('B');
    b = User(
      mesh,
      engine,
      engine.state.profile!.ripploId,
      engine.myInviteLink(),
    );
    path(b, 'wifi', 1);
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    if (drainHandshake) {
      // Card acknowledgement can precede delivery of the setup messages.
      // Finish both local sends before measuring idle work or testing the journal.
      await waitFor(() => a.state.outbox.isEmpty && b.state.outbox.isEmpty, 8000);
    }
    alerts.clear();
    a.mesh.offline = b.mesh.offline = true;
    a.core.timing['smpReceiptCheck'] = 200;
    a.core.timing['smpRetry'] = 120000;
    x.linked = y.linked = true;
    for (final (u, peer) in [(a, b), (b, a)]) {
      final key = 'smpFallback/${u.id}/${peer.id}';
      await u.core.db.put('kv', key, {'conn': 1});
      if (spare) {
        await u.core.db.put('kv', '$key/spares', {'other.local': 2});
        await u.core.db.put('kv', '$key/2', {'conn': 2});
      }
      await u.core.mobile.enable(await u.core.mobile.policy());
      await waitFor(() => u.core.mobile.available(peer.id));
    }
  }

  test(
    'legacy name conflict requires explicit matching QR and respects failed proof',
    () async {
      await setup();
      expect(await b.core.verifyByQr(a.id, a.link), true);
      final peer = b.core.contactOf(a.id)!;
      peer.conflict = true;
      await b.core.markVerified(a.id);
      expect(peer.conflict, true);
      expect(await b.core.verifyByQr(a.id, b.link), false);
      expect(await b.core.verifyByQr(a.id, a.link), true);
      peer.conflict = true;
      peer['proofConflict'] = true;
      expect(await b.core.verifyByQr(a.id, a.link), false);
      expect(peer.conflict, true);
    },
  );
  test('cold inbox restores SMP without opening a conversation', () async {
    await setup();
    await b.core.close();
    final pending = await a.core.sendText(b.id, 'cold delivery');
    await waitFor(() => _wireCopies(y.frames, pending.id) == 1);
    await a.core.mobile.disable();
    expect(alerts, isEmpty);
    final receiver = Core(
      mesh: b.mesh,
      raw: disk,
      timing: {...timing, 'smpPoll': 70},
      mobileFactory: () async => y,
      torGateway: MailboxGateway(),
      notifier: alerts.add,
    );
    addTearDown(receiver.close);
    await receiver.init();
    b.mesh.emit('relayVisibility', {'background': true});
    path(b, 'mobile', 3);
    await waitFor(() => alerts.isNotEmpty, 8000);
    expect(await receiver.db.hasMsg('${a.id}.${pending.id}'), isTrue);
    expect(alerts.single.body, pending.text);
    await receiver.mobile.sync();
    await pause(300);
    expect(alerts, hasLength(1));
  });

  test(
    'receiver recovers a failed journal after restart with sender offline',
    () async {
      await setup();
      a.core.timing['smpReceiptCheck'] = 120000;
      b.mesh.emit('relayVisibility', {'background': true});
      disk.journalFailuresLeft = 10000;
      final m = await a.core.sendText(b.id, 'restart');
      await waitFor(() => disk.failures.length >= 2, 8000);
      await b.core.queue;
      await a.core.mobile.disable();
      await b.core.close();
      disk.journalFailuresLeft = 0;
      await b.core.init();
      await waitFor(() => alerts.length == 1, 5500);
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
      expect(alerts.single.body, m.text);
    },
  );
  for (final same in [false, true]) {
    test('verified existing peer, same name=$same', () async {
      await setup();
      expect(await b.core.verifyByQr(a.id, a.link), true);
      final original = b.core.contactOf(a.id)!;
      final c = await phone(same ? original.name : 'Other', DualMailbox());
      await b.core.addContactFromLink(c.link);
      await pause(250);
      if (same) {
        expect(original.conflict, true);
        expect(await b.core.verifyByQr(a.id, c.link), false);
        await b.core.markVerified(a.id);
        expect(original.conflict, true);
      }
      await b.core.deleteContact(c.id);
      final verified = await b.core.verifyByQr(a.id, a.link);
      await b.core.mobile.sync();
      final fromB = await codeOf(b.core.sendText(a.id, 'reply'));
      final m = await a.core.sendText(b.id, 'first');
      await pause(2600);
      final saved = await b.core.db.hasMsg('${a.id}.${m.id}');
      await b.core.close();
      await b.core.init();
      expect(verified, true);
      expect(b.core.contactOf(a.id)?.identityVerified, true);
      expect(fromB, isNull);
      expect(saved, true);
    });
  }

  test('lost receipt does not resurrect deleted text on peer repair', () async {
    await setup();
    a.core.timing['smpReceiptCheck'] = 1300;
    b.mesh.emit('relayVisibility', {'background': true});
    y.hold = true;
    final m = await a.core.sendText(b.id, 'held');
    await waitFor(() => alerts.length == 1 && y.submissions.isNotEmpty, 6000);
    await b.core.queue;
    await b.core.deleteChat(a.id);
    y.hold = false;
    await waitFor(() => m.status == 'delivered', 15000);
    expect(await b.core.db.hasMsg('${a.id}.${m.id}'), false);
    expect(alerts, hasLength(1));
    await a.core.sendText(b.id, 'new');
    await waitFor(() => alerts.length == 2, 6000);
    expect(alerts.last.body, 'new');
  });
  test('malformed unrelated journal cannot block deletion', () async {
    await setup();
    final m = await a.core.sendText(b.id, 'private');
    await waitFor(() => m.status == 'delivered', 8000);
    final key =
        'smpFallback/${b.id}/${a.id}/inbox/0123456789abcdef0123456789abcdef';
    await b.core.db.put('kv', key, {'data': '!'});
    await b.core.deleteChat(a.id);
    expect(await b.core.db.has('kv', key), true);
    expect(await b.core.db.hasMsg('${a.id}.${m.id}'), false);
  });
  test(
    'message store survives restart when all journals refuse writes',
    () async {
      await setup();
      disk.journalFailuresLeft = 10000;
      disk.denyRecovery = true;
      b.mesh.emit('relayVisibility', {'background': true});
      final m = await a.core.sendText(b.id, 'durable');
      await waitFor(() => m.status == 'delivered', 8000);
      await a.core.mobile.disable();
      await b.core.close();
      await b.core.init();
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
      expect(alerts, hasLength(1));
    },
  );
  for (final mode in ['primary', 'recovery', 'duplicate']) {
    test('deletion survives failed cleanup or redelivery ($mode)', () async {
      await setup();
      a.core.timing['smpReceiptCheck'] = 120000;
      b.mesh.emit('relayVisibility', {'background': true});
      disk.denyCleanup = mode != 'duplicate';
      disk.journalFailuresLeft = mode == 'primary' ? 0 : 2;
      final m = await a.core.sendText(b.id, 'held');
      final id = '${a.id}.${m.id}';
      if (mode == 'duplicate') {
        await waitFor(() => disk.failures.length >= 2, 8000);
        await b.core.queue;
        y.frames.add(y.frames.last);
        await b.core.mobile.sync();
      }
      await waitFor(() => m.status == 'delivered', 8000);
      await b.core.queue;
      expect(await b.core.db.hasMsg(id), true);
      if (mode == 'duplicate') {
        expect(
          await b.core.db.has(
            'kv',
            'smpFallback/${b.id}/${a.id}/recovery/${m.id}',
          ),
          false,
        );
      }
      await a.core.mobile.disable();
      await b.core.deleteChat(a.id);
      await b.core.close();
      disk.denyCleanup = false;
      await b.core.init();
      await pause(2200);
      expect(await b.core.db.hasMsg(id), false);
      expect(alerts, hasLength(1));
    });
  }
  for (final count in [128, 129]) {
    test('reverse direction receipt at $count', () async {
      await setup();
      a.core.timing['smpReceiptCheck'] = 120000;
      b.core.timing['smpReceiptCheck'] = 120000;
      b.mesh.emit('relayVisibility', {'background': true});
      disk.journalFailuresLeft = 100000;
      for (int i = 0; i < count; i++) {
        await a.core.sendText(b.id, 'held-$i');
      }
      await waitFor(() => disk.failures.toSet().length == count, 45000);
      await b.core.queue;
      final extra = await a.core.sendText(b.id, 'overflow');
      await waitFor(
        () => b.state.msgs(a.id)?.any((m) => m.text == 'overflow') == true,
        8000,
      );
      expect(await b.core.db.hasMsg('${a.id}.${extra.id}'), true);
      final msg = await b.core.sendText(a.id, 'reverse');
      await waitFor(
        () => a.state.msgs(b.id)?.any((m) => m.text == 'reverse') == true,
        8000,
      );
      final exists = await a.core.db.hasMsg('${b.id}.${msg.id}');
      await waitFor(() => msg.status == 'delivered', 8000);
      final initial = msg.status;
      disk.journalFailuresLeft = 0;

      expect(exists, true);
      expect(initial, 'delivered');
    }, timeout: const Timeout(Duration(seconds: 95)));
  }
  for (final count in [1, 34]) {
    test('storage backlog $count', () async {
      await setup();
      a.core.timing['smpReceiptCheck'] = 120000;
      b.mesh.emit('relayVisibility', {'background': true});
      disk.journalFailuresLeft = 10000;
      final ids = <String>[];
      for (int i = 0; i < count; i++) {
        final m = await a.core.sendText(b.id, 'delayed-$i');
        ids.add('${a.id}.${m.id}');
      }
      await waitFor(() => disk.failures.toSet().length >= count, 30000);
      await b.core.queue;
      await a.core.mobile.disable();
      final peer = b.core.contactOf(a.id)!;
      if (count == 1) peer.conflict = true;
      disk.journalFailuresLeft = 0;
      if (count == 1) {
        await pause(2000);
        expect(await b.core.db.hasMsg(ids.first), false);
        peer.conflict = false;
        await b.core.mobile.sync();
      }
      await pause(9500);
      int saved = 0;
      for (final id in ids) {
        if (await b.core.db.hasMsg(id)) saved++;
      }
      expect(saved, count);
      expect(alerts.length, count);
      expect(b.core.mobile.deliveryReport(), contains('volatileInbox=0'));
    }, timeout: const Timeout(Duration(seconds: 70)));
  }
  test(
    'idle background snapshots before and after a pending invitation',
    () async {
      final events = StreamController<void>.broadcast();
      addTearDown(events.close);
      await setup(activity: events.stream, drainHandshake: true);
      b.core.timing.addAll(defaultTiming);
      b.mesh.emit('relayVisibility', {'background': true});
      await pause(900);
      final n = y.snapshots;
      await pause(17000);
      final idle = y.snapshots - n;
      y.freshInvite = true;
      await b.core.mobile.createInvite();
      await b.core.mobile.sync();
      await pause(900);
      final m = y.snapshots;
      await pause(17000);
      final pending = y.snapshots - m;
      expect(idle, greaterThan(0));
      expect(pending, greaterThan(0));
      expect(pending, lessThanOrEqualTo(idle + 1));
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );
  test('slow current route remains usable without another handover', () async {
    await setup();
    b.core.timing.addAll(defaultTiming);
    b.mesh.emit('relayVisibility', {'background': true});
    y.onlineDelay = 1700;
    final start = y.networks.length;
    path(b, 'mobile', 2);
    final m = await a.core.sendText(b.id, 'slow network hint');
    await waitFor(() => m.status == 'delivered', 6500);
    expect(y.networks.length - start, 1);
    expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
    expect(alerts.where((e) => e.body == m.text), hasLength(1));
  });
  test('bound validation oscillation', () async {
    final events = StreamController<void>.broadcast();
    addTearDown(events.close);
    await setup(activity: events.stream);
    b.core.timing.addAll(defaultTiming);
    b.mesh.emit('relayVisibility', {'background': true});
    await pause(500);
    final old = y.snapshots;
    for (var i = 0; i < 20; i++) {
      b.mesh.emit('networkRoute', {
        'kind': 'mobile',
        'generation': 10 + i,
        'validated': i.isOdd,
      });
      await pause(250);
    }
    await pause(1100);
    expect(y.snapshots - old, lessThan(9));
    expect(b.core.mobile.available(a.id), isTrue);
  });
  test('route recovery stalled stop while going offline', () async {
    await setup();
    b.core.timing.addAll(defaultTiming);
    b.mesh.emit('relayVisibility', {'background': true});
    final gate = y.stallNetwork = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    path(b, 'none', 2);
    await waitFor(() => y.stallNetwork == null);
    final m = await a.core.sendText(b.id, 'resume offline');
    await waitFor(() => y.frames.isNotEmpty);
    path(b, 'mobile', 3);
    await waitFor(() => m.status == 'delivered', 5000);
    gate.complete();
    expect(b.core.mobile.available(a.id), true);
  }, timeout: const Timeout(Duration(seconds: 45)));
  test('route recovery missing validation at boot', () async {
    await setup();
    b.core.timing.addAll(defaultTiming);
    path(b, 'none', 2);
    await waitFor(() => !y.running);
    final n = y.preparations;
    b.mesh.emit('networkRoute', {
      'kind': 'wifi',
      'generation': 3,
      'validated': false,
    });
    await pause(600);
    expect(y.preparations, n);
    expect(y.running, isFalse);
    path(b, 'wifi', 4);
    await waitFor(() => b.core.mobile.available(a.id), 5000);
  });
  test('route recovery blocked offline', () async {
    await setup();
    b.core.timing.addAll(defaultTiming);
    b.mesh.emit('relayVisibility', {'background': true});
    final gate = y.stallNetwork = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    b.mesh.emit('networkRoute', {
      'kind': 'mobile',
      'generation': 2,
      'validated': false,
    });
    await waitFor(() => y.stallNetwork == null);
    final m = await a.core.sendText(b.id, 'resume');
    await waitFor(() => y.frames.isNotEmpty);
    final sw = Stopwatch()..start();
    path(b, 'mobile', 3);
    await waitFor(() => m.status == 'delivered', 20000);
    expect(sw.elapsedMilliseconds, lessThan(5000));
    expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
    gate.complete();
  });
  test('audit126 double write failure restart', () async {
    await setup();
    disk.denyDisable = disk.denyOverwrite = true;
    await expectLater(b.core.mobile.disable(), throwsStateError);
    expect(y.running, false);
    disk.denyDisable = disk.denyOverwrite = false;
    await b.core.close();
    await b.core.init();
    await pause(500);
    debugPrint(
      'audit126 enabled=${b.core.mobile.enabled} running=${y.running}',
    );
    expect(b.core.mobile.enabled, false);
    await b.core.mobile.enable(await b.core.mobile.policy());
    expect(b.core.mobile.enabled, true);
    await b.core.close();
    await b.core.init();
    expect(b.core.mobile.enabled, true);
  });
  test('audit126 unvalidated bursts', () async {
    final events = StreamController<void>.broadcast();
    addTearDown(events.close);
    await setup(activity: events.stream);
    b.core.timing.addAll(defaultTiming);
    b.mesh.emit('relayVisibility', {'background': true});
    await pause(500);
    final old = y.networks.length;
    for (var i = 0; i < 20; i++) {
      b.mesh.emit('networkRoute', {
        'kind': i.isEven ? 'wifi' : 'mobile',
        'generation': i + 10,
        'validated': false,
      });
      await pause(250);
    }
    final calls = y.networks.length - old;
    debugPrint('audit126 unvalidated network calls=$calls');
    path(b, 'mobile', 32);
    await waitFor(() => b.core.mobile.available(a.id), 6000);
    expect(calls, lessThan(9));
  });
  test('audit126 offline bursts', () async {
    final events = StreamController<void>.broadcast();
    addTearDown(events.close);
    await setup(activity: events.stream);
    b.core.timing.addAll(defaultTiming);
    b.mesh.emit('relayVisibility', {'background': true});
    await pause(400);
    final old = y.snapshots;
    for (var i = 0; i < 20; i++) {
      path(b, i.isEven ? 'none' : 'wifi', i + 3);
      await pause(250);
    }
    await pause(1100);
    debugPrint('audit126 offline snapshots=${y.snapshots - old}');
    expect(y.snapshots - old, lessThan(9));
  });
  test('audit125 disable storage failure', () async {
    await setup();
    disk.denyDisable = true;
    await expectLater(b.core.mobile.disable(), throwsStateError);
    await pause(500);
    expect(b.core.mobile.enabled, false);
    expect(y.running, false);
    expect(await b.core.db.get('kv', 'smpFallback/${b.id}'), false);
    disk.denyDisable = false;
    await b.core.mobile.disable();
    expect(y.running, false);
  });
  test('disable during enable', () async {
    await setup();
    final policy = await b.core.mobile.policy();
    await b.core.mobile.disable();
    y.gateAccept = Completer<void>();
    final enable = b.core.mobile.enable(policy);
    await waitFor(() => y.accepting);
    await b.core.mobile.disable();
    expect(b.core.mobile.enabled, false);
    y.gateAccept!.complete();
    await enable;

    expect(b.core.mobile.enabled, false);
    expect(y.running, false);
    expect(await b.core.db.get('kv', 'smpFallback/${b.id}'), isNull);
  });
  for (final churn in [false, true]) {
    test('failed receipt route churn=$churn', () async {
      final events = StreamController<void>.broadcast();
      addTearDown(events.close);
      await setup(activity: events.stream);
      b.core.timing.addAll(defaultTiming);
      a.core.timing.addAll(defaultTiming);
      a.core.timing['smpReceiptCheck'] = 120000;
      y.failUpload = true;
      final m = await a.core.sendText(b.id, 'churn');
      await waitFor(() => y.submissions.containsValue('sndError'), 6000);
      b.mesh.emit('relayVisibility', {'background': true});
      final baseline = y.submissions.length;
      final sn = y.snapshots;
      for (var i = 0; i < 20; i++) {
        if (churn) path(b, i.isEven ? 'mobile' : 'wifi', i + 2);
        await pause(250);
      }
      expect(y.submissions.length - baseline, lessThan(8));
      expect(y.snapshots - sn, lessThan(9));
      debugPrint(
        'churn=$churn uploads=${y.submissions.length - baseline} snapshots=${y.snapshots - sn}',
      );
      expect(m.status, isNot('delivered'));
      expect(b.state.msgs(a.id)!.where((v) => v.text == m.text), hasLength(1));
      y.failUpload = false;
      path(b, 'mobile', 30);
      await waitFor(() => m.status == 'delivered', 10000);
    });
  }
  test('disable returns while a single native prepare is pending', () async {
    await setup();
    b.core.timing['smpSnapshot'] = 200;
    b.core.timing['smpHandoff'] = 200;
    final gate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final baseline = y.preparations;
    y.stallPrepare = gate;
    y.running = false;
    path(b, 'mobile', 2);
    await waitFor(() => y.stallPrepare == null, 5000);

    path(b, 'wifi', 3);
    await a.core.sendText(b.id, 'cold');
    await waitFor(() => y.frames.isNotEmpty);
    await waitFor(() => b.core.mobile.failed, 3000);

    expect(y.preparations, baseline + 1);
    bool finished = false;
    final f = b.core.mobile.disable().then((_) {
      finished = true;
    });
    await pause(1800);
    expect(finished, true);
    expect(b.core.mobile.enabled, false);
    gate.complete();
    await f.timeout(const Duration(seconds: 3));
  });
  test('receiver retry drain', () async {
    final events = StreamController<void>.broadcast();
    addTearDown(events.close);
    await setup(activity: events.stream);
    b.core.timing.addAll(defaultTiming);
    a.core.timing.addAll(defaultTiming);
    a.core.timing['smpReceiptCheck'] = 120000;
    b.mesh.emit('relayVisibility', {'background': true});
    await pause(600);

    b.mesh.emit('relayVisibility', {'background': false, 'awayMs': 12900});
    y.failUpload = true;
    final m = await a.core.sendText(b.id, 'held receipt');
    await waitFor(() => y.submissions.containsValue('sndError'), 6000);
    b.mesh.emit('relayVisibility', {'background': true});

    await pause(12900);
    expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
    expect(m.status, isNot('delivered'));
    final middle = y.snapshots;

    await pause(12900);
    expect(y.snapshots - middle, lessThan(3));
    y.failUpload = false;
    await waitFor(() => m.status == 'delivered', 48000);
    expect(b.state.msgs(a.id)!.where((v) => v.text == m.text), hasLength(1));
  }, timeout: const Timeout(Duration(minutes: 2)));
  test(
    'cold prepare times out without a second native start and recovers',
    () async {
      await setup();
      b.core.timing['smpSnapshot'] = 200;
      b.core.timing['smpHandoff'] = 200;
      final gate = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      final baseline = y.preparations;
      y.stallPrepare = gate;
      y.running = false;
      path(b, 'mobile', 2);
      await waitFor(() => y.stallPrepare == null, 5000);
      final n = y.networks.length;
      path(b, 'wifi', 3);
      final m = await a.core.sendText(b.id, 'cold');
      await waitFor(() => y.frames.isNotEmpty);
      await waitFor(() => b.core.mobile.failed, 3000);
      expect(y.preparations, baseline + 1);
      expect(y.networks.length, n);
      gate.complete();
      // Tor recovery includes the jittered proxy retry and route rebind.
      await waitFor(() => m.status == 'delivered', 18000);
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
    },
  );
  test('uploaded message backs off between receipt checks', () async {
    final events = StreamController<void>.broadcast();
    addTearDown(events.close);
    await setup(activity: events.stream);
    b.core.timing.addAll(defaultTiming);
    b.mesh.emit('relayVisibility', {'background': true});
    await pause(600);

    y.hold = true;
    final m = await b.core.sendText(a.id, 'held');
    await waitFor(() => (m['smpItems'] as Map?)?[a.id] == 0, 12000);
    final start = y.snapshots;
    await pause(12900);
    expect(y.snapshots - start, lessThan(6));
    expect(m.status, isNot('delivered'));
  }, timeout: const Timeout(Duration(minutes: 1)));
  test('network timeout releases a newer route before late response', () async {
    await setup();
    final block = Completer<void>();
    addTearDown(() {
      if (!block.isCompleted) block.complete();
    });
    b.core.timing['smpSnapshot'] = 200;
    b.core.timing['smpHandoff'] = 200;
    y.stallNetwork = block;
    path(b, 'mobile', 2);
    await waitFor(() => y.stallNetwork == null);
    final count = y.networks.length;
    path(b, 'wifi', 3);
    final m = await a.core.sendText(b.id, 'handover');
    await waitFor(() => y.frames.isNotEmpty);
    await waitFor(() => m.status == 'delivered', 5000);
    expect(y.networks.length, greaterThan(count));
    block.complete();
    await pause(150);
    expect(alerts.where((e) => e.body == m.text), hasLength(1));
    expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
  });
  test('idle background native listener snapshot count', () async {
    final events = StreamController<void>.broadcast();
    addTearDown(events.close);
    await setup(activity: events.stream, drainHandshake: true);
    b.core.timing.addAll(defaultTiming);
    b.mesh.emit('relayVisibility', {'background': true});
    await pause(600);
    final before = y.snapshots;
    await pause(12900);
    expect(y.snapshots - before, 1);
  });
  test(
    'suspended SMP inbox requests local copy despite validated wifi',
    () async {
      await setup();
      y.subscribed = false;
      y.restore = false;
      final m = await a.core.sendText(b.id, 'held');
      await waitFor(() => y.waiting.isNotEmpty);
      a.mesh.offline = b.mesh.offline = false;
      connect(a.mesh, b.mesh);
      await waitFor(() => m.status == 'delivered', 12000);
      expect(b.core.mobile.offline, false);
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
      expect(await a.core.db.isQueued(m.id), false);
      y.subscribed = true;
      y.frames.addAll(y.waiting);
      await b.core.mobile.sync();
      await pause(500);
      expect(
        b.state.msgs(a.id)!.where((row) => row.text == m.text),
        hasLength(1),
      );
      expect(alerts.where((e) => e.body == m.text), hasLength(1));
    },
  );

  test('failed event worker is replaced and opt-out cancels it', () async {
    final events = StreamController<void>.broadcast();
    addTearDown(events.close);
    await setup(activity: events.stream);
    expect(events.hasListener, true);
    events.addError(StateError('worker failure'));
    await waitFor(() => !events.hasListener);
    path(b, 'mobile', 5);
    await waitFor(() => events.hasListener, 6500);
    await b.core.mobile.disable();
    expect(events.hasListener, false);
  });

  test('paused and manual messages allow idle polling', () async {
    await setup();
    y.silent = true;
    final s = b.state;
    for (final flag in [
      'retryPaused',
      'manualRetryOnly',
      'attachmentMissing',
    ]) {
      s.outbox[flag] = Msg(
        s.map({
          'from': 'me',
          'chatId': a.id,
          'id': flag,
          'ts': 1,
          'status': 'out_of_range',
          flag: true,
          'text': 'test',
          'undelivered': [a.id],
        }),
      );
    }
    await waitFor(() => y.polls >= 12, 6000);
    final start = y.polls;
    await pause(1500);
    expect(y.polls - start, lessThan(4));
  });

  test('audit151 repeated synthetic idle exits', () async {
    final events = StreamController<void>.broadcast();
    addTearDown(events.close);
    await setup(activity: events.stream);
    await waitFor(() => b.core.mobile.subscribed == 1);
    b.core.timing.addAll(defaultTiming);
    a.core.timing.addAll(defaultTiming);
    b.mesh.emit('relayVisibility', {'background': true});
    await pause(500);
    final old = y.snapshots;
    final conn = y.reconnects;
    final times = <int>[];
    for (int i = 0; i < 20; i++) {
      final base = y.frames.length;
      final m = await a.core.sendText(b.id, 'synthetic-$i');
      await waitFor(() => y.frames.length > base);
      final clock = Stopwatch()..start();
      for (int j = 0; j < 20; j++) {
        b.mesh.emit('relayIdleExit', {});
      }
      await waitFor(() => m.status == 'delivered', 5000);
      times.add(clock.elapsedMilliseconds);
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
      await pause(150);
    }
    await pause(2000);
    final notifications = alerts
        .where((e) => e.body.startsWith('synthetic-'))
        .toList();
    final rows = (await b.core.db.msgs(a.id))
        .where((r) => r['text']?.toString().startsWith('synthetic-') == true)
        .toList();
    expect(y.snapshots - old, lessThan(60));
    expect(y.reconnects, conn);
    expect(rows.map((r) => r['text']).toSet(), hasLength(20));
    expect(rows, hasLength(20));
    expect(notifications, hasLength(20));
  }, timeout: const Timeout(Duration(seconds: 120)));
  test('Doze exit recovers silent inbox while still in background', () async {
    final events = StreamController<void>.broadcast();
    addTearDown(events.close);
    await setup(activity: events.stream);
    await waitFor(() => b.core.mobile.subscribed == 1);
    b.core.timing['smpBackground'] = 30000;
    a.core.timing['smpReceiptCheck'] = 60000;
    b.mesh.emit('relayVisibility', {'background': true});
    await pause(350);
    final before = y.reconnects;
    final m = await a.core.sendText(b.id, 'maintenance window');
    await waitFor(() => y.frames.isNotEmpty);
    await pause(150);
    expect(await b.core.db.hasMsg('${a.id}.${m.id}'), false);
    b.mesh.emit('relayIdleExit', {});
    await waitFor(() => m.status == 'delivered', 2000);
    expect(b.core.mobile.deliveryReport(), contains('background=true'));
    expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
    expect(y.reconnects, before);
    expect(alerts.where((e) => e.body == m.text), hasLength(1));
  });

  test('healthy resume reads the inbox without global SMP reconnect', () async {
    final events = StreamController<void>.broadcast();
    addTearDown(events.close);
    await setup(activity: events.stream);
    await waitFor(() => b.core.mobile.subscribed == 1);
    b.mesh.emit('relayVisibility', {'background': true});
    await pause(250);
    final before = y.reconnects;
    final m = await a.core.sendText(b.id, 'resume');
    await waitFor(() => y.frames.isNotEmpty);
    b.mesh.emit('relayVisibility', {'background': false, 'awayMs': 30000});
    await waitFor(() => m.status == 'delivered', 2000);
    expect(y.reconnects, before);
    path(b, 'mobile', 3);
    await waitFor(() => y.reconnects > before, 2000);
  });

  test('one background event drains successive inbox pages fairly', () async {
    final events = StreamController<void>.broadcast();
    addTearDown(events.close);
    await setup(activity: events.stream);
    b.core.timing['smpBackground'] = 4000;
    a.core.timing['smpReceiptCheck'] = 60000;
    b.mesh.emit('relayVisibility', {'background': true});
    await pause(200);
    y.splitPages = true;
    final messages = [
      for (var i = 0; i < 4; i++) await a.core.sendText(b.id, 'page-$i'),
    ];
    await waitFor(() => y.frames.length >= 4, 3000);
    events.add(null);
    await waitFor(() => messages.every((m) => m.status == 'delivered'), 2400);
    expect(
      b.state
          .msgs(a.id)!
          .where((m) => m.text?.startsWith('page-') == true)
          .map((m) => m.text),
      ['page-0', 'page-1', 'page-2', 'page-3'],
    );
    expect(y.reads, 4);
  });

  test('stalled contact snapshot cannot freeze background inbox', () async {
    final events = StreamController<void>.broadcast();
    addTearDown(events.close);
    await setup(activity: events.stream);
    b.core.timing['smpBackground'] = 120;
    b.core.timing['smpSnapshot'] = 200;
    b.mesh.emit('relayVisibility', {'background': true});
    await pause(100);
    final stall = Completer<void>();
    addTearDown(() {
      if (!stall.isCompleted) stall.complete();
    });
    y.stallContacts = stall;
    events.add(null);
    await waitFor(() => y.stallContacts == null);
    final m = await a.core.sendText(b.id, 'late snapshot');
    await waitFor(() => y.frames.isNotEmpty);
    events.add(null);
    // Tor backoff alone is 3 to 3.75 seconds after a snapshot timeout.
    await waitFor(() => m.status == 'delivered', 9000);
    stall.complete();
    await pause(300);
    expect(alerts.where((e) => e.body == m.text), hasLength(1));
    expect(await b.core.db.hasMsg('${a.id}.${m.id}'), isTrue);
  });

  test(
    'background unvalidated path idles until Android validates it',
    () async {
      await setup();
      b.core.timing['smpBackground'] = 100;
      b.mesh.emit('relayVisibility', {'background': true});
      b.mesh.emit('networkRoute', {
        'kind': 'mobile',
        'generation': 2,
        'validated': false,
      });
      await waitFor(() => y.networks.last == 'cellular/false');
      await pause(150);
      final polls = y.polls;
      final m = await a.core.sendText(b.id, 'after validation');
      await waitFor(() => y.frames.isNotEmpty);
      await pause(700);
      expect(y.polls, polls);
      expect(m.status, isNot('delivered'));
      b.mesh.emit('networkRoute', {
        'kind': 'mobile',
        'generation': 3,
        'validated': true,
      });
      await waitFor(() => m.status == 'delivered', 2200);
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
      expect(alerts.where((e) => e.body == m.text), hasLength(1));
    },
  );

  for (final background in [true, false]) {
    test('audit128 unvalidated handovers, background=$background', () async {
      await setup();
      b.mesh.emit('relayVisibility', {'background': background});
      void route(int generation, bool validated) {
        b.mesh.emit('networkRoute', {
          'kind': generation.isOdd ? 'wifi' : 'mobile',
          'generation': generation,
          'validated': validated,
        });
      }

      route(2, false);
      await waitFor(() => y.networks.last == 'cellular/false');
      await pause(150);
      final before = y.polls;
      for (var i = 3; i < 23; i++) {
        route(i, false);
        b.mesh.emit('relayIdleExit', {});
        await pause(60);
      }
      final extra = y.polls - before;
      final m = await a.core.sendText(b.id, 'restored route');
      await waitFor(() => y.frames.isNotEmpty);
      expect(m.status, isNot('delivered'));
      route(24, true);
      await waitFor(() => m.status == 'delivered', 5000);
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), isTrue);
      expect(alerts.where((e) => e.body == m.text), hasLength(1));
      expect(extra, 0);
    });
  }

  test('quiet polling backs off but a network change wakes it', () async {
    await setup();
    y.silent = true;
    final start = y.polls;
    await waitFor(() => y.polls >= start + 9);
    final quiet = y.polls;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(y.polls - quiet, lessThan(3));
    path(b, 'mobile', 2);
    await waitFor(() => y.polls >= quiet + 4, 2000);
  });

  for (final broken in [false, true]) {
    test(
      'inbox without event worker recovers when drain is ${broken ? "failing" : "silent"}',
      () async {
        await setup();
        b.core.timing['smpReview'] = 60000;
        a.core.timing['smpReceiptCheck'] = 60000;
        y.silent = true;
        y.drainError = broken;
        await pause(250);
        final m = await a.core.sendText(b.id, 'missed wakeup');
        await waitFor(() => y.frames.isNotEmpty);
        await waitFor(() => m.status == 'delivered', 4500);
        expect(await b.core.db.hasMsg('${a.id}.${m.id}'), isTrue);
        expect(alerts.where((e) => e.body == m.text), hasLength(1));
        expect(
          b.state.msgs(a.id)!.where((e) => e.text == m.text),
          hasLength(1),
        );
        if (broken) {
          expect(y.drainErrors, inInclusiveRange(1, 4));
        }
      },
    );
  }

  test(
    'background receiver survives worker stream error and failed drain',
    () async {
      final events = StreamController<void>.broadcast();
      addTearDown(events.close);
      await setup(activity: events.stream);
      expect(events.hasListener, isTrue);
      a.core.timing['smpReceiptCheck'] = 60000;
      b.core.timing['smpReview'] = 60000;
      b.core.timing['smpBackground'] = 200;
      b.mesh.emit('relayVisibility', {'background': true});
      y.drainError = true;
      events.addError(StateError('synthetic worker failure'));
      await waitFor(() => !events.hasListener && y.drainErrors > 0, 1700);
      await pause(250);
      final m = await a.core.sendText(b.id, 'background recovery');
      await waitFor(() => m.status == 'delivered', 5500);
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), isTrue);
      expect(alerts.where((e) => e.body == m.text), hasLength(1));
      expect(y.drainErrors, inInclusiveRange(1, 4));
      final report = b.core.mobile.deliveryReport();
      expect(report, contains('wakeErrors=${y.drainErrors + 1}'));
      expect(report, isNot(contains('synthetic worker failure')));
      await b.core.mobile.disable();
      final count = y.drainErrors;
      await pause(500);
      expect(y.drainErrors, count);
    },
  );

  test(
    'ready contact but stalled receiver resubscribes without a network event',
    () async {
      await setup();
      y.subscribed = false;
      b.mesh.emit('relayVisibility', {'background': true});
      b.core.timing['smpBackground'] = 140;
      final m = await a.core.sendText(b.id, 'inbox wake');
      await waitFor(() => y.waiting.isNotEmpty);
      expect(m.status, isNot('delivered'));
      await waitFor(() => m.status == 'delivered', 4600);
      expect(y.reconnects, 1);
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
      expect(alerts.where((e) => e.body == m.text), hasLength(1));
    },
  );

  test('an unreadable primary inbox cannot starve the second lane', () async {
    await setup(spare: true);
    y.broken = true;
    y.frames.add('M1.AA==');
    x.reject = true;
    final m = await a.core.sendText(b.id, 'other lane');
    await waitFor(() => y.spare.isNotEmpty);
    await waitFor(() => m.status == 'delivered', 3900);
    expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
    expect(b.state.msgs(a.id)!.where((e) => e.text == m.text), hasLength(1));
  });

  test(
    'upload accepted but original never saved is repaired only on a peer response',
    () async {
      await setup();
      x.hold = true;
      final m = await a.core.sendText(b.id, 'missing original');
      await waitFor(() => x.submissions.isNotEmpty);
      x.hold = false;
      expect(m.status, isNot('delivered'));
      await waitFor(() => m.status == 'delivered', 6500);
      expect(b.state.msgs(a.id)!.where((e) => e.text == m.text), hasLength(1));
      expect(alerts.where((e) => e.body == m.text), hasLength(1));
      expect(await a.core.db.pendingMessages(), isEmpty);
    },
  );

  test(
    'write failure after opening retries locally without receipt or a second wire copy',
    () async {
      await setup();
      a.core.timing['smpReceiptCheck'] = 60000;
      disk.block = true;
      final m = await a.core.sendText(b.id, 'durable inbox');
      await waitFor(() => disk.failures.contains('${a.id}.${m.id}'));
      expect(m.status, isNot('delivered'));
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), false);
      expect(alerts.where((e) => e.body == m.text), isEmpty);
      disk.block = false;
      await waitFor(() => m.status == 'delivered', 5000);
      expect(_wireCopies(y.frames, m.id), 1);
      expect(alerts.where((e) => e.body == m.text), hasLength(1));
      expect(b.state.msgs(a.id)!.where((e) => e.text == m.text), hasLength(1));
    },
  );
  test('a transient first inbox write failure keeps the opened text', () async {
    await setup();
    a.core.timing['smpReceiptCheck'] = 60000;
    disk.journalFailuresLeft = 1;
    final m = await a.core.sendText(b.id, 'first write');
    final key = 'smpFallback/${b.id}/${a.id}/inbox/${m.id}';
    await waitFor(() => disk.failures.contains(key));
    await waitFor(() => m.status == 'delivered', 3500);
    expect(_wireCopies(y.frames, m.id), 1);
    expect(await b.core.db.hasMsg('${a.id}.${m.id}'), isTrue);
    expect(await b.core.db.get('kv', key), isNull);
    expect(alerts.where((e) => e.body == m.text), hasLength(1));
  });

  test(
    'audit138 receiver recovers after two write errors while sender unavailable',
    () async {
      await setup();
      a.core.timing['smpReceiptCheck'] = 60000;
      b.mesh.emit('relayVisibility', {'background': true});
      disk.journalFailuresLeft = 2;
      final m = await a.core.sendText(b.id, 'delayed');
      await waitFor(() => disk.failures.length == 2, 4000);
      await b.core.queue;
      await a.core.mobile.disable();
      await pause(3500);
      final saved = await b.core.db.hasMsg('${a.id}.${m.id}');
      expect(saved, true);
      expect(alerts.where((e) => e.body == m.text), hasLength(1));
      expect(
        b.state.msgs(a.id)!.where((row) => row.text == m.text),
        hasLength(1),
      );
    },
  );
  test('persistent journal failure never confirms an unsaved text', () async {
    await setup();
    a.core.timing['smpReceiptCheck'] = 60000;
    disk.journalFailuresLeft = 100;
    final m = await a.core.sendText(b.id, 'no space');
    await waitFor(() => disk.failures.isNotEmpty);
    await b.core.queue;
    expect(disk.failures, hasLength(2));
    expect(m.status, isNot('delivered'));
    expect(await b.core.db.hasMsg('${a.id}.${m.id}'), isFalse);
    expect(x.frames, isEmpty);
    expect(alerts, isEmpty);
    disk.journalFailuresLeft = 0;
    final next = await a.core.sendText(b.id, 'space available');
    await waitFor(() => next.status == 'delivered');
    expect(m.status, isNot('delivered'));
  });

  test('peer repairs missing journal after storage becomes writable', () async {
    await setup();
    disk.journalFailuresLeft = 100;
    final m = await a.core.sendText(b.id, 'retry with same id');
    await waitFor(() => disk.failures.length >= 2);
    expect(m.status, isNot('delivered'));
    expect(await b.core.db.hasMsg('${a.id}.${m.id}'), isFalse);
    disk.journalFailuresLeft = 0;
    await waitFor(() => m.status == 'delivered', 9000);
    expect(await b.core.db.hasMsg('${a.id}.${m.id}'), isTrue);
    expect(b.state.msgs(a.id)!.where((e) => e.text == m.text), hasLength(1));
    expect(alerts.where((e) => e.body == m.text), hasLength(1));
    expect(await a.core.db.pendingMessages(), isEmpty);
  });

  test('verified journal releases RAM before history recovers', () async {
    await setup();
    a.core.timing['smpReceiptCheck'] = 120000;
    b.mesh.emit('relayVisibility', {'background': true});
    disk.block = true;
    disk.denyRecovery = true;
    disk.journalFailuresLeft = 10000;
    final m = await a.core.sendText(b.id, 'held');
    await waitFor(
      () => b.core.mobile.deliveryReport().contains('volatileInbox=1 '),
    );
    await b.core.queue;
    disk.journalFailuresLeft = 0;
    await waitFor(
      () => b.core.mobile.deliveryReport().contains('volatileInbox=0 '),
      6500,
    );
    final key = 'smpFallback/${b.id}/${a.id}/inbox/${m.id}';
    expect(await b.core.db.get('kv', key), isNotNull);
    expect(m.status, isNot('delivered'));
    expect(alerts, isEmpty);
    disk.block = false;
    await waitFor(() => m.status == 'delivered', 15000);
    expect(alerts, hasLength(1));
    expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
  });

  test('durable journal prevents redundant peer repair while saving', () async {
    await setup(drainHandshake: true);
    disk.block = true;
    final m = await a.core.sendText(b.id, 'journal exists');
    await waitFor(() => y.frames.length >= 3, 5500);
    await b.core.queue;
    final key = 'smpFallback/${b.id}/${a.id}/inbox/${m.id}';
    expect(await b.core.db.get('kv', key), isNotNull);
    expect(x.frames, isEmpty);
    expect(m.status, isNot('delivered'));
    disk.block = false;
    await waitFor(() => m.status == 'delivered', 6500);
    expect(alerts.where((e) => e.body == m.text), hasLength(1));
    expect(b.state.msgs(a.id)!.where((e) => e.text == m.text), hasLength(1));
  });

  test(
    'failed receipt persistence keeps the inbox job until storage returns',
    () async {
      await setup();
      a.core.timing['smpReceiptCheck'] = 60000;
      disk.blockReceipts = true;
      final m = await a.core.sendText(b.id, 'receipt journal');
      final key = 'smpFallback/${b.id}/${a.id}/inbox/${m.id}';
      await waitFor(() => disk.failures.isNotEmpty);
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
      await waitFor(() => disk.failures.length >= 2, 2200);
      expect(await b.core.db.get('kv', key), isNotNull);
      expect(m.status, isNot('delivered'));
      disk.blockReceipts = false;
      await waitFor(() => m.status == 'delivered', 4500);
      expect(await b.core.db.get('kv', key), isNull);
      expect(alerts.where((e) => e.body == m.text), hasLength(1));
      expect(b.state.msgs(a.id)!.where((e) => e.text == m.text), hasLength(1));
    },
  );
  test('a fresh inbox retry preempts an older long backoff', () async {
    await setup();
    a.core.timing['smpReceiptCheck'] = 60000;
    disk.block = true;
    final first = await a.core.sendText(b.id, 'long backoff');
    final key = '${a.id}.${first.id}';
    await waitFor(() => disk.failures.where((k) => k == key).length >= 3, 6500);
    final second = await a.core.sendText(b.id, 'fresh retry');
    await waitFor(() => disk.failures.contains('${a.id}.${second.id}'));
    disk.block = false;
    await waitFor(() => second.status == 'delivered', 2600);
    expect(first.status, isNot('delivered'));
    await waitFor(() => first.status == 'delivered', 6000);
    for (final m in [first, second]) {
      expect(alerts.where((e) => e.body == m.text), hasLength(1));
      expect(b.state.msgs(a.id)!.where((e) => e.text == m.text), hasLength(1));
    }
  });
  test(
    'encrypted inbox survives process restart and only acknowledges a saved row',
    () async {
      await setup();
      a.core.timing['smpReceiptCheck'] = 60000;
      disk.block = true;
      final m = await a.core.sendText(b.id, 'resume payload');
      await waitFor(() => disk.failures.contains('${a.id}.${m.id}'));
      final key = 'smpFallback/${b.id}/${a.id}/inbox/${m.id}';
      await b.core.queue;
      expect(await b.core.db.get('kv', key), isNotNull);
      final report = b.core.mobile.deliveryReport();
      expect(report, contains('pendingInbox=1'));
      for (final value in [a.id, b.id, m.id, m.text!]) {
        expect(report, isNot(contains(value)));
      }
      final beforeRestart = DateTime.now().millisecondsSinceEpoch;
      await b.core.close();
      await pause(40);
      expect(m.status, isNot('delivered'));
      disk.block = false;
      final next = Core(
        mesh: b.mesh,
        raw: disk,
        timing: {...timing, 'smpPoll': 70},
        mobileFactory: () async => y,
        torGateway: MailboxGateway(),
        notifier: alerts.add,
      );
      addTearDown(next.close);
      await next.init();
      b.mesh.emit('networkRoute', {'kind': 'wifi', 'generation': 9});
      await waitFor(() => m.status == 'delivered', 5000);
      await next.queue;
      expect(await next.db.get('kv', key), isNull);
      expect(await next.db.hasMsg('${a.id}.${m.id}'), true);
      expect(alerts.where((e) => e.body == m.text), hasLength(1));
      final row = await next.db.get('messages', '${a.id}.${m.id}') as Map;
      expect(row['ts'], lessThanOrEqualTo(beforeRestart));
    },
  );
  test(
    'continuous pending subscription is rate limited and opt-out stops the probes',
    () async {
      await setup();
      y.restore = false;
      y.subscribed = false;
      await waitFor(() => y.reconnects == 1, 3800);
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(y.reconnects, 1);
      expect(b.core.mobile.suspended, 1);
      expect(b.core.mobile.monitorRoute(a.id), 'd209Suspended');
      await b.core.mobile.disable();
      final count = y.checks;
      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(y.checks, count);
      expect(b.core.mobile.suspended, 0);
    },
  );
  for (final (medium, loseAck) in [
    ('ble', false),
    ('l2cap', false),
    ('ble', true),
    ('l2cap', true),
  ]) {
    test(
      '$medium lostAck=$loseAck receipt lost after durable commit recovers without repeating text',
      () async {
        nodes.clear();
        x = _Route();
        y = _Route();
        x.other = y;
        y.other = x;
        final (a, b) = await pair(x, y);
        for (final (u, other) in [(a, b), (b, a)]) {
          path(u, 'none', 2);
          u.mesh.emit('neighbor', {
            'node': other.mesh.node,
            'up': true,
            'medium': medium,
            'kbps': 90,
          });
        }
        await waitFor(
          () =>
              !x.running &&
              !y.running &&
              a.state.neighbors.first.medium == medium &&
              b.state.neighbors.first.medium == medium,
        );
        expect(a.core.contactOf(b.id)!['savedV1'], true);
        var originals = 0, lost = 0, probes = 0;
        a.mesh.sealHook = (tag, bytes) {
          if (jsonDecode(utf8.decode(bytes))['t'] == 'msg') originals++;
          if (jsonDecode(utf8.decode(bytes))['t'] == 'savedCheckV1') probes++;
          return a.mesh.sig.signalSeal(tag, bytes);
        };
        if (loseAck) {
          a.mesh.sendHook = (raw) async {
            final p = decodePacket(raw);
            if (p.type != PacketType.data ||
                p.payload.length <= 34 ||
                jsonDecode(utf8.decode(p.payload.sublist(34)))['t'] != 'msg') {
              return null;
            }
            // Forward bytes but suppress the reverse transport ACK.
            b.mesh.emit('packet', {'packet': raw, 'from': a.mesh.node});
            return 1;
          };
        }
        b.mesh.sendHook = (raw) async {
          final p = decodePacket(raw);
          if (p.type == PacketType.data &&
              p.payload.length > 34 &&
              jsonDecode(utf8.decode(p.payload.sublist(34)))['t'] ==
                  'savedV1' &&
              originals > lost) {
            lost++;
            b.mesh.emit('packet', {
              'packet': encodePacket(type: PacketType.ack, dest: p.id),
              'from': 'self',
            });
            return 1;
          }
          return null;
        };
        final watch = Stopwatch()..start();
        for (var i = 1; i <= 20; i++) {
          final m = await a.core.sendText(b.id, 'Bluetooth receipt $i');
          await waitFor(() => lost == i, 3200);
          expect(await b.core.db.hasMsg('${a.id}.${m.id}'), true);
          expect(m.status, isNot('delivered'));
          await waitFor(() => m.status == 'delivered', 4500);
          expect(m['deliveryRoute'], 'bluetooth');
          expect(m['readByPeer'], isNot(true));
          expect(await a.core.db.isQueued(m.id), false);
          expect(originals, i);
          expect(probes, i);
          expect(
            b.state.msgs(a.id)!.where((r) => r.text == m.text),
            hasLength(1),
          );
        }
        expect(await a.core.db.pendingMessages(), isEmpty);
        expect(a.core.mobile.deliveryReport(), contains('localChecks=20 '));
        debugPrint(
          '$medium 20 delivery confirmations in ${watch.elapsedMilliseconds} ms, $lost dropped, $originals original sends, $probes probes',
        );
      },
    );
  }
  for (final fail in [3]) {
    test('delete marker failure $fail', () async {
      await setup();
      final msgs = <String>[];
      for (int i = 0; i < 3; i++) {
        final m = await a.core.sendText(b.id, 'm$i');
        await waitFor(() => m.status == 'delivered', 8000);
        msgs.add('${a.id}.${m.id}');
      }
      await b.core.queue;
      disk.failMark = fail;
      var failed = false;
      try {
        await b.core.deleteChat(a.id);
      } on StateError {
        failed = true;
      }
      final remaining = [
        for (final id in msgs)
          if (await b.core.db.hasMsg(id)) id,
      ];
      final marked =
          b.state
              .msgs(a.id)
              ?.where((m) => msgs.contains(m.id) && m.unsent)
              .length ??
          0;
      await b.core.close();
      await b.core.init();
      final after = [
        for (final id in msgs)
          if (await b.core.db.hasMsg(id)) id,
      ];
      expect(failed, isTrue);
      expect(remaining, hasLength(3));
      expect(after, hasLength(3));
      expect(marked, 0);
    });
  }
  for (final pending in [false, true]) {
    test('resume interrupted delete with newer inbox=$pending', () async {
      await setup();
      a.core.timing['smpReceiptCheck'] = 120000;
      final old = await a.core.sendText(b.id, 'old');
      await waitFor(() => old.status == 'delivered', 8000);
      await b.core.queue;
      disk.interrupt = 1;
      await expectLater(b.core.deleteChat(a.id), throwsStateError);
      String? fresh;
      if (pending) {
        disk.journalFailuresLeft = 2;
        final m = await a.core.sendText(b.id, 'new');
        fresh = '${a.id}.${m.id}';
        await waitFor(() => disk.failures.length >= 2, 8000);
        await b.core.queue;
        expect(
          await b.core.db.has(
            'kv',
            'smpFallback/${b.id}/${a.id}/recovery/${m.id}',
          ),
          true,
        );
      }
      await a.core.mobile.disable();
      await b.core.close();
      disk.interrupt = pending ? 0 : 3;
      await b.core.init();
      expect(
        await b.core.db.msgs(a.id),
        isNot(contains(predicate<Map>((m) => m['id'] == '${a.id}.${old.id}'))),
      );
      await pause(4500);
      expect(await b.core.db.hasMsg('${a.id}.${old.id}'), false);
      if (fresh != null) {
        expect(await b.core.db.hasMsg(fresh), true);
      }
    });
  }
  test(
    'deferred deletion excludes old search hits and preserves the new chat',
    () async {
      await setup();
      final old = await a.core.sendText(b.id, 'old-searchable-value');
      await waitFor(() => old.status == 'delivered', 8000);
      await b.core.queue;
      disk.interrupt = 20;
      await expectLater(b.core.deleteChat(a.id), throwsStateError);
      await b.core.close();
      await b.core.init();
      final cursor = await b.core.db.history(a.id);
      addTearDown(cursor.close);
      expect(
        await cursor.matches(
          (r) => r['text'] == 'old-searchable-value',
          40,
          current: () => true,
        ),
        isEmpty,
      );
      await waitFor(() => b.core.mobile.available(a.id), 5000);
      final fresh = await a.core.sendText(b.id, 'new arrival');
      await waitFor(() => fresh.status == 'delivered', 6000);
      await pause(3100);
      expect(b.core.chatOf(a.id)?.lastText, 'new arrival');
      disk.interrupt = 0;
      await pause(4500);
      expect(
        await b.core.db.has('kv', 'smpFallback/${b.id}/deleting/${a.id}'),
        isFalse,
      );
      expect(b.core.chatOf(a.id)?.lastText, 'new arrival');
    },
  );
  for (final bad in [
    'wrongType',
    'wrongIdentity',
    'readOnly',
    'badJson',
    'badReaction',
    'foreignReference',
  ]) {
    test('recovery with primary $bad', () async {
      await setup();
      a.core.timing['smpReceiptCheck'] = 120000;
      b.mesh.emit('relayVisibility', {'background': true});
      disk.journalFailuresLeft = 2;
      final m = await a.core.sendText(b.id, 'pending');
      await waitFor(() => disk.failures.length >= 2, 8000);
      await b.core.queue;
      final p = 'smpFallback/${b.id}/${a.id}';
      final backup = '$p/recovery/${m.id}';
      final row = await b.core.db.get('kv', backup) as Map;
      expect(await b.core.db.hasMsg('${a.id}.${m.id}'), false);
      await b.core.db.put('kv', '$p/inbox/${m.id}', {
        'ik': bad == 'wrongIdentity' ? 'unrelated' : row['ik'],
        'data': bad == 'wrongType' ? 4 : '!',
      });
      if (bad == 'badReaction' || bad == 'foreignReference') {
        final body =
            jsonDecode(utf8.decode(base64.decode(row['data'] as String)))
                as Map;
        body['reaction'] = -1;
        if (bad == 'foreignReference') {
          body['reaction'] = 1;
          body['text'] = '👍';
          body['re'] = {'who': 'AAAAAAAAAAAAAAAA', 'id': m.id};
        }
        await b.core.db.put('kv', '$p/inbox/${m.id}', {
          ...row,
          'data': base64.encode(utf8.encode(jsonEncode(body))),
        });
      }
      if (bad == 'badJson') {
        await b.core.db.putBin(
          'kv',
          '$p/inbox/${m.id}',
          Uint8List.fromList([123]),
        );
      }
      disk.denyPrimary = bad == 'readOnly';
      await a.core.mobile.disable();
      await pause(5500);
      final saved = await b.core.db.hasMsg('${a.id}.${m.id}');
      expect(saved, true);
    });
  }
}
