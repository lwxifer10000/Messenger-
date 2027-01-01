import 'dart:async';
import 'dart:ffi';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/call_audio_engine.dart';
import 'package:ripplo/core/call_manager.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/crypto/call_frame_encryption.dart';
import 'package:ripplo/util/byte_encoding.dart';

class FakeBackend implements CallAudioBackend {
  final ctl = StreamController<Uint8List>.broadcast();
  final played = <Uint8List>[];
  final mutes = <bool>[];
  var started = 0;
  var fallbacks = 0;
  var stopped = 0;
  var failStart = false;

  @override
  Stream<Uint8List> get pcm => ctl.stream;

  @override
  Future<void> start({required bool raw}) async {
    if (failStart) throw StateError('mic');
    started++;
  }

  @override
  Future<void> play(Uint8List pcm) async => played.add(pcm);

  @override
  Future<void> setMuted(bool on) async => mutes.add(on);

  @override
  Future<void> fallback() async => fallbacks++;

  @override
  Future<void> stop() async => stopped++;

  void emit(Int16List samples) => ctl.add(Uint8List.sublistView(samples));
}

class FakeEnc implements OpusEnc {
  FakeEnc(this.inputs);

  final List<Int16List> inputs;

  @override
  Uint8List encode(Int16List pcm) {
    inputs.add(Int16List.fromList(pcm));
    return Uint8List.fromList([1, 2, 3]);
  }

  @override
  void destroy() {}
}

class FakeDec implements OpusDec {
  FakeDec(this.level);

  final int Function() level;

  @override
  Int16List decode(Uint8List frame) {
    final out = Int16List(callFrame);
    out.fillRange(0, callFrame, level());
    return out;
  }

  @override
  void destroy() {}
}

Int16List constant(int v) => Int16List(callFrame)..fillRange(0, callFrame, v);

Int16List sine(int frame, double amp) {
  final out = Int16List(callFrame);
  for (var i = 0; i < callFrame; i++) {
    final t = (frame * callFrame + i) / callRate;
    out[i] = (math.sin(2 * math.pi * 440 * t) * amp * 32767).round();
  }
  return out;
}

OpusCodecs? loadSystemOpus() {
  try {
    return opusCodecsFor(DynamicLibrary.open('libopus.so.0'));
  } catch (_) {
    return null;
  }
}

void main() {
  test('241 Opus length masking is bounded and keeps normal decoding', () {
    for (var n = 1; n <= 1275; n++) {
      for (final multiple in [0, 8, 16]) {
        final target = opusPaddingTarget(n, multiple);
        expect(target, inInclusiveRange(n, math.min(1275, n + 15)));
      }
    }
    final codecs = loadSystemOpus();
    if (codecs == null) return; // Native CI installs libopus0.
    final a = codecs.encoder(), b = codecs.encoder();
    final da = codecs.decoder(), db = codecs.decoder();
    try {
      expect(b, isA<OpusPadding>());
      (b as OpusPadding).setPacketPadding(16);
      for (var i = 0; i < 10; i++) {
        final pcm = sine(i, .15);
        final plain = a.encode(pcm);
        final padded = b.encode(pcm);
        expect(padded.length, opusPaddingTarget(plain.length, 16));
        expect(db.decode(padded), da.decode(plain));
      }
    } finally {
      a.destroy(); b.destroy(); da.destroy(); db.destroy();
    }
  });


  test('dual-path audio repair fits the receiver playout window', () {
    expect(groupAudioRetry(55, 210), 55);
    expect(groupAudioRetry(300, 235), 220);
    for (var transit = 0; transit <= 245; transit++) {
      expect(groupAudioRetry(300, transit) + transit, lessThanOrEqualTo(455));
    }
  });
  test(
    'microphone handles unaligned PCM and muting preserves capture bytes',
    () async {
      final backend = FakeBackend();
      final inputs = <Int16List>[];
      final audio = OpusCallAudio(
        backend,
        codecs: OpusCodecs(() => FakeEnc(inputs), () => FakeDec(() => 0)),
      );
      await audio.start((_) {});
      final src = constant(700);
      final bytes = Uint8List(callFrameBytes + 1)
        ..setAll(1, Uint8List.sublistView(src));
      backend.ctl.add(Uint8List.sublistView(bytes, 1));
      await Future<void>.delayed(Duration.zero);
      audio.setMuted(true);
      backend.emit(src);
      await Future<void>.delayed(Duration.zero);
      expect(inputs.first.first, 700);
      expect(inputs.last.every((v) => v == 0), isTrue);
      expect(src.first, 700);
      audio.stop();
      await backend.ctl.close();
    },
  );

  testWidgets('notification ends only its own audio session once', (
    tester,
  ) async {
    const channel = MethodChannel('test/activeAudio');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final events = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      events.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final audio = MethodChannelCallAudio(methods: channel);
    var ended = 0;
    audio.onSystemEnd = () => ended++;
    await audio.start(raw: false);
    final token = events.single.arguments['session'] as String;
    expect(token, hasLength(32));
    await audio.setMuted(true);
    await audio.fallback();
    await audio.play(Uint8List(callFrameBytes));
    expect(events.map((e) => e.arguments['session']), everyElement(token));
    Future<void> end(String key) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('audioEnded', key)),
        (_) {},
      );
    }

    await end('stale');
    expect(ended, 0);
    await end(token);
    await end(token);
    expect(ended, 1);
    await audio.stop();
    expect(events.last.method, 'audioStop');
    expect(events.last.arguments['session'], token);
  });

  group('opus', () {
    final codecs = loadSystemOpus();

    test(
      'sine wave survives an encode decode round trip',
      () {
        final mic = FakeBackend();
        final speaker = FakeBackend();
        var t = 0;
        final tx = OpusCallAudio(mic, codecs: codecs, clockMs: () => t);
        final rx = OpusCallAudio(speaker, codecs: codecs, clockMs: () => t);
        final sent = <Uint8List>[];
        tx.start(sent.addAll).then((_) {});
        rx.start((_) {}).then((_) {});
        return Future(() async {
          await Future<void>.delayed(Duration.zero);
          for (var i = 0; i < 60; i++) {
            mic.emit(sine(i, 0.5));
            await Future<void>.delayed(Duration.zero);
          }
          expect(sent.length, 60 ~/ callBatch * callBatch);
          expect(sent.every((f) => f.length > 1 && f.length < 200), isTrue);
          for (final f in sent) {
            t += 20;
            rx.play([f]);
          }
          expect(speaker.played.length, sent.length);
          final all = BytesBuilder();
          for (final p in speaker.played.skip(10)) {
            all.add(p);
          }
          final pcm = all.toBytes().buffer.asInt16List();
          var crossings = 0;
          var energy = 0.0;
          var top = 0;
          for (var i = 1; i < pcm.length; i++) {
            if ((pcm[i - 1] < 0) != (pcm[i] < 0)) crossings++;
            energy += pcm[i] * pcm[i];
            top = math.max(top, pcm[i].abs());
          }
          final seconds = pcm.length / callRate;
          expect(crossings / seconds / 2, closeTo(440, 15));
          expect(top / 32768, inInclusiveRange(0.35, 0.7));
          expect(math.sqrt(energy / pcm.length) / 32768, closeTo(0.35, 0.08));
          final st = rx.stats();
          expect(st['out'] as double, greaterThan(0.35));
          expect(st['errors'], 0);
          tx.stop();
          rx.stop();
        });
      },
      skip: codecs == null
          ? 'libopus.so.0 cannot be loaded in the test VM'
          : false,
    );

    test(
      'Opus conceals 60 ms without counting it as received speech',
      () async {
        final sink = FakeBackend();
        var time = 0;
        final audio = OpusCallAudio(sink, codecs: codecs, clockMs: () => time);
        final enc = codecs!.encoder();
        await audio.start((_) {});
        audio.concealBatch();
        expect(sink.played, isEmpty);
        audio.play(List.generate(3, (i) => enc.encode(sine(i, 0.4))));
        time += 120;
        audio.concealBatch();
        expect(sink.played, hasLength(6));
        expect(
          sink.played.every((pcm) => pcm.length == callFrameBytes),
          isTrue,
        );
        expect(audio.stats()['recv'], 3);
        expect(audio.stats()['concealed'], 3);
        expect(audio.stats()['errors'], 0);
        audio.play(List.generate(12, (i) => enc.encode(sine(i + 6, 0.4))));
        audio.concealBatch();
        expect(
          audio.stats()['concealed'],
          3,
          reason: 'reserve room for live audio',
        );
        audio.stop();
        audio.concealBatch();
        enc.destroy();
      },
      skip: codecs == null
          ? 'libopus.so.0 cannot be loaded in the test VM'
          : false,
    );

    test(
      'Opus operates at 48 kbps with 40 ms packets and shorter concealment',
      () async {
        final mic = FakeBackend(), speaker = FakeBackend();
        var time = 0;
        final tx = OpusCallAudio(mic, codecs: codecs, clockMs: () => time);
        final rx = OpusCallAudio(speaker, codecs: codecs, clockMs: () => time);
        final batches = <List<Uint8List>>[];
        await tx.start(batches.add);
        await rx.start((_) {});
        tx.setBitrate(48000);
        for (var i = 0; i < 100; i++) {
          mic.emit(sine(i, 0.5));
        }
        await Future<void>.delayed(Duration.zero);
        expect(batches, hasLength(50));
        var bytes = 0;
        for (final batch in batches) {
          expect(batch, hasLength(fastCallBatch));
          for (final frame in batch) {
            bytes += frame.length;
          }
          time += 40;
          rx.play(unpackFrames(packFrames(batch)));
        }
        expect(bytes * 8 / 2000, inInclusiveRange(39, 62));
        expect(speaker.played, hasLength(100));
        time += 40;
        rx.concealBatch(fastCallBatch);
        expect(rx.stats()['concealed'], 2);
        expect(rx.stats()['errors'], 0);
        expect(rx.stats()['recv'], 100);
        tx.setBitrate(16000);
        for (var i = 0; i < 3; i++) {
          mic.emit(sine(i, 0.5));
        }
        await Future<void>.delayed(Duration.zero);
        expect(batches.last, hasLength(callBatch));
        tx.stop();
        rx.stop();
      },
      skip: codecs == null ? 'No libopus.so.0' : false,
    );

    test(
      'encoder runs at the configured bitrate',
      () {
        final enc = codecs!.encoder();
        var bytes = 0;
        for (var i = 0; i < 100; i++) {
          bytes += enc.encode(sine(i, 0.5)).length;
        }
        enc.destroy();
        final kbps = bytes * 8 / 2 / 1000;
        expect(kbps, inInclusiveRange(10, 22));
      },
      skip: codecs == null
          ? 'libopus.so.0 cannot be loaded in the test VM'
          : false,
    );
  });

  group('audio engine', () {
    late FakeBackend backend;
    late List<Int16List> inputs;
    late int clock;
    late int level;
    late OpusCallAudio audio;

    setUp(() {
      backend = FakeBackend();
      inputs = [];
      clock = 1000000;
      level = 8000;
      audio = OpusCallAudio(
        backend,
        codecs: OpusCodecs(() => FakeEnc(inputs), () => FakeDec(() => level)),
        clockMs: () => clock,
      );
    });

    Future<void> go(List<List<Uint8List>> sink) async {
      await audio.start(sink.add);
    }

    test('batches three frames per callback and counts them', () async {
      final sink = <List<Uint8List>>[];
      await go(sink);
      for (var i = 0; i < 7; i++) {
        backend.emit(constant(1000));
        await Future<void>.delayed(Duration.zero);
      }
      expect(sink.length, 2);
      expect(sink.every((b) => b.length == callBatch), isTrue);
      final st = audio.stats();
      expect(st['sent'], 6);
      expect(st['frames'], 7);
      expect(st['track'], 'live');
      expect(st['ctx'], 'running');
      audio.stop();
      expect(audio.stats()['track'], 'ended');
      expect(audio.stats()['ctx'], 'none');
    });

    test('mic peak is measured and reset on read', () async {
      await go([]);
      backend.emit(constant(16384));
      await Future<void>.delayed(Duration.zero);
      expect(audio.stats()['mic'], closeTo(0.5, 0.0001));
      expect(audio.stats()['mic'], 0);
      audio.stop();
    });

    test(
      'jitter buffer plays 16 frames ahead of the clock and then drops',
      () async {
        await go([]);
        final frame = Uint8List.fromList([1]);
        for (var i = 0; i < 30; i++) {
          audio.play([frame]);
        }
        await Future<void>.delayed(Duration.zero);
        final st = audio.stats();
        expect(st['recv'], 30);
        expect(st['played'], 16);
        expect(st['playoutDrops'], 14);
        expect(backend.played.length, 16);
        expect(backend.played.first.length, callFrameBytes);
        expect(st['out'], closeTo(8000 / 32768, 0.0001));
        audio.stop();
      },
    );

    test('jitter buffer re-primes after the clock passes the queue', () async {
      await go([]);
      final frame = Uint8List.fromList([1]);
      for (var i = 0; i < 30; i++) {
        audio.play([frame]);
      }
      clock += 5000;
      for (var i = 0; i < 5; i++) {
        audio.play([frame]);
      }
      await Future<void>.delayed(Duration.zero);
      expect(audio.stats()['played'], 21);
      audio.stop();
    });

    test('frames arriving at the real rate are never dropped', () async {
      await go([]);
      final frame = Uint8List.fromList([1]);
      for (var i = 0; i < 100; i++) {
        audio.play([frame]);
        clock += 20;
      }
      await Future<void>.delayed(Duration.zero);
      expect(audio.stats()['played'], 100);
      audio.stop();
    });

    test('play is ignored before start and after stop', () async {
      audio.play([
        Uint8List.fromList([1]),
      ]);
      expect(audio.stats()['recv'], 0);
      await go([]);
      audio.stop();
      audio.play([
        Uint8List.fromList([1]),
      ]);
      expect(audio.stats()['recv'], 0);
    });

    test('mute reaches the backend and silences what is encoded', () async {
      await go([]);
      audio.setMuted(true);
      backend.emit(constant(20000));
      await Future<void>.delayed(Duration.zero);
      expect(backend.mutes, [true]);
      expect(inputs.single.every((v) => v == 0), isTrue);
      expect(audio.stats()['frames'], 1);
      audio.setMuted(false);
      backend.emit(constant(20000));
      await Future<void>.delayed(Duration.zero);
      expect(backend.mutes, [true, false]);
      expect(inputs.last.every((v) => v == 20000), isTrue);
      audio.stop();
    });

    test('a wrong sized pcm event counts as an error', () async {
      await go([]);
      backend.emit(Int16List(10));
      await Future<void>.delayed(Duration.zero);
      expect(audio.stats()['errors'], 1);
      audio.stop();
    });

    test('start failure rethrows and leaves the engine unusable', () async {
      backend.failStart = true;
      await expectLater(go([]), throwsStateError);
      audio.play([
        Uint8List.fromList([1]),
      ]);
      expect(audio.stats()['recv'], 0);
    });

    test('fallback reaches the backend only while running', () async {
      await audio.fallback();
      expect(backend.fallbacks, 0);
      await go([]);
      await audio.fallback();
      expect(backend.fallbacks, 1);
      audio.stop();
      await audio.fallback();
      expect(backend.fallbacks, 1);
    });
  });

  group('call warnings', () {
    late RipploState state;
    late FakeBackend backend;
    late int incoming;
    late Calls calls;
    late List<Map<String, Object?>> signals;
    late Timer pump;
    var micLevel = 0;
    var seq = 0;
    var running = false;

    setUp(() {
      state = RipploState();
      backend = FakeBackend();
      signals = [];
      incoming = 0;
      micLevel = 0;
      seq = 0;
      running = false;
      calls = Calls(
        state: state,
        timing: {'warn': 1, 'silence': 60000, 'first': 60000, 'hold': 50},
        signal: (peer, body) async {
          signals.add(body);
          return true;
        },
        sendMedia: (peer, packet, node) => true,
        hasNeighbor: (peer, node) => true,
        supported: () => true,
        log: (peer, reason, ms) {},
        notify: (peer) {},
        newAudio: () async => OpusCallAudio(
          backend,
          codecs: OpusCodecs(() => FakeEnc([]), () => FakeDec(() => incoming)),
        ),
      );
    });

    tearDown(() {
      if (running) pump.cancel();
      calls.hangup();
    });

    Future<void> connect() async {
      await calls.start('peer');
      final offer = signals.firstWhere((s) => s['k'] == 'offer');
      await calls.onSignal('peer', {
        't': 'call',
        'k': 'accept',
        'id': offer['id'],
      });
      expect(state.call!.status, 'active');
      final key = importCallKey(unb64(offer['key'] as String));
      final id = unb64(offer['id'] as String);
      pump = Timer.periodic(const Duration(milliseconds: 100), (_) async {
        backend.emit(constant(micLevel));
        if (incoming >= 0) {
          final packet = await sealFrame(
            key,
            id,
            1,
            seq++,
            packFrames([
              Uint8List.fromList([1, 2, 3]),
            ]),
          );
          await calls.onMedia(packet, 'n1');
        }
      });
      running = true;
    }

    test(
      'silent microphone raises callWarn_mic and triggers the raw fallback',
      () async {
        micLevel = 0;
        incoming = 8000;
        await connect();
        await Future<void>.delayed(const Duration(milliseconds: 2300));
        expect(state.call!.warn, 'mic');
        expect(backend.fallbacks, 1);
        expect(state.call!.stats!['frames'], isNotNull);
      },
    );

    test(
      'loud microphone and silent incoming audio raises callWarn_out',
      () async {
        micLevel = 8000;
        incoming = 0;
        await connect();
        await Future<void>.delayed(const Duration(milliseconds: 2300));
        expect(state.call!.warn, 'out');
        expect(backend.fallbacks, 0);
      },
    );

    test('everything audible gives no warning', () async {
      micLevel = 8000;
      incoming = 8000;
      await connect();
      await Future<void>.delayed(const Duration(milliseconds: 2300));
      expect(state.call!.warn, '');
    });

    test('muting suppresses the microphone warning', () async {
      micLevel = 0;
      incoming = 8000;
      await connect();
      calls.setMuted(true);
      expect(backend.mutes, [true]);
      await Future<void>.delayed(const Duration(milliseconds: 2300));
      expect(state.call!.warn, isNot('mic'));
      expect(state.call!.muted, isTrue);
    });

    test('no sound from the peer raises callWarn_none', () async {
      micLevel = 8000;
      incoming = -1;
      await calls.start('peer');
      final offer = signals.firstWhere((s) => s['k'] == 'offer');
      await calls.onSignal('peer', {
        't': 'call',
        'k': 'accept',
        'id': offer['id'],
      });
      pump = Timer.periodic(
        const Duration(milliseconds: 100),
        (_) => backend.emit(constant(micLevel)),
      );
      running = true;
      await Future<void>.delayed(const Duration(milliseconds: 2400));
      expect(state.call!.warn, 'none');
    });

    testWidgets('a stalled reader restarts and recovers on the same call', (
      tester,
    ) async {
      await connect();
      pump.cancel();
      await tester.pump(const Duration(seconds: 1));
      expect(backend.fallbacks, 1);
      for (var i = 0; i < 4; i++) {
        backend.emit(constant(8000));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }
      expect(backend.fallbacks, 1);
      expect(state.call!.status, 'active');
      await tester.pump(const Duration(seconds: 1));
      expect(backend.fallbacks, 2);
      await tester.pump(const Duration(seconds: 2));
      expect(state.call!.reason, 'mic');
      await tester.pump(const Duration(milliseconds: 60));
    });

    testWidgets(
      'a muted reader is never restarted and quiet speech keeps audio processing',
      (tester) async {
        await connect();
        pump.cancel();
        calls.setMuted(true);
        await tester.pump(const Duration(seconds: 4));
        calls.setMuted(false);
        for (var i = 0; i < 4; i++) {
          backend.emit(constant(8));
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(state.call!.warn, isNot('mic'));
        }
        expect(backend.fallbacks, 0);
        expect(state.call!.status, 'active');
        calls.hangup();
        await tester.pump(const Duration(milliseconds: 60));
      },
    );

    test('a failing microphone ends the call with reason mic', () async {
      backend.failStart = true;
      await calls.start('peer');
      final offer = signals.firstWhere((s) => s['k'] == 'offer');
      await calls.onSignal('peer', {
        't': 'call',
        'k': 'accept',
        'id': offer['id'],
      });
      expect(state.call!.status, 'ended');
      expect(state.call!.reason, 'mic');
      expect(signals.last['k'], 'end');
    });
  });
}
