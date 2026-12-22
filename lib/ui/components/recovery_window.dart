import 'package:flutter/widgets.dart';

import '../../core/diagnostic_log.dart';
import '../../mesh/native_mesh_bridge.dart' show RecoveryPrivacy;

/// Each recovery screen owns one lease on the Android window. A previous
/// screen's last frame must not clear protection for a newer screen.
class RecoveryWindow {
  static final _owners = Map<RecoveryPrivacy, int>.identity();
  RecoveryPrivacy? _privacy;
  RecoveryPrivacy? get privacy => _privacy;

  Future<void> protect(RecoveryPrivacy device) async {
    if (_privacy != null) throw StateError('Recovery screen already open');
    _privacy = device;
    _owners[device] = (_owners[device] ?? 0) + 1;
    try {
      await device.secureRecovery(true);
    } catch (_) {
      release();
      rethrow;
    }
  }

  void release() {
    final device = _privacy;
    if (device == null) return;
    _privacy = null;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final count = _owners[device]!;
      if (count > 1) {
        _owners[device] = count - 1;
        return;
      }
      _owners.remove(device);
      try {
        await device.secureRecovery(false);
      } catch (error) {
        diagLog('recovery window release failed ${error.runtimeType}');
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }
}
