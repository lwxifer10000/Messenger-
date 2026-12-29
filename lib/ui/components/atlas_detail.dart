part of 'offline_atlas.dart';

AtlasIndex _index(Offset p) => (
  x: (p.dx * tileCount).floor() % tileCount,
  y: (p.dy * tileCount).floor().clamp(0, tileCount - 1),
);
final _stores = Expando<_Area>();
_Area? get _area {
  if (!api.state.ready || api.state.insecureStorage) return null;
  final db = api.core.dbOrNull;
  if (db == null) return null;
  return _stores[db] ??= _Area(db);
}

class _Area extends ChangeNotifier {
  _Area(this.db) {
    run(null, restore: true);
  }
  final Db db;
  bool busy = false;
  AtlasDownload? download;
  int loaded = 0, total = 0;
  bool cancelled = false;
  void cancel() {
    if (download == null) return;
    cancelled = true;
    download!.cancel();
    notifyListeners();
  }

  final areas = AtlasAreas();
  List<AtlasTile> get tiles => areas.tiles;
  void select(int slot) {
    if (busy) return;
    areas.select(slot);
    notifyListeners();
  }

  bool get allowed =>
      identical(api.core.dbOrNull, db) &&
      api.state.ready &&
      !api.state.insecureStorage &&
      !api.state.settings.maximum;
  Future<bool> run(AtlasIndex? index, {bool restore = false}) async {
    if (busy) return false;
    busy = true;
    cancelled = false;
    if (index != null) {
      download = AtlasDownload(() => allowed && !cancelled);
      loaded = 0;
      total = areaTiles(index).length;
    }
    if (!restore) notifyListeners();
    try {
      final dir = await getApplicationSupportDirectory();
      File bundle(int slot) => File('${dir.path}/${areas.filename(slot)}');
      if (restore) {
        for (var slot = 0; slot < AtlasAreas.capacity; slot++) {
          final file = bundle(slot);
          if (!await file.exists()) continue;
          try {
            if (await file.length() > maxAreaBytes + 128) {
              throw const FormatException();
            }
            areas.put(
              slot,
              await decodeArea(
                await db.openAtlas(await file.readAsBytes(), slot: slot),
              ),
            );
          } catch (_) {
            areas.put(slot, const []);
          }
        }
        if (areas.slots.isNotEmpty) areas.select(areas.slots.first);
        return true;
      }
      if (!identical(api.core.dbOrNull, db)) return false;
      final slot = index == null ? areas.selected : areas.destination(index);
      if (slot == null) return false;
      final file = bundle(slot);
      if (index == null) {
        if (await file.exists()) await file.delete();
        areas.removeSelected();
      } else {
        final bytes = await download!.fetch(
          index,
          progress: (done, count) {
            loaded = done;
            total = count;
            notifyListeners();
          },
        );
        final data = await decodeArea(bytes);
        if (cancelled || !allowed) return false;
        final temp = File('${file.path}.new');
        try {
          await temp.writeAsBytes(
            await db.sealAtlas(bytes, slot: slot),
            flush: true,
          );
          if (cancelled || !allowed) return false;
          download = null;
          await temp.rename(file.path);
        } finally {
          if (await temp.exists()) await temp.delete();
        }
        areas.put(slot, data);
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      download = null;
      busy = false;
      notifyListeners();
    }
  }
}

/// Managing downloaded data belongs in Settings. Opening any other atlas
/// only reads the local cache and never starts a download.
class AtlasSettings extends StatefulWidget {
  const AtlasSettings({super.key});
  @override
  State<AtlasSettings> createState() => _AtlasSettingsState();
}

class _AtlasSettingsState extends State<AtlasSettings> {
  AtlasCamera? manual;
  late AtlasCamera start;
  late Offset anchor;
  String? status;

  Future<void> change(_Area area, AtlasIndex? index) async {
    if (area.busy || area != _area) return;
    setState(() => status = null);
    final ok = await area.run(index);
    if (!mounted || area != _area) return;
    setState(() {
      if (ok) manual = null;
      status = area.cancelled
          ? null
          : !ok
          ? 'atlasProblem'
          : index == null
          ? 'atlasDeleted'
          : 'atlasSaved';
    });
  }

  @override
  Widget build(BuildContext context) {
    final area = _area;
    if (area == null) return panel(null);
    return ListenableBuilder(listenable: area, builder: (_, _) => panel(area));
  }

  Widget panel(_Area? area) {
    final c = context.rc;
    final saved = area?.areas.center(area.areas.selected);
    final camera =
        manual ??
        (saved == null
            ? AtlasCamera.fit([])
            : AtlasCamera(
                Offset((saved.x + .5) / tileCount, (saved.y + .5) / tileCount),
                15,
              ));
    final center = camera.center;
    final lat =
        360 / math.pi * math.atan(math.exp(math.pi * (1 - 2 * center.dy))) - 90;
    final lon = center.dx * 360 - 180;
    final busy = area?.busy == true;
    final index = _index(center);
    void move(AtlasCamera next) => setState(() {
      manual = next;
      status = null;
    });
    return RCard(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (area != null && !busy)
                Wrap(
                  spacing: 6,
                  children: [
                    for (final slot in area.areas.slots)
                      RBtn(
                        kind: RBtnKind.ghost,
                        icon: area.areas.selected == slot
                            ? LucideIcons.check
                            : LucideIcons.foldedMap,
                        text:
                            "${t('atlasZone')} ${slot + 1}${area.areas.center(slot) == null ? ' ⚠' : ''}",
                        onTap: () {
                          area.select(slot);
                          setState(() {
                            manual = null;
                            status = null;
                          });
                        },
                      ),
                  ],
                ),
              RHint(t('atlasAreaChoose')),
              const SizedBox(height: 12),
              FutureBuilder<OfflineAtlas>(
                future: chatAtlas,
                initialData: cachedChatAtlas,
                builder: (context, snapshot) {
                  if (snapshot.hasError) return RHint(t('atlasProblem'));
                  if (!snapshot.hasData) {
                    return const Center(
                      child: RSpin(child: Lucide(LucideIcons.refreshCw)),
                    );
                  }
                  return SizedBox(
                    height: 240,
                    child: LayoutBuilder(
                      builder: (_, constraints) {
                        final mid = constraints.biggest.center(Offset.zero);
                        return ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: GestureDetector(
                            key: const ValueKey('atlas-settings-map'),
                            behavior: HitTestBehavior.opaque,
                            onScaleStart: (e) {
                              start = camera;
                              anchor = e.localFocalPoint - mid;
                            },
                            onScaleUpdate: (e) => move(
                              start.move(
                                anchor,
                                e.localFocalPoint - mid,
                                math.log(math.max(.01, e.scale)) / math.ln2,
                              ),
                            ),
                            onTapUp: (e) => move(
                              camera.move(
                                e.localPosition - mid,
                                Offset.zero,
                                0,
                              ),
                            ),
                            child: CustomPaint(
                              painter: AtlasPainter(
                                snapshot.data!,
                                camera,
                                const [],
                                null,
                                null,
                                null,
                                c,
                              ),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Center(
                                    child: Transform.translate(
                                      offset: const Offset(0, -14),
                                      child: Lucide(
                                        locationPin,
                                        size: 30,
                                        color: c.actionText,
                                      ),
                                    ),
                                  ),
                                  Align(
                                    alignment: Alignment.bottomRight,
                                    child: Container(
                                      margin: const EdgeInsets.all(6),
                                      padding: const EdgeInsets.all(3),
                                      color: c.surface.withValues(alpha: .9),
                                      child: Text(
                                        'Natural Earth · © GeoNames',
                                        style: TextStyle(
                                          fontSize: 9,
                                          color: c.text,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}',
                      style: rs(context, RipploText.rowLabel),
                    ),
                  ),
                  for (final delta in [-1.0, 1.0])
                    RIconBtn(
                      label: t(delta > 0 ? 'atlasZoomIn' : 'atlasZoomOut'),
                      onTap: () =>
                          move(camera.move(Offset.zero, Offset.zero, delta)),
                      child: Text(
                        delta > 0 ? '+' : '−',
                        style: TextStyle(fontSize: 22, color: c.actionText),
                      ),
                    ),
                ],
              ),
              if (saved != null && manual != null)
                RBtn(
                  kind: RBtnKind.ghost,
                  icon: LucideIcons.foldedMap,
                  text: t('atlasShow'),
                  block: true,
                  onTap: () => setState(() => manual = null),
                ),
              if (status != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: RHint(
                    t(status!),
                    color: status == 'atlasProblem' ? c.warn : c.ok,
                  ),
                ),
              if (area != null && area.download != null && !area.cancelled) ...[
                RHint("${t('atlasDownload')} · ${area.loaded}/${area.total}"),
                RBtn(
                  text: t('cancel'),
                  kind: RBtnKind.ghost,
                  block: true,
                  onTap: area.cancel,
                ),
              ] else if (busy)
                const Center(child: RSpin(child: Lucide(LucideIcons.refreshCw)))
              else if (area != null && area.allowed) ...[
                RHint(t('atlasConsent')),
                const SizedBox(height: 12),
                if (area.areas.destination(index) == null)
                  RHint(t('atlasFull'), color: c.warn)
                else
                  RBtn(
                    text: t(
                      area.areas.slots.contains(area.areas.destination(index))
                          ? 'atlasRefresh'
                          : 'atlasDownload',
                    ),
                    icon: LucideIcons.download,
                    block: true,
                    onTap: () => change(area, index),
                  ),
              ] else
                RHint(t('atlasLocalOnly')),
              if (area != null && area.areas.slots.isNotEmpty && !busy) ...[
                const SizedBox(height: 8),
                RBtn(
                  text: "${t('atlasRemove')} · ${area.areas.selected + 1}",
                  icon: LucideIcons.bin,
                  kind: RBtnKind.danger,
                  block: true,
                  onTap: () => change(area, null),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

typedef _StreetLabel = ({String name, Offset at, int priority});

List<_StreetLabel> _drawArea(
  Canvas canvas,
  Rect viewport,
  AtlasCamera camera,
  List<AtlasTile> tiles,
  RipploColors c,
  Color water,
  Color land,
  Color river,
  AtlasViewAngle angle,
  Rect screenBounds,
) {
  final labels = <_StreetLabel>[];
  if (camera.zoom < 13) return labels;
  final span = camera.pixels / tileCount;
  final z = camera.zoom;
  final paint = Paint()
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final buildings = <({Path path, Path wall, double depth, Offset lift, Color color})>[];
  final mercator = math.pi * (1 - 2 * camera.center.dy);
  final pxPerMeter = camera.pixels * (math.exp(mercator) + math.exp(-mercator)) / 80150033.4;
  bool visible = false;
  for (final tile in tiles) {
    final origin =
        viewport.center +
        camera.offset(
          Offset(tile.index.x / tileCount, tile.index.y / tileCount),
        );
    final rect = origin & Size.square(span);
    if (!rect.overlaps(viewport)) continue;
    visible = true;
    canvas.save();
    canvas.clipRect(rect, doAntiAlias: false);
    canvas.drawColor(land, BlendMode.srcOver);
    for (final f in tile.features) {
      if (f.layer == 'building' && z < 14) continue;
      final box = Rect.fromLTRB(
        origin.dx + span * f.left,
        origin.dy + span * f.top,
        origin.dx + span * f.right,
        origin.dy + span * f.bottom,
      );
      if (!viewport.overlaps(box.inflate(3))) continue;
      if (f.name.isNotEmpty && labels.length < 400) {
        final priority = switch (f.layer) {
          'place' => 0,
          'transportation_name' => 1,
          'water_name' => 2,
          'poi' when z >= 15.5 => 3,
          'housenumber' when z >= 16.5 => 4,
          _ => -1,
        };
        if (priority >= 0) {
          final line = f.paths.first;
          var at = box.center;
          if (f.type == 2) {
            final i = (line.length ~/ 4) * 2;
            at = origin + Offset(line[i], line[i + 1]) * span;
            if (!viewport.contains(at)) at = box.intersect(viewport).center;
          }
          if (rect.contains(at) && viewport.contains(at)) {
            labels.add((name: f.name, at: at, priority: priority));
          }
        }
      }
      if (f.type == 1 || f.layer.endsWith('_name')) continue;
      final main = const {
        'motorway',
        'trunk',
        'primary',
        'secondary',
      }.contains(f.kind);
      final color = switch (f.layer) {
        'water' => water,
        'waterway' => river,
        'building' =>
          c.light ? const Color(0xffd5c6b8) : const Color(0xff49545f),
        'park' => c.light ? const Color(0xffadd99f) : const Color(0xff20503d),
        'landcover' || 'landuse' => switch (f.kind) {
          'grass' || 'wood' || 'forest' || 'park' || 'garden' || 'meadow' =>
            c.light ? const Color(0xffbddfb3) : const Color(0xff264b3e),
          'residential' || 'commercial' || 'industrial' =>
            c.light ? const Color(0xffedeae4) : const Color(0xff292f38),
          _ => Color.lerp(land, c.text, .06)!,
        },
        'transportation' || 'aeroway' =>
          main
              ? (c.light ? const Color(0xffecb869) : const Color(0xffc7985f))
              : c.light
              ? const Color(0xffffffff)
              : const Color(0xff738397),
        _ => null,
      };
      if (color == null) continue;
      final path = Path()..fillType = PathFillType.evenOdd;
      for (final line in f.paths) {
        path.moveTo(origin.dx + line[0] * span, origin.dy + line[1] * span);
        for (int i = 2; i < line.length; i += 2) {
          path.lineTo(
            origin.dx + line[i] * span,
            origin.dy + line[i + 1] * span,
          );
        }
        if (f.type == 3) path.close();
      }
      if (f.type == 2) {
        final width = main
            ? 6.0
            : const {'path', 'service', 'footway', 'cycleway', 'track'}.contains(f.kind)
            ? 1.5
            : 3.0;
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = (width * span / 1024).clamp(.65, 32.0);
      } else {
        paint.style = PaintingStyle.fill;
      }
      if (f.layer == 'transportation' && f.type == 2 && z >= 15) {
        final width = paint.strokeWidth;
        canvas.drawPath(path, paint
          ..strokeWidth = width + (main ? 2 : 1)
          ..color = c.text.withValues(alpha: .24));
        paint.strokeWidth = width;
      }
      canvas.drawPath(path, paint..color = color);
      if (angle.pitch > 0 && z >= 15 && f.layer == 'building' && f.type == 3 &&
          rect.contains(box.center) && buildings.length < 1600) {
        final base = screenBounds.center + angle.project(box.center - viewport.center);
        if (!screenBounds.inflate(96).contains(base)) continue;
        final rise = ((f.heightMeters ?? 9.0) * pxPerMeter * math.sin(angle.pitch))
            .clamp(0.0, 84.0).toDouble();
        final lift = angle.ground(Offset(0, -rise));
        final wall = Path();
        for (final ring in f.paths) {
          var prev = origin + Offset(ring[ring.length - 2], ring.last) * span;
          for (int k = 0; k < ring.length; k += 2) {
            final pt = origin + Offset(ring[k], ring[k+1]) * span;
            final edge = pt - prev;
            if (edge.dx * lift.dy - edge.dy * lift.dx > 0) {
              wall.addPolygon([prev, pt, pt + lift, prev + lift], true);
            }
            prev = pt;
          }
        }
        buildings.add((path: path, wall: wall, depth: base.dy,
            lift: lift, color: color));
      }
    }
    canvas.restore();
  }
  buildings.sort((a, b) => a.depth.compareTo(b.depth));
  for (final building in buildings) {
    final roof = building.path.shift(building.lift);
    canvas.drawPath(building.path.shift(Offset(-building.lift.dy * .32, 1)),
        paint..style = PaintingStyle.fill..color = const Color(0x33101a2a));
    canvas.drawPath(building.wall, paint..style = PaintingStyle.fill
      ..color = Color.lerp(building.color, const Color(0xff14253a), .46)!);
    canvas.drawPath(roof, paint..color = Color.lerp(building.color, c.text, .16)!);
    canvas.drawPath(roof, paint..style = PaintingStyle.stroke
      ..strokeWidth = .65
      ..color = c.text.withValues(alpha: .42));
  }
  if (visible) {
    final credit = TextPainter(
      text: TextSpan(
        text: 'OpenFreeMap · © OpenMapTiles · © OpenStreetMap',
        style: TextStyle(
          color: c.text,
          backgroundColor: c.surface,
          fontSize: 9,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(1, viewport.width - 12));
    canvas.save();
    final mid = screenBounds.center;
    canvas.translate(mid.dx, mid.dy);
    canvas.rotate(-angle.yaw);
    canvas.scale(1.0, 1 / math.cos(angle.pitch));
    canvas.translate(-mid.dx, -mid.dy);
    credit.paint(
      canvas,
      Offset(
        screenBounds.width - credit.width - 6,
        screenBounds.height - credit.height - 34,
      ),
    );
    canvas.restore();
    credit.dispose();
  }
  return labels..sort((a, b) => a.priority.compareTo(b.priority));
}
