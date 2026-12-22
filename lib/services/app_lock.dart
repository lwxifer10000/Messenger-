import 'dart:async';
import '../core/alternate_chat.dart';
import '../core/diagnostic_log.dart';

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
  int? _hiddenAt;
  bool needsScreenLock = false;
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

  Future<bool> _authenticate(int profile) async {
    needsScreenLock = false;
    if (mesh.isNative) {
      final methods = await mesh.authAvailable();
      if (profile != _profile) return false;
      if (!methods.biometric && !methods.deviceCredential) {
        needsScreenLock = true;
        return false;
      }
    }
    if (_hiddenAt != null || profile != _profile) return false;
    final ok = await mesh.authenticate(t('unlockReason'));
    return ok && profile == _profile && _hiddenAt == null;
  }

  Future<void> unlock() async {
    if (_busy || _hiddenAt != null) return;
    final profile = _profile;
    _set(busy: true);
    try {
      if (await _authenticate(profile) &&
          profile == _profile &&
          _hiddenAt == null) {
        // Notification cleanup must not lock the owner out on an Android error.
        unawaited(
          AlternateChat.stopBackground().catchError((Object error) {
            diagLog('secondary stop ${error.runtimeType}');
          }),
        );
        if (profile != _profile || _hiddenAt != null) return;
        _set(locked: false);
      }
    } catch (_) {
      // Android may be unavailable while the Activity is being recreated.
    } finally {
      if (profile == _profile) _set(busy: false);
    }
  }

  Future<bool> setAppLock(bool on) async {
    if (_busy || _locked || _hiddenAt != null) return false;
    final profile = _profile;
    _set(busy: true);
    try {
      if (!await _authenticate(profile) ||
          profile != _profile ||
          _locked ||
          _hiddenAt != null) {
        return false;
      }
      await saveSettings({'appLock': on});
      if (profile != _profile) return false;
      await mesh.setSecure(on);
      return profile == _profile;
    } catch (_) {
      return false;
    } finally {
      if (profile == _profile) _set(busy: false);
    }
  }

  void away() {
    if (_hiddenAt != null) return;
    _hiddenAt = _now();
    if (!_locked && state.settings.appLock) {
      if (state.settings.lockNow) {
        _set(locked: true);
        return;
      }
      _lockTimer = Timer(const Duration(milliseconds: _away), () {
        if (_hiddenAt != null && state.settings.appLock) _set(locked: true);
      });
    }
  }

  void back() {
    _lockTimer?.cancel();
    final hiddenAt = _hiddenAt;
    if (hiddenAt == null) return;
    final elapsed = _now() - hiddenAt;
    final long = state.settings.lockNow || elapsed < 0 || elapsed >= _away;
    _hiddenAt = null;
    if (long && state.settings.appLock) {
      _set(locked: true);
      // A primary biometric prompt would replace the locked call overlay.
      if (!AlternateChat.holdingCall) js.fire(unlock());
    }
  }

  // Keep the new history covered while loading its own privacy settings.
  // Never reuse a previous profile's delayed biometric result.
  Future<void> restoreProfile(Future<void> Function() reload) async {
    _lockTimer?.cancel();
    final profile = ++_profile;
    _hiddenAt = null;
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
    needsScreenLock = false;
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
