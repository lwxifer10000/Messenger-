part of 'alternate_call.dart';

/// Rebuild a single failed DTLS channel inside an already accepted call.
/// Only the original offerer advances the generation. Old callbacks and
/// delayed answers cannot attach to the replacement.
class _RecoveringLink implements RtcLink {
  _RecoveringLink(this.call, this.sendSignal) : token = call._id;
  final AlternateCall call;
  final String token;
  final Future<void> Function(String, int, String?) sendSignal;
  RtcLink? _wire;
  late void Function(Uint8List) packet;
  late void Function(bool) connection;
  late bool caller;
  bool closed = false, live = false, retrying = false, answered = false;
  int generation = 0, attempt = 0;
  Timer? retry, deadline;
  bool get allowed => !closed && call._current(token);
  @override
  Future<String> start(
    RtcOptions config,
    String? offer,
    void Function(Uint8List) receive,
    void Function(bool) connected,
  ) {
    caller = offer == null;
    packet = receive;
    connection = connected;
    return _open(offer);
  }

  Future<String> _open(String? offer) {
    final wire = _wire = call.create();
    answered = false;
    return wire.start(
      RtcOptions.turn('turns:relay.example.org:443', 'user', 'test'),
      offer,
      (bytes) {
        if (allowed && wire == _wire && !retrying) packet(bytes);
      },
      (up) {
        if (!allowed || wire != _wire) return;
        if (!up) {
          if (!live) {
            connection(false);
          } else {
            recover();
          }
          return;
        }
        live = true;
        retrying = false;
        attempt = 0;
        retry?.cancel();
        deadline?.cancel();
        connection(true);
        call.changed();
      },
    );
  }

  void discard() {
    final previous = _wire;
    _wire = null;
    if (previous != null) unawaited(call._release(previous.close()));
  }

  void recover() {
    if (!allowed || !live) return;
    discard();
    if (retrying) return;
    retrying = true;
    call.frame = null;
    final room = call._room;
    room?.images.removeWhere((key, _) => identical(room.links[key], this));
    call.changed();
    deadline = Timer(const Duration(seconds: 43), () {
      if (allowed && retrying) connection(false);
    });
    retry = Timer(const Duration(seconds: 1), _retry);
  }

  Future<void> _retry() async {
    if (!allowed || !retrying || attempt >= 3) return;
    attempt++;
    retry = Timer(Duration(seconds: 10 + attempt * 2), _retry);
    if (caller) {
      discard();
      await restart(++generation, null);
    } else if (_wire == null || attempt > 1) {
      try {
        await sendSignal('retry', generation, null);
      } catch (e) {
        diagLog('secondary retry ${e.runtimeType}');
      }
    }
  }

  Future<void> restart(int epoch, String? offer) async {
    try {
      final future = _open(offer);
      final wire = _wire;
      final description = await future.timeout(const Duration(seconds: 11));
      if (!allowed ||
          epoch != generation ||
          wire != _wire ||
          !validRtcSdp(description)) {
        return;
      }
      await sendSignal(
        offer == null ? 'reoffer' : 'reanswer',
        epoch,
        description,
      );
    } catch (e) {
      diagLog('secondary restart ${e.runtimeType}');
    }
  }

  Future<void> input(Map data) async {
    final epoch = data['epoch'], kind = data['k'], desc = data['sdp'];
    if (!allowed || !live || epoch is! int || epoch < 0) return;
    if (caller && kind == 'retry' && epoch == generation && !retrying) {
      recover();
    } else if (!caller &&
        kind == 'reoffer' &&
        epoch > generation &&
        epoch <= generation + 3 &&
        validRtcSdp(desc)) {
      recover();
      discard();
      generation = epoch;
      await restart(epoch, desc);
    } else if (caller &&
        kind == 'reanswer' &&
        retrying &&
        epoch == generation &&
        epoch > 0 &&
        !answered &&
        _wire != null &&
        validRtcSdp(desc)) {
      answered = true;
      try {
        await _wire!.answer(desc);
      } catch (e) {
        diagLog('secondary answer ${e.runtimeType}');
      }
    }
  }

  @override
  Future<void> answer(String sdp) async {
    if (generation == 0 && allowed) await _wire?.answer(sdp);
  }

  @override
  Future<bool> send(Uint8List bytes) async {
    final wire = _wire;
    if (!allowed || retrying || wire == null) return false;
    try {
      return await wire.send(bytes);
    } catch (e) {
      if (wire == _wire) recover();
      return false;
    }
  }

  @override
  Future<void> close() async {
    closed = true;
    retry?.cancel();
    deadline?.cancel();
    final wire = _wire;
    _wire = null;
    await wire?.close();
  }
}
