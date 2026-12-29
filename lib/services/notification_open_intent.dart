import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/app_state.dart';
import '../mesh/native_mesh_bridge.dart';
import '../util/js_compat.dart' as js;
import 'local_notifications.dart';

const _answerWindow = 20000;
final _chatId = RegExp(r'^[0-9A-HJKMNP-TV-Z]{16}$|^[A-Za-z0-9_-]{6,32}$');

class OpenIntent {
  OpenIntent({
    required this.mesh,
    required this.state,
    required this.acceptCall,
    required this.openChat,
    this.notifications,
    this.openRadio,
    int Function()? now,
  }) : _now = now ?? (() => js.now());

  final Mesh mesh;
  final RipploState state;
  final Future<void> Function() acceptCall;
  final void Function(String chatId) openChat;
  final Notifications? notifications;
  final VoidCallback? openRadio;
  final int Function() _now;

  ({String peer, String id, int until})? _want;
  bool _sawCall = false;
  bool _hadCall = false;
  int _generation = 0;
  Timer? _poll;
  Timer? _guard;
  Unsub? _off;
  AppLifecycleListener? _lifecycle;

  void go(Object? id) {
    final s = '$id';
    if (_chatId.hasMatch(s)) openChat(s);
  }

  void _stopTimers() {
    _generation++;
    _poll?.cancel();
    _guard?.cancel();
    _poll = _guard = null;
  }

  void endLocked() {
    _stopTimers();
    _sawCall = false;
    if (!state.lockedCall) return;
    if (mesh is MeshBridge) {
      final generation = _generation;
      js.fire(mesh.endLockedCall().then<void>((_) {
        if (_generation == generation && state.call == null) {
          state.lockedCall = false;
        }
      }));
      return;
    }
    state.lockedCall = false;
    js.fire(mesh.endLockedCall());
  }

  Future<void> enterLocked() async {
    final generation = _generation;
    if (state.lockedCall ||
        !await mesh.isLocked() ||
        generation != _generation ||
        state.lockedCall) {
      return;
    }
    state.lockedCall = true;
    _sawCall = state.call != null;
    _guard = Timer(const Duration(milliseconds: _answerWindow + 5000), () {
      if (state.call == null) endLocked();
    });
    var checking = false;
    _poll = Timer.periodic(const Duration(seconds: 1), (timer) async {
      if (checking) return;
      checking = true;
      bool locked;
      try {
        locked = await mesh.isLocked();
      } catch (_) {
        return;
      } finally {
        checking = false;
      }
      if (timer.isActive && generation == _generation && !locked) {
        _stopTimers();
        state.lockedCall = false;
      }
    });
  }

  Future<void> take() async {
    final o = await mesh.takeOpen();
    if (o == null) return;
    if (o['radio'] == true) {
      if (o.length == 1) openRadio?.call();
      return;
    }
    final answer = o['answer'];
    final chat = o['chatId'];
    if (js.truthy(answer)) {
      if (chat is! String || !_chatId.hasMatch(chat) || answer is! String) {
        return;
      }
      _want = null;
      if (o['relay'] == true) {
        // A live internet offer always precedes the Android notification.
        // Never save this action for a future incoming call.
        final c = state.call;
        if (c == null ||
            c['relayOffer'] != true ||
            c.dir != 'in' ||
            c.status != 'ringing' ||
            c.peer != chat ||
            c.id != answer) {
          return;
        }
        await enterLocked();
        final active = state.call;
        if (active == null || active.peer != chat || active.id != answer ||
            active.dir != 'in' || active.status != 'ringing' ||
            active['relayOffer'] != true) {
          if (state.lockedCall && active == null) endLocked();
          return;
        }
        if (state.lockedCall) {
          _sawCall = true;
          final bridge = mesh;
          if (bridge is MeshBridge) {
            await WidgetsBinding.instance.endOfFrame;
            if (state.call?.id != answer || !state.lockedCall) return;
            await bridge.lockedFrameReady(answer);
          }
          if (state.call?.id == answer && state.call?.peer == chat) {
            js.fire(acceptCall());
          }
          return;
        }
        js.fire(acceptCall());
      } else {
        await enterLocked();
        _want = (peer: chat, id: answer, until: _now() + _answerWindow);
        _onState();
      }
    }
    go(chat);
  }

  void _onState() {
    final has = state.call != null;
    if (has != _hadCall) {
      _hadCall = has;
      if (state.lockedCall) {
        if (has) {
          _sawCall = true;
        } else if (_sawCall) {
          endLocked();
        }
      }
    }
    final c = state.call;
    final w = _want;
    if (w != null &&
        c != null &&
        c['relayOffer'] != true &&
        c.status == 'ringing' &&
        c.dir == 'in' &&
        c.peer == w.peer &&
        c.id == w.id &&
        _now() < w.until) {
      _want = null;
      js.fire(acceptCall());
    }
  }

  void start() {
    _hadCall = state.call != null;
    state.addListener(_onState);
    _onState();
    notifications?.onTap = go;
    js.fire(take());
    _off = mesh.on('open', (_) => js.fire(take()));
    _lifecycle = AppLifecycleListener(onResume: () => js.fire(take()));
  }

  void dispose() {
    state.removeListener(_onState);
    _stopTimers();
    _off?.call();
    _lifecycle?.dispose();
  }
}
