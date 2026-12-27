import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'core_contacts_test.dart' hide main;

import 'package:ripplo/mesh/mesh_packet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/ui/views/chat_list_view.dart';
import 'support/pump_screen.dart';
import 'package:ripplo/ui/views/nearby_people_view.dart';

void main() {
  setUpAll(setUpGoldens);
  setUp(nodes.clear);
  Future<(U, U)> pending() async {
    final a = await user('Ana'), b = await user('Dan');
    addTearDown(a.core.close);
    addTearDown(b.core.close);
    await a.core.invite(personOf(b));
    await waitFor(() => b.contact(a.id)?.request == 'in');
    return (a, b);
  }

  test('concurrent accept and first local delivery', () async {
    for (var i = 0; i < 20; i++) {
      nodes.clear();
      final (a, b) = await pending();
      connect(a.mesh, b.mesh);
      await Future.wait([
        b.core.acceptRequest(a.id),
        b.core.acceptRequest(a.id),
      ]);
      await waitFor(() => a.contact(b.id)!.request == null);
      expect(a.state.chats.where((c) => c.id == b.id).length, 1);
      final m = await a.core.sendText(b.id, 'Test');
      await waitFor(() => m.status == 'delivered');
    }
  });
  test('accept lost + original sender retries invitation', () async {
    final (a, b) = await pending();
    b.mesh.offline = true;
    await b.core.acceptRequest(a.id);
    await pause(150);
    expect(a.contact(b.id)?.request, 'out');
    expect(b.contact(a.id)!.request, isNull);
    b.mesh.offline = false;
    await a.core.invite(personOf(b));
    await pause(1700);
    expect(a.contact(b.id)?.request, isNull);
    expect(a.core.chatOf(b.id), isNotNull);
  });
  test(
    'delayed failure after deletion cannot restore the invitation',
    () async {
      final a = await user('Ana'), b = await user('Dan');
      addTearDown(a.core.close);
      addTearDown(b.core.close);
      final id = b.id;
      final start = Completer<void>(), release = Completer<void>();
      a.mesh.sendHook = (p, orig) async {
        start.complete();
        await release.future;
        throw StateError('link closed');
      };
      await a.core.invite(personOf(b));
      await start.future;
      await a.core.deleteContact(id);
      release.complete();
      await pause(200);
      final saved = await a.core.db.get('contacts', id);
      expect(saved == null, isTrue);
    },
  );
  test(
    'queued profile before explicit acceptance must not open pending chat',
    () async {
      final (a, b) = await pending();
      final p = await b.core.buildPacket(b.contact(a.id)!, {'t': 'profile'});
      await b.mesh.send(p);
      await pause(200);
      expect(a.contact(b.id)?.request, 'out');
    },
  );
  test('offline acceptance recovers without a second invitation', () async {
    final (a, b) = await pending();
    b.mesh.offline = true;
    await b.core.acceptRequest(a.id);
    await pause(250);
    expect(a.contact(b.id)!.request, 'out');
    b.mesh.offline = false;
    await waitFor(() => a.core.chatOf(b.id) != null, 12000);
    await waitFor(() => b.contact(a.id)!['acceptUntil'] == null);
    expect(a.state.chats.where((c) => c.id == b.id).length, 1);
  });
  test('old response cannot accept a replacement invitation', () async {
    final (a, b) = await pending();
    final p = await b.core.buildPacket(b.contact(a.id)!, {
      't': 'accept',
      'inviteId': 'stale',
    });
    await b.mesh.send(p);
    await pause(200);
    expect(a.contact(b.id)!.request, 'out');
  });
  test('removing the contact cancels queued acceptance', () async {
    final (a, b) = await pending();
    b.mesh.offline = true;
    await b.core.acceptRequest(a.id);
    await pause(250);
    await b.core.deleteContact(a.id);
    b.mesh.offline = false;
    await pause(5400);
    expect(a.contact(b.id)!.request, 'out');
    expect(b.contact(a.id), isNull);
    expect(await b.core.db.get('contacts', a.id), isNull);
  });
  test('proof failure leaves the sender chat usable and unverified', () async {
    final (a, b) = await pending();
    connect(a.mesh, b.mesh);
    await waitFor(() => a.state.neighbors.firstOrNull?['card'] != null);
    a.mesh.failProof = true;
    await b.core.acceptRequest(a.id);
    await waitFor(() => a.contact(b.id)!.verifyState == 'failed', 5000);
    expect(a.contact(b.id)!.verification, 'none');
    expect(a.contact(b.id)!.request, isNull);
    final m = await a.core.sendText(b.id, 'Test');
    await waitFor(() => m.status == 'delivered');
  });
  test('hidden profile refuses new invitation', () async {
    final b = await user('Dan');
    addTearDown(b.core.close);
    await b.core.saveSettings({'hidden': true});
    final a = await user('Ana');
    addTearDown(a.core.close);
    await a.core.invite(personOf(b));
    await pause(120);
    expect(b.contact(a.id), isNull);
  });
  test(
    'delayed seal failure after deletion cannot restore the invitation',
    () async {
      final a = await user('Ana'), b = await user('Dan');
      addTearDown(a.core.close);
      addTearDown(b.core.close);
      final id = b.id;
      final start = Completer<void>(), release = Completer<void>();
      a.mesh.sealHook = (tag, p, orig) async {
        start.complete();
        await release.future;
        throw StateError('link closed');
      };
      await a.core.invite(personOf(b));
      await start.future;
      await a.core.deleteContact(id);
      release.complete();
      await pause(200);
      final saved = await a.core.db.get('contacts', id);
      expect(saved == null, isTrue);
    },
  );

  test('queued decline after deletion', () async {
    final (a, b) = await pending();
    final p = await b.core.buildPacket(b.contact(a.id)!, {
      't': 'decline',
    }, true);
    final r = await a.mesh.signalOpen(decodePacket(p).payload);
    await a.core.deleteContact(b.id);
    await a.core.processOpened(r, false);
    expect(a.contact(b.id) == null, isTrue);
  });
  testWidgets('sender list during acceptance', (tester) async {
    final (a, b) = (await tester.runAsync(pending))!;
    await pumpScreen(
      tester,
      ChatsView(state: a.state, onOpenChat: (_) {}),
      theme: Brightness.dark,
    );
    await tester.runAsync(() async {
      await b.core.acceptRequest(a.id);
      await waitFor(() => a.contact(b.id)!.request == null);
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.text('Dan'), findsWidgets);
  });

  for (final radar in [false, true]) {
    testWidgets('sender in PeopleView radar=$radar', (tester) async {
      final (a, b) = (await tester.runAsync(() async {
        final a = await user('Ana'), b = await user('Dan');
        addTearDown(a.core.close);
        addTearDown(b.core.close);
        connect(a.mesh, b.mesh);
        await a.core.refreshPeople();
        await a.core.invite(a.state.people.firstWhere((p) => p.id == b.id));
        await waitFor(() => b.contact(a.id)?.request == 'in');
        return (a, b);
      }))!;
      await pumpScreen(
        tester,
        PeopleView(state: a.state, live: false),
        theme: Brightness.dark,
      );
      if (radar) {
        await tester.tap(find.byKey(const ValueKey('people.radar')));
        await tester.pump();
      }
      await tester.runAsync(() async {
        await b.core.acceptRequest(a.id);
        await waitFor(() => a.contact(b.id)!.request == null);
        await pause(250);
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(a.core.chatOf(b.id), isNotNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
