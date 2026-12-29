import 'dart:typed_data';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../shared_widgets.dart';
import '../../translations.dart';
import 'location_sheet.dart';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../../core/app_instances.dart' as api;
import '../../data/app_database.dart';
import '../../services/atlas_tiles.dart';
part 'atlas_detail.dart';

/// Unit Web Mercator world. The short horizontal offset also handles the dateline.
Offset projectPoint(double lat, double lon) {
  final phi = lat.clamp(-85.05112878, 85.05112878) * math.pi / 180;
  return Offset(
    (lon + 180) / 360,
    (1 - math.log(math.tan(math.pi / 4 + phi / 2)) / math.pi) / 2,
  );
}

double _wrap(double x) => x - x.roundToDouble();

/// Split a path projected into one world at the camera's wrap boundary.
/// Adjacent points always follow the shorter longitudinal arc.
Iterable<List<Offset>> atlasPathParts(
  List<Offset> points,
  double width,
  double centerX,
) sync* {
  if (points.length < 2) return;
  var part = <Offset>[points.first];
  for (final next in points.skip(1)) {
    final last = part.last;
    final dx = next.dx - last.dx;
    if (dx.abs() > width / 2) {
      final shift = dx.sign * width;
      final edge = centerX - shift / 2;
      final span = dx - shift;
      final t = span == 0 ? 0.0 : ((edge - last.dx) / span).clamp(0.0, 1.0);
      final y = last.dy + (next.dy - last.dy) * t;
      part.add(Offset(edge, y));
      yield part;
      part = [Offset(edge + shift, y)];
    }
    part.add(next);
  }
  yield part;
}

class AtlasCamera {
  const AtlasCamera(this.center, this.zoom);
  final Offset center;
  final double zoom;
  @override
  bool operator ==(Object other) =>
      other is AtlasCamera && other.center == center && other.zoom == zoom;
  @override
  int get hashCode => Object.hash(center, zoom);
  double get pixels => 256 * math.pow(2.0, zoom).toDouble();
  Offset offset(Offset point) =>
      Offset(_wrap(point.dx - center.dx), point.dy - center.dy) * pixels;
  AtlasCamera move(Offset start, Offset end, double delta) {
    final level = (zoom + delta).clamp(-0.5, 20.0);
    final next =
        center + start / pixels - end / (256 * math.pow(2, level).toDouble());
    return AtlasCamera(Offset(next.dx % 1, next.dy.clamp(0, 1)), level);
  }

  static AtlasCamera fit(List<Offset> points, {double maxZoom = 12}) {
    if (points.isEmpty) return AtlasCamera(projectPoint(45.9, 24.95), 5.35);
    final anchor = points.first.dx;
    var left = anchor, right = anchor, top = points.first.dy, bottom = top;
    for (final p in points) {
      final x = anchor + _wrap(p.dx - anchor);
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, p.dy);
      bottom = math.max(bottom, p.dy);
    }
    final extent = math.max(.0000001, math.max(right - left, bottom - top));
    return AtlasCamera(
      Offset(((left + right) / 2) % 1, (top + bottom) / 2),
      (math.log(184 / (256 * extent)) / math.ln2).clamp(-0.5, maxZoom),
    );
  }
}

class _Feature {
  _Feature(this.kind, this.points) {
    double x = points[0], y = points[1], u = x, v = y;
    for (int i = 2; i < points.length; i += 2) {
      x = math.min(x, points[i]);
      u = math.max(u, points[i]);
      y = math.min(y, points[i + 1]);
      v = math.max(v, points[i + 1]);
    }
    bounds = Rect.fromLTRB(x, y, u, v);
  }
  final int kind;
  final Float32List points;
  late final Rect bounds;
}

typedef _Place = ({Offset point, int zoom, String name});

class OfflineAtlas {
  final _shapes = <_Feature>[];
  final _places = <_Place>[];
  // A nearby settlement is a landmark, not a street address.
  String? nearbyName(ChatPoint point) {
    if (point.lat.abs() > 85) return null;
    final origin = projectPoint(point.lat, point.lon);
    final radius = 5000 / (40075016.69 * math.cos(point.lat * math.pi / 180));
    var limit = radius * radius;
    String? name;
    for (final place in _places) {
      final dy = place.point.dy - origin.dy;
      if (dy.abs() > radius) continue;
      final dx = _wrap(place.point.dx - origin.dx);
      final distance = dx * dx + dy * dy;
      if (distance < limit) {
        limit = distance;
        name = place.name;
      }
    }
    return name;
  }

  int get placeCount => _places.length;
  static Future<OfflineAtlas> load() async =>
      decode(await rootBundle.load('assets/maps/earth.bin'));

  static OfflineAtlas decode(ByteData data) {
    final atlas = OfflineAtlas();
    int idx = 0;
    int byte() => data.getUint8(idx++);
    double coord() {
      final v = data.getFloat32(idx, Endian.little);
      idx += 4;
      return v;
    }

    if (data.getUint32(0) != 0x4d415031) throw const FormatException();
    idx = 4;
    while (true) {
      final kind = byte();
      if (kind == 255) break;
      final n = data.getUint32(idx, Endian.little);
      idx += 4;
      if (kind > 5 || n < 2 || n > (data.lengthInBytes - idx) ~/ 8) {
        throw const FormatException();
      }
      final points = Float32List(n * 2);
      for (int i = 0; i < points.length; i++) {
        points[i] = coord();
      }
      atlas._shapes.add(_Feature(kind, points));
    }
    while (idx < data.lengthInBytes) {
      final point = Offset(coord(), coord());
      final zoom = byte(), len = byte();
      final name = utf8.decode(Uint8List.sublistView(data, idx, idx + len));
      idx += len;
      atlas._places.add((point: point, zoom: zoom, name: name));
    }
    return atlas;
  }
}

/// One local, in-memory GeoJSON overlay. Ignore all properties, URLs and styles.
class LocalTrails {
  final lines = <List<Offset>>[];
  static LocalTrails parse(String source) {
    if (source.length > 2097152) throw const FormatException();
    final parsed = jsonDecode(source);
    final result = LocalTrails();
    var count = 0;
    void line(Object? geometry) {
      if (geometry is! List ||
          geometry.length < 2 ||
          result.lines.length >= 2000) {
        throw const FormatException();
      }
      final points = <Offset>[];
      for (final p in geometry) {
        if (p is! List ||
            p.length < 2 ||
            p[0] is! num ||
            p[1] is! num ||
            ++count > 50000) {
          throw const FormatException();
        }
        final point = ChatPoint.checked(
          (p[1] as num).toDouble(),
          (p[0] as num).toDouble(),
        );
        if (point == null) throw const FormatException();
        points.add(projectPoint(point.lat, point.lon));
      }
      result.lines.add(points);
    }

    void read(Object? obj) {
      if (obj is! Map) return;
      final coords = obj['coordinates'];
      switch (obj['type']) {
        case 'LineString':
          line(coords);
        case 'MultiLineString' || 'Polygon':
          if (coords is! List) throw const FormatException();
          coords.forEach(line);
      }
    }

    if (parsed is! Map) throw const FormatException();
    if (parsed['type'] == 'FeatureCollection') {
      final features = parsed['features'];
      if (features is! List) throw const FormatException();
      for (final f in features.whereType<Map>()) {
        read(f['geometry']);
      }
    } else {
      read(parsed['type'] == 'Feature' ? parsed['geometry'] : parsed);
    }
    if (result.lines.isEmpty) throw const FormatException();
    return result;
  }
}

typedef MapPin = ({int id, String name, Offset point, bool stale});

/// Orthographic map plane. Screen labels and controls stay upright.
class AtlasViewAngle {
  const AtlasViewAngle([this.yaw = 0, this.pitch = 0]);
  final double yaw, pitch;
  Offset project(Offset d) => Offset(
    d.dx * math.cos(yaw) - d.dy * math.sin(yaw),
    (d.dx * math.sin(yaw) + d.dy * math.cos(yaw)) * math.cos(pitch),
  );
  Offset ground(Offset d) {
    final y = d.dy / math.cos(pitch);
    return Offset(d.dx * math.cos(yaw) + y * math.sin(yaw),
        y * math.cos(yaw) - d.dx * math.sin(yaw));
  }
  void transform(Canvas canvas, Offset mid) {
    canvas.translate(mid.dx, mid.dy);
    canvas.scale(1.0, math.cos(pitch));
    canvas.rotate(yaw);
    canvas.translate(-mid.dx, -mid.dy);
  }
}

class AtlasPainter extends CustomPainter {
  AtlasPainter(
    this.atlas,
    this.camera,
    this.pins,
    this.selected,
    this.gps,
    this.trails,
    this.c, {
    this.angle = const AtlasViewAngle(),
    this.chatPin = false,
    this.detail,
  }) : super(repaint: _area);
  final List<AtlasTile>? detail;
  final AtlasViewAngle angle;
  final bool chatPin;
  final OfflineAtlas atlas;
  final AtlasCamera camera;
  final List<MapPin> pins;
  final int? selected;
  final Offset? gps;
  final LocalTrails? trails;
  final RipploColors c;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final mid = size.center(Offset.zero);
    final tiles = detail ?? _area?.tiles ?? const <AtlasTile>[];
    final camera =
        chatPin && tiles.any((tile) => tile.index == _index(this.camera.center))
        ? AtlasCamera(this.camera.center, 14.5 + (this.camera.zoom - 7.5) * 1.6)
        : this.camera;
    final scale = camera.pixels;
    Offset screen(Offset p) => mid + angle.project(camera.offset(p));
    final plane = angle.pitch == 0 && angle.yaw == 0 ? bounds : Rect.fromPoints(
      mid + angle.ground(mid), mid - angle.ground(mid),
    ).expandToInclude(Rect.fromPoints(
      mid + angle.ground(Offset(mid.dx, -mid.dy)),
      mid - angle.ground(Offset(mid.dx, -mid.dy)),
    ));
    final water = c.light ? const Color(0xffbadbf3) : const Color(0xff102e48);
    final land = c.light ? const Color(0xffe6ecdf) : const Color(0xff202f30);
    final river = c.light ? const Color(0xff77bce8) : const Color(0xff3d7fa9);
    final layers = [
      land,
      water,
      river,
      c.text2.withValues(alpha: .28),
      c.light ? const Color(0xffc7a16b) : const Color(0xff786443),
      c.text2,
    ];
    canvas.save();
    canvas.clipRect(bounds);
    canvas.drawColor(water, BlendMode.src);
    canvas.save();
    angle.transform(canvas, mid);
    canvas.save();
    // Limit the overview to one longitude cycle around the camera.
    canvas.clipRect(
      Rect.fromCenter(center: mid, width: scale, height: plane.height),
    );

    final pen = Paint();
    final view = Rect.fromCenter(
      center: camera.center,
      width: plane.width / scale,
      height: plane.height / scale,
    );
    for (final shape in atlas._shapes) {
      final k = shape.kind;
      if (k == 3 && camera.zoom < 6 || k == 4 && camera.zoom < 6.5) continue;
      final box = shape.bounds;
      if (box.bottom < view.top ||
          box.top > view.bottom ||
          box.longestSide * scale < .5) {
        continue;
      }
      for (
        int shift = (view.left - box.right).ceil();
        shift <= (view.right - box.left).floor();
        shift++
      ) {
        final path = Path();
        final p = shape.points;
        for (int i = 0; i < p.length; i += 2) {
          final x = mid.dx + (p[i] + shift - camera.center.dx) * scale;
          final y = mid.dy + (p[i + 1] - camera.center.dy) * scale;
          if (i == 0) {
            path.moveTo(x, y);
          } else {
            path.lineTo(x, y);
          }
        }
        if (k < 2) path.close();
        pen
          ..color = layers[k]
          ..style = k < 2 ? PaintingStyle.fill : PaintingStyle.stroke
          ..strokeWidth = k == 3
              ? 0.85
              : k == 5
              ? 1.7
              : camera.zoom >= 9
              ? 1.6
              : 1;
        canvas.drawPath(path, pen);
      }
    }
    pen
      ..style = PaintingStyle.stroke
      ..color = c.accent.withValues(alpha: .11)
      ..strokeWidth = 1;
    canvas.restore();
    if (angle.pitch == 0) {
    final grid = scale / math.pow(2, camera.zoom.floor() + 2);
    for (
      double x = (mid.dx - camera.center.dx * scale) % grid;
      x < size.width;
      x += grid
    ) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), pen);
    }
    for (
      double y = (mid.dy - camera.center.dy * scale) % grid;
      y < size.height;
      y += grid
    ) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), pen);
    }
    }
    final streets = _drawArea(
      canvas,
      plane,
      camera,
      tiles,
      c,
      water,
      land,
      river,
      angle,
      bounds,
    );
    canvas.restore();
    if (trails != null) {
      pen
        ..color = c.warn
        ..strokeWidth = 2.6
        ..strokeJoin = StrokeJoin.round;
      for (final line in trails!.lines) {
        final p = Path();
        Offset? last;
        for (final v in line) {
          final at = screen(v);
          if (last == null || (at.dx - last.dx).abs() > scale / 2) {
            p.moveTo(at.dx, at.dy);
          } else {
            p.lineTo(at.dx, at.dy);
          }
          last = at;
        }
        canvas.drawPath(p, pen);
      }
    }
    final busy = <Rect>[
      if (chatPin) ...[
        Rect.fromLTWH(mid.dx - 20, mid.dy - 47, 40, 52),
        Rect.fromLTWH(size.width - 153, size.height - 32, 153, 32),
      ],
      Rect.fromLTWH(0, size.height - 32, 116, 32),
      Rect.fromLTWH(size.width - 49, 0, 49, 146),
    ];
    void label(
      String text,
      Offset at,
      Color fg,
      Color bg, {
      bool strong = false,
      bool force = false,
    }) {
      if (!bounds.contains(at)) return;
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontFamily: debugFontFamily,
            color: fg,
            fontSize: strong ? 12 : 11,
            fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        maxLines: 1,
        ellipsis: '…',
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: math.min(146, size.width * .54));
      final x = (at.dx - tp.width / 2).clamp(
        6.0,
        math.max(6.0, size.width - tp.width - 6),
      );
      final top = at.dy - tp.height - (strong ? 14 : 4);
      final pos = Offset(x.toDouble(), top < 4 ? at.dy + 14 : top);
      final rect = (pos & tp.size).inflate(strong ? 4 : 2);
      if (force || !busy.any(rect.overlaps)) {
        busy.add(rect.inflate(3));
        pen
          ..color = bg
          ..style = PaintingStyle.fill;
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(5)),
          pen,
        );
        tp.paint(canvas, pos);
      }
      tp.dispose();
    }

    final focus = pins.where((p) => p.id == selected).firstOrNull;
    final me = gps == null ? null : screen(gps!);
    if (focus != null) {
      final at = screen(focus.point);
      if (me != null && (me.dx - at.dx).abs() < scale / 2) {
        pen
          ..color = c.accent
          ..strokeWidth = 1.6;
        canvas.drawLine(me, at, pen);
      }
      label(focus.name, at, c.onAccent, c.accent, strong: true, force: true);
    }
    if (me != null) {
      label(t('atlasMe'), me, c.bg, c.ok, strong: true);
      busy.add(Rect.fromCircle(center: me, radius: 12));
    }
    for (final pin in pins) {
      final at = screen(pin.point);
      if (!bounds.contains(at)) continue;
      if (pin.id != selected && busy.length < 30) {
        label(pin.name, at, c.text, c.bg.withValues(alpha: .87), strong: true);
      }
      busy.add(Rect.fromCircle(center: at, radius: 10));
    }
    if (streets.isNotEmpty) {
      busy.add(Rect.fromLTWH(0, size.height - 50, size.width, 50));
      final names = <String>{};
      for (final item in streets) {
        if (busy.length > (camera.zoom >= 17 ? 95 : 65)) break;
        if (!bounds.contains(mid + angle.project(item.at - mid))) continue;
        if (item.priority != 4 && !names.add(item.name)) continue;
        label(
          item.name,
          mid + angle.project(item.at - mid),
          item.priority == 3 ? c.actionText : c.text,
          c.surface.withValues(alpha: .88),
        );
      }
    }
    for (final p in atlas._places) {
      if (p.zoom > camera.zoom + 0.4) break;
      if ((p.point.dy - camera.center.dy).abs() * scale > plane.height / 2) continue;
      final at = screen(p.point);
      if (!bounds.contains(at) || busy.length > pins.length + 60) continue;
      pen
        ..color = c.text2
        ..style = PaintingStyle.fill;
      if (!busy.any((r) => r.contains(at))) {
        canvas.drawCircle(at, p.zoom < 7 ? 2.1 : 1.35, pen);
      }
      label(
        p.name,
        at,
        c.text.withValues(alpha: .83),
        land.withValues(alpha: .83),
      );
    }
    void marker(Offset at, Color color, bool active) {
      if (!bounds.inflate(20).contains(at)) return;
      pen.style = PaintingStyle.fill;
      if (active) {
        canvas.drawCircle(at, 16, pen..color = color.withValues(alpha: .28));
      }
      canvas.drawCircle(at, active ? 9 : 7, pen..color = c.bg);
      canvas.drawCircle(at, active ? 7 : 5, pen..color = color);
      if (active) canvas.drawCircle(at, 2.7, pen..color = c.onAccent);
    }

    for (final p in pins) {
      if (p.id != selected) {
        marker(screen(p.point), p.stale ? c.warn : c.ok, false);
      }
    }
    if (focus != null) marker(screen(focus.point), c.accent, true);
    if (me != null) marker(me, c.ok, true);
    final v = math.pi * (1 - 2 * camera.center.dy);
    final mpx = 40075016.69 * 2 / (math.exp(v) + math.exp(-v)) / scale;
    final base = math
        .pow(10, (math.log(mpx * 82) / math.ln10).floor())
        .toDouble();
    final meters = [
      5,
      2,
      1,
    ].map((e) => e * base).firstWhere((x) => x / mpx <= 82);
    final y = size.height - 12;
    pen
      ..strokeWidth = 2
      ..color = c.text;
    canvas.drawLine(Offset(12, y), Offset(12 + meters / mpx, y), pen);
    label(
      meters < 1000 ? '${meters.round()} m' : '${(meters / 1000).round()} km',
      Offset(12 + meters / mpx / 2, y),
      c.text,
      land,
      force: true,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(AtlasPainter old) =>
      old.angle != angle ||
      old.detail != detail ||
      old.chatPin != chatPin ||
      old.camera != camera ||
      old.pins != pins ||
      old.selected != selected ||
      old.gps != gps ||
      old.trails != trails ||
      old.c != c ||
      old.atlas != atlas;
}
