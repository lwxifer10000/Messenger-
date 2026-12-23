import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/services/app_lock.dart';
import 'package:ripplo/translations.dart' show locale;

import 'sec_mesh.dart';

class _ReasonMesh extends SecMesh {
  final reasons = <String>[];
  @override
  Future<bool> authenticate(String reason) async {
    reasons.add(reason);
    return false;
  }
}

class _DeferredAuthentication extends SecMesh {
  final answer = Completer<bool>();

  @override
  Future<bool> authenticate(String reason) => answer.future;
}

void main() {
  late SecMesh mesh;
  late RipploState state;
  late int clock;
  late List<Map<String, Object?>> saved;
  late AppLock lock;

  setUp(() {
    mesh = SecMesh();
    state = RipploState();
    clock = 1000;
    saved = [];
    lock = AppLock(
      mesh: mesh,
      state: state,
      saveSettings: (p) async => saved.add(p),
      now: () => clock,
    );
  });

  tearDown(() => lock.dispose());

  test('service startup defers authentication until foreground', () async {
    state.settings.appLock = true;
    mesh.authResult = true;
    lock.start(background: true);
    await Future<void>.delayed(Duration.zero);
    expect(lock.locked, isTrue);
    expect(mesh.calls, isNot(contains('auth')));
    lock.back();
    await Future<void>.delayed(Duration.zero);
    expect(mesh.calls, contains('auth'));
    expect(lock.locked, isFalse);
  });

  test('immediate lock does not wait for a timer', () {
    state.settings.appLock = true;
    state.settings['lockNow'] = true;
    lock.away();
    expect(lock.locked, isTrue);
  });

  test('prompt title uses Messenger language for every unlock', () async {
    final initial = locale.value;
    final capture = _ReasonMesh();
    final localLock = AppLock(
      mesh: capture,
      state: state,
      saveSettings: (_) async {},
    );
    addTearDown(() {
      locale.value = initial;
      localLock.dispose();
    });
    locale.value = 'ro';
    await localLock.unlock();
    locale.value = 'en';
    await localLock.unlock();
    expect(capture.reasons, ['Deblochează Messenger', 'Unlock Messenger']);
  });

  testWidgets('a hidden profile locks even before the next resume', (
    tester,
  ) async {
    state.settings.appLock = true;
    lock.away();
    await tester.pump(const Duration(seconds: 29));
    expect(lock.locked, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(lock.locked, isTrue);
  });

  test('unlock success clears lock', () async {
    state.settings.appLock = true;
    lock.back();
    lock.away();
    clock += 31000;
    lock.back();
    await Future<void>.delayed(Duration.zero);
    expect(lock.locked, isFalse);
    expect(mesh.calls, ['auth']);
  });

  test('failed authenticate keeps locked', () async {
    mesh.authResult = false;
    state.settings.appLock = true;
    lock.away();
    clock += 31000;
    lock.back();
    await Future<void>.delayed(Duration.zero);
    expect(lock.locked, isTrue);
    expect(lock.busy, isFalse);
  });

  test('a clock rollback cannot bypass the lock', () async {
    mesh.authResult = false;
    state.settings.appLock = true;
    lock.away();
    clock -= 60000;
    lock.back();
    await Future<void>.delayed(Duration.zero);
    expect(lock.showLock, true);
  });

  test('short absence does not lock', () async {
    state.settings.appLock = true;
    lock.away();
    clock += 5000;
    lock.back();
    await Future<void>.delayed(Duration.zero);
    expect(lock.locked, isFalse);
    expect(mesh.calls, isEmpty);
  });

  test('no lock when appLock off', () async {
    lock.away();
    clock += 60000;
    lock.back();
    await Future<void>.delayed(Duration.zero);
    expect(lock.locked, isFalse);
  });

  test('lockedCall gating shows only call content', () async {
    state.settings.appLock = true;
    mesh.authResult = false;
    lock.away();
    clock += 31000;
    lock.back();
    await Future<void>.delayed(Duration.zero);
    expect(lock.locked, isTrue);
    expect(lock.showLock, isTrue);
    expect(lock.showContent, isTrue);
    state.lockedCall = true;
    expect(lock.showLock, isFalse);
    expect(lock.showContent, isFalse);
    state.lockedCall = false;
    expect(lock.showLock, isTrue);
  });

  test(
    'restore covers the previous screen and applies the new profile lock',
    () async {
      state.ready = true;
      mesh.authResult = false;
      await lock.restoreProfile(() async {
        expect(lock.showLock && lock.busy, isTrue);
        expect(state.ready, isFalse);
        state.settings.appLock = true;
        state.ready = true;
      });
      await Future<void>.delayed(Duration.zero);
      expect(lock.showLock, isTrue);
      expect(mesh.secure, [true]);
      expect(mesh.calls, ['auth']);
      await lock.restoreProfile(() async {
        state.settings.appLock = false;
        state.ready = true;
      });
      expect(lock.locked, isFalse);
      expect(mesh.secure, [true, false]);
      expect(mesh.calls, ['auth']);
    },
  );

  test(
    'an old authentication cannot unlock a profile being restored',
    () async {
      final pending = _DeferredAuthentication();
      final guard = AppLock(
        mesh: pending,
        state: state,
        saveSettings: (_) async {},
      );
      final previous = guard.unlock();
      final loaded = Completer<void>();
      final restore = guard.restoreProfile(() => loaded.future);
      pending.answer.complete(true);
      await previous;
      expect(guard.locked && guard.busy, true);
      loaded.complete();
      await restore;
      expect(guard.busy, false);
      guard.dispose();
    },
  );

  test('restore failure never displays the previous history', () async {
    await expectLater(
      lock.restoreProfile(() async => throw StateError('failed')),
      throwsStateError,
    );
    expect(state.ready, isFalse);
    expect(lock.locked, isTrue);
    expect(lock.busy, isFalse);
  });

  test('no Android credential cannot count as authentication', () async {
    mesh.screenLockAvailable = false;
    expect(await lock.setAppLock(true), isFalse);
    expect(saved, isEmpty);
    state.settings.appLock = true;
    lock.away();
    clock += 31000;
    lock.back();
    await Future<void>.delayed(Duration.zero);
    expect(lock.showLock, isTrue);
    expect(mesh.calls, isEmpty);
    mesh.screenLockAvailable = true;
    await lock.unlock();
    expect(lock.locked, isFalse);
  });

  test(
    'a biometric result received while hidden cannot open the app',
    () async {
      final pending = _DeferredAuthentication();
      state.settings.appLock = true;
      final guard = AppLock(
        mesh: pending,
        state: state,
        saveSettings: (_) async {},
        now: () => clock,
      );
      addTearDown(guard.dispose);
      guard.away();
      clock += 31000;
      guard.back();
      await Future<void>.delayed(Duration.zero);
      expect(guard.locked && guard.busy, isTrue);
      guard.away();
      pending.answer.complete(true);
      await Future<void>.delayed(Duration.zero);
      expect(guard.showLock, isTrue);
      expect(guard.busy, isFalse);
    },
  );

  test('only one biometric prompt can change lock settings', () async {
    final pending = _DeferredAuthentication();
    final guard = AppLock(
      mesh: pending,
      state: state,
      saveSettings: (p) async => saved.add(p),
    );
    addTearDown(guard.dispose);
    final first = guard.setAppLock(true);
    final second = guard.setAppLock(false);
    pending.answer.complete(true);
    expect(await first, isTrue);
    expect(await second, isFalse);
    expect(saved, [
      {'appLock': true},
    ]);
  });

  test('setAppLock requires authentication', () async {
    mesh.authResult = false;
    expect(await lock.setAppLock(true), isFalse);
    expect(saved, isEmpty);
    expect(mesh.secure, isEmpty);
    mesh.authResult = true;
    expect(await lock.setAppLock(true), isTrue);
    expect(saved, [
      {'appLock': true},
    ]);
    expect(mesh.secure, [true]);
  });
}
