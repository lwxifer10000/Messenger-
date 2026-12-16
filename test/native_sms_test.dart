import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/navigation_stack.dart';
import 'package:ripplo/services/native_sms.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/views/sms_view.dart';
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  late NativeSms service;
  const number = '+40700000000';
  const now = 1768465620000;
  final calls = <MethodCall>[];
  late Map<String, Object> access;
  late List<Map<String, Object>> rows;
  bool fail = false;
  Map<String, String>? intent;
  Map<String, Object> row(
    int id,
    String body,
    int kind, {
    int sim = 7,
    bool read = true,
    int thread = 11,
  }) => {
    'id': id,
    'address': number,
    'thread': thread,
    'date': now - (8 - id) * 60000,
    'body': body,
    'type': kind,
    'read': read,
    'sim': sim,
  };

  setUp(() {
    service = NativeSms();
    calls.clear();
    intent = null;
    fail = false;
    locale.value = 'ro';
    access = {
      'available': true,
      'role': true,
      'ready': true,
      'phone': true,
      'defaultId': 7,
      'sims': [
        {'id': 7, 'slot': 1},
        {'id': 43, 'slot': 2},
      ],
    };
    rows = [
      row(7, 'Da, te aștept la intrarea în gară.', 1, sim: 43, read: false),
      row(5, 'Mai avem timp pentru o cafea?', 2, sim: 43),
      row(4, 'Trenul pleacă la 11:30.', 1),
      row(3, 'Am ajuns în Brașov.', 2),
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeSms.channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'take':
              return intent;
            case 'status':
              return access;
            case 'role':
              return false;
            case 'list':
              final thread = call.arguments['thread'];
              final before = call.arguments['before'] as int;
              return rows
                  .where(
                    (m) =>
                        (thread == 0 || thread == m['thread']) &&
                        (before == 0 || (m['id'] as int) < before),
                  )
                  .take(60)
                  .toList();
            case 'read':
              for (final m in rows) {
                m['read'] = true;
              }
              return true;
            case 'segments':
              return 2;
            case 'send':
              if (fail) throw PlatformException(code: 'failed');
              rows.insert(
                0,
                row(
                  8,
                  call.arguments['body'] as String,
                  4,
                  sim: call.arguments['sim'] as int,
                ),
              );
              return 11;
            default:
              return null;
          }
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeSms.channel, null);
    NativeSms.channel.setMethodCallHandler(null);
  });
  Iterable<MethodCall> ops(String name) => calls.where((m) => m.method == name);
  Future<void> start(WidgetTester tester) async {
    await pumpScreen(
      tester,
      SmsView(onBack: () {}, service: service),
      theme: Brightness.dark,
      nowMs: now,
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final found = find.text(text).last;
    await tester.ensureVisible(found);
    await tester.tap(found);
    await tester.pumpAndSettle();
  }

  Future<void> button(WidgetTester tester, LucideData icon) async {
    await tester.tap(
      find.byWidgetPredicate((w) => w is RIconBtn && w.icon == icon).last,
    );
    await tester.pumpAndSettle();
  }

  Future<void> reply(WidgetTester tester) async {
    await start(tester);
    await tap(tester, number);
    await tap(tester, 'SIM 2');
    await tester.enterText(
      find.byType(TextField).last,
      'Ne vedem în cinci minute.',
    );
    await tester.pumpAndSettle();
  }

  test('routing keeps numbers and bodies out of the route', () {
    final router = RipploRouter();
    router.push('/sms');
    expect(router.full, isTrue);
    expect(router.stack, ['/', '/sms']);
    router.back();
    expect(router.location, '/');
  });
  testWidgets(
    'no reads or permission prompts before SMS role; refusal is respected',
    (tester) async {
      access['role'] = false;
      await start(tester);
      expect(find.text(t('smsMms')), findsOneWidget);
      expect(ops('role'), isEmpty);
      await expectGolden(tester, 'messenger', 'sms-setup', Brightness.dark);
      await tap(tester, t('smsRole'));
      expect(ops('role'), hasLength(1));
      expect(ops('permissions'), isEmpty);
      expect(ops('list'), isEmpty);
      expect(ops('send'), isEmpty);
    },
  );

  testWidgets('role without permissions does not read history', (tester) async {
    access['ready'] = false;
    await start(tester);
    await tap(tester, t('smsPermissions'));
    expect(ops('permissions'), hasLength(1));
    expect(ops('list'), isEmpty);
    expect(find.text(number), findsNothing);
  });
  testWidgets(
    'inbox groups by thread, read is explicit and bounded by last known id',
    (tester) async {
      await start(tester);
      expect(find.text(number), findsOneWidget);
      await tap(tester, number);
      expect(ops('read'), isEmpty);
      expect(find.text(t('smsSent')), findsNothing);
      expect(find.textContaining('Trimis'), findsNWidgets(2));
      await tap(tester, t('smsRead'));
      expect(ops('read').single.arguments, {'thread': 11, 'through': 7});
      expect(find.text(t('smsRead')), findsNothing);
    },
  );
  testWidgets(
    'review uses selected SIM and only an explicit confirmation dispatches SMS',
    (tester) async {
      await reply(tester);
      await expectGolden(tester, 'messenger', 'sms-native', Brightness.dark);
      await button(tester, LucideIcons.send);
      expect(ops('segments').single.arguments['sim'], 43);
      expect(ops('send'), isEmpty);
      expect(find.textContaining('Segmente SMS estimate · 2'), findsOneWidget);
      await expectGolden(tester, 'messenger', 'sms-confirm', Brightness.dark);
      await tap(tester, t('cancel'));
      expect(ops('send'), isEmpty);
      await button(tester, LucideIcons.send);
      await tap(tester, t('smsSend'));
      expect(ops('send').single.arguments, {
        'sim': 43,
        'address': number,
        'body': 'Ne vedem în cinci minute.',
        'parts': 2,
      });
      expect(find.textContaining(t('smsPending')), findsOneWidget);
    },
  );
  testWidgets('failed dispatch retains draft, does not automatically retry', (
    tester,
  ) async {
    await reply(tester);
    fail = true;
    await button(tester, LucideIcons.send);
    await tap(tester, t('smsSend'));
    expect(find.text(t('smsErrorSend')), findsOneWidget);
    expect(find.text('Ne vedem în cinci minute.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
    expect(ops('send'), hasLength(1));
  });
  testWidgets('removing selected SIM closes the confirmation', (tester) async {
    await reply(tester);
    await button(tester, LucideIcons.send);
    access['sims'] = [
      {'id': 7, 'slot': 1},
    ];
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text(t('smsConfirm')), findsNothing);
    expect(ops('send'), isEmpty);
  });
  testWidgets('losing role hides contents and does not send', (tester) async {
    await reply(tester);
    access['role'] = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text(number), findsNothing);
    expect(find.text(t('smsRole')), findsOneWidget);
    expect(ops('send'), isEmpty);
  });
  testWidgets('external request is only a draft and cannot trigger payment', (
    tester,
  ) async {
    intent = {'address': number, 'body': 'Salut & ?#% +'};
    var opened = 0;
    await service.start(() => opened++);
    await start(tester);
    expect(opened, 1);
    expect(find.text(number), findsOneWidget);
    expect(find.text('Salut & ?#% +'), findsOneWidget);
    expect(ops('segments'), isEmpty);
    expect(ops('send'), isEmpty);
  });
  testWidgets('new SMS rejects multiple recipients before native dispatch', (
    tester,
  ) async {
    await start(tester);
    await button(tester, LucideIcons.pencil);
    await tester.enterText(find.byType(TextField).first, '010;020');
    await tester.enterText(find.byType(TextField).last, 'Bună');
    await tester.pumpAndSettle();
    await button(tester, LucideIcons.send);
    expect(find.text(t('invalidNumber')), findsOneWidget);
    expect(ops('segments'), isEmpty);
  });
  testWidgets(
    'history pagination uses smallest loaded id and never duplicates rows',
    (tester) async {
      rows = [for (int i = 61; i > 0; i--) row(i, 'text $i', 1)];
      await start(tester);
      await tap(tester, t('smsOlder'));
      expect(ops('list').last.arguments['before'], 2);
      expect(find.text(number), findsOneWidget);
      expect(find.text(t('smsOlder')), findsNothing);
    },
  );
  testWidgets(
    'no default SIM requires selection if both subscriptions are active',
    (tester) async {
      access['defaultId'] = -1;
      await start(tester);
      await tap(tester, number);
      await tester.enterText(find.byType(TextField).last, 'Bună');
      await tester.pumpAndSettle();
      await button(tester, LucideIcons.send);
      expect(ops('segments'), isEmpty);
      await tap(tester, 'SIM 1');
      await button(tester, LucideIcons.send);
      expect(ops('segments').single.arguments['sim'], 7);
      expect(ops('send'), isEmpty);
    },
  );
}
