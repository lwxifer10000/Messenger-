import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import 'friend_dial.dart';
import 'location_sensors.dart';

typedef NearbyPeer = ({String id, String name, String? avatar, bool linked});

/// Only use locally validated, visible Messenger cards. Native code checks
/// for a current BLE/L2CAP link again because another medium may be primary.
Map<String, NearbyPeer> visibleBluetoothPeers(RipploState state) {
  final peers = <String, NearbyPeer>{};
  for (final n in state.neighbors) {
    final card = n['card'];
    if (n.bridge || n['unsupported'] == true || card is! Map) continue;
    final id = card['id'];
    if (id is! String || id.isEmpty || state.profile?.ripploId == id) continue;
    final contact = state.contact(id);
    if (contact?.conflict == true || contact?.request != null) continue;
    final name = contact?.name ?? card['name'];
    if (name is! String || name.trim().isEmpty) continue;
    final links = n['links'];
    bool ble(Object? medium) => medium == 'ble' || medium == 'l2cap';
    peers[n.node] = (
      id: id,
      name: name,
      avatar: contact?.avatar,
      linked:
          ble(n.medium) ||
          (links is List && links.any((l) => l is Map && ble(l['medium']))),
    );
  }
  return peers;
}

/// Indoor log-distance estimate. A calibration belongs to one active
/// peer and lasts only until that peer's measurements are cleared.
class SignalRange {
  SignalRange({this.onExpire, int Function()? nowMs})
    : _now = nowMs ?? _elapsed;
  final VoidCallback? onExpire;
  static const _maxAge = 4800;
  static const calibrationSize = 5;
  static final _clock = Stopwatch()..start();
  static int _elapsed() => _clock.elapsedMilliseconds;
  final int Function() _now;
  Timer? _expiry;
  final _samples = <({int db, int time})>[];
  final _calibration = <int>[];
  int? _lastSample, _started, _reference;
  bool _unstable = false;
  bool get unstable => _unstable;
  bool get calibrating => _started != null;
  bool get calibrated => _reference != null;
  int get progress => _calibration.length;

  int? get level {
    if (_samples.isEmpty) return null;
    final n = _samples.length;
    final latest = _samples.last.db;
    if (n == 1) return latest;
    final previous = _samples[n - 2].db;
    // Do not average a large isolated jump into the initial estimate.
    if (n == 2 && (latest - previous).abs() > 6) return previous;
    final sorted = _samples.map((s) => s.db).toList()..sort();
    final median = ((sorted[n ~/ 2] + sorted[(n - 1) ~/ 2]) / 2).round();
    // Two consistent readings after a clear step indicate movement.
    if ((latest - previous).abs() <= 4 && (latest - median).abs() >= 6) {
      return ((latest + previous) / 2).round();
    }
    return median;
  }

  double? get meters {
    final db = level;
    return db == null || calibrating
        ? null
        : math.pow(10, ((_reference ?? -59) - db) / 22).toDouble();
  }

  void beginCalibration() {
    if (level == null) return;
    resetCalibration();
    _started = _now();
  }

  void resetCalibration() {
    _started = _reference = null;
    _unstable = false;
    _calibration.clear();
  }

  void _collect(int db, int time) {
    final start = _started;
    if (start == null || time < start) return;
    _calibration.add(db);
    if (_calibration.length < calibrationSize) return;
    _calibration.sort();
    final median = _calibration[calibrationSize ~/ 2];
    // Tolerate one outlier. Do not fit a distance model to a moving
    // pair of devices, a very faint signal or an implausibly strong one.
    final stable = _calibration.where((v) => (v - median).abs() <= 4).length;
    _unstable = stable < 4 || median < -90 || median > -25;
    if (!_unstable) _reference = median;
    _started = null;
    _calibration.clear();
  }

  void add(Object? sample, {int transitMs = 0}) {
    if (sample is! Map || sample['age'] is! int || sample['rssi'] is! int) {
      clear();
      return;
    }
    final age = (sample['age'] as int) + transitMs;
    final db = sample['rssi'] as int;
    if (age < 0 || age >= _maxAge || db < -125 || db >= 0) {
      clear();
      return;
    }
    final serial = sample['sample'];
    if (serial is int && serial == _lastSample) return;
    _lastSample = serial is int ? serial : null;
    final now = _now();
    _samples.removeWhere((s) => now - s.time >= _maxAge);
    _samples.add((db: db, time: now - age));
    if (_samples.length > 5) _samples.removeAt(0);
    _collect(db, now - age);
    if (onExpire != null) {
      _expiry?.cancel();
      _expiry = Timer(Duration(milliseconds: _maxAge - age), () {
        clear();
        onExpire!();
      });
    }
  }

  void clear() {
    _expiry?.cancel();
    _lastSample = null;
    _samples.clear();
    resetCalibration();
  }

  String get label {
    final m = meters;
    if (m == null) return '—';
    if (m < 1) return t('btClose');
    if (m > 30) return t('btFar');
    return t('friendDistance', {'distance': '${m.round()} m'});
  }
}

class BluetoothRadar extends StatefulWidget {
  const BluetoothRadar({
    super.key,
    required this.state,
    required this.radar,
    required this.active,
    required this.showCompass,
  });
  final RipploState state;
  final bool radar, active;
  final VoidCallback showCompass;
  @override
  State<BluetoothRadar> createState() => _BluetoothRadarState();
}

class _BluetoothRadarState extends State<BluetoothRadar>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('messenger/proximity');
  final _heading = LocalCompass();
  final _ranges = <String, SignalRange>{};
  final _identities = <String, String>{};
  Timer? _timer;
  // Node IDs can change on reconnect. An explicit selection belongs to
  // a person; never silently replace them with a different nearby user.
  // The widget is keyed by profile. Keep the choice in memory only for
  // this open panel, including a brief app lock, never the sensor data.
  String? _selectedId, _error;
  bool _requested = false, _running = false;
  int _revision = 0, _polls = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sync();
  }

  // Hidden/paused can both happen before Flutter renders another frame.
  // Stop directly here rather than waiting for the parent to rebuild.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (_running) setState(_stop);
    } else if (state == AppLifecycleState.resumed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _sync();
      });
    }
  }

  @override
  void didUpdateWidget(BluetoothRadar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final run =
        widget.active &&
        (lifecycle == null ||
            lifecycle == AppLifecycleState.resumed ||
            (lifecycle == AppLifecycleState.inactive && _running));
    if (run == _running) return;
    if (!run) {
      _stop();
      return;
    }
    _running = true;
    _heading.start();
    unawaited(_poll(++_revision));
  }

  void _stop() {
    _running = false;
    _revision++;
    _timer?.cancel();
    _heading.stop();
    _clearMeasurements();
    _polls = 0;
    _error = null;
    _stopSampling();
  }

  void _clearMeasurements() {
    for (final range in _ranges.values) {
      range.clear();
    }
    _ranges.clear();
    _identities.clear();
  }

  void _stopSampling() {
    if (!_requested) return;
    _requested = false;
    unawaited(_channel.invokeMethod<void>('stop').catchError((Object _) {}));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    _heading.dispose();
    super.dispose();
  }

  Future<void> _poll(int token) async {
    final peers = visibleBluetoothPeers(widget.state);
    Map<Object?, Object?> data = const {};
    String? error;
    if (peers.isEmpty) {
      _stopSampling();
      _clearMeasurements();
      _error = null;
      _polls = 0;
      if (mounted) setState(() {});
      _timer = Timer(const Duration(milliseconds: 1800), () => _poll(token));
      return;
    }
    _requested = true;
    // Own the timeout so leaving this page also cancels the retry.
    _timer = Timer(const Duration(seconds: 3), () {
      if (!mounted || token != _revision || !_running) return;
      final next = ++_revision;
      _stopSampling();
      setState(() {
        _clearMeasurements();
        _error = 'btUnavailable';
      });
      _timer = Timer(const Duration(milliseconds: 1800), () => _poll(next));
    });
    final elapsed = Stopwatch()..start();
    try {
      data =
          await _channel.invokeMapMethod<Object?, Object?>('sample', {
            'nodes': [
              for (final e in peers.entries)
                if (e.value.id == _selectedId) e.key,
              for (final e in peers.entries)
                if (e.value.id != _selectedId) e.key,
            ],
          }) ??
          const {};
    } on PlatformException catch (e) {
      error = e.code == 'permission' ? 'btPermission' : 'btUnavailable';
    } on MissingPluginException {
      error = 'btUnavailable';
    }
    if (!mounted || token != _revision || !_running) return;
    _timer?.cancel();
    setState(() {
      _error = error;
      _polls++;
      final current = visibleBluetoothPeers(widget.state);
      bool eligible(String node) =>
          data.containsKey(node) &&
          peers.containsKey(node) &&
          peers[node]!.id == current[node]?.id;
      _ranges.removeWhere((node, range) {
        if (eligible(node) && _identities[node] == peers[node]!.id) {
          return false;
        }
        range.clear();
        return true;
      });
      _identities.clear();
      for (final entry in peers.entries) {
        if (!eligible(entry.key)) continue;
        _identities[entry.key] = entry.value.id;
        final range = _ranges[entry.key] ??= SignalRange(
          onExpire: () {
            if (mounted && widget.active) setState(() {});
          },
        );
        range.add(data[entry.key], transitMs: elapsed.elapsedMilliseconds);
      }
    });
    // Allow the native client at least one second between RSSI requests.
    _timer = Timer(const Duration(milliseconds: 1100), () => _poll(token));
  }

  void _select(String? id) {
    if (id == _selectedId) return;
    for (final range in _ranges.values) {
      if (range.calibrating) range.resetCalibration();
    }
    setState(() => _selectedId = id);
  }

  Widget _calibration(SignalRange range) {
    final c = context.rc;
    final active = range.calibrating;
    final done = range.calibrated;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      decoration: BoxDecoration(
        color: c.action.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(18),
        border: c.outline,
      ),
      child: Column(
        children: [
          Text(
            active
                ? t('btSampling', {
                    'count': range.progress,
                    'total': SignalRange.calibrationSize,
                  })
                : t(
                    done
                        ? 'btCalibrated'
                        : range.unstable
                        ? 'btUnstable'
                        : 'btPosition',
                  ),
            textAlign: TextAlign.center,
            style: rs(
              context,
              RipploText.bodySmall,
              range.unstable ? c.warn : c.text,
            ),
          ),
          const SizedBox(height: 6),
          if (active) ...[
            Row(
              children: [
                for (var i = 0; i < SignalRange.calibrationSize; i++)
                  Expanded(
                    child: Container(
                      height: 4,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: i < range.progress ? c.action : c.surface2,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
          ],
          RBtn(
            sm: true,
            kind: active || done ? RBtnKind.ghost : RBtnKind.primary,
            text: t(
              active
                  ? 'cancel'
                  : done
                  ? 'btReset'
                  : 'btCalibrate',
            ),
            onTap: () => setState(
              active || done ? range.resetCalibration : range.beginCalibration,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final peers = visibleBluetoothPeers(widget.state);
    final nodes =
        _ranges.keys
            .where(
              (node) =>
                  peers[node] != null && _identities[node] == peers[node]!.id,
            )
            .toList()
          ..sort(
            (a, b) => (_ranges[b]!.level ?? -130).compareTo(
              _ranges[a]!.level ?? -130,
            ),
          );
    final node = _selectedId == null
        ? nodes.firstOrNull
        : nodes.where((n) => peers[n]!.id == _selectedId).firstOrNull;
    final who = peers[node];
    final range = _ranges[node];
    final selected = _running && _selectedId != null;
    final lost =
        selected &&
        range?.level == null &&
        _error == null &&
        !(_polls == 0 && peers.isNotEmpty);
    final missing =
        _error ??
        (lost
            ? 'btLost'
            : _polls < 3 && peers.isNotEmpty
            ? 'btReading'
            : who == null
            ? 'btEmpty'
            : 'btUnavailable');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FriendDial(
          radar: widget.radar,
          heading: _heading,
          active: widget.active,
          magnetic: true,
          proximity: range?.meters,
          pins: const [],
          selected: null,
          onPin: (_) {},
          me: widget.state.profile?.name ?? '',
          myPhoto: widget.state.profile?.avatar,
          uncertainty: 0,
        ),
        const SizedBox(height: 14),
        if (range?.level != null) ...[
          Text(
            range!.calibrating ? t('btCalibrating') : range.label,
            textAlign: TextAlign.center,
            style: rs(
              context,
              RipploText.headlineMedium,
            ).copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 3),
          Text(
            '${who!.name} · ${range.level} dBm',
            textAlign: TextAlign.center,
            style: rs(context, RipploText.bodyMedium),
          ),
        ] else
          Text(
            t(missing),
            textAlign: TextAlign.center,
            style: rs(context, RipploText.bodyMedium),
          ),
        if (selected) ...[
          const SizedBox(height: 8),
          Center(
            child: RBtn(
              kind: RBtnKind.ghost,
              sm: true,
              text: t('btAuto'),
              onTap: () => _select(null),
            ),
          ),
        ],
        const SizedBox(height: 6),
        if (widget.radar)
          Text(
            t('btHint'),
            textAlign: TextAlign.center,
            style: rs(context, RipploText.sub, c.text2),
          )
        else
          ValueListenableBuilder<double?>(
            valueListenable: _heading,
            builder: (_, v, _) => Text(
              v == null
                  ? t('northFixed')
                  : '${v.round() % 360}° · ${t("btNorth")}',
              textAlign: TextAlign.center,
              style: rs(context, RipploText.sub, c.text2),
            ),
          ),
        if (selected && range != null && range.level != null) ...[
          const SizedBox(height: 10),
          _calibration(range),
        ],
        if (nodes.isNotEmpty) ...[
          const SizedBox(height: 16),
          RSection(t('btEstimate')),
          const SizedBox(height: 7),
          RCard(
            children: [
              for (final id in nodes)
                RRow(
                  onTap: () {
                    _select(peers[id]!.id);
                    if (widget.radar) widget.showCompass();
                  },
                  children: [
                    Avatar(
                      name: peers[id]!.name,
                      photo: peers[id]!.avatar,
                      size: 39,
                    ),
                    Expanded(
                      child: Text(
                        peers[id]!.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: rs(context, RipploText.rowLabel),
                      ),
                    ),
                    Flexible(
                      child: Text(
                        _ranges[id]!.label,
                        style: rs(
                          context,
                          RipploText.bodySmall,
                          id == node ? c.actionText : c.text2,
                        ),
                      ),
                    ),
                    Lucide(
                      id == node ? LucideIcons.check : LucideIcons.bluetooth,
                      size: 18,
                      color: id == node ? c.actionText : c.text2,
                    ),
                  ],
                ),
            ],
          ),
        ],
      ],
    );
  }
}
