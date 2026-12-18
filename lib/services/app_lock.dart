import 'dart:async';

import 'package:flutter/widgets.dart';

import '../data/attachment_file_cache.dart';

import '../core/app_state.dart';
import '../translations.dart';
import '../mesh/native_mesh_bridge.dart';
import '../util/js_compat.dart' as js;

const _away = 30000;

class AppLock extends ChangeNotifier {
  AppLock({
    required this.mesh,
    required this.state,
    required this.saveSettings,
    int Function()? now,
  }) : _now = now ?? (() => js.now());

  final Mesh mesh;
  final RipploState state;
  final Future<void> Function(Map<String, Object?> patch) saveSettings;
  final int Function() _now;
  bool _locked = false;
  bool _busy = false;
  int _profile = 0;
  int _hiddenAt = 0;
  Timer? _lockTimer;
  AppLifecycleListener? _lifecycle;

  bool get locked => _locked;
  bool get busy => _busy;
  bool get showLock => _locked && !state.lockedCall;
  bool get showContent => !state.lockedCall;

  void _set({bool? locked, bool? busy}) {
    if (locked == true && !_locked) js.fire(revokePlayback());
    _locked = locked ?? _locked;
    _busy = busy ?? _busy;
    notifyListeners();
  }

  Future<void> unlock() async {
    if (_busy) return;
    final profile = _profile;
    _set(busy: true);
    try {
      if (await mesh.authenticate(t('unlockReason')) && profile == _profile) {
        _set(locked: false);
      }
    } catch (_) {
    } finally {
      if (profile == _profile) _set(busy: false);
    }
  }

  Future<bool> setAppLock(bool on) async {
    final profile = _profile;
    if (_busy ||
        !await mesh.authenticate(t('unlockReason')) ||
        profile != _profile) {
      return false;
    }
    await saveSettings({'appLock': on});
    await mesh.setSecure(on);
    return true;
  }

  void away() {
    if (_locked || _busy || _hiddenAt != 0) return;
    _hiddenAt = _now();
    if (state.settings.appLock) {
      _lockTimer = Timer(const Duration(milliseconds: _away), () {
        if (_hiddenAt != 0 && state.settings.appLock) _set(locked: true);
      });
    }
  }

  void back() {
    _lockTimer?.cancel();
    final elapsed = _now() - _hiddenAt;
    final long = _hiddenAt != 0 && (elapsed < 0 || elapsed >= _away);
    _hiddenAt = 0;
    if (long && state.settings.appLock) {
      _set(locked: true);
      js.fire(unlock());
    }
  }

  // Keep the new history covered while loading its own privacy settings.
  // Never reuse a previous profile's delayed biometric result.
  Future<void> restoreProfile(Future<void> Function() reload) async {
    _lockTimer?.cancel();
    final profile = ++_profile;
    _hiddenAt = 0;
    state.ready = false;
    _set(locked: true, busy: true);
    try {
      await reload();
    } catch (_) {
      if (_profile == profile) {
        state.ready = false;
        _set(locked: true, busy: false);
      }
      rethrow;
    }
    if (_profile != profile) return;
    _applyProfile();
  }

  void _applyProfile() {
    final enabled = state.settings.appLock;
    _set(locked: enabled, busy: false);
    js.fire(mesh.setSecure(enabled));
    if (enabled) js.fire(unlock());
  }

  void start() {
    _applyProfile();
    _lifecycle ??= AppLifecycleListener(
      onStateChange: (s) {
        if (s == AppLifecycleState.resumed) {
          back();
        } else if (s != AppLifecycleState.inactive) {
          away();
        }
      },
    );
  }

  @override
  void dispose() {
    _profile++;
    _lockTimer?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }
}
