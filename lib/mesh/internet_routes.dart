enum InternetPath { unknown, none, wifi, mobile, vpn, other }

/// Connectivity state for SimpleX and the local radio-only override.
class InternetRoutes {
  InternetRoutes({required this.changed});
  final void Function() changed;
  bool _closed = false;
  int _generation = -1;
  int get generation => _generation;
  bool _validated = true;
  bool get validated => _validated;
  InternetPath _path = InternetPath.unknown;
  InternetPath get path => _path;
  bool _radioOnly = false;
  bool get radioOnly => _radioOnly;

  // Android can replace one Wi-Fi network with another of the same kind.
  // Never reuse sockets, presence or receipts across these generations.
  void networkChanged(Map<String, Object?> event) {
    final g = event['generation'], kind = event['kind'];
    if (_closed || g is! int || g <= _generation) return;
    final path = InternetPath.values.where((k) => k.name == kind).firstOrNull;
    if (path == null) return;
    _generation = g;
    _validated = event['validated'] != false || path == InternetPath.unknown;
    _path = path;
    changed();
  }

  void restrictToRadio(bool enabled) {
    if (_closed || _radioOnly == enabled) return;
    _radioOnly = enabled;
    changed();
  }

  void close() {
    _closed = true;
  }
}
