import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:ripplo/core/messenger_core.dart';
import 'package:ripplo/mesh/native_mesh_bridge.dart';
import 'package:ripplo/data/app_database.dart';

import 'core_msgs_test.dart' as harness;

// Select the production filtering boundary with an in-memory transport.
// No native image/video codec is registered. Invalid media must fail closed.
class _AndroidSender extends harness.FakeMesh implements MeshBridge {
  @override
  bool get supportsRelayAlerts => false;

  @override
  Future<int> sendVia(Uint8List packet, String via) => send(packet);

  @override
  Future<String> startPrivate(
    Uint8List selfTag,
    bool background,
    bool nearbyOff,
    bool directMesh,
  ) {
    expect(background, isTrue);
    return start(selfTag);
  }
}

Future<harness.User> _sender() async {
  final mesh = _AndroidSender();
  final core = Core(
    mesh: mesh,
    dbName: 'photo-test',
    notifier: (_) {},
    timing: harness.timing,
    raw: MemoryRawStore(),
  );
  await core.init();
  await core.createProfile('Sender');
  return harness.User(
    mesh,
    core,
    core.state.profile!.ripploId,
    core.myInviteLink(),
  );
}

// Regression for the two failures reproduced on Messenger 0.66.97.
// Run flutter test --no-pub test/media_roundtrip_test.dart
// Local measurement. No private photos, device access or network.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(harness.nodes.clear);
  test('failed image and video filtering never sends the original', () async {
    final a = await _sender();
    final b = await harness.user('Receiver');
    addTearDown(a.core.close);
    addTearDown(b.core.close);
    await a.core.addContactFromLink(b.link);
    await harness.unlock(a, b);
    for (final kind in ['image', 'video']) {
      final original = Uint8List.fromList('invalid file with GPS'.codeUnits);
      expect(
        await harness.codeOf(
          a.core.sendAttachment(
            b.id,
            harness.file(
              original,
              kind == 'image' ? 'image/jpeg' : 'video/mp4',
            ),
            kind,
          ),
        ),
        'privateMediaError',
      );
      expect(harness.withAtt(b, a.id), isNull);
      expect(harness.withAtt(a, b.id), isNull);
    }
  });
  for (final (quality, group) in [(35, false), (98, false), (98, true)]) {
    test(
      'EXIF before and after Messenger image compression Q$quality group=$group',
      () async {
        final image = img.Image(width: 512, height: 384);
        for (final p in image) {
          p.setRgb(p.x % 256, p.y % 256, (p.x * 17 + p.y * 11) % 256);
        }
        final gps = image.exif.gpsIfd;
        img.IfdValueRational dms(int degrees) => img.IfdValueRational.list([
          img.Rational(degrees, 1),
          img.Rational(10, 1),
          img.Rational(5, 1),
        ]);
        gps.gpsLatitudeRef = 'N';
        gps.gpsLongitudeRef = 'E';
        gps[2] = dms(10);
        gps[4] = dms(20);
        image.exif.imageIfd.model = 'AUDIT-TEST';
        final input = Uint8List.fromList(
          img.encodeJpg(image, quality: quality),
        );
        final before = img.decodeJpg(input)!.exif;
        expect(
          before.gpsIfd.hasGPSLatitude && before.gpsIfd.hasGPSLongitude,
          isTrue,
        );
        expect(before.imageIfd.model, 'AUDIT-TEST');
        final a = await _sender();
        final b = await harness.user('Receiver');
        addTearDown(a.core.close);
        addTearDown(b.core.close);
        await a.core.addContactFromLink(b.link);
        await harness.unlock(a, b);
        final c = group ? await harness.user('Member') : null;
        String? groupId;
        if (c != null) {
          addTearDown(c.core.close);
          await a.core.addContactFromLink(c.link);
          await harness.unlock(a, c);
          final id = (await a.core.createGroup('Photos', [b.id, c.id])).id;
          await harness.waitFor(
            () => b.core.chatOf(id) != null && c.core.chatOf(id) != null,
          );
          groupId = id;
        }
        final message = await a.core.sendAttachment(
          groupId ?? b.id,
          harness.file(input, 'image/jpeg'),
          'image',
        );
        await harness.waitFor(() => message.status == 'delivered');
        final got = await harness.waitFor(
          () => harness.withAtt(b, groupId ?? a.id),
        );
        final receiver = await b.core.db.getBin('blobs', got.att!.attId!);
        expect(receiver, isNot(equals(input)));
        if (c != null) {
          final copy = await harness.waitFor(
            () => harness.withAtt(c, groupId!),
          );
          expect(await c.core.db.getBin('blobs', copy.att!.attId!), receiver);
        }
        final after = img.decodeJpg(receiver!)!.exif;
        final coords =
            after.gpsIfd.hasGPSLatitude && after.gpsIfd.hasGPSLongitude;
        final model = after.imageIfd.model == 'AUDIT-TEST';
        // ignore: avoid_print
        print(
          'Q$quality group=$group input=${input.length} output=${receiver.length} '
          'original=${identical(input, receiver)} receiverGps=$coords receiverModel=$model',
        );
        expect(
          coords,
          isFalse,
          reason: 'Location should be stripped by default',
        );
        expect(model, isFalse, reason: 'Model should be stripped by default');
      },
    );
  }
}
