import 'package:ripplo/ui/views/chat_list_view.dart';
import 'support/fixtures.dart' show scene;
import 'package:ripplo/util/byte_encoding.dart' show unb64;
import 'package:ripplo/ui/components/portraits.dart';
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
  final book = <String, Map<String, Object>>{};
  final pinned = <Map<String, Object>>[];
  bool denyContacts = false;
  late Map<String, Object> access;
  late List<Map<String, Object>> rows;
  final saved = <Map<String, Object>>[];
  bool fail = false, failDraft = false;
  String folder = 'inbox';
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
    denyContacts = false;
    pinned.clear();
    book.clear();
    saved.clear();
    failDraft = false;
    folder = 'inbox';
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
            case 'ackWarning':
              final warnings = access['warnings'] as Map;
              final kind = call.arguments['kind'];
              if (warnings[kind] == call.arguments['stamp']) {
                warnings.remove(kind);
              }
              return true;
            case 'contactsOn':
              access['contacts'] = !denyContacts;
              return !denyContacts;
            case 'contactsOff':
              access['contacts'] = false;
              return true;
            case 'people':
              return book;
            case 'pinned':
              return pinned;
            case 'role':
              return false;
            case 'saveDraft':
              if (failDraft) throw PlatformException(code: 'disk');
              saved.clear();
              saved.add({
                'id': 'abc',
                'address': call.arguments['address'] as String,
                'body': call.arguments['body'] as String,
                'sim': call.arguments['sim'] as int,
                'date': now,
              });
              return true;
            case 'drafts':
              return saved;
            case 'deleteDraft':
              if (failDraft) throw PlatformException(code: 'disk');
              saved.clear();
              return true;
            case 'organize':
              switch (call.arguments['action']) {
                case 'pin':
                  access['pins'] = [11];
                  pinned.add(rows.first);
                case 'unpin':
                  access['pins'] = <int>[];
                  pinned.clear();
                case 'mute':
                  rows.first['muted'] = true;
                case 'unmute':
                  rows.first['muted'] = false;
                case 'filterOn':
                  access['filter'] = true;
                case 'filterOff':
                  access['filter'] = false;
                case 'archive':
                  folder = 'archive';
                case 'spam':
                  folder = 'spam';
                case 'blocked':
                  folder = 'blocked';
                default:
                  folder = 'inbox';
              }
              return true;
            case 'list':
              if (folder != call.arguments['folder']) return [];
              final query = call.arguments['query'] as String;
              final thread = call.arguments['thread'];
              final before = call.arguments['before'] as int;
              return rows
                  .where(
                    (m) =>
                        (thread == 0 || thread == m['thread']) &&
                        (m['body'].toString().contains(query) ||
                            m['address'].toString().contains(query)) &&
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
  Future<void> start(
    WidgetTester tester, {
    Brightness theme = Brightness.dark,
  }) async {
    await pumpScreen(
      tester,
      SmsView(onBack: () {}, service: service),
      theme: theme,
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
      expect(ops('read').single.arguments, {
        'thread': 11,
        'through': 7,
        'ids': [7],
      });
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

  test('delivery requires a sent row with an explicit positive report', () {
    String label(int kind, int status) =>
        SmsRow({...row(1, 'mesaj', kind), 'status': status}).label;
    expect(label(2, 0), 'smsDelivered');
    expect(label(2, 32), 'smsUnconfirmed');
    expect(label(2, 64), 'smsUndelivered');
    for (final code in [-1, 23, 100]) {
      expect(label(2, code), 'smsSent');
    }
    expect(label(4, 0), 'smsPending');
    expect(label(5, 0), 'smsFailed');
    expect(label(1, 0), 'smsIncoming');
  });

  testWidgets('a report requires a separate opt-in for each confirmation', (
    tester,
  ) async {
    await reply(tester);
    await button(tester, LucideIcons.send);
    final toggle = find.byType(RSwitch);
    expect(tester.widget<RSwitch>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<RSwitch>(toggle).value, isTrue);
    expect(ops('send'), isEmpty);
    await tap(tester, t('cancel'));
    await button(tester, LucideIcons.send);
    expect(tester.widget<RSwitch>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tap(tester, t('smsSend'));
    expect(ops('send').single.arguments['report'], true);
    expect(ops('send').single.arguments['sim'], 43);
  });

  testWidgets('sent, confirmed and failed delivery appear separately', (
    tester,
  ) async {
    rows = [
      {...row(8, 'Anunță-mă când ajungi.', 2), 'status': 32},
      {...row(6, 'Ne întâlnim la gară.', 2), 'status': 0},
      {...row(4, 'Am ajuns în Brașov.', 2), 'status': 64},
    ];
    await start(tester);
    await tap(tester, number);
    for (final key in ['smsDelivered', 'smsUnconfirmed', 'smsUndelivered']) {
      expect(find.textContaining(t(key)), findsOneWidget);
    }
    await expectGolden(tester, 'messenger', 'sms-reports', Brightness.dark);
  });

  testWidgets('missed MMS alert opens settings only on request', (
    tester,
  ) async {
    access['warnings'] = {'mms': now};
    await start(tester);
    expect(find.text(t('smsMmsMissed')), findsOneWidget);
    expect(ops('settings'), isEmpty);
    await expectGolden(tester, 'messenger', 'sms-warning', Brightness.dark);
    await tap(tester, t('smsSettings'));
    expect(ops('settings'), hasLength(1));
    expect(ops('ackWarning'), isEmpty);
    await tap(tester, t('smsDismissWarning'));
    expect(ops('ackWarning').single.arguments, {'kind': 'mms', 'stamp': now});
    expect(find.text(t('smsMmsMissed')), findsNothing);
    expect(ops('send'), isEmpty);
  });

  testWidgets('stale dismissal cannot erase a more recent alert', (
    tester,
  ) async {
    final warnings = {'lostSms': now, 'mms': now - 1000};
    access['warnings'] = warnings;
    await start(tester);
    expect(find.text(t('smsStoreFailed')), findsOneWidget);
    warnings['mms'] = now + 1000;
    await tap(tester, t('smsDismissWarning'));
    expect(ops('ackWarning').single.arguments['stamp'], now - 1000);
    expect(find.text(t('smsMmsMissed')), findsOneWidget);
    expect(find.text(t('smsStoreFailed')), findsOneWidget);
  });

  testWidgets('without SMS role warnings stay private', (tester) async {
    access['warnings'] = {'lostSms': now, 'mms': now};
    access['role'] = false;
    await start(tester);
    expect(find.text(t('smsStoreFailed')), findsNothing);
    expect(find.text(t('smsMmsMissed')), findsNothing);
    expect(ops('ackWarning'), isEmpty);
  });

  testWidgets('search debounces and finds messages beyond the loaded page', (
    tester,
  ) async {
    rows = [
      for (int i = 79; i > 1; i--) row(i, 'text $i', 1),
      row(1, 'ultimul tren', 1),
    ];
    await start(tester);
    await tester.enterText(find.byType(TextField), 'ultima');
    await tester.pump(const Duration(milliseconds: 90));
    await tester.enterText(find.byType(TextField), 'tren');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(ops('list'), hasLength(2));
    expect(ops('list').last.arguments['query'], 'tren');
    expect(find.text('ultimul tren'), findsOneWidget);
    await tap(tester, number);
    expect(find.text('text 79'), findsNothing);
    await tap(tester, t('smsAllThread'));
    expect(find.text('text 79'), findsOneWidget);
    expect(ops('read'), isEmpty);
  });

  testWidgets('archiving and restoring do not remove history', (tester) async {
    await start(tester);
    await tap(tester, number);
    await button(tester, LucideIcons.settings);
    await tap(tester, t('archiveChat'));
    expect(ops('organize').single.arguments['thread'], 11);
    expect(find.text(number), findsNothing);
    await tap(tester, t('smsArchive'));
    await tap(tester, number);
    await button(tester, LucideIcons.settings);
    await tap(tester, t('smsRestore'));
    expect(find.text(number), findsOneWidget);
    expect(rows, hasLength(4));
  });

  testWidgets('blocked sender has no reply composer until unblocked', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, number);
    await button(tester, LucideIcons.settings);
    await tap(tester, t('smsBlock'));
    expect(ops('organize').single.arguments['address'], number);
    expect(find.text(number), findsNothing);
    await tap(tester, t('smsBlocked'));
    await tap(tester, number);
    expect(find.byType(TextField), findsNothing);
    await tap(tester, t('smsUnblock'));
    expect(find.text(number), findsOneWidget);
    expect(ops('send'), isEmpty);
  });

  testWidgets('spam filter and sender exceptions are opt in', (tester) async {
    await start(tester);
    await button(tester, LucideIcons.settings);
    expect(tester.widget<RSwitch>(find.byType(RSwitch)).value, isFalse);
    await tester.tap(find.byType(RSwitch));
    await tester.pumpAndSettle();
    expect(ops('organize').single.arguments['action'], 'filterOn');
    await button(tester, LucideIcons.chevronLeft);
    await tap(tester, number);
    await button(tester, LucideIcons.settings);
    await tap(tester, t('smsMarkSpam'));
    await tap(tester, t('smsSpam'));
    await tap(tester, number);
    await tap(tester, t('smsNotSpam'));
    expect(ops('organize').last.arguments['action'], 'allow');
    expect(find.text(number), findsOneWidget);
  });

  testWidgets('saved draft restores SIM and is removed only after dispatch', (
    tester,
  ) async {
    await reply(tester);
    await button(tester, LucideIcons.chevronLeft);
    await tap(tester, t('smsSaveDraft'));
    expect(saved.single['sim'], 43);
    expect(ops('send'), isEmpty);
    await expectGolden(tester, 'messenger', 'sms-drafts', Brightness.dark);
    await tap(tester, number);
    await button(tester, LucideIcons.send);
    expect(ops('segments').last.arguments['sim'], 43);
    fail = true;
    await tap(tester, t('smsSend'));
    expect(saved, hasLength(1));
    fail = false;
    await button(tester, LucideIcons.send);
    await tap(tester, t('smsSend'));
    expect(ops('deleteDraft').single.arguments['draftId'], 'abc');
    expect(saved, isEmpty);
  });

  testWidgets('failed save preserves unsent text and never dispatches', (
    tester,
  ) async {
    await reply(tester);
    failDraft = true;
    await button(tester, LucideIcons.chevronLeft);
    await tap(tester, t('smsSaveDraft'));
    expect(find.text(t('smsDraftError')), findsOneWidget);
    expect(find.text('Ne vedem în cinci minute.'), findsOneWidget);
    expect(ops('send'), isEmpty);
  });

  testWidgets('explicit draft deletion and absent SIM do not send', (
    tester,
  ) async {
    saved.add({
      'id': 'abc',
      'address': number,
      'body': 'text',
      'sim': 999,
      'date': now,
    });
    await start(tester);
    await tap(tester, t('smsDrafts'));
    await tap(tester, number);
    expect(find.text(t('smsNoSim')), findsOneWidget);
    await button(tester, LucideIcons.send);
    expect(ops('segments'), isEmpty);
    await button(tester, LucideIcons.chevronLeft);
    await tap(tester, t('smsDiscardYes'));
    expect(saved, isEmpty);
    expect(ops('send'), isEmpty);
  });

  testWidgets('cleanup failure never triggers another paid send', (
    tester,
  ) async {
    saved.add({
      'id': 'abc',
      'address': number,
      'body': 'text',
      'sim': 7,
      'date': now,
    });
    await start(tester);
    await tap(tester, t('smsDrafts'));
    await tap(tester, number);
    failDraft = true;
    await button(tester, LucideIcons.send);
    await tap(tester, t('smsSend'));
    expect(find.text(t('smsDraftRetained')), findsOneWidget);
    expect(ops('send'), hasLength(1));
    expect(find.text(t('smsConfirm')), findsNothing);
  });

  testWidgets('contact access is opt-in and denial leaves SMS usable', (
    tester,
  ) async {
    denyContacts = true;
    await start(tester);
    expect(ops('people'), isEmpty);
    expect(ops('contactsOn'), isEmpty);
    await button(tester, LucideIcons.settings);
    await tap(tester, t('smsContactsOn'));
    expect(ops('contactsOn'), hasLength(1));
    expect(ops('people'), isEmpty);
    await button(tester, LucideIcons.chevronLeft);
    expect(find.text(number), findsOneWidget);
  });

  testWidgets('turning off contacts clears names immediately', (tester) async {
    book[number] = {'name': 'Mara Ionescu'};
    await start(tester);
    await button(tester, LucideIcons.settings);
    await tap(tester, t('smsContactsOn'));
    await button(tester, LucideIcons.chevronLeft);
    expect(find.text('Mara Ionescu'), findsOneWidget);
    expect(ops('people').first.arguments['addresses'], [number]);
    await button(tester, LucideIcons.settings);
    await tap(tester, t('smsContactsOff'));
    await button(tester, LucideIcons.chevronLeft);
    expect(find.text(number), findsOneWidget);
    expect(find.text('Mara Ionescu'), findsNothing);
  });

  testWidgets('revoked permission hides contact data on resume', (
    tester,
  ) async {
    access['contacts'] = true;
    book[number] = {'name': 'Mara Ionescu'};
    await start(tester);
    await tap(tester, 'Mara Ionescu');
    expect(find.text(number), findsOneWidget);
    access['contacts'] = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Mara Ionescu'), findsNothing);
    expect(find.text(number), findsOneWidget);
  });

  testWidgets('pinning does not duplicate a thread or alter page cursor', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, number);
    await button(tester, LucideIcons.settings);
    await tap(tester, t('smsPin'));
    await button(tester, LucideIcons.chevronLeft);
    await button(tester, LucideIcons.chevronLeft);
    expect(ops('pinned'), isNotEmpty);
    expect(find.text(t('smsPinned')), findsOneWidget);
    expect(find.text(number), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    await tap(tester, number);
    await button(tester, LucideIcons.settings);
    await tap(tester, t('smsUnpin'));
    expect(ops('organize').last.arguments['action'], 'unpin');
  });

  testWidgets(
    'quiet pinned thread appears before recent messages and only in inbox',
    (tester) async {
      access['contacts'] = true;
      access['pins'] = [22];
      const other = '+40700000001';
      const third = '+40700000002';
      pinned.add({
        ...row(1, 'Ne vedem duminică!', 1, thread: 22),
        'address': other,
      });
      rows.add({
        ...row(2, 'Trimite-mi locația când ajungi.', 1, thread: 33),
        'address': third,
        'muted': true,
      });
      await tester.runAsync(() async {
        book[other] = {
          'name': 'Mara Ionescu',
          'photo': unb64(await Portrait(6).avatar()),
        };
        book[number] = {
          'name': 'Dan Pop',
          'photo': unb64(await Portrait(17).avatar()),
        };
        book[third] = {
          'name': 'Ioana Vasile',
          'photo': unb64(await Portrait(28).avatar()),
        };
      });
      await start(tester);
      await tester.runAsync(() async {
        for (final image in tester.widgetList<Image>(find.byType(Image))) {
          await precacheImage(
            image.image,
            tester.element(find.byType(SmsView)),
          );
        }
      });
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNWidgets(3));
      expect(
        tester.getTopLeft(find.text('Mara Ionescu')).dy,
        lessThan(tester.getTopLeft(find.text('Dan Pop')).dy),
      );
      expect(find.text(t('smsMuted')), findsOneWidget);
      await expectGolden(tester, 'messenger', 'sms-people', Brightness.dark);
      await tap(tester, t('smsSpam'));
      expect(find.text('Mara Ionescu'), findsNothing);
      expect(ops('pinned'), hasLength(1));
    },
  );

  testWidgets('all five folders and MMS are visible together', (tester) async {
    await start(tester);
    for (final width in [320.0, 360.0, 412.0]) {
      tester.view.physicalSize = Size(2 * width, 1340);
      await tester.pumpAndSettle();
      for (final key in [
        'smsInbox',
        'smsDrafts',
        'smsArchive',
        'smsSpam',
        'smsBlocked',
        'mmsTitle',
      ]) {
        final rect = tester.getRect(find.text(t(key)));
        expect(rect.left, greaterThan(0));
        expect(rect.right, lessThan(width));
      }
    }
    await tap(tester, t('smsBlocked'));
    expect(find.text(t('smsFolderEmpty')), findsOneWidget);
    expect(ops('send'), isEmpty);
  });

  testWidgets('SMS options separate contact rules from global controls', (
    tester,
  ) async {
    access['channels'] = true;
    await start(tester, theme: Brightness.light);
    await tap(tester, number);
    await button(tester, LucideIcons.settings);
    for (final key in [
      'smsAddContact',
      'smsPin',
      'smsMute',
      'smsTone',
      'archiveChat',
      'smsBlock',
      'smsMarkSpam',
    ]) {
      final label = find.text(t(key));
      final row = find.ancestor(of: label, matching: find.byType(REntry));
      expect(row, findsOneWidget);
      expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
      expect(
        find.ancestor(of: label, matching: find.byType(RBtn)),
        findsNothing,
      );
    }
    expect(
      tester.getBottomLeft(find.text(t('smsMarkSpam'))).dy,
      lessThan(
        tester.getTopLeft(find.text(t('smsGeneralSection').toUpperCase())).dy,
      ),
    );
    await expectGolden(tester, 'messenger', 'sms-options', Brightness.light);
    expect(ops('organize'), isEmpty);
    expect(ops('send'), isEmpty);
  });

  testWidgets('global SMS settings are independent of any sender', (
    tester,
  ) async {
    await start(tester);
    await button(tester, LucideIcons.settings);
    expect(find.text(t('smsBlock')), findsNothing);
    expect(find.text(t('smsFilter')), findsOneWidget);
    expect(ops('contactsOn'), isEmpty);
    await expectGolden(tester, 'messenger', 'sms-settings', Brightness.dark);
  });

  for (final lang in ['ro', 'en']) {
    testWidgets('SMS review keeps the draft on a narrow phone in $lang', (
      tester,
    ) async {
      locale.value = lang;
      await start(tester);
      tester.view.physicalSize = const Size(640, 1340);
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      await tester.pumpAndSettle();
      await tap(tester, number);
      await button(tester, LucideIcons.settings);
      await tap(tester, t('smsMute'));
      expect(ops('organize').single.arguments['action'], 'mute');
      await button(tester, LucideIcons.chevronLeft);
      await tap(tester, 'SIM 2');
      await tester.enterText(find.byType(TextField).last, 'Salut');
      await tester.pumpAndSettle();
      await button(tester, LucideIcons.send);
      final send = find.text(t('smsSend'));
      final cancel = find.text(t('cancel'));
      expect(
        tester.getBottomLeft(send).dy,
        lessThan(tester.getTopLeft(cancel).dy),
      );
      await tap(tester, t('cancel'));
      expect(find.text('Salut'), findsOneWidget);
      expect(ops('send'), isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('mute and Android channel settings target one sender', (
    tester,
  ) async {
    access['channels'] = true;
    await start(tester);
    await tap(tester, number);
    await button(tester, LucideIcons.settings);
    await expectGolden(tester, 'messenger', 'sms-options', Brightness.dark);
    await tap(tester, t('smsMute'));
    expect(ops('organize').single.arguments, {
      'thread': 11,
      'address': number,
      'action': 'mute',
    });
    expect(find.text(t('smsUnmute')), findsOneWidget);
    await tap(tester, t('smsTone'));
    expect(ops('channelSettings').single.arguments['address'], number);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, 420));
    await tester.pumpAndSettle();
    await tap(tester, t('smsUnmute'));
    expect(ops('organize').last.arguments['action'], 'unmute');
    expect(ops('send'), isEmpty);
  });

  testWidgets('contact editor delegates to Android without contact access', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, number);
    await button(tester, LucideIcons.settings);
    expect(find.text(t('smsTone')), findsNothing);
    await tap(tester, t('smsAddContact'));
    expect(ops('contactEditor').single.arguments['address'], number);
    expect(ops('contactsOn'), isEmpty);
  });

  testWidgets('notification reply requires explicit review and confirmation', (
    tester,
  ) async {
    intent = {'address': number, 'body': 'Da, ajung la 10.'};
    await service.start(() {});
    await start(tester);
    expect(ops('send'), isEmpty);
    await tap(tester, 'SIM 2');
    await button(tester, LucideIcons.send);
    expect(ops('send'), isEmpty);
    await tap(tester, t('smsSend'));
    expect(ops('send').single.arguments['address'], number);
    expect(ops('send').single.arguments['body'], 'Da, ajung la 10.');
    expect(ops('send').single.arguments['sim'], 43);
  });

  for (final theme in Brightness.values) {
    testWidgets('SMS thread in chats ${theme.name}', (tester) async {
      final sc = scene('chats-list');
      rows.first['date'] = sc.nowMs - 30000;
      int opens = 0;
      await pumpScreen(
        tester,
        ChatsView(
          state: sc.state,
          sms: service,
          onSms: () {
            opens++;
          },
        ),
        scene: sc,
        theme: theme,
      );
      expect(find.text(number), findsOneWidget);
      expect(find.textContaining('SMS  ·  Da,'), findsOneWidget);
      await expectGolden(tester, 'messenger', 'sms-unified', theme);
      await tester.tap(find.text(number));
      expect(opens, 1);
      expect(service.takeThread()?.thread, 11);
      expect(service.takeThread(), isNull);
    });
  }
}
