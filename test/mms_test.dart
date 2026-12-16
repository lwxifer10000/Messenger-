import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/services/native_mms.dart';
import 'package:ripplo/services/native_sms.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/chat_document.dart';
import 'package:ripplo/ui/views/mms_view.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/ui/views/sms_view.dart';
import 'radio_photo_test.dart' show scene;
import 'support/pump_screen.dart';

// The platform channel can copy the bytes. A new MemoryImage made from the
// fixture then has a different cache key and may finish before the real frame.
Future<void> waitForPhotos(WidgetTester tester) async {
  final photos = find.descendant(
    of: find.byType(MmsView),
    matching: find.byType(Image),
  );
  expect(photos, findsWidgets);
  await tester.runAsync(() async {
    for (final element in photos.evaluate()) {
      await precacheImage((element.widget as Image).image, element);
    }
  });
  await tester.pumpAndSettle();
  for (final image in tester.widgetList<RawImage>(
    find.descendant(of: photos, matching: find.byType(RawImage)),
  )) {
    expect(image.image, isNotNull);
  }
}

void main() {
  setUpAll(setUpGoldens);
  final photo = prepareMmsPhoto((bytes: img.encodePng(scene()), limit: 307200));
  final second = img.encodeJpg(img.flipHorizontal(scene()));
  final png = img.encodePng(scene());
  late List<Uint8List?> selection;
  bool? export;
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
    export = null;
    selection = [photo, second, photo, second, photo];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ChatDocuments.channel, (c) async {
          calls.add(c);
          return export;
        });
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
        'photos': 1,
      },
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeSms.channel, (c) async {
          calls.add(c);
          return switch (c.method) {
            'mmsList' => messages,
            'mmsLimit' => limit,
            'mmsPhoto' => c.arguments['index'] == 1 ? png : photo,
            'status' => access,
            'list' || 'pinned' => [],
            _ => null,
          };
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ChatDocuments.channel, null);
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
        pickPhoto: (_) async => selection.removeAt(0),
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

  for (final lang in ['ro', 'en']) {
    testWidgets(
      'MMS review wraps at 320 dp and waits for confirmation in $lang',
      (tester) async {
        locale.value = lang;
        await start(tester, theme: Brightness.light);
        tester.view.physicalSize = const Size(640, 1340);
        tester.platformDispatcher.textScaleFactorTestValue = 1.4;
        await tester.pumpAndSettle();
        final get = find.text(t('mmsGet'));
        expect(
          find.ancestor(of: get, matching: find.byType(REntry)),
          findsOneWidget,
        );
        await tap(tester, t('mmsGet'));
        expect(find.text('mms.example.org'), findsOneWidget);
        expect(
          tester.getBottomLeft(find.text(t('mmsDownload'))).dy,
          lessThan(tester.getTopLeft(find.text(t('cancel'))).dy),
        );
        await tap(tester, t('cancel'));
        expect(ops('mmsDownload'), isEmpty);
        expect(ops('mmsDelete'), isEmpty);
        expect(ops('mmsSend'), isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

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
      'photos': [photo],
    });
    expect(ops('send'), isEmpty);
  });

  testWidgets(
    'composition uses existing app controls and rejects multiple numbers',
    (tester) async {
      await start(tester, editor: true);
      await tap(tester, t('mmsAdd'));
      await waitForPhotos(tester);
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

  test(
    'album fits a shared byte limit and retains the original selections',
    () {
      final tiny = img.encodeJpg(img.Image(width: 16, height: 16));
      final entries = [photo, tiny, second];
      final bytes = albumBytes(entries);
      final limit = bytes + mmsReserve - 100;
      final fitted = fitMmsPhotos((photos: entries, limit: limit));
      expect(fitted, hasLength(3));
      expect(fitted[1], same(tiny));
      expect(albumBytes(fitted) + mmsReserve, lessThanOrEqualTo(limit));
      expect(albumBytes(entries), bytes);
      expect(fitMmsPhotos((photos: entries, limit: 307200)), entries);
      expect(
        () => fitMmsPhotos((photos: List.filled(6, photo), limit: 307200)),
        throwsFormatException,
      );
      expect(
        () => fitMmsPhotos((photos: entries, limit: mmsReserve + 2)),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'review album, select a thumbnail, remove or replace, send once',
    (tester) async {
      await start(tester, editor: true);
      await tap(tester, t('mmsAdd'));
      await tap(tester, t('mmsAnother'));
      expect(ops('mmsSend'), isEmpty);
      await waitForPhotos(tester);
      await expectGolden(tester, 'messenger', 'mms-album', Brightness.dark);
      final first = find.bySemanticsLabel(t('mmsIndex', {'i': 1, 'n': 2}));
      await tester.tap(first);
      await tester.pumpAndSettle();
      await tap(tester, t('mmsDrop'));
      await tap(tester, t('mmsAnother'));
      await tap(tester, t('mmsReplace'));
      await tap(tester, t('mmsReview'));
      expect(ops('mmsSend'), isEmpty);
      await tap(tester, t('mmsSend'));
      expect(ops('mmsSend').single.arguments['photos'], [second, second]);
      expect(ops('send'), isEmpty);
    },
  );

  testWidgets('five-photo maximum and cancellation preserve the album', (
    tester,
  ) async {
    selection.insert(1, null);
    await start(tester, editor: true);
    await tap(tester, t('mmsAdd'));
    await tap(tester, t('mmsAnother'));
    expect(
      find.text(t('mmsPhoto', {'n': (photo.length + 1023) ~/ 1024})),
      findsOneWidget,
    );
    for (var i = 1; i < 5; i++) {
      await tap(tester, t('mmsAnother'));
    }
    expect(find.text(t('mmsAnother')), findsNothing);
    await tap(tester, t('mmsReview'));
    await tap(tester, t('cancel'));
    expect(ops('mmsSend'), isEmpty);
    await tap(tester, t('mmsReview'));
    await tap(tester, t('mmsSend'));
    expect(ops('mmsSend').single.arguments['photos'], [
      photo,
      second,
      photo,
      second,
      photo,
    ]);
  });

  testWidgets('viewer loads one photo at a time and exports only on request', (
    tester,
  ) async {
    messages.last['photos'] = 2;
    messages.last['state'] = 'received';
    await start(tester, theme: Brightness.light);
    expect(ops('mmsPhoto'), isEmpty);
    await tap(tester, t('mmsAlbum', {'n': 2}));
    expect(ops('mmsPhoto').single.arguments, {'id': 'b', 'index': 0});
    await tap(tester, t('mmsNext'));
    expect(ops('mmsPhoto').last.arguments, {'id': 'b', 'index': 1});
    expect(ops('save'), isEmpty);
    await waitForPhotos(tester);
    await expectGolden(tester, 'messenger', 'mms-gallery', Brightness.light);
    await tap(tester, t('documentSave'));
    expect(ops('save').single.arguments, {
      'bytes': png,
      'name': 'MMS-${now - 600000}-2.png',
    });
    expect(find.text(t('documentSaved')), findsNothing);
    await tap(tester, t('mmsPrev'));
    export = true;
    await tap(tester, t('documentSave'));
    expect(ops('save').last.arguments, {
      'bytes': photo,
      'name': 'MMS-${now - 600000}-1.jpg',
    });
    expect(find.text(t('documentSaved')), findsOneWidget);
    expect(ops('mmsSend'), isEmpty);
    expect(ops('mmsDownload'), isEmpty);
  });

  testWidgets(
    'unavailable SIM preserves previews and allows returning to first SIM',
    (tester) async {
      await start(tester, editor: true);
      await tap(tester, t('mmsAdd'));
      limit = 0;
      await tap(tester, 'SIM 2');
      expect(find.text(t('mmsSim')), findsOneWidget);
      expect(ops('mmsSend'), isEmpty);
      limit = 307200;
      await tap(tester, 'SIM 1');
      await tap(tester, t('mmsReview'));
      await tap(tester, t('mmsSend'));
      expect(ops('mmsSend').single.arguments['photos'], [photo]);
      expect(ops('mmsSend').single.arguments['sim'], 7);
    },
  );
}
