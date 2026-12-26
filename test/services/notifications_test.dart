import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/services/local_notifications.dart';

import 'package:ripplo/translations.dart';

import 'fake_mesh.dart';

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  test('skips the notice of the chat that is open while visible', () async {
    final m = FakeMesh(isNative: false);
    final n = Notifications(mesh: m, visible: () => true)..setOpenChat('a');
    n.notify((title: 'T', body: 'B', chatId: 'a'));
    await settle();
    expect(m.notified, isEmpty);
    n.notify((title: 'T', body: 'B', chatId: 'b'));
    await settle();
    expect(m.notified.map((x) => x.chatId), ['b']);
  });

  test('shows the open chat notice when the app is hidden', () async {
    final m = FakeMesh(isNative: false);
    final n = Notifications(mesh: m, visible: () => false)..setOpenChat('a');
    n.notify((title: 'T', body: 'B', chatId: 'a'));
    await settle();
    expect(m.notified.length, 1);
  });

  test('background notices include the last open chat and groups', () async {
    final m = FakeMesh()..permissions = {'notifications': 'granted'};
    final n = Notifications(
      mesh: m,
      visible: () => false,
      allowChat: (id) => id != 'muted',
      hidePreview: () => true,
    )..setOpenChat('direct');
    for (final id in ['direct', 'group', 'muted', 'direct']) {
      n.notify((title: 'Name', body: 'Private text', chatId: id));
    }
    await settle();
    expect(m.notified.map((item) => item.chatId), [
      'direct',
      'group',
      'direct',
    ]);
    expect(m.notified.every((item) => item.body == t('newMessage')), isTrue);
  });

  test('a null chat matches a null open chat, as in the JS rule', () async {
    final m = FakeMesh(isNative: false);
    final n = Notifications(mesh: m, visible: () => true);
    n.notify((title: 'T', body: 'B', chatId: null));
    await settle();
    expect(m.notified, isEmpty);
    n.setOpenChat('a');
    n.notify((title: 'T', body: 'B', chatId: null));
    await settle();
    expect(m.notified.length, 1);
  });

  test(
    'concurrent notices share one check without prompting in the background',
    () async {
      final m = FakeMesh()
        ..permissions = {'notifications': 'denied'}
        ..requested = {'notifications': 'denied'};
      final n = Notifications(mesh: m, visible: () => false);
      n.notify((title: 'T', body: 'B', chatId: 'a'));
      n.notify((title: 'T', body: 'B', chatId: 'a'));
      await settle();
      expect(m.notified, isEmpty);
      expect(m.calls, ['check']);
    },
  );

  test('permissions can change without restarting the app', () async {
    final m = FakeMesh();
    final n = Notifications(mesh: m, visible: () => false);
    for (final permission in ['denied', 'granted', 'denied']) {
      m.permissions = {'notifications': permission};
      n.notify((title: 'T', body: 'B', chatId: 'a'));
      await settle();
    }
    expect(m.calls, ['check', 'check', 'notify', 'check']);
    expect(m.notified, hasLength(1));
  });

  test(
    'opening a chat during the permission check cancels its notice',
    () async {
      final m = FakeMesh()..permissions = {'notifications': 'granted'};
      final n = Notifications(mesh: m, visible: () => true);
      n.notify((title: 'T', body: 'B', chatId: 'a'));
      n.setOpenChat('a');
      await settle();
      expect(m.notified, isEmpty);
    },
  );

  test('app lock hides the preview even if enabled during dispatch', () async {
    final previous = locale.value;
    addTearDown(() => locale.value = previous);
    locale.value = 'ro';
    var hide = false;
    final m = FakeMesh()..permissions = {'notifications': 'granted'};
    final n = Notifications(
      mesh: m,
      visible: () => false,
      hidePreview: () => hide,
    );
    n.notify((title: 'Nume', body: 'Secret', chatId: 'a'));
    hide = true;
    await settle();
    expect(m.notified.single, (
      title: 'Messenger',
      body: 'Mesaj nou',
      chatId: 'a',
    ));
  });

  test('native delivers when permission is already granted', () async {
    final m = FakeMesh()..permissions = {'notifications': 'granted'};
    final n = Notifications(mesh: m, visible: () => false);
    n.notify((title: 'T', body: 'B', chatId: 'a'));
    await settle();
    expect(m.notified.length, 1);
    expect(m.calls, ['check', 'notify']);
  });

  test(
    'takeTap passes the chat of a pending open to the tap callback',
    () async {
      final m = FakeMesh();
      final taps = <String>[];
      final n = Notifications(mesh: m)..onTap = taps.add;
      await n.takeTap();
      expect(taps, isEmpty);
      m.takeOpenResult = {'chatId': 'c'};
      await n.takeTap();
      expect(taps, ['c']);
    },
  );
}
