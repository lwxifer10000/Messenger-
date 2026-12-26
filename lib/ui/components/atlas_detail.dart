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
  bool exists = false;
  List<AtlasTile> tiles = const [];
  bool get allowed =>
      identical(api.core.dbOrNull, db) &&
      api.state.ready &&
      !api.state.insecureStorage &&
      !api.state.settings.maximum;
  Future<bool> run(AtlasIndex? index, {bool restore = false}) async {
    if (busy) return false;
    busy = true;
    if (!restore) notifyListeners();
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/atlas-v1.bin');
      if (restore) {
        exists = await file.exists();
        if (exists && await file.length() <= maxAreaBytes + 128) {
          tiles = await decodeArea(
            await db.openAtlas(await file.readAsBytes()),
          );
        }
      } else if (index == null) {
        if (await file.exists()) await file.delete();
        exists = false;
        tiles = const [];
      } else {
        final bytes = await AtlasDownload(() => allowed).fetch(index);
        final data = await decodeArea(bytes);
        if (!allowed) return false;
        final temp = File('${file.path}.new');
        try {
          await temp.writeAsBytes(await db.sealAtlas(bytes), flush: true);
          if (!allowed) return false;
          await temp.rename(file.path);
        } finally {
          if (await temp.exists()) await temp.delete();
        }
        tiles = data;
        exists = true;
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}

class AtlasDetailAction extends StatelessWidget {
  const AtlasDetailAction({super.key, required this.center, this.onZoom});
  final Offset center;
  final VoidCallback? onZoom;
  @override
  Widget build(BuildContext context) {
    final area = _area;
    if (area == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: area,
      builder: (context, _) {
        final index = _index(center);
        final saved = area.tiles.any((e) => e.index == index);
        if (!area.allowed && !area.exists) return const SizedBox.shrink();
        Future<void> act() async {
          final action = await showGeneralDialog<String>(
            context: context,
            barrierDismissible: false,
            barrierColor: const Color(0x00000000),
            transitionDuration: Duration.zero,
            pageBuilder: (ctx, _, _) => RSheet(
              label: t('atlasDetails'),
              onDismiss: () => Navigator.pop(ctx),
              children: [
                RSheetTitle(t('atlasDetails')),
                RSheetText(t('atlasConsent')),
                if (saved && onZoom != null)
                  RBtn(
                    text: t('atlasZoomIn'),
                    block: true,
                    onTap: () => Navigator.pop(ctx, 'zoom'),
                  ),
                if (area.allowed)
                  RBtn(
                    text: t('atlasDownload'),
                    block: true,
                    onTap: () => Navigator.pop(ctx, 'download'),
                  ),
                if (area.exists)
                  RBtn(
                    text: t('atlasRemove'),
                    block: true,
                    onTap: () => Navigator.pop(ctx, 'delete'),
                  ),
                RBtn(
                  text: t('cancel'),
                  block: true,
                  onTap: () => Navigator.pop(ctx),
                ),
              ],
            ),
          );
          if (!context.mounted || action == null || area != _area) return;
          if (action == 'zoom') {
            onZoom?.call();
            return;
          }
          final ok = await area.run(action == 'delete' ? null : index);
          if (!context.mounted) return;
          if (!ok) {
            toast(t('mapFailed'));
            return;
          }
          if (action == 'download') onZoom?.call();
        }

        return DecoratedBox(
          decoration: BoxDecoration(
            color: context.rc.surface,
            borderRadius: BorderRadius.circular(16),
          ),
          child: RIconBtn(
            label: t('atlasDetails'),
            icon: area.busy
                ? LucideIcons.refreshCw
                : saved
                ? LucideIcons.foldedMap
                : LucideIcons.download,
            spin: area.busy,
            onTap: area.busy ? null : act,
          ),
        );
      },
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
) {
  final labels = <_StreetLabel>[];
  if (camera.zoom < 13) return labels;
  final span = camera.pixels / tileCount;
  final z = camera.zoom;
  final paint = Paint()
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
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
          'poi' when z >= 16 => 3,
          'housenumber' when z >= 17 => 4,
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
            : f.kind == 'path' || f.kind == 'service'
            ? 1.5
            : 3.0;
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = (width * span / 1024).clamp(.65, 32.0);
      } else {
        paint.style = PaintingStyle.fill;
      }
      canvas.drawPath(path, paint..color = color);
    }
    canvas.restore();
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
    credit.paint(
      canvas,
      Offset(
        viewport.width - credit.width - 6,
        viewport.height - credit.height - 34,
      ),
    );
    credit.dispose();
  }
  return labels..sort((a, b) => a.priority.compareTo(b.priority));
}
