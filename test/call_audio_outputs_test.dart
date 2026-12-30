import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/call_manager.dart' show CallAudioOutputs;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ripplo/audio');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const options = [
    {'id': 42, 'kind': 'USB', 'active': false},
    {'id': 71, 'kind': 'Bluetooth', 'active': true},
  ];

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('224 shared audio picker routes the selected device and refreshes once', () async {
    var refreshes = 0;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'audioOutputs' ? options : true;
    });
    final picker = CallAudioOutputs(() => 'live', () async { refreshes++; });
    final devices = await picker.devices();
    expect(devices.where((d) => d.active).single.kind, 'Bluetooth');
    expect(await picker.select(devices.first.id), isTrue);
    expect(calls.map((call) => call.method), ['audioOutputs', 'audioSelect']);
    expect(calls.first.arguments, {'session': 'live'});
    expect(calls.last.arguments, {'session': 'live', 'id': 42});
    expect(refreshes, 1);
  });

  test('224 a picker cannot reroute the next call or refresh on late success', () async {
    String? session = 'group';
    var attempts = 0, refreshes = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      attempts++;
      session = 'replacement';
      return call.method == 'audioOutputs' ? options : true;
    });
    final first = CallAudioOutputs(() => session, () async { refreshes++; });
    expect(await first.devices(), isEmpty);
    expect(await first.select(42), isFalse);
    expect(attempts, 1);
    session = 'private';
    final second = CallAudioOutputs(() => session, () async { refreshes++; });
    expect(await second.select(71), isFalse);
    session = null;
    expect(await second.devices(), isEmpty);
    expect(attempts, 2);
    expect(refreshes, 0);
  });

  test('224 unplugged device does not falsely confirm the route', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => false);
    var refreshed = false;
    final picker = CallAudioOutputs(() => 'group', () async { refreshed = true; });
    expect(await picker.select(42), isFalse);
    expect(refreshed, isFalse);
  });
}
