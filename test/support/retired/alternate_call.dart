import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ripplo/crypto/call_frame_encryption.dart'
    show packFrames, unpackFrames;
import 'package:ripplo/simplex/chat.dart';
import 'package:ripplo/simplex/rtc.dart';
import 'package:ripplo/util/byte_encoding.dart' show hex, random;
import 'package:ripplo/core/call_audio_engine.dart';
import 'package:ripplo/core/call_video.dart' show isVideoImage;
import 'package:ripplo/core/diagnostic_log.dart';
import 'package:ripplo/core/group_media.dart';

part 'alternate_room.dart';
part 'alternate_recovery.dart';

enum SecondaryStage { idle, outgoing, incoming, connecting, live }

/// Signalling travels inside the alternate SimpleX contact or group chat.
/// Both parties must accept before either endpoint publishes ICE candidates.
/// Media stays on the DTLS-protected WebRTC data channel.
class AlternateCall {
  AlternateCall({
    required this.permitted,
    required this.signal,
    required this.audio,
    required this.changed,
    this.create = AndroidRtcLink.group,
    this.playout = GroupPlayout.new,
    GroupCamera? camera,
  }) : camera = camera ?? GroupCamera();
  final bool Function() permitted;
  final Future<int> Function(int, String) signal;
  final Future<CallAudio> Function() audio;
  final RtcLink Function() create;
  final GroupCamera camera;
  final GroupPlayout Function() playout;
  _Room? _room;
  Map<String, String> get participants => {
    if (_room case final r?)
      for (final id in r.up) id: r.roster.names[id]!,
  };
  Map<String, Uint8List> get images => _room?.images ?? {};
  String get initiator => _room?.roster.names[_room?.host] ?? '';
  bool get group => _room != null;
  bool _opening = false;
  final void Function() changed;
  static const prefix = 'Messenger-AV1:';
  SecondaryStage stage = SecondaryStage.idle;
  bool get active => stage != SecondaryStage.idle;
  bool video = false,
      muted = false,
      showCamera = false,
      front = true,
      failed = false;
  int peer = 0;
  Uint8List? frame;
  String _id = '';
  bool _caller = false,
      _responded = false,
      _closed = false,
      _cameraBusy = false;
  final _seen = <String>{};
  Timer? _timeout, _capture;
  _RecoveringLink? _link;
  bool get reconnecting =>
      _link?.retrying == true ||
      (_room?.links.values.any((l) => l.retrying) ?? false);
  int? incomingItem;
  String get pipId => 'secondary-$_id';
  CallAudio? _mic;
  bool _current(String token) =>
      !_closed && active && token == _id && permitted();
  void _begin(
    int contact,
    String token,
    bool withVideo,
    bool caller, {
    int? sentAt,
  }) {
    if (contact == 0 || active || _closed || !permitted()) {
      throw StateError('unavailable');
    }
    peer = contact;
    _id = token;
    video = withVideo;
    _caller = caller;
    failed = false;
    muted = false;
    front = true;
    _responded = false;
    _seen.add(token);
    stage = caller ? SecondaryStage.outgoing : SecondaryStage.incoming;
    final age = sentAt == null
        ? 0
        : (DateTime.now().millisecondsSinceEpoch - sentAt).clamp(0, 60000);
    _timeout = Timer(Duration(milliseconds: 60000 - age), () => end());
    changed();
  }

  Future<void> _send(String kind, [String? sdp]) async {
    final token = _id;
    if (!_current(token)) return;
    if (_room case final room?) {
      await room.post(kind == 'accept' ? 'join' : kind);
      return;
    }
    try {
      if (sdp != null && !validRtcSdp(sdp)) throw const FormatException();
      await signal(
        peer,
        prefix +
            jsonEncode({
              'id': token,
              'k': kind,
              'v': video,
              'ts': DateTime.now().millisecondsSinceEpoch,
              'sdp': ?sdp,
            }),
      );
    } catch (e) {
      if (kind == 'end') {
        diagLog('secondary hangup ${e.runtimeType}');
      } else if (token == _id) {
        _fail(e);
      }
    }
  }

  Future<void> dial(int contact, bool withVideo) async {
    if (contact <= 0) throw StateError('group requires roster');
    _begin(contact, hex(random(16)), withVideo, true);
    await _send('ring');
  }

  Future<void> accept() async {
    if (stage != SecondaryStage.incoming || !permitted()) return;
    stage = SecondaryStage.connecting;
    changed();
    final room = _room;
    await _send('accept');
    if (room != null && identical(room, _room)) await room.connect();
  }

  Future<void> input(int from, SxText item) async {
    if (item.mine ||
        from <= 0 ||
        _closed ||
        !permitted() ||
        !item.body.startsWith(prefix) ||
        item.body.length > 12000) {
      return;
    }
    final age = DateTime.now().difference(item.time).inSeconds;
    if (age > 60 || age < -15) return;
    Object? raw;
    try {
      raw = jsonDecode(item.body.substring(prefix.length));
    } on FormatException {
      return;
    }
    if (raw is! Map) return;
    final token = raw['id'], kind = raw['k'], v = raw['v'], ts = raw['ts'];
    if (token is! String ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(token) ||
        v is! bool ||
        ts is! int ||
        (DateTime.now().millisecondsSinceEpoch - ts).abs() > 60000) {
      return;
    }
    if (kind == 'ring') {
      if (!active && !_seen.contains(token)) {
        incomingItem = item.id;
        _begin(from, token, v, false, sentAt: ts);
      }
      return;
    }
    if (!active || token != _id || from != peer || v != video) return;
    if (kind == 'end') {
      end(remote: true);
      return;
    }
    if (stage == SecondaryStage.live) {
      await _link?.input(raw);
      return;
    }
    try {
      if (kind == 'accept' && stage == SecondaryStage.outgoing) {
        stage = SecondaryStage.connecting;
        changed();
        await _start(token, null);
      } else if (stage == SecondaryStage.connecting &&
          validRtcSdp(raw['sdp'])) {
        if (kind == 'offer' && !_caller && _link == null) {
          await _start(token, raw['sdp']);
        } else if (kind == 'answer' &&
            _caller &&
            _link != null &&
            !_responded) {
          _responded = true;
          await _link!.answer(raw['sdp']);
        }
      }
    } catch (e) {
      if (_id == token) _fail(e);
    }
  }

  Future<void> _start(String token, String? offer) async {
    final link = _link = _RecoveringLink(this, (kind, epoch, sdp) async {
      if (!_current(token)) return;
      await signal(
        peer,
        prefix +
            jsonEncode({
              'id': token,
              'k': kind,
              'v': video,
              'ts': DateTime.now().millisecondsSinceEpoch,
              'epoch': epoch,
              'sdp': ?sdp,
            }),
      );
    });
    final sdp = await link
        .start(
          RtcOptions.turn('turns:relay.example.org:443', 'user', 'test'),
          offer,
          (bytes) {
            if (!_current(token) ||
                stage != SecondaryStage.live ||
                bytes.length < 2 ||
                bytes.length > 61000) {
              return;
            }
            final payload = Uint8List.sublistView(bytes, 1);
            if (bytes[0] == 0) {
              try {
                _mic?.play(unpackFrames(payload));
              } catch (e) {
                _fail(e);
              }
            } else if (bytes[0] == 1 && video && isVideoImage(payload)) {
              frame = payload;
              changed();
            } else if (bytes[0] == 2) {
              frame = null;
              changed();
            }
          },
          (up) {
            if (!_current(token)) return;
            if (!up) {
              _fail(StateError('disconnected'));
              return;
            }
            if (stage == SecondaryStage.connecting && _mic == null) {
              unawaited(_openMic(token));
            }
          },
        )
        .timeout(const Duration(seconds: 15));
    if (_current(token)) await _send(offer == null ? 'offer' : 'answer', sdp);
  }

  Future<void> _openMic(String token) async {
    if (_opening || _mic != null) return;
    _opening = true;
    try {
      final source = await audio();
      if (!_current(token) || _mic != null) {
        source.stop();
        return;
      }
      _mic = source;
      if (source is OpusCallAudio) {
        source.onSystemEnd = () {
          if (_current(token)) end();
        };
      }
      await source.start((frames) {
        if (!muted && _current(token) && stage == SecondaryStage.live) {
          _media(0, packFrames(frames));
        }
      });
      if (!_current(token)) {
        source.stop();
        return;
      }
      _timeout?.cancel();
      stage = SecondaryStage.live;
      changed();
    } catch (e) {
      if (token == _id) _fail(e);
    } finally {
      if (token == _id) _opening = false;
    }
  }

  void _media(int type, Uint8List data) {
    final token = _id;
    final link = _link;
    if (!_current(token)) return;
    final bytes = Uint8List(data.length + 1)
      ..[0] = type
      ..setRange(1, data.length + 1, data);
    if (_room case final room?) {
      room.broadcast(bytes);
      return;
    }
    if (link == null) return;
    unawaited(
      link.send(bytes).catchError((Object error) {
        if (token == _id) _fail(error);
        return false;
      }),
    );
  }

  bool keepCamera = false;
  bool _away = false;
  bool cameraInterrupted = false;
  Future<void> setCameraRetention(String? label) async {
    final mic = _mic;
    final token = _id;

    if (label != null && (!showCamera || _away || !_current(token))) return;
    keepCamera = false;
    if (mic == null) return;
    try {
      final ok = await camera.retain(mic, label);
      if (ok == true &&
          label != null &&
          _current(token) &&
          showCamera &&
          !_away) {
        keepCamera = true;
      } else if (label != null && ok == true) {
        await camera.retain(mic, null);
      }
    } catch (error) {
      diagLog('secondary camera service ${error.runtimeType}');
    }
    if (_current(token)) changed();
  }

  void visibility(bool away) {
    _away = away;
    if (away && !keepCamera && showCamera) stopCamera();
  }

  void stopCamera() {
    _capture?.cancel();
    showCamera = false;
    _media(2, Uint8List(1));
    if (keepCamera) unawaited(setCameraRetention(null));
    unawaited(_release(camera.stop()));
    if (!_closed) changed();
  }

  void mute() {
    muted = !muted;
    _mic?.setMuted(muted);
    changed();
  }

  Future<void> toggleCamera() async {
    if (!video || stage != SecondaryStage.live || _cameraBusy || !permitted()) {
      return;
    }
    final token = _id;
    _cameraBusy = true;
    try {
      if (showCamera) {
        stopCamera();
      } else {
        if (_away) return;
        cameraInterrupted = false;
        if (!await camera.start(front)) throw StateError('camera');
        if (!_current(token) || _away) {
          await camera.stop();
          return;
        }
        showCamera = true;
        var reading = false;
        _capture = Timer.periodic(const Duration(milliseconds: 125), (
          timer,
        ) async {
          if (reading || !_current(token)) return;
          reading = true;
          try {
            final image = await camera.next();
            if (timer.isActive &&
                image != null &&
                isVideoImage(image) &&
                _current(token)) {
              _media(1, image);
            }
          } catch (e) {
            if (_id == token && timer.isActive) {
              diagLog('secondary camera interrupted ${e.runtimeType}');
              cameraInterrupted = true;
              stopCamera();
            }
          } finally {
            reading = false;
          }
        });
      }
    } catch (e) {
      if (_id == token) {
        diagLog('secondary camera start ${e.runtimeType}');
        cameraInterrupted = true;
        stopCamera();
      }
    } finally {
      _cameraBusy = false;
      if (_current(token)) changed();
    }
  }

  void _fail(Object error) {
    diagLog('secondary call ${error.runtimeType}');
    failed = true;
    end();
  }

  void end({bool remote = false}) {
    if (!active) return;
    final token = _id;
    if (!remote && permitted()) unawaited(_send('end'));
    if (_id != token) return;
    _id = '';
    incomingItem = null;
    _opening = false;
    _room?.close();
    _room = null;
    stage = SecondaryStage.idle;
    _timeout?.cancel();
    _capture?.cancel();
    _mic?.stop();
    _mic = null;
    frame = null;
    final link = _link;
    _link = null;
    if (link != null) unawaited(_release(link.close()));
    if (showCamera) unawaited(_release(camera.stop()));
    showCamera = false;
    keepCamera = false;
    cameraInterrupted = false;
    _away = false;
    if (!_closed) changed();
  }

  Future<void> _release(Future<void> operation) async {
    try {
      await operation;
    } catch (e) {
      diagLog('secondary release ${e.runtimeType}');
    }
  }

  void dispose() {
    _closed = true;
    end(remote: true);
  }
}
