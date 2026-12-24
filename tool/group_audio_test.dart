import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import '../test/support/retired/call_archive.dart';
import 'package:ripplo/core/call_audio_engine.dart';
import 'package:ripplo/core/group_media.dart';
import 'package:ripplo/crypto/call_frame_encryption.dart';
import 'package:ripplo/crypto/database_vault.dart';

// Linux host. Keep libopus, the encrypted archive and the per-source decoders real.
// Intercept only the final platform writes before the Android mixer.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'three interleaved Opus speakers retain independent PCM after encrypted playback',
    () async {
      final lib = DynamicLibrary.open('libopus.so.0');
      expect(await prepareAudio(lib), true);
      final codecs = opusCodecsFor(lib)!;
      final dir = await Directory.systemTemp.createTemp('multi-opus');
      addTearDown(() => dir.delete(recursive: true));
      final archive = CallArchive(dir, Vault(List.generate(32, (i) => i)));
      final w = await archive.begin('test', 7);
      final encoders = List.generate(3, (_) => codecs.encoder());
      addTearDown(() {
        for (final enc in encoders) {
          enc.destroy();
        }
      });
      final freqs = [300, 500, 700];
      for (int i = 0; i < 50; i++) {
        for (int s = 0; s < 3; s++) {
          final pcm = Int16List.fromList(
            List.generate(
              callFrame,
              (j) =>
                  (10000 *
                          sin(
                            2 * pi * freqs[s] * (i * callFrame + j) / callRate,
                          ))
                      .round(),
            ),
          );
          w.add(s + 1, false, packFrames([encoders[s].encode(pcm)]));
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await w.finish();
      final channels = List.generate(3, (_) => <int>[]);
      var silenced = false;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(GroupPlayout.channel, (call) async {
        if (call.method == 'groupSilence') {
          silenced = true;
          return null;
        }
        expect(call.method, 'groupPlay');
        final pcm = call.arguments['pcm'] as Uint8List;
        channels[(call.arguments['source'] as int) - 1].addAll(
          Int16List.sublistView(Uint8List.fromList(pcm)),
        );
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(GroupPlayout.channel, null),
      );
      final player = GroupPlayout();
      try {
        await for (final f in archive.play(w.id)) {
          await player.play(f.source, f.bytes);
        }
      } finally {
        await player.close();
      }
      expect(silenced, true);
      for (int i = 0; i < 3; i++) {
        final samples = channels[i];
        expect(samples.length, callRate);
        double energy(int hz) {
          double a = 0, b = 0;
          for (int j = 0; j < samples.length; j++) {
            final phase = 2 * pi * hz * j / callRate;
            a += samples[j] * sin(phase);
            b += samples[j] * cos(phase);
          }
          return sqrt(a * a + b * b) / callRate;
        }

        final power = freqs.map(energy).toList();
        expect(power[i], greaterThan(500));
        for (int j = 0; j < 3; j++) {
          if (i != j) expect(power[i], greaterThan(10 * power[j]));
        }
      }
    },
  );
}
