import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/app_state.dart';
import '../util/js_compat.dart' as js;
import '../util/refresh_slot_schedule.dart';

class Scheduler {
  Scheduler({required this.state, required this.refreshPeople});

  final RipploState state;
  final Future<void> Function() refreshPeople;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;

  void start() {
    _lifecycle ??= AppLifecycleListener(onResume: _schedule);
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    tick();
    if (_lifecycle == null) return;
    _timer = Timer(
      nextRefreshCheck(state.profile?.tag, state.peopleRefreshedAt, js.now()),
      _schedule,
    );
  }

  void tick() {
    final p = state.profile;
    if (p == null || state.peopleRefreshing) return;
    if (isDue(p.tag, state.peopleRefreshedAt)) js.fire(refreshPeople());
  }

  void dispose() {
    _timer?.cancel();
    _lifecycle?.dispose();
    _lifecycle = null;
  }
}
