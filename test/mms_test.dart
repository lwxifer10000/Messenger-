import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/services/native_mms.dart';
import 'package:ripplo/services/native_sms.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/views/mms_view.dart';
import 'package:ripplo/ui/views/sms_view.dart';
import 'radio_photo_test.dart' show scene;
import 'support/pump_screen.dart';

void main() {
  setUpAll(setUpGoldens);
  final photo = prepareMmsPhoto((bytes: img.encodePng(scene()), limit: 307200));
  const now = 1768465620000;
  const number = '+40700000000';
  const access = {
    'available': true,
    'ready': true,
    'mmsReceive': true,
    'role': true,
    'defaultId': 7,
    'sims': [
      {'id': 7, 'slot': 1},
      {'id': 43, 'slot': 2},
    ],
  };
  final calls = <MethodCall>[];
  late NativeSms service;
  late int limit;
  late List<Map<String, Object>> messages;
  Iterable<MethodCall> ops(String method) =>
      calls.where((c) => c.method == method);

  setUp(() {
    service = NativeSms();
    calls.clear();
    locale.value = 'ro';
    limit = 307200;
    messages = [
      {
        'id': 'a',
        'address': number,
        'date': now,
        'sim': 43,
        'size': 98304,
        'state': 'waiting',
        'host': 'mms.example.org',
        'expires': now + 3600000,
      },
      {
        'id': 'b',
        'address': number,
        'date': now - 600000,
        'sim': 7,
        'size': 126000,
        'state': 'accepted',
        'body': 'Am ajuns la lac.',
        'photo': true,
      },
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeSms.channel, (c) async {
          calls.add(c);
          return switch (c.method) {
            'mmsList' => messages,
            'mmsLimit' => limit,
            'mmsPhoto' => photo,
            'status' => access,
            'list' || 'pinned' => [],
            _ => null,
          };
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeSms.channel, null);
  });
  Future<void> start(
    WidgetTester tester, {
    Brightness theme = Brightness.dark,
    bool editor = false,
  }) async {
    await pumpScreen(
      tester,
      MmsView(
        service: service,
        access: SmsAccess(access),
        onBack: () {},
        initialAddress: editor ? number : null,
        pickPhoto: (_) async => photo,
      ),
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

  test('JPEG and PNG are re-encoded within budget and without Exif', () {
    final src = scene()..exif.imageIfd.orientation = 6;
    for (final bytes in [img.encodePng(src), img.encodeJpg(src)]) {
      final result = prepareMmsPhoto((bytes: bytes, limit: 16384));
      expect(result.length, lessThanOrEqualTo(16384 - 4096));
      expect(img.decodeJpg(result)!.exif.imageIfd.orientation, isNull);
    }
    expect(
      () => prepareMmsPhoto((bytes: photo, limit: 4096)),
      throwsFormatException,
    );
    expect(
      () => prepareMmsPhoto((bytes: Uint8List(3), limit: 307200)),
      throwsFormatException,
    );
  });

  testWidgets('SMS opens MMS history without making a transfer', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      SmsView(onBack: () {}, service: service),
      theme: Brightness.dark,
      nowMs: now,
    );
    await tester.pumpAndSettle();
    await tap(tester, 'MMS');
    expect(find.text(t('mmsNew')), findsOneWidget);
    expect(ops('mmsSend'), isEmpty);
    expect(ops('mmsDownload'), isEmpty);
    expect(ops('mmsPhoto'), isEmpty);
    await expectGolden(tester, 'messenger', 'mms', Brightness.dark);
  });

  testWidgets('download is explicit, SIM bound, no URL crosses channel', (
    tester,
  ) async {
    await start(tester, theme: Brightness.light);
    await tap(tester, t('mmsGet'));
    expect(find.text('mms.example.org'), findsOneWidget);
    await expectGolden(tester, 'messenger', 'mms-download', Brightness.light);
    await tap(tester, t('cancel'));
    expect(ops('mmsDownload'), isEmpty);
    await tap(tester, t('mmsGet'));
    await tap(tester, t('mmsDownload'));
    expect(ops('mmsDownload').single.arguments, {'id': 'a', 'sim': 43});
    expect(ops('send'), isEmpty);
  });

  testWidgets('photo and caption go only to selected SIM after confirmation', (
    tester,
  ) async {
    await start(tester, editor: true);
    await tap(tester, 'SIM 2');
    await tap(tester, t('mmsAdd'));
    await tester.enterText(find.byType(TextField).last, 'Am ajuns la lac.');
    await tester.pumpAndSettle();
    await tap(tester, t('mmsReview'));
    expect(find.text('$number · SIM 2'), findsOneWidget);
    await tap(tester, t('cancel'));
    expect(ops('mmsSend'), isEmpty);
    await tap(tester, t('mmsReview'));
    await tap(tester, t('mmsSend'));
    expect(ops('mmsSend').single.arguments, {
      'address': number,
      'sim': 43,
      'body': 'Am ajuns la lac.',
      'photo': photo,
    });
    expect(ops('send'), isEmpty);
  });

  testWidgets(
    'composition uses existing app controls and rejects multiple numbers',
    (tester) async {
      await start(tester, editor: true);
      await tap(tester, t('mmsAdd'));
      await tester.runAsync(() async {
        await precacheImage(
          ResizeImage(MemoryImage(photo), width: 900),
          tester.element(find.byType(MmsView)),
        );
      });
      await tester.pumpAndSettle();
      await expectGolden(tester, 'messenger', 'mms-compose', Brightness.dark);
      await tester.enterText(find.byType(TextField).first, '123,456');
      await tap(tester, t('mmsReview'));
      expect(find.text(t('invalidNumber')), findsOneWidget);
      expect(ops('mmsSend'), isEmpty);
    },
  );

  testWidgets('unsupported SIM and large messages do not start downloads', (
    tester,
  ) async {
    limit = 8192;
    await start(tester);
    await tap(tester, t('mmsGet'));
    expect(find.text(t('mmsTooBig')), findsOneWidget);
    limit = 0;
    await tap(tester, t('mmsGet'));
    expect(find.text(t('mmsSim')), findsOneWidget);
    expect(ops('mmsDownload'), isEmpty);
  });

  testWidgets(
    'expired messages cannot be fetched, deletion needs confirmation',
    (tester) async {
      messages.first['state'] = 'expired';
      await start(tester);
      expect(find.text(t('mmsGet')), findsNothing);
      await tap(tester, t('delete'));
      await tap(tester, t('cancel'));
      expect(ops('mmsDelete'), isEmpty);
      await tap(tester, t('delete'));
      await tap(tester, t('delete'));
      expect(ops('mmsDelete').single.arguments, {'id': 'b'});
    },
  );

  testWidgets(
    'MMS permission remains optional for SMS and is requested on tap',
    (tester) async {
      final denied = SmsAccess({...access, 'mmsReceive': false});
      expect(denied.ready, isTrue);
      await pumpScreen(
        tester,
        MmsView(service: service, access: denied, onBack: () {}),
        theme: Brightness.dark,
        nowMs: now,
      );
      await tester.pumpAndSettle();
      expect(ops('mmsReceive'), isEmpty);
      await tap(tester, t('mmsPermission'));
      expect(ops('mmsReceive').length, 1);
      expect(ops('mmsDownload'), isEmpty);
    },
  );
}
