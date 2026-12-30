import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'call_audio_engine.dart';
import 'call_video.dart';
import '../crypto/call_frame_encryption.dart';

// Only track local activity, never store decoded audio or send level metadata.
bool groupVoiceActivity(Int16List samples) {
  if (samples.isEmpty) return false;
  var energy = 0;
  for (var i = 0; i < samples.length; i += 4) {
    final sample = samples[i];
    energy += sample * sample;
  }
  return energy > ((samples.length + 3) ~/ 4) * 420 * 420;
}

// Only level history is retained. Reject isolated clicks, steady hum and
// persistent room noise independently for each remote decoder.
class VoiceGate {
  double _floor = 120;
  int _hits = 0;
  bool active(Int16List pcm) {
    if (pcm.isEmpty) return false;
    var sum = 0;
    for (var i = 0; i < pcm.length; i += 4) {
      sum += pcm[i].abs();
    }
    final level = sum / ((pcm.length + 3) ~/ 4);
    final strong = level > _floor * 1.8 && groupVoiceActivity(pcm);
    _floor += (level - _floor) * (strong ? .018 : .12);
    _hits = strong ? _hits + 1 : 0;
    return _hits >= 2;
  }
}

/// Separate Opus state per source. Android mixes the streaming AudioTracks.
class GroupPlayout {
  static const channel = MethodChannel('messenger/callVideo');
  final _gates = <int, VoiceGate>{};
  final _decoders = <int, OpusDec>{};
  bool _closed = false;
  void Function(int)? onVoice;
  Future<void> play(int source, Uint8List packed) async {
    if (_closed) return;
    final frames = unpackFrames(packed);
    final decoder = _decoders.putIfAbsent(source, groupDecoder);
    final pcm = BytesBuilder(copy: true);
    final gate = _gates.putIfAbsent(source, VoiceGate.new);
    var active = false;
    for (final frame in frames) {
      final s = decoder.decode(frame);
      active = gate.active(s) || active;
      pcm.add(Uint8List.sublistView(s));
    }
    if (active) onVoice?.call(source);
    await channel.invokeMethod<void>('groupPlay', {
      'source': source,
      'pcm': pcm.takeBytes(),
    });
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    onVoice = null;
    for (final d in _decoders.values) {
      d.destroy();
    }
    _decoders.clear();
    _gates.clear();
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
