import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';
import '../../core/app_state.dart';
import '../../mesh/meshtastic.dart';
import '../../mesh/native_mesh_bridge.dart';
import '../../translations.dart';
import '../../util/js_compat.dart' as js;
import '../shared_widgets.dart';
import 'location_sheet.dart';
import 'offline_atlas.dart';
import 'radar.dart';
import 'radio_metrics.dart';

class RadioAtlas extends StatefulWidget {
  const RadioAtlas(this.mesh, {super.key, this.base});
  final Mesh mesh;
  final OfflineAtlas? base;
  @override
  State<RadioAtlas> createState() => _AtlasState();
}

class _AtlasState extends State<RadioAtlas> with WidgetsBindingObserver {
  final _request = GpsRequest();
  final scroll = ScrollController();
  final search = TextEditingController();
  late final Unsub off;
  AtlasRadio get device => widget.mesh as AtlasRadio;
  RadioSnapshot? radio;
  OfflineAtlas? atlas;
  LocalTrails? trails;
  ChatPoint? origin;
  int _originAt = 0;
  ValueNotifier<RadioSnapshot>? _feed;
  AtlasCamera camera = AtlasCamera.fit([]);
  Timer? cooldown;
  bool pending = false, loading = true, failed = false, refreshing = false;
  bool stats = false, locating = false, opening = false, missingMap = false;
  int? selected;
  int revision = 0, limit = 12;
  String query = '', error = '';
  late AtlasCamera start;
  late Offset anchor;
  BuildContext? compass;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    atlas = widget.base;
    if (atlas == null) unawaited(_load());
    off = widget.mesh.on('lora', (event) {
      if (!mounted) return;
      if (event['state'] != 'connected') {
        revision++;
        cooldown?.cancel();
        pending = false;
        _clearRadio();
      } else if (cooldown?.isActive != true) {
        cooldown = Timer(const Duration(milliseconds: 800), _refresh);
      }
    });
    unawaited(_refresh());
  }

  Future<void> _load() async {
    try {
      final map = await OfflineAtlas.load();
      if (mounted) setState(() => atlas = map);
    } catch (_) {
      if (mounted) setState(() => missingMap = true);
    }
  }

  void _clearRadio() {
    if (compass case final ctx?) {
      if (ctx.mounted && ModalRoute.of(ctx)?.isCurrent == true) {
        Navigator.pop(ctx);
      }
    }
    setState(() {
      radio = null;
      selected = null;
      loading = false;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _request.cancel();
      if (locating || origin != null) {
        setState(() {
          origin = null;
          locating = false;
        });
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    off();
    cooldown?.cancel();
    scroll.dispose();
    search.dispose();
    _request.cancel();
    super.dispose();
  }

  ChatPoint? point(MeshNode n) =>
      radio?.enabled == true ? ChatPoint.parse(n.geo) : null;
  bool stale(MeshNode n) =>
      n.fixAt <= 0 || n.fixAt > js.now() || js.now() - n.fixAt > 7200000;
  Offset project(ChatPoint p) => projectPoint(p.lat, p.lon);
  List<MapPin> get pins => [
    for (final n in radio?.nodes.values ?? const <MeshNode>[])
      if (point(n) case final p?)
        (
          id: n.id,
          name: n.name.isEmpty ? radioId(n.id) : n.name,
          point: project(p),
          stale: stale(n),
        ),
  ];
  void _fit() {
    camera = AtlasCamera.fit([
      for (final p in pins) p.point,
      if (origin != null) project(origin!),
      if (trails != null) ...trails!.lines.expand((l) => l),
    ]);
  }

  Future<void> _refresh() async {
    if (refreshing) {
      pending = true;
      return;
    }
    refreshing = true;
    final token = revision;
    try {
      final data = await device.radioAtlas();
      if (!mounted || token != revision) return;
      if (data?.session != radio?.session || data?.enabled != true) {
        _clearRadio();
      } else if (data != null) {
        _feed?.value = data;
      }
      setState(() {
        failed = false;
        loading = false;
        final first = radio == null || pins.isEmpty;
        radio = data;
        if (data == null) {
          selected = null;
          return;
        }
        if (!data.nodes.containsKey(selected) || (first && pins.isNotEmpty)) {
          final positioned = pins;
          selected =
              positioned.where((p) => p.id != data.self).firstOrNull?.id ??
              positioned.firstOrNull?.id ??
              data.nodes.keys.firstOrNull;
        }
        if (first && pins.isNotEmpty) _fit();
      });
    } catch (_) {
      if (mounted && token == revision) {
        failed = true;
        _clearRadio();
      }
    } finally {
      refreshing = false;
      if (mounted && pending) {
        pending = false;
        unawaited(_refresh());
      }
    }
  }

  Future<void> _gps() async {
    if (locating) return;
    setState(() {
      locating = true;
      error = '';
    });
    final fix = await _request.read();
    if (!mounted || fix == null) return;
    final result = fix.point;
    final reason = fix.error;
    setState(() {
      origin = result;
      _originAt = js.now();
      locating = false;
      if (result == null) {
        error = reason;
        return;
      }
      final n = radio?.nodes[selected];
      final pos = n == null ? null : point(n);
      camera = AtlasCamera.fit([
        project(result),
        if (pos != null) project(pos),
      ], maxZoom: 14);
    });
  }

  Future<void> _trail() async {
    if (opening) return;
    if (trails != null) {
      setState(() {
        trails = null;
        _fit();
      });
      return;
    }
    setState(() {
      opening = true;
      error = '';
    });
    try {
      final raw = await device.pickGeoJson();
      if (raw == null || !mounted) return;
      final data = await compute(LocalTrails.parse, raw);
      if (!mounted) return;
      setState(() {
        trails = data;
        camera = AtlasCamera.fit(
          data.lines.expand((l) => l).toList(),
          maxZoom: 16,
        );
      });
    } catch (_) {
      if (mounted) setState(() => error = 'atlasTrailError');
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  Future<void> _radar() async {
    final target = selected;
    final snapshot = radio;
    if (snapshot == null || target == null || !snapshot.enabled) return;
    final state = RipploState();
    final initial = radioId(target);
    final feed = _feed = ValueNotifier(snapshot);
    List<Msg> positions(RadioSnapshot current) => [
      for (final n in current.nodes.values)
        if (ChatPoint.parse(n.geo) != null)
          Msg(
            state.map({
              'id': radioId(n.id),
              'from': n.label,
              'ts': n.fixAt,
              'text': n.geo,
            }),
          ),
    ];
    final age = js.now() - _originAt;
    final start = age >= 0 && age < 15000 ? origin : null;
    try {
      await showGeneralDialog<void>(
        context: context,
        transitionDuration: Duration.zero,
        pageBuilder: (ctx, _, _) {
          compass = ctx;
          return ValueListenableBuilder<RadioSnapshot>(
            valueListenable: feed,
            builder: (_, current, _) => ChatRadar(
              positions(current),
              state,
              initial,
              () => Navigator.pop(ctx),
              radio: true,
              initialOrigin: start,
            ),
          );
        },
      );
    } finally {
      compass = null;
      _feed = null;
      feed.dispose();
      state.dispose();
    }
  }

  String _distanceTo(ChatPoint pos) {
    final v = direction(origin!, pos);
    final distance = v.meters < 1000
        ? '${v.meters.round()} m'
        : '${(v.meters / 1000).toStringAsFixed(2)} km';
    return v.meters <= (origin!.accuracy ?? 1)
        ? distance
        : '$distance · ${v.degrees.round() % 360}°';
  }

  void _select(MeshNode node) {
    FocusScope.of(context).unfocus();
    setState(() {
      selected = node.id;
      final p = point(node);
      if (p != null) camera = AtlasCamera(project(p), camera.zoom);
    });
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Widget _map(List<MapPin> marks) {
    if (missingMap) return RSheetText(t('atlasError'));
    final c = context.rc;
    return SizedBox(
      height: (MediaQuery.sizeOf(context).height * .38)
          .clamp(3 * kIconBtn + 16, 330.0)
          .toDouble(),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(kRadiusCard),
        child: LayoutBuilder(
          builder: (_, box) {
            final center = box.biggest.center(Offset.zero);
            Widget zoom(String name, double delta) => RIconBtn(
              label: t(delta > 0 ? 'atlasZoomIn' : 'atlasZoomOut'),
              onTap: () => setState(
                () => camera = camera.move(Offset.zero, Offset.zero, delta),
              ),
              child: Text(name, style: rs(context, RipploText.titleLarge)),
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                if (atlas != null)
                  GestureDetector(
                    key: const Key('atlasCanvas'),
                    behavior: HitTestBehavior.opaque,
                    onScaleStart: (d) {
                      start = camera;
                      anchor = d.localFocalPoint - center;
                    },
                    onScaleUpdate: (d) => setState(
                      () => camera = start.move(
                        anchor,
                        d.localFocalPoint - center,
                        math.log(math.max(.01, d.scale)) / math.ln2,
                      ),
                    ),
                    onTapUp: (d) {
                      double best = 24;
                      MapPin? hit;
                      for (final m in marks) {
                        final distance =
                            (center + camera.offset(m.point) - d.localPosition)
                                .distance;
                        if (distance < best) {
                          best = distance;
                          hit = m;
                        }
                      }
                      if (hit != null) setState(() => selected = hit!.id);
                    },
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: AtlasPainter(
                          atlas!,
                          camera,
                          marks,
                          selected,
                          origin == null ? null : project(origin!),
                          trails,
                          c,
                        ),
                      ),
                    ),
                  )
                else
                  const Center(
                    child: RSpin(child: Lucide(LucideIcons.refreshCw)),
                  ),
                Positioned(
                  left: 8,
                  top: 8,
                  child: AtlasDetailAction(
                    center: camera.center,
                    onZoom: () =>
                        setState(() => camera = AtlasCamera(camera.center, 16)),
                  ),
                ),
                Positioned(
                  right: 8,
                  top: 8,
                  child: DecoratedBox(
                    decoration: c.panel(floating: true),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        zoom('+', 1),
                        zoom('−', -1),
                        RIconBtn(
                          icon: locationPin,
                          label: t('atlasCenter'),
                          onTap: () => setState(_fit),
                        ),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  left: 8,
                  right: kIconBtn + 16,
                  top: 8,
                  child: IgnorePointer(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: c.bg.withValues(alpha: .8),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          child: Text(
                            'Natural Earth · © GeoNames',
                            style: rs(
                              context,
                              RipploText.sub,
                            ).copyWith(fontSize: 10),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _card(MeshNode n) {
    final p = point(n);
    final c = context.rc;
    final details = [
      if (n.id == radio?.self) t('radioSelf'),
      if (n.battery case final v?) v == 101 ? t('radioPower') : '$v%',
      if (n.voltage case final v?) '${v.toStringAsFixed(2)} V',
      if (n.altitude case final v?) '$v m',
    ];
    return RCard(
      pad: true,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RLabel(n.label),
            if (details.isNotEmpty)
              Text(
                details.join(' · '),
                style: rs(context, RipploText.sub, c.text2),
              ),
            if (!stats) ...[
              if (p == null)
                RSheetText(t('atlasNoPoint'))
              else ...[
                const SizedBox(height: 5),
                Text(
                  '${p.coordinates}  ·  ${radioDate(n.fixAt)}',
                  style: rs(context, RipploText.sub, c.text2),
                ),
                if (stale(n))
                  Text(
                    t('atlasOld'),
                    style: rs(context, RipploText.sub, c.warn),
                  ),
                if (origin != null)
                  Text(
                    _distanceTo(p),
                    style: rs(context, RipploText.rowLabel, c.accent),
                  ),
              ],
            ],
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final marks = pins;
    final list = radio?.nodes.values.toList() ?? [];
    final n = radio?.nodes[selected];
    final matches = list
        .where((v) => v.label.toLowerCase().contains(query))
        .toList();
    final tip = rs(context, RipploText.sub, c.text2);
    return SettingsStyle(
      child: Material(
        color: c.bg,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        t('atlasTitle'),
                        style: rs(
                          context,
                          RipploText.titleLarge.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    RIconBtn(
                      icon: LucideIcons.refreshCw,
                      label: t('refresh'),
                      onTap: _refresh,
                    ),
                    RIconBtn(
                      icon: LucideIcons.x,
                      label: t('close'),
                      onTap: () => Navigator.pop(context),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                RSeg<bool>(
                  options: [(false, t('atlasMap')), (true, t('atlasStats'))],
                  value: stats,
                  onChanged: (v) {
                    setState(() => stats = v);
                    if (scroll.hasClients) scroll.jumpTo(0);
                  },
                ),
                const SizedBox(height: 10),
                // Keep scale/pan gestures outside the list's vertical drag recognizer.
                SizedBox(
                  child: !stats && MediaQuery.viewInsetsOf(context).bottom == 0
                      ? Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _map(marks),
                        )
                      : null,
                ),
                Expanded(
                  child: ListView(
                    controller: scroll,
                    padding: EdgeInsets.only(
                      bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
                    ),
                    children: gapped(
                      [
                        if (failed)
                          RSheetText(t('atlasRadioError'))
                        else if (radio == null && !loading)
                          Row(
                            children: [
                              Lucide(
                                LucideIcons.radioTower,
                                size: 20,
                                color: SettingsStyle.tint(
                                  context,
                                  LucideIcons.radioTower,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(child: RHint(t('atlasConnect'))),
                            ],
                          )
                        else if (radio != null) ...[
                          Text(
                            t('atlasCount', {
                              'pins': marks.length,
                              'total': list.length,
                            }),
                            style: tip,
                          ),
                          if (!radio!.enabled && !stats)
                            RSheetText(t('atlasManual')),
                        ],
                        if (n != null) _card(n),
                        if (!stats) ...[
                          Row(
                            children: [
                              Expanded(
                                child: RBtn(
                                  text: t('atlasFix'),
                                  icon: locationPin,
                                  onTap: locating ? null : _gps,
                                ),
                              ),
                              if (n != null && radio?.enabled == true) ...[
                                const SizedBox(width: 8),
                                Expanded(
                                  child: RBtn(
                                    text: t('atlasRadar'),
                                    onTap: locating ? null : _radar,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (locating) RSheetText(t('gpsWaiting')),
                          if (error.isNotEmpty) RSheetText(t(error)),
                          if (origin?.accuracy != null)
                            Text(
                              t('gpsAccuracy', {'meters': origin?.accuracy}),
                              style: tip,
                            ),
                          RCard(
                            children: [
                              REntry(
                                LucideIcons.foldedMap,
                                t(
                                  trails == null
                                      ? 'atlasTrail'
                                      : 'atlasTrailHide',
                                ),
                                subtitle: RHint(t('atlasMapNote')),
                                opens: true,
                                onTap: opening ? null : _trail,
                              ),
                            ],
                          ),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Lucide(
                                LucideIcons.lock,
                                size: 16,
                                color: c.text2,
                              ),
                              const SizedBox(width: 8),
                              Expanded(child: Text(t('atlasHint'), style: tip)),
                            ],
                          ),
                        ] else if (n != null)
                          RadioMetrics(n),
                        if (list.isNotEmpty) ...[
                          RField(
                            controller: search,
                            hint: t('radioSearch'),
                            search: true,
                            label: t('radioSearch'),
                            onChanged: (v) => setState(() {
                              query = v.toLowerCase().trim();
                              limit = 12;
                            }),
                          ),
                          if (matches.isEmpty) RSheetText(t('noHeard')),
                          for (final node in matches.take(limit))
                            RListRow(
                              onTap: () => _select(node),
                              children: [
                                Lucide(
                                  node.id == selected
                                      ? LucideIcons.check
                                      : locationPin,
                                  color: node.id == selected
                                      ? c.accent
                                      : point(node) == null
                                      ? c.text2
                                      : stale(node)
                                      ? c.warn
                                      : c.ok,
                                  size: 20,
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      RListName(node.label),
                                      Text(
                                        point(node) == null
                                            ? t('atlasNoPoint')
                                            : origin == null
                                            ? radioDate(node.fixAt)
                                            : _distanceTo(point(node)!),
                                        style: tip,
                                      ),
                                    ],
                                  ),
                                ),
                                if (node.battery == 101)
                                  Semantics(
                                    label: t('radioPower'),
                                    child: Lucide(
                                      LucideIcons.batteryCharging,
                                      size: 20,
                                      color: c.ok,
                                    ),
                                  )
                                else if (node.battery != null)
                                  Text('${node.battery}%', style: tip),
                              ],
                            ),
                          if (matches.length > limit)
                            RBtn(
                              text: t('moreNodes'),
                              kind: RBtnKind.ghost,
                              onTap: () => setState(() => limit += 12),
                            ),
                        ],
                        if (!stats) ...[
                          Text(
                            '${t("atlasSource")} · Natural Earth · GeoNames.org (CC BY 4.0)\nhttps://creativecommons.org/licenses/by/4.0/',
                            style: tip,
                          ),
                        ],
                      ],
                      10,
                      vertical: true,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
