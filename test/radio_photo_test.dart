import 'dart:typed_data';
import 'package:ripplo/core/app_instances.dart' as api;
import 'package:ripplo/core/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:ripplo/mesh/meshtastic.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/translations.dart';
import 'package:ripplo/ui/components/radio_chat.dart';
import 'package:ripplo/ui/components/radio_photo_card.dart';
import 'package:ripplo/ui/shared_widgets.dart';
import 'package:ripplo/util/byte_encoding.dart';
import 'package:ripplo/util/radio_photo.dart';
import 'support/pump_screen.dart';

img.Image scene() {
  final a = img.Image(width: 320, height: 240);
  img.fill(a, color: img.ColorRgb8(109, 188, 235));
  img.fillCircle(
    a,
    x: 245,
    y: 66,
    radius: 29,
    color: img.ColorRgb8(255, 218, 122),
  );
  for (final p in a) {
    final x = p.x, y = p.y;
    final peak = 40 + (x - 114).abs() * 0.85;
    if (y > peak) p.setRgb(64, 98, 148);
    if (y > peak && y < 85 - (x % 30) * .4) p.setRgb(242, 248, 255);
    if (y > 105 + (x - 252).abs() * .55) p.setRgb(40, 126, 133);
    if (y > 174) p.setRgb(57, 157, 179);
    if (y > 138 + x * .4 || y > 270 - x * .36) p.setRgb(26, 79, 80);
    if (y > 210 + x * .25) p.setRgb(102, 167, 110);
  }
  return a;
}

final sample = preparePhoto((bytes: img.encodePng(scene()), edge: 64));
Map<String, Object?> item({
  bool out = false,
  int have = 511,
  bool active = false,
}) => {
  'channel': 1,
  'peer': 123,
  'size': sample.pixels.length,
  'have': have,
  'missing': 0,
  'original': out ? sample.original : '',
  'id': out ? 'b' * 40 : 'a' * 40,
  'time': DateTime(2026, 1, 14, 15, 20).millisecondsSinceEpoch,
  'active': active,
  'retries': 0,
  'reports': 0,
  'data': have == 511 || out ? hex(sample.pixels) : '',
};

class Station implements Mesh, PhotoRadio {
  @override
  bool get isNative => false;
  final sent = <String>[];
  var photo = item(have: 15);
  @override
  Future<LoraInfo> loraInfo() async => LoraInfo.fromJson({
    'state': 'connected',
    'meshtastic': {
      'self': 42,
      'enabled': true,
      'session': 'mine',
      'nodes': {
        '123': {'name': 'Mara'},
      },
      'channels': [
        {'name': 'Munte', 'index': 1, 'primary': true},
      ],
      'messages': [],
      'photos': [photo],
    },
  });
  @override
  Unsub on(String event, void Function(Map<String, Object?>) cb) => () {};
  @override
  Future<void> radioPhoto(
    String session,
    int channel,
    int to,
    String action, {
    String id = '',
    String data = '',
    String original = '',
  }) async {
    expect((session, channel, to, id), ('mine', 1, 123, 'a' * 40));
    sent.add(action);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  setUpAll(setUpGoldens);
  test(
    'profiles preserve aspect, bound packets and only store RGB indexes',
    () {
      for (final bytes in [img.encodePng(scene()), img.encodeJpg(scene())]) {
        for (final edge in [48, 64, 80]) {
          final p = preparePhoto((bytes: bytes, edge: edge));
          expect(p.original, originalHash(bytes));
          expect(p.pixels.length, 50 + edge * edge * 3 ~/ 8);
          expect(photoFragments(p.pixels.length), lessThanOrEqualTo(13));
          final image = img.decodePng(previewPng(p.pixels))!;
          expect((image.width, image.height), (edge, edge * 3 ~/ 4));
          expect(image.exif.isEmpty, isTrue);
        }
      }
    },
  );
  test('portrait, square, and large JPEG sampling', () {
    for (final dims in [(400, 800), (800, 800), (1600, 1200)]) {
      final p = preparePhoto((
        bytes: img.encodeJpg(img.Image(width: dims.$1, height: dims.$2)),
        edge: 80,
      ));
      expect(p.pixels.length, lessThanOrEqualTo(2450));
      expect(p.pixels[0] / p.pixels[1], closeTo(dims.$1 / dims.$2, .06));
      expect(previewPng(p.pixels), isNotEmpty);
    }
  });
  test('reject malformed inbound pixels and unsupported source files', () {
    for (final bytes in [
      Uint8List(20),
      Uint8List(2450),
      Uint8List(2451),
      Uint8List.fromList(sample.pixels)..[0] = 63,
    ]) {
      expect(() => previewPng(bytes), throwsFormatException);
      expect(
        () => preparePhoto((bytes: bytes, edge: 80)),
        throwsFormatException,
      );
    }
  });
  testWidgets('no broadcast button and no request until confirmed', (
    tester,
  ) async {
    locale.value = 'ro';
    final radio = Station();
    await pumpScreen(
      tester,
      RSheet(
        onDismiss: () {},
        children: [RSheetTitle(t('radioChat')), RadioChat(radio)],
      ),
      theme: Brightness.dark,
    );
    await tester.pumpAndSettle();
    Future<void> tap(String s) async {
      await tester.ensureVisible(find.text(s));
      await tester.tap(find.text(s));
      await tester.pumpAndSettle();
    }

    expect(find.text(t('picTitle')), findsNothing);
    await tap('#1  /  Mara · !0000007b');
    expect(find.text(t('picTitle')), findsOneWidget);
    expect(find.text('4/9  ·  1586 B'), findsOneWidget);
    await tap(t('picRecover'));
    await tap(t('cancel'));
    expect(radio.sent, isEmpty);
    await tap(t('picRecover'));
    await tap(t('confirm'));
    expect(radio.sent, ['report']);
    expect(find.text(t('picAskFull')), findsNothing);
  });
  testWidgets('Romanian preview and paused transfer', (tester) async {
    locale.value = 'ro';
    await pumpScreen(
      tester,
      RSheet(
        onDismiss: () {},
        children: [
          RSheetTitle(t('radioChat')),
          const RSheetText('#1 · Munte  /  Mara · !0000007b'),
          RadioPhotoCard(RadioPhoto(item()), action: (_) {}),
          RadioPhotoCard(RadioPhoto(item(out: true, have: 31)), action: (_) {}),
        ],
      ),
      theme: Brightness.dark,
    );
    await tester.runAsync(() async {
      for (final image in tester.widgetList<Image>(find.byType(Image))) {
        await precacheImage(
          image.image,
          tester.element(find.byType(Image).first),
        );
      }
    });
    await tester.pumpAndSettle();
    await expectGolden(tester, 'meshtastic', 'photos', Brightness.dark);
    expect(find.text(t('picAskFull')), findsOneWidget);
    expect(find.text(t('picResume')), findsOneWidget);
    expect(find.text(t('picSendFull')), findsNothing);
  });
  testWidgets('a request cannot pick an identity or send a file over radio', (
    tester,
  ) async {
    locale.value = 'en';
    final radio = Station()
      ..photo = {...item(out: true), 'requested': true, 'confirmed': true};
    mesh = radio;
    final st = api.state;
    st.contacts['peer'] = st.map({
      'id': 'peer',
      'name': 'Mara',
      'ik': b64(Uint8List(33)),
      'verification': 'none',
      'cardAck': true,
    });
    final neighbor = Neighbor(
      st.map({'node': api.nodeOf('peer'), 'medium': 'lan'}),
    );
    st.neighbors.add(neighbor);
    addTearDown(() {
      st.contacts.remove('peer');
      st.neighbors.clear();
    });
    await pumpScreen(
      tester,
      RSheet(
        onDismiss: () {},
        children: [RSheetTitle(t('radioChat')), RadioChat(radio)],
      ),
      theme: Brightness.light,
    );
    await tester.pumpAndSettle();
    Future<void> tap(String s) async {
      await tester.ensureVisible(find.text(s));
      await tester.tap(find.text(s));
      await tester.pumpAndSettle();
    }

    await tap('#1  /  Mara · !0000007b');
    await tap(t('picSendFull'));
    expect(find.text(t('picFast')), findsOneWidget);
    st.contact('peer')!.verification = 'qr';
    neighbor.medium = 'lora';
    await tap(t('picSendFull'));
    expect(find.text(t('picFast')), findsOneWidget);
    neighbor.medium = 'wifi-direct';
    await tap(t('picSendFull'));
    expect(find.text('Mara\npeer'), findsOneWidget);
    expect(radio.sent, isEmpty);
  });
}
