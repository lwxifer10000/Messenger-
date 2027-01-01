import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show Listenable, ValueNotifier;
import 'package:flutter/services.dart';
import 'package:opus_dart/opus_dart.dart';
import 'package:opus_flutter_android/opus_flutter_android.dart';

import '../util/byte_encoding.dart' show random, hex;

const callRate = 48000;
const callFrame = 960;
const callFrameBytes = callFrame * 2;
const callBatch = 3;
int groupAudioRetry(int measured, int transit) =>
    measured.clamp(35, 465 - transit.clamp(0, 245) - 10);
const fastCallBatch = 2;
const callBitrate = 16000;
const callJitter = 0.1;
const callMaxAhead = 0.4;

const _opusApplicationAudio = 2049;
const _opusSetBitrate = 4002;

abstract interface class CallAudioBackend {
  Stream<Uint8List> get pcm;
  Future<void> start({required bool raw});
  Future<void> play(Uint8List pcm);
  Future<void> setMuted(bool on);
  Future<void> fallback();
  Future<void> stop();
}

abstract interface class OpusEnc {
  Uint8List encode(Int16List pcm);
  void destroy();
}

abstract interface class OpusDec {
  Int16List decode(Uint8List frame);
  void destroy();
}

class OpusCodecs {
  const OpusCodecs(this.encoder, this.decoder);

  final OpusEnc Function() encoder;
  final OpusDec Function() decoder;
}

abstract interface class CallAudio {
  Future<void> start(void Function(List<Uint8List> opusFrames) onFrames);
  void play(List<Uint8List> opusFrames);
  Future<void> fallback();
  Map<String, Object?> stats();
  void setMuted(bool muted);
  void stop();
}

typedef _MallocC = Pointer<Void> Function(IntPtr);
typedef _MallocD = Pointer<Void> Function(int);
typedef _FreeC = Void Function(Pointer<Void>);
typedef _FreeD = void Function(Pointer<Void>);
typedef _CreateC = Pointer<Void> Function(Int32, Int32, Int32, Pointer<Int32>);
typedef _CreateD = Pointer<Void> Function(int, int, int, Pointer<Int32>);
typedef _CtlC = Int32 Function(Pointer<Void>, Int32, VarArgs<(Int32,)>);
typedef _CtlD = int Function(Pointer<Void>, int, int);
typedef _EncodeC =
    Int32 Function(Pointer<Void>, Pointer<Int16>, Int32, Pointer<Uint8>, Int32);
typedef _EncodeD =
    int Function(Pointer<Void>, Pointer<Int16>, int, Pointer<Uint8>, int);
typedef _PadC = Int32 Function(Pointer<Uint8>, Int32, Int32);
typedef _PadD = int Function(Pointer<Uint8>, int, int);
typedef _DestroyC = Void Function(Pointer<Void>);
typedef _DestroyD = void Function(Pointer<Void>);

abstract interface class AdaptiveAudio {
  void setBitrate(int value);
}

/// Standard Opus packet padding is decoded by older peers as well.
/// Quantization is bounded to avoid filling a weak anonymous circuit.
abstract interface class OpusPadding {
  void setPacketPadding(int multiple);
}

int opusPaddingTarget(int bytes, int multiple) {
  if (bytes < 1 || bytes > 1275 || (multiple != 8 && multiple != 16)) {
    return bytes;
  }
  return math.min(1275, ((bytes + multiple - 1) ~/ multiple) * multiple);
}

class _NativeEnc implements OpusEnc, AdaptiveAudio, OpusPadding {
  _PadD? _pad;
  int _padding = 0;
  @override
  void setPacketPadding(int multiple) {
    _padding = (multiple == 8 || multiple == 16) ? multiple : 0;
  }
  late final _CtlD _ctl;
  int _bitrate = 0;

  @override
  void setBitrate(int value) {
    if (!_dead &&
        value != _bitrate &&
        _ctl(_enc, _opusSetBitrate, value) == 0) {
      _bitrate = value;
    }
  }

  _NativeEnc(DynamicLibrary lib) {
    final libc = DynamicLibrary.process();
    final malloc = libc.lookupFunction<_MallocC, _MallocD>('malloc');
    _free = libc.lookupFunction<_FreeC, _FreeD>('free');
    _encode = lib.lookupFunction<_EncodeC, _EncodeD>('opus_encode');
    _destroy = lib.lookupFunction<_DestroyC, _DestroyD>('opus_encoder_destroy');
    _ctl = lib.lookupFunction<_CtlC, _CtlD>('opus_encoder_ctl');
    try {
      _pad = lib.lookupFunction<_PadC, _PadD>('opus_packet_pad');
    } on ArgumentError {
      // Old native packages may not export the optional helper.
      _pad = null;
    }
    final create = lib.lookupFunction<_CreateC, _CreateD>(
      'opus_encoder_create',
    );
    final err = malloc(4).cast<Int32>();
    final enc = create(callRate, 1, _opusApplicationAudio, err);
    final code = err.value;
    _free(err.cast());
    if (code != 0 || enc.address == 0) throw StateError('opus_create_$code');
    _enc = enc;
    setBitrate(callBitrate);
    _in = malloc(callFrameBytes).cast<Int16>();
    _out = malloc(_maxPacket).cast<Uint8>();
  }

  static const _maxPacket = 1275;

  late final Pointer<Void> _enc;
  late final Pointer<Int16> _in;
  late final Pointer<Uint8> _out;
  late final _FreeD _free;
  late final _EncodeD _encode;
  late final _DestroyD _destroy;
  bool _dead = false;

  @override
  Uint8List encode(Int16List pcm) {
    if (_dead) throw StateError('opus_destroyed');
    _in.asTypedList(callFrame).setAll(0, pcm);
    final n = _encode(_enc, _in, callFrame, _out, _maxPacket);
    if (n < 0) throw StateError('opus_encode_$n');
    final original = Uint8List.fromList(_out.asTypedList(n));
    final target = opusPaddingTarget(n, _padding);
    final pad = _pad;
    if (pad != null && target > n && pad(_out, n, target) == 0) {
      return Uint8List.fromList(_out.asTypedList(target));
    }
    return original;
  }

  @override
  void destroy() {
    if (_dead) return;
    _dead = true;
    _destroy(_enc);
    _free(_in.cast());
    _free(_out.cast());
  }
}

abstract interface class LossConcealment {
  void concealBatch([int frames = callBatch]);
}

class _NativeDec implements OpusDec {
  _NativeDec() : _d = SimpleOpusDecoder(sampleRate: callRate, channels: 1);

  final SimpleOpusDecoder _d;

  @override
  Int16List decode(Uint8List frame) => _d.decode(input: frame);

  // opus_dart 3.0.1 passes loss straight to opus_decode as frame_size
  // (samples per channel). 960 samples at 48 kHz correspond to 20 ms.
  Int16List conceal() => _d.decode(loss: callFrame);

  @override
  void destroy() {
    if (!_d.destroyed) _d.destroy();
  }
}

OpusCodecs? _loaded;
bool _opusInited = false;

OpusCodecs? opusCodecsFor(DynamicLibrary lib) {
  try {
    if (!_opusInited) {
      initOpus(lib as dynamic);
      _opusInited = true;
    }
    final probe = _NativeEnc(lib);
    probe.destroy();
    return OpusCodecs(() => _NativeEnc(lib), _NativeDec.new);
  } catch (_) {
    return null;
  }
}

Future<bool> prepareAudio([DynamicLibrary? lib]) async {
  if (_loaded != null) return true;
  try {
    final l = lib ?? (await OpusFlutterAndroid().load() as DynamicLibrary);
    _loaded = opusCodecsFor(l);
  } catch (_) {
    _loaded = null;
  }
  return _loaded != null;
}

bool audioSupported() => _loaded != null && Platform.isAndroid;

class MethodChannelCallAudio implements CallAudioBackend {
  MethodChannelCallAudio({MethodChannel? methods, EventChannel? events})
    : _m = methods ?? const MethodChannel('ripplo/audio'),
      _e = events ?? const EventChannel('ripplo/audio/pcm');

  final MethodChannel _m;
  final EventChannel _e;
  final _session = hex(random(16));
  void Function()? onSystemEnd, onRouteChanged;
  final _outputRevision = ValueNotifier(0);
  Listenable get outputChanges => _outputRevision;
  bool _listening = false;

  @override
  Stream<Uint8List> get pcm =>
      _e.receiveBroadcastStream().where((e) => e is Uint8List).cast();

  @override
  Future<void> start({required bool raw}) async {
    _listening = true;
    _m.setMethodCallHandler((call) async {
      if (!_listening || call.arguments != _session) return;
      if (call.method == 'audioRouteChanged' || call.method == 'audioOutputsChanged') {
        // The output may change even if both devices report speaker=false.
        _outputRevision.value++;
        if (call.method == 'audioRouteChanged') onRouteChanged?.call();
      }
      if (call.method == 'audioEnded') {
        final end = onSystemEnd;
        onSystemEnd = null;
        end?.call();
      }
    });
    try {
      await _m.invokeMethod<void>('audioStart', {
        'raw': raw,
        'session': _session,
      });
    } catch (_) {
      _detach();
      rethrow;
    }
  }

  void _detach() {
    if (!_listening) return;
    _listening = false;
    _m.setMethodCallHandler(null);
    onRouteChanged = null;
    onSystemEnd = null;
  }

  @override
  Future<void> play(Uint8List pcm) =>
      _m.invokeMethod<void>('audioPlay', {'pcm': pcm, 'session': _session});

  @override
  Future<void> setMuted(bool on) =>
      _m.invokeMethod<void>('audioMute', {'on': on, 'session': _session});

  @override
  Future<void> fallback() =>
      _m.invokeMethod<void>('audioFallback', {'session': _session});

  Future<bool?> route([bool? on]) =>
      _m.invokeMethod<bool>('audioRoute', {'session': _session, 'on': ?on});

  @override
  Future<void> stop() {
    _detach();
    return _m.invokeMethod<void>('audioStop', {'session': _session});
  }
}

double _peak(Int16List s) {
  var top = 0;
  for (final v in s) {
    final a = v < 0 ? -v : v;
    if (a > top) top = a;
  }
  return top / 32768;
}

class OpusCallAudio implements CallAudio, AdaptiveAudio, LossConcealment, OpusPadding {
  int _target = callBitrate;
  int _packetPadding = 0;

  @override
  void setPacketPadding(int multiple) {
    _packetPadding = (multiple == 8 || multiple == 16) ? multiple : 0;
    final encoder = _enc;
    if (encoder is OpusPadding) (encoder as OpusPadding).setPacketPadding(_packetPadding);
  }

  @override
  void setBitrate(int value) {
    _target = value;
    final encoder = _enc;
    if (encoder is AdaptiveAudio) (encoder as AdaptiveAudio).setBitrate(value);
  }

  OpusCallAudio(this._backend, {OpusCodecs? codecs, int Function()? clockMs})
    : _codecs = codecs ?? _loadedOrThrow(),
      _clockMs = clockMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  static OpusCodecs _loadedOrThrow() {
    final c = _loaded;
    if (c == null) throw StateError('unsupported');
    return c;
  }

  final CallAudioBackend _backend;
  Listenable? get outputChanges {
    final backend = _backend;
    return backend is MethodChannelCallAudio ? backend.outputChanges : null;
  }

  String? get activeVoiceToken {
    final backend = _backend;
    return !_stopped && _started && backend is MethodChannelCallAudio
        ? backend._session
        : null;
  }

  Future<bool?> speaker([bool? on]) async {
    final backend = _backend;
    if (_stopped ||
        !_started ||
        backend is! MethodChannelCallAudio ||
        !Platform.isAndroid) {
      return null;
    }
    return backend.route(on);
  }

  set onRouteChanged(void Function() callback) {
    final backend = _backend;
    if (backend is MethodChannelCallAudio) backend.onRouteChanged = callback;
  }

  set onSystemEnd(void Function() callback) {
    final backend = _backend;
    if (backend is MethodChannelCallAudio) backend.onSystemEnd = callback;
  }

  final OpusCodecs _codecs;
  final int Function() _clockMs;

  OpusEnc? _enc;
  OpusDec? _dec;
  StreamSubscription<Uint8List>? _sub;
  void Function(List<Uint8List>)? _onFrames;
  bool _stopped = false;
  bool _started = false;
  bool _muted = false;
  double _nextTime = 0;
  final List<Uint8List> _pending = [];
  int _sent = 0;
  int _recv = 0;
  int _played = 0;
  int _concealed = 0;
  int _lateFrames = 0;
  int _errors = 0;
  int _frames = 0;
  double _micPeak = 0;
  double _outPeak = 0;

  @override
  Future<void> start(void Function(List<Uint8List> opusFrames) onFrames) async {
    _onFrames = onFrames;
    _makeEncoder();
    _makeDecoder();
    _sub = _backend.pcm.listen(_capture, onError: (Object _) => _errors++);
    try {
      await _backend.start(raw: false);
    } catch (_) {
      await _sub?.cancel();
      _sub = null;
      _destroyCodecs();
      rethrow;
    }
    _started = true;
  }

  void _makeEncoder() {
    try {
      _enc?.destroy();
    } catch (_) {}
    _enc = _codecs.encoder();
    setBitrate(_target);
    setPacketPadding(_packetPadding);
  }

  void _makeDecoder() {
    try {
      _dec?.destroy();
    } catch (_) {}
    _dec = _codecs.decoder();
  }

  void _destroyCodecs() {
    try {
      _enc?.destroy();
    } catch (_) {}
    try {
      _dec?.destroy();
    } catch (_) {}
    _enc = null;
    _dec = null;
  }

  final _silence = Int16List(callFrame);

  void _capture(Uint8List bytes) {
    if (_stopped) return;
    if (bytes.length != callFrameBytes) {
      _errors++;
      return;
    }
    _frames++;
    // The encoder consumes samples synchronously. Keep the platform
    // buffer read-only and copy only unaligned method-channel payloads.
    final pcm = _muted
        ? _silence
        : bytes.offsetInBytes.isEven
        ? Int16List.sublistView(bytes)
        : Uint8List.fromList(bytes).buffer.asInt16List();
    _micPeak = math.max(_micPeak, _peak(pcm));
    try {
      final out = _enc!.encode(pcm);
      _pending.add(out);
      // Reduce capture latency on healthy internet calls (40 instead of
      // 60 ms). Keep the existing wire format and low-bandwidth batching.
      if (_pending.length >= (_target >= 40000 ? fastCallBatch : callBatch)) {
        _sent += _pending.length;
        final batch = List<Uint8List>.of(_pending);
        _pending.clear();
        _onFrames?.call(batch);
      }
    } catch (_) {
      _errors++;
      try {
        _makeEncoder();
      } catch (_) {}
    }
  }

  // Only conceal an isolated missing batch. Reserve space for the real
  // packet that follows so synthesis cannot displace fresh speech.
  @override
  void concealBatch([int frames = callBatch]) {
    if (frames != callBatch && frames != fastCallBatch) return;
    final decoder = _dec;
    if (!_started || _stopped || decoder is! _NativeDec || _recv == 0) return;
    if (_nextTime - _clockMs() / 1000 + 2 * frames * callFrame / callRate >
        callMaxAhead) {
      return;
    }
    try {
      for (var i = 0; i < frames; i++) {
        _playPcm(decoder.conceal());
        _concealed++;
      }
    } catch (_) {
      _errors++;
    }
  }

  @override
  void play(List<Uint8List> opusFrames) {
    if (!_started || _stopped) return;
    _recv += opusFrames.length;
    for (final f in opusFrames) {
      Int16List pcm;
      try {
        pcm = _dec!.decode(f);
      } catch (_) {
        _errors++;
        try {
          _makeDecoder();
        } catch (_) {}
        continue;
      }
      _playPcm(pcm);
    }
  }

  void _playPcm(Int16List pcm) {
    _outPeak = math.max(_outPeak, _peak(pcm));
    if (_stopped) return;
    final now = _clockMs() / 1000;
    if (_nextTime < now + 0.02) _nextTime = now + callJitter;
    if (_nextTime - now > callMaxAhead) {
      _lateFrames++;
      return;
    }
    _nextTime += pcm.length / callRate;
    _played++;
    final bytes = Uint8List.fromList(Uint8List.sublistView(pcm));
    _backend.play(bytes).catchError((Object _) => _errors++);
  }

  @override
  Future<void> fallback() async {
    if (_stopped || !_started) return;
    await _backend.fallback();
  }

  @override
  Map<String, Object?> stats() {
    final out = <String, Object?>{
      'sent': _sent,
      'recv': _recv,
      'played': _played,
      'concealed': _concealed,
      'playoutDrops': _lateFrames,
      'errors': _errors,
      'frames': _frames,
      'mic': _micPeak,
      'out': _outPeak,
      'ctx': _started && !_stopped ? 'running' : 'none',
      'track': !_started ? 'none' : (_stopped ? 'ended' : 'live'),
    };
    _micPeak = 0;
    _outPeak = 0;
    return out;
  }

  @override
  void setMuted(bool muted) {
    _muted = muted;
    if (muted) _pending.clear();
    _backend.setMuted(muted).catchError((Object _) {});
  }

  @override
  void stop() {
    if (_stopped) return;
    _stopped = true;
    _sub?.cancel();
    _sub = null;
    _destroyCodecs();
    _backend.stop().catchError((Object _) {});
  }
}

Future<CallAudio> createAudio([CallAudioBackend? backend]) async {
  if (!audioSupported()) throw StateError('unsupported');
  return OpusCallAudio(backend ?? MethodChannelCallAudio());
}

OpusDec groupDecoder() => _loaded!.decoder();
