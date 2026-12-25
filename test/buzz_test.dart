import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/messenger_core.dart';
import 'core_msgs_test.dart' hide main;

void main() {
  test('Buzz uses the encrypted text route, not a text trigger', () async {
    final a = await user('Alice'), b = await user('Bob');
    addTearDown(a.core.close);
    addTearDown(b.core.close);
    connect(a.mesh, b.mesh);
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    final alerts = <String>[];
    b.core.buzzNotifier = (n) => alerts.add(n.chatId!);
    final plain = await a.core.sendText(b.id, buzzText);
    await waitFor(() => plain.status == 'delivered');
    expect(alerts, isEmpty);
    final buzz = await a.core.sendBuzz(b.id);
    await waitFor(() => buzz.status == 'delivered');
    expect(alerts, [a.id]);
    expect(b.state.msgs(a.id)!.last['buzz'], true);
    expect(await codeOf(a.core.sendBuzz(b.id)), 'buzzWait');
    await b.core.onAppMessage(a.id, a.core.textBody(buzz, null));
    expect(alerts, [a.id]);
    await Future<void>.delayed(const Duration(milliseconds: 5050));
    final next = await a.core.sendBuzz(b.id);
    await waitFor(() => next.status == 'delivered');
    expect(alerts, [a.id, a.id]);
  });
  test('stale, silenced and opted out Buzz messages do not vibrate', () async {
    final a = await user('Alice'), b = await user('Bob');
    addTearDown(a.core.close);
    addTearDown(b.core.close);
    connect(a.mesh, b.mesh);
    await a.core.addContactFromLink(b.link);
    await unlock(a, b);
    var count = 0;
    b.core.buzzNotifier = (_) => count++;
    Future<void> receive(int i, {int age = 0}) => b.core.onAppMessage(a.id, {
      'id': i.toString().padLeft(32, '0'),
      't': 'msg',
      'text': buzzText,
      'buzz': true,
      'ts': DateTime.now().millisecondsSinceEpoch - age,
    });
    await receive(1, age: 90000);
    final chat = b.core.chatOf(a.id)!;
    chat['alerts'] = 'off';
    await receive(2);
    chat.remove('alerts');
    await b.core.saveSettings({'buzzAlerts': false});
    await receive(3);
    expect(count, 0);
    await b.core.saveSettings({'buzzAlerts': true});
    await receive(4);
    await receive(5);
    expect(count, 1);
  });
}
