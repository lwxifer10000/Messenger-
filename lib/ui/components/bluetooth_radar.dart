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

/// Approximate indoor log-distance model. Phones do not provide calibrated
/// one-metre power, so display broad limits and whole metres only.
class SignalRange {
  SignalRange({this.onExpire});
  final VoidCallback? onExpire;
  static const _maxAge = 4800;
  Timer? _expiry;
  final _samples = <int>[];
  int? _lastSample;
  int? get level {
    if (_samples.isEmpty) return null;
    final sorted = _samples.toList()..sort();
    final i = sorted.length ~/ 2;
    return ((sorted[i] + sorted[(sorted.length - 1) ~/ 2]) / 2).round();
  }

  double? get meters =>
      level == null ? null : math.pow(10, (-59 - level!) / 22).toDouble();

  void add(Object? sample, {int transitMs = 0}) {
    if (sample is Map && sample['age'] is int && sample['rssi'] is int) {
      final age = (sample['age'] as int) + transitMs;
      final rssi = sample['rssi'] as int;
      if (age >= 0 && age <= _maxAge && rssi >= -125 && rssi < 0) {
        // Do not count the same reading repeatedly after a missed callback.
        final serial = sample['sample'];
        if (serial is! int || serial != _lastSample) {
          _lastSample = serial is int ? serial : null;
          if (onExpire != null) {
            _expiry?.cancel();
            _expiry = Timer(Duration(milliseconds: _maxAge - age), () {
              _samples.clear();
              onExpire!();
            });
          }
          _samples.add(rssi);
          if (_samples.length > 5) _samples.removeAt(0);
        }
        return;
      }
    }
    clear();
  }

  void clear() {
    _expiry?.cancel();
    _lastSample = null;
    _samples.clear();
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
    _timer = Timer(const Duration(milliseconds: 1800), () => _poll(token));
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
            range!.label,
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
              onTap: () => setState(() => _selectedId = null),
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
        if (nodes.isNotEmpty) ...[
          const SizedBox(height: 16),
          RSection(t('btEstimate')),
          const SizedBox(height: 7),
          RCard(
            children: [
              for (final id in nodes)
                RRow(
                  onTap: () {
                    setState(() => _selectedId = peers[id]!.id);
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
