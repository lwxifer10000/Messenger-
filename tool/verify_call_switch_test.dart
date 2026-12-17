// Run separately from the fast suite using flutter test tool/verify_call_switch_test.dart.
// Real timers, authentication, packet assembly and feedback. Camera2, codec
// outputs and the available network budget are simulated.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/call_avc.dart';
import 'package:ripplo/core/call_video.dart';
import 'package:ripplo/crypto/call_frame_encryption.dart';
import 'package:ripplo/util/byte_encoding.dart' show random;

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  for (final route in ['lan', 'mobile']) {
    test(
      'continuous remote picture over $route during profile changes',
      () async {
        final profiles = <int>[];
        final displayed = <int>[];
        var frame = 0, stops = 0, opens = 0, blanks = 0;
        var budget = 14400;
        final bridge = binding.defaultBinaryMessenger;
        bridge.setMockMethodCallHandler(avcChannel, (call) async {
          switch (call.method) {
            case 'permission':
              return true;
            case 'start':
              opens++;
              return null;
            case 'stop':
              stops++;
              return null;
            case 'avcProfiles':
            case 'avcReceivers':
              return 0x7c70;
            case 'avcLimit':
              return 30;
            case 'frame':
              return Uint8List.fromList([3, 255, 216, 1, 255, 217]);
            case 'avcStart':
              profiles.add(call.arguments['level'] as int);
              frame = 0;
              await Future<void>.delayed(const Duration(milliseconds: 75));
              return 63;
            case 'avcOpen':
              await Future<void>.delayed(const Duration(milliseconds: 55));
              return 64;
            case 'avcFrame':
              await Future<void>.delayed(const Duration(milliseconds: 33));
              final key = frame++ % 30 == 0;
              return Uint8List(key ? 73000 : 9000)
                ..[0] = 3
                ..[1] = key ? 1 : 0;
            case 'avcDecode':
              return [1, call.arguments['turns'], 0];
          }
          return null;
        });
        addTearDown(() => bridge.setMockMethodCallHandler(avcChannel, null));
        final key = importCallKey(random(32));
        final id = random(8);
        final seq = [0, 0];
        late CallVideo sender, receiver;
        Future<bool> wire(int from, Uint8List part) async {
          final sealed = await sealFrame(key, id, 2 + from, seq[from]++, part);
          final data = await openFrame(key, id, 2 + from, sealed);
          (from == 0 ? receiver : sender).receive(data.seq, data.plain);
          return true;
        }

        CallVideo endpoint(int side) => CallVideo(
          AndroidCallCamera(),
          (_) {},
          (bytes, token) => wire(side, bytes),
          () => 3,
          hd: true,
          avc: true,
          adaptiveFps: true,
          medium: () => route,
          internet: () => route == 'lan' ? null : route,
          rttMs: () => 45,
          speed: () => budget,
        );
        sender = endpoint(0)..tick(3);
        receiver = endpoint(1)..tick(3);
        var sideways = 0;
        void observe(Uint8List? bytes, bool peer) {
          if (bytes == null) {
            blanks++;
          } else if (isTexture(bytes)) {
            if (bytes[2] != 3) sideways++;
            if (peer && (displayed.isEmpty || displayed.last != bytes[1])) {
              displayed.add(bytes[1]);
            }
          }
        }

        sender.local.addListener(() => observe(sender.local.value, false));
        receiver.remote.addListener(() => observe(receiver.remote.value, true));
        sender.toggle();
        try {
          for (var i = 0; i < 42; i++) {
            await Future<void>.delayed(const Duration(seconds: 1));
            receiver.tick(3);
            sender.tick(3);
            if (displayed.contains(6)) budget = 8500;
            if (displayed.length >= 4 && displayed.last == 4) break;
          }
          // ignore: avoid_print
          print(
            '$route requested $profiles shown $displayed opens $opens stops $stops blank updates $blanks wrong rotations $sideways',
          );
          expect(profiles, [4, 5, 6, 4]);
          expect(displayed, profiles);
          expect((opens, stops), (1, 0));
          expect((blanks, sideways), (0, 0));
          sender.toggleEconomy();
          await Future<void>.delayed(const Duration(milliseconds: 600));
          expect(isVideoImage(receiver.remote.value!), isTrue);
          expect((blanks, sideways), (0, 0));
        } finally {
          sender.close();
          receiver.close();
        }
      },
      timeout: const Timeout(Duration(seconds: 55)),
    );
  }
}
