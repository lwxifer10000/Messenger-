import 'dart:io';
import 'services/sec_mesh.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/services/app_lock.dart';
import 'private_media_test.dart' show TestMediaWire;
import 'group_calls_test.dart' show GroupTestAudio;
import 'package:ripplo/core/alternate_call.dart';
import 'package:ripplo/simplex/chat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/simplex/native.dart';
import 'package:ripplo/core/alternate_chat.dart';
import 'package:ripplo/core/private_vault.dart';
import 'package:ripplo/crypto/database_vault.dart';
import 'package:ripplo/data/app_database.dart';
import 'package:ripplo/util/byte_encoding.dart' show random, hex;
import 'simplex_test.dart' show LocalEngine;

void main() {
  final library = Platform.environment['TEST_SIMPLEX_LIB'];
  if (library == null) return;
  test(
    'alternate identity exchanges text with independent loopback SMP peer',
    () async {
      final smp = File(
        Platform.environment['TEST_SMP_FILE']!,
      ).readAsStringSync().trim();
      if (!RegExp(r'^smp://[^@]+@127\.0\.0\.1:[0-9]+$').hasMatch(smp)) {
        throw StateError('local SMP only');
      }
      final dir = await Directory.systemTemp.createTemp('profile-local-');
      addTearDown(() => dir.delete(recursive: true));
      Future<LocalEngine> engine(String id, String password) async =>
          LocalEngine(
            await NativeSimplex.open(
              '${dir.path}/$id',
              password,
              library: library,
            ),
            smp,
          );
      final vault = PrivateVault(Db(MemoryRawStore(), Vault(random(32))));
      final main = (await vault.open(() async => true))!;
      await vault.configure(main, '328293748');
      main.lock();
      final book = (await vault.enter('328293748'))!;
      final a = AlternateChat(
        book,
        () => true,
        open: (session) async {
          final key = await session.alternateAccount();
          return engine(key.scope, key.password);
        },
      );
      addTearDown(a.close);
      await a.prepare();
      await a.connect('Alice');
      final b = await engine('other', hex(random(32)));
      addTearDown(b.stop);
      await b.prepare();
      await b.create('Bob');
      await b.start();
      await b.join(await a.invite());
      Future<void> until(Future<bool> Function() check) async {
        for (var i = 0; i < 80; i++) {
          if (await check()) return;
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        fail('local SMP timeout');
      }

      await until(
        () async =>
            (await a.contacts()).isNotEmpty && (await b.contacts()).isNotEmpty,
      );
      final peer = (await a.contacts()).single.id;
      final remote = (await b.contacts()).single.id;
      await a.send(peer, 'test one');
      await until(
        () async => (await b.history(
          remote,
        )).any((m) => !m.mine && m.body == 'test one'),
      );
      await b.send(remote, 'test two');
      await until(
        () async =>
            (await a.history(peer)).any((m) => !m.mine && m.body == 'test two'),
      );
      final invitation = await a.createGroup('Example');
      await b.joinAlternateGroup(invitation);
      await until(() async => (await b.alternateGroups()).isNotEmpty);
      final localGroup = (await a.groups()).single.id;
      final otherGroup = (await b.alternateGroups()).single.id;
      expect((await a.groupLink(localGroup)).isNotEmpty, true);
      await a.send(localGroup, 'group A');
      await until(
        () async => (await b.history(
          otherGroup,
        )).any((m) => !m.mine && m.body.endsWith('group A')),
      );
      await b.send(otherGroup, 'group B');
      await until(
        () async => (await a.history(
          localGroup,
        )).any((m) => !m.mine && m.body.endsWith('group B')),
      );
      final ra = await a.roster(localGroup);
      final rb = await b.roomRoster(otherGroup);
      expect(ra.names.keys, unorderedEquals(rb.names.keys));
      expect(ra.names, hasLength(2));
      expect(ra.self, isNot(rb.self));
      await b.send(otherGroup, '${roomPrefix}test');
      await until(() async => (await a.signals(localGroup)).isNotEmpty);
      expect((await a.signals(localGroup)).single.member, rb.self);
      final c = await engine('third', hex(random(32)));
      addTearDown(c.stop);
      await c.prepare();
      await c.create('Carol');
      await c.start();
      await c.joinAlternateGroup(invitation);
      await until(() async => (await c.alternateGroups()).isNotEmpty);
      final third = (await c.alternateGroups()).single.id;
      await until(
        () async =>
            (await a.roster(localGroup)).names.length == 3 &&
            (await b.roomRoster(otherGroup)).names.length == 3 &&
            (await c.roomRoster(third)).names.length == 3,
      );
      final roster = await c.roomRoster(third);
      expect(
        roster.names.keys,
        unorderedEquals((await a.roster(localGroup)).names.keys),
      );
      AlternateCall endpoint(Future<int> Function(int, String) send) {
        final endpoint = AlternateCall(
          permitted: () => true,
          signal: send,
          audio: () async => fail('no microphone before acceptance'),
          changed: () {},
        );
        addTearDown(endpoint.dispose);
        return endpoint;
      }

      final initiator = endpoint(c.send);
      final alice = endpoint(a.send);
      final bob = endpoint(b.send);
      await initiator.dialRoom(third, roster, true);
      await until(
        () async =>
            (await a.signals(localGroup)).any((e) => e.member == roster.self) &&
            (await b.roomSignals(
              otherGroup,
            )).any((e) => e.member == roster.self),
      );
      await alice.inputRoom(
        localGroup,
        await a.roster(localGroup),
        (await a.signals(localGroup)).lastWhere((e) => e.member == roster.self),
      );
      await bob.inputRoom(
        otherGroup,
        await b.roomRoster(otherGroup),
        (await b.roomSignals(
          otherGroup,
        )).lastWhere((e) => e.member == roster.self),
      );
      for (final receiver in [alice, bob]) {
        expect(receiver.stage, SecondaryStage.incoming);
        expect(receiver.video, true);
      }
      initiator.end();
      await until(
        () async =>
            (await a.signals(
                  localGroup,
                )).where((e) => e.member == roster.self).length ==
                2 &&
            (await b.roomSignals(
                  otherGroup,
                )).where((e) => e.member == roster.self).length ==
                2,
      );
      await alice.inputRoom(
        localGroup,
        await a.roster(localGroup),
        (await a.signals(localGroup)).last,
      );
      await bob.inputRoom(
        otherGroup,
        await b.roomRoster(otherGroup),
        (await b.roomSignals(otherGroup)).last,
      );
      expect(alice.active || bob.active, false);
      final alerts = <String>[];
      a.watchService((_) async => true, allowCalls: () => true);
      expect(
        a.retain([...await a.contacts(), ...await a.groups()], (action) async {
          if (action != 'running') alerts.add(action);
          return true;
        }),
        true,
      );
      book.lock();
      await b.send(remote, 'while locked');
      await until(() async {
        await a.checkAlerts();
        return alerts.contains('notify');
      });
      await a.checkAlerts();
      expect(alerts, ['notify']);
      await b.send(otherGroup, 'group while locked');
      await until(() async {
        await a.checkAlerts();
        return alerts.length >= 2;
      });
      expect(alerts, ['notify', 'notify']);
      final direct = endpoint(b.send);
      await direct.dial(remote, false);
      await until(() async {
        await a.checkAlerts();
        return a.ringingPeer == peer;
      });
      await a.checkAlerts();
      expect(alerts.where((e) => e.startsWith('ring:')), hasLength(1));
      direct.end();
      await until(() async {
        await a.checkAlerts();
        return a.ringingPeer == null;
      });
      expect(alerts.last, 'silence');
      await initiator.dialRoom(third, roster, true);
      await until(() async {
        await a.checkAlerts();
        return a.ringingPeer == localGroup;
      });
      expect(alerts.where((e) => e.startsWith('ring:')), hasLength(2));
      await expectLater(a.history(peer), throwsStateError);
      expect(await AlternateChat.resume(book), isNull);
      final again = (await vault.enter('328293748'))!;
      expect(await AlternateChat.resume(again), same(a));
      expect(alerts.last, 'silence');
      final pending = (await a.signals(localGroup)).last;
      await alice.inputRoom(localGroup, await a.roster(localGroup), pending);
      expect(alice.stage, SecondaryStage.incoming);
      initiator.end();
      expect(
        a.retain([...await a.contacts(), ...await a.groups()], (action) async {
          alerts.add(action);
          return true;
        }),
        true,
      );
      again.lock();
      await AlternateChat.stopBackground();
      expect(alerts.last, 'clear');
      await expectLater(a.history(peer), throwsStateError);
      final resumed = (await vault.enter('328293748'))!;
      late NativeSimplex transport;
      final next = AlternateChat(
        resumed,
        () => true,
        open: (session) async {
          final key = await session.alternateAccount();
          // The server was already provisioned during first login.
          // Re-open with the production adapter and check its saved configuration.
          transport = (await engine(key.scope, key.password)).native;
          return SimplexChat(transport);
        },
      );
      addTearDown(next.close);
      await next.prepare();
      expect(next.name, 'Alice');
      await next.connect('');
      final groups =
          (await transport.command('/_servers 1'))['result']['userServers']
              as List;
      final active = [
        for (final g in groups)
          for (final s in g['smpServers'])
            if (s['enabled'] == true) s['server'],
      ];
      expect(active.length, 1);
      expect(active.single == smp, true);

      expect((await next.contacts()).single.id, peer);
      expect(
        (await next.history(peer)).where((m) => m.body == 'test two'),
        hasLength(1),
      );
      expect(
        (await next.history(peer)).where((m) => m.body == 'while locked'),
        hasLength(1),
      );
      expect(
        (await next.history(
          localGroup,
        )).where((m) => m.body.endsWith('group while locked')),
        hasLength(1),
      );
      expect(await vault.db.all('messages'), isEmpty);
      final x = TestMediaWire(), y = TestMediaWire();
      x.other = y;
      y.other = x;
      final localMic = GroupTestAudio(), remoteMic = GroupTestAudio();
      final localCall = AlternateCall(
        permitted: () => next.valid || next.holding,
        signal: next.sendControl,
        changed: () {},
        create: () => x,
        audio: () async => localMic,
      );
      final remoteCall = AlternateCall(
        permitted: () => true,
        signal: b.send,
        changed: () {},
        create: () => y,
        audio: () async => remoteMic,
      );
      addTearDown(localCall.dispose);
      addTearDown(remoteCall.dispose);
      final cursor = {peer: (await next.history(peer)).last.id};
      int last = (await b.history(remote)).last.id;
      await localCall.dial(peer, false);
      await until(() async {
        for (final m in await b.history(remote)) {
          if (m.id <= last) continue;
          await remoteCall.input(remote, m);
          last = m.id;
        }
        if (remoteCall.stage == SecondaryStage.incoming) {
          await remoteCall.accept();
        }
        for (final m in await next.history(peer)) {
          if (m.id <= cursor[peer]!) continue;
          await localCall.input(peer, m);
          cursor[peer] = m.id;
        }
        return localCall.stage == SecondaryStage.live &&
            remoteCall.stage == SecondaryStage.live;
      });
      expect(next.holdCall(localCall), true);
      expect(AlternateChat.holdingCall, true);
      final mesh = SecMesh();
      final state = RipploState();
      state.settings.appLock = true;
      state.settings['lockNow'] = true;
      var clock = 0;
      final lock = AppLock(
        mesh: mesh,
        state: state,
        saveSettings: (_) async {},
        now: () => clock,
      );
      addTearDown(lock.dispose);
      lock.away();
      clock = 120000;
      lock.back();
      await Future<void>.delayed(Duration.zero);
      expect(mesh.calls, isEmpty);
      expect(lock.locked, true);
      expect(lock.busy, false);
      expect(resumed.valid, false);
      localCall.visibility(true);
      await expectLater(next.history(peer), throwsStateError);
      await expectLater(
        next.sendControl(peer, 'ordinary text'),
        throwsStateError,
      );
      await expectLater(next.sendControl(peer + 1, 'other'), throwsStateError);
      await b.send(remote, 'while in call');
      await next.pollHeld(localCall, cursor);
      localMic.say(7);
      remoteMic.say(9);
      expect(remoteMic.played, [7]);
      expect(localMic.played, [9]);
      remoteCall.end();
      await until(() async {
        await next.pollHeld(localCall, cursor);
        return !localCall.active;
      });
      await next.close();
      expect(AlternateChat.holdingCall, false);
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );
}
