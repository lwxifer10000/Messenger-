import 'dart:async';

import 'package:flutter/widgets.dart';

import '../mesh/native_mesh_bridge.dart';

/// Only the Android service entry point uses this check. Permission strings
/// alone cannot identify a service-created engine or an authenticated profile.
Future<bool> authorizeInbox(Mesh bridge) async {
  if (!bridge.isNative) return false;
  for (var attempt = 0; attempt < 3; attempt++) {
    try {
      final result = await bridge.checkPermissions().timeout(
        const Duration(seconds: 5),
      );
      final status = result['inboxResume'];
      if (status != null || attempt == 2) return status == 'authorized';
    } catch (_) {}
    if (attempt < 2) {
      await Future<void>.delayed(Duration(seconds: attempt + 1));
    }
  }
  return false;
}

/// Defer window-specific work without polling or starting another isolate.
Future<void> waitForInboxWindow() async {
  if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
    return;
  }
  final resumed = Completer<void>();
  final listener = AppLifecycleListener(
    onResume: () {
      if (!resumed.isCompleted) resumed.complete();
    },
  );
  try {
    await resumed.future;
  } finally {
    listener.dispose();
  }
}
