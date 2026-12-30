import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/core/call_audio_engine.dart' show MethodChannelCallAudio;
import 'package:ripplo/core/call_manager.dart' show CallAudioOutputs;
import 'package:ripplo/ui/components/call_controls.dart';
import 'package:ripplo/ui/shared_widgets.dart' show RBtn, RSheet;

import 'support/pump_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ripplo/audio');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const options = [
    {'id': 42, 'kind': 'USB', 'active': false},
    {'id': 71, 'kind': 'Bluetooth', 'active': true},
  ];

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('227 Bluetooth to USB updates the active device and list without a speaker change',
      (tester) async {
    final picker = GlobalKey<CallOutputPickerState>();
    final speaker = ValueNotifier(false);
    addTearDown(speaker.dispose);
    final backend = MethodChannelCallAudio(methods: channel);
    var session = '', reads = 0, selections = 0, routeChanges = 0;
    var current = options;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'audioStart') session = call.arguments['session'] as String;
      if (call.method == 'audioOutputs') {
        reads++;
        return current;
      }
      if (call.method == 'audioSelect') selections++;
      return null;
    });
    backend.onRouteChanged = () => routeChanges++;
    await backend.start(raw: false);
    final audio = CallAudioOutputs(() => session, () async {},
        outputChanges: backend.outputChanges);
    await pumpScreen(tester, CallOutputPicker(key: picker), theme: Brightness.dark);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await picker.currentState!.open(audio, speaker, () => !speaker.value);
    await tester.pumpAndSettle();
    expect(find.text('✓ Bluetooth'), findsOneWidget);
    final staleTap = tester.widget<RBtn>(find.ancestor(
      of: find.text('USB'), matching: find.byType(RBtn),
    )).onTap!;
    Future<void> change(String event, String key) async {
      await messenger.handlePlatformMessage(
        channel.name, channel.codec.encodeMethodCall(MethodCall(event, key)), (_) {},
      );
      await tester.pumpAndSettle();
    }
    await change('audioRouteChanged', 'old');
    await change('audioOutputsChanged', 'old');
    expect(reads, 1);
    current = const [
      {'id': 42, 'kind': 'USB', 'active': true},
      {'id': 71, 'kind': 'Bluetooth', 'active': false},
    ];
    await change('audioRouteChanged', session);
    expect(find.text('✓ USB'), findsOneWidget);
    expect(find.text('Bluetooth'), findsOneWidget);
    staleTap();
    await tester.pump();
    expect(selections, 0);
    current = [current.first];
    await change('audioOutputsChanged', session);
    expect(find.text('Bluetooth'), findsNothing);
    expect(find.text('✓ USB'), findsOneWidget);
    expect(speaker.value, isFalse);
    expect(routeChanges, 1);
    expect(reads, 3);
    tester.widget<RSheet>(find.byType(RSheet)).onDismiss();
    await tester.pump();
    await change('audioOutputsChanged', session);
    expect(reads, 3);
    await backend.stop();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('227 a burst of output changes invalidates a delayed device snapshot',
      (tester) async {
    final picker = GlobalKey<CallOutputPickerState>();
    final revision = ValueNotifier(0);
    final active = ValueNotifier(true);
    addTearDown(revision.dispose);
    addTearDown(active.dispose);
    final delayed = Completer<Object?>();
    var reads = 0, selections = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'audioOutputs') {
        reads++;
        if (reads == 1) return options;
        if (reads == 2) return delayed.future;
        return [options.last];
      }
      selections++;
      return true;
    });
    final audio = CallAudioOutputs(() => 'group', () async {}, outputChanges: revision);
    await pumpScreen(tester, CallOutputPicker(key: picker), theme: Brightness.dark);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await picker.currentState!.open(audio, active, () => active.value);
    await tester.pumpAndSettle();
    final staleTap = tester.widget<RBtn>(find.ancestor(
      of: find.text('USB'), matching: find.byType(RBtn),
    )).onTap!;
    revision.value++;
    await tester.pump();
    revision.value++;
    revision.value++;
    staleTap();
    await tester.pump();
    expect(reads, 2);
    expect(selections, 0);
    delayed.complete([options.first]);
    await tester.pumpAndSettle();
    expect(reads, 3);
    expect(find.text('USB'), findsNothing);
    expect(find.text('✓ Bluetooth'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    revision.value++;
    await tester.pump();
    expect(reads, 3);
  });

  testWidgets('226 delayed discovery cannot replace new outputs after PiP',
      (tester) async {
    final picker = GlobalKey<CallOutputPickerState>();
    final inPip = ValueNotifier(false);
    addTearDown(inPip.dispose);
    final audio = CallAudioOutputs(() => 'live', () async {});
    final old = Completer<Object?>();
    var discoveries = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (++discoveries == 1) return old.future;
      return [options.last];
    });
    await pumpScreen(tester, CallOutputPicker(key: picker), theme: Brightness.dark);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    Future<void> open() => picker.currentState!.open(audio, inPip, () => !inPip.value);
    final pending = open();
    await tester.pump();
    expect(discoveries, 1);
    inPip.value = true;
    inPip.value = false;
    await open();
    await tester.pumpAndSettle();
    expect(find.text('✓ Bluetooth'), findsOneWidget);
    old.complete([options.first]);
    await pending;
    await tester.pumpAndSettle();
    expect(discoveries, 2);
    expect(find.text('USB'), findsNothing);
    expect(find.text('✓ Bluetooth'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('226 stale taps and dismissals cannot affect a reopened picker',
      (tester) async {
    final picker = GlobalKey<CallOutputPickerState>();
    final speaker = ValueNotifier(false);
    addTearDown(speaker.dispose);
    final audio = CallAudioOutputs(() => 'live', () async {});
    var selections = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'audioOutputs') return options;
      selections++;
      return true;
    });
    await pumpScreen(tester, CallOutputPicker(key: picker), theme: Brightness.dark);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    Future<void> open() async {
      final enabled = speaker.value;
      await picker.currentState!.open(audio, speaker, () => speaker.value == enabled);
      await tester.pumpAndSettle();
    }
    await open();
    final dismiss = tester.widget<RSheet>(find.byType(RSheet)).onDismiss;
    final choose = tester.widget<RBtn>(find.ancestor(
      of: find.text('USB'), matching: find.byType(RBtn),
    )).onTap!;
    speaker.value = true;
    await tester.pump();
    expect(find.byType(RSheet), findsNothing);
    await open();
    choose();
    dismiss();
    await tester.pumpAndSettle();
    expect(selections, 0);
    expect(find.text('USB'), findsOneWidget);
    tester.widget<RSheet>(find.byType(RSheet)).onDismiss();
    await tester.pump();
    expect(find.byType(RSheet), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('225 call picker expires on lock, replacement and app inactivity',
      (tester) async {
    final picker = GlobalKey<CallOutputPickerState>();
    final unlocked = ValueNotifier(true);
    addTearDown(unlocked.dispose);
    final session = ValueNotifier<String?>('group');
    addTearDown(session.dispose);
    var selections = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'audioOutputs') return options;
      selections++;
      return true;
    });
    await pumpScreen(tester, CallOutputPicker(key: picker), theme: Brightness.dark);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    Future<void> open() async {
      await picker.currentState!.open(
        CallAudioOutputs(() => session.value, () async {}),
        Listenable.merge([unlocked, session]), () => unlocked.value,
      );
      await tester.pumpAndSettle();
      expect(find.text('USB'), findsOneWidget);
    }
    await open();
    unlocked.value = false;
    await tester.pump();
    expect(find.text('USB'), findsNothing);
    unlocked.value = true;
    await open();
    session.value = 'replacement';
    await tester.pump();
    expect(find.text('USB'), findsNothing);
    await open();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text('USB'), findsNothing);
    await picker.currentState!.open(
      CallAudioOutputs(() => session.value, () async {}),
      Listenable.merge([unlocked, session]), () => unlocked.value,
    );
    await tester.pump();
    expect(find.text('USB'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('USB'), findsNothing);
    expect(selections, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('225 call picker accepts a single request and a single selection',
      (tester) async {
    final picker = GlobalKey<CallOutputPickerState>();
    final active = ValueNotifier(true);
    addTearDown(active.dispose);
    final result = Completer<bool>();
    var discoveries = 0, selections = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'audioOutputs') {
        discoveries++;
        return options;
      }
      selections++;
      return result.future;
    });
    await pumpScreen(tester, CallOutputPicker(key: picker), theme: Brightness.dark);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    Future<void> open() => picker.currentState!.open(
      CallAudioOutputs(() => 'live', () async {}), active, () => active.value,
    );
    await Future.wait([open(), open()]);
    await tester.pumpAndSettle();
    expect(discoveries, 1);
    expect(find.text('USB'), findsOneWidget);
    final choose = tester.widget<RBtn>(find.ancestor(
      of: find.text('USB'), matching: find.byType(RBtn),
    )).onTap!;
    choose();
    choose();
    await open();
    result.complete(true);
    await tester.pumpAndSettle();
    expect(discoveries, 1);
    expect(selections, 1);
    expect(find.text('USB'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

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
