import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'call_audio_engine.dart';
import 'call_video.dart';
import '../crypto/call_frame_encryption.dart';

/// Separate Opus state per source. Android mixes the streaming AudioTracks.
class GroupPlayout {
  static const channel = MethodChannel('messenger/callVideo');
  final _decoders = <int, OpusDec>{};
  bool _closed = false;
  Future<void> play(int source, Uint8List packed) async {
    if (_closed) return;
    final frames = unpackFrames(packed);
    final decoder = _decoders.putIfAbsent(source, groupDecoder);
    final pcm = BytesBuilder(copy: true);
    for (final frame in frames) {
      final s = decoder.decode(frame);
      pcm.add(Uint8List.sublistView(s));
    }
    await channel.invokeMethod<void>('groupPlay', {
      'source': source,
      'pcm': pcm.takeBytes(),
    });
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final d in _decoders.values) {
      d.destroy();
    }
    _decoders.clear();
    await channel.invokeMethod<void>('groupSilence');
  }
}

class GroupCamera {
  Future<bool> retain(CallAudio mic, String? label) async {
    final session = mic is OpusCallAudio ? mic.activeVoiceToken : null;
    if (session == null) return false;
    return await GroupPlayout.channel.invokeMethod<bool>('keepCamera', {
          'session': session,
          'label': label,
        }) ==
        true;
  }

  Future<bool> permission() => AndroidCallCamera().permission();
  Future<bool> start(bool front) async {
    return await GroupPlayout.channel
            .invokeMethod<bool>('groupCamera', front)
            .timeout(const Duration(seconds: 3)) ==
        true;
  }

  Future<Uint8List?> compact(Uint8List image) => GroupPlayout.channel
      .invokeMethod<Uint8List>('groupCompact', image)
      .timeout(const Duration(milliseconds: 500));

  Future<Uint8List?> next() =>
      GroupPlayout.channel.invokeMethod<Uint8List>('groupImage');
  Future<void> stop() => GroupPlayout.channel
      .invokeMethod<void>('groupCameraOff')
      .timeout(const Duration(seconds: 2));
}
