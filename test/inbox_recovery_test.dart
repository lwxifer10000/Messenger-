import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';

import 'core_contacts_test.dart' as fixture;

class _Mesh extends fixture.FakeMesh implements InboxReceipts {
  final confirmed = <String>[];
  bool fail = false;

  @override
  Future<void> confirmInbox(String receipt) async {
    if (fail) throw StateError('channel disconnected');
    confirmed.add(receipt);
  }
}

class _Store extends MemoryRawStore {
  final writing = Completer<void>();
  Completer<void>? release;
  bool full = false;

  @override
  Future<void> put(
    String store,
    String key,
    Uint8List value, {
    String? idx,
  }) async {
    if (store == 'messages') {
      if (!writing.isCompleted) writing.complete();
      await release?.future;
      if (full) throw StateError('disk full');
    }
    await super.put(store, key, value, idx: idx);
  }
}

void main() {
  late _Mesh mesh;
  late _Store store;
  late Core core;
  late fixture.U sender;
  late Map<String, Object?> envelope;
  final alerts = <Notice>[];

  setUp(() async {
    fixture.nodes.clear();
    alerts.clear();
    sender = await fixture.user('Ana');
    mesh = _Mesh();
    store = _Store();
    core = Core(mesh: mesh, raw: store, notifier: alerts.add);
    await core.init();
    await core.createProfile('Bob');
    envelope = {
      ...fixture.record(sender, {
        't': 'msg',
        'id': 'm1',
        'text': 'Salut',
        'inboxReceipt': 'remote-token',
      }, false),
      'inboxReceipt': 'local-token',
    };
    addTearDown(core.close);
    addTearDown(sender.core.close);
  });

  test('pending native after full disk', () async {
    store.full = true;
    mesh.inbox = [InboxOpened(envelope)];
    await core.start();
    await store.writing.future;
    await core.queue;
    store.full = false;
    mesh.emit('relayVisibility', {'background': true});
    mesh.emit('relayVisibility', {'background': false, 'awayMs': 20000});
    await Future<void>.delayed(const Duration(milliseconds: 3200));
    await core.queue;
    expect(await core.db.hasMsg('${sender.id}.m1'), true);
    expect(mesh.confirmed, ['local-token']);
  });
  test('initial drain waits for encrypted history before confirming', () async {
    store.release = Completer<void>();
    mesh.inbox = [InboxOpened(envelope)];
    await core.start();
    await store.writing.future;
    expect(mesh.confirmed, isEmpty);
    expect(alerts, isEmpty);
    store.release!.complete();
    await core.queue;
    expect(await core.db.hasMsg('${sender.id}.m1'), isTrue);
    expect(mesh.confirmed, ['local-token']);
    expect(alerts.single.body, 'Salut');
  });

  test('failed history write leaves the record available for replay', () async {
    store.full = true;
    await expectLater(core.handleOpened(envelope), throwsStateError);
    expect(mesh.confirmed, isEmpty);
    expect(core.state.msgs(sender.id), isEmpty);
    expect(alerts, isEmpty);
    store.full = false;
    await core.handleOpened(envelope);
    expect(core.state.msgs(sender.id)!.single.text, 'Salut');
    expect(core.chatOf(sender.id)!.unread, 1);
    expect(mesh.confirmed, ['local-token']);
  });

  test(
    'crash after commit does not duplicate text, unread count or notice',
    () async {
      mesh.fail = true;
      await expectLater(core.handleOpened(envelope), throwsStateError);
      mesh.fail = false;
      await core.handleOpened(envelope);
      expect(core.state.msgs(sender.id), hasLength(1));
      expect(core.chatOf(sender.id)!.unread, 1);
      expect(alerts, hasLength(1));
      expect(mesh.confirmed, ['local-token']);
    },
  );

  test(
    'legacy record cannot confirm a token embedded in the message',
    () async {
      envelope.remove('inboxReceipt');
      await core.handleOpened(envelope);
      expect(mesh.confirmed, isEmpty);
      expect(core.state.msgs(sender.id)!.single.text, 'Salut');
    },
  );
}
