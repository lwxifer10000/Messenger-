import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// OpenMapTiles native maximum detail. Higher display zoom scales the vectors.
const tileCount = 1 << 14;
typedef AtlasIndex = ({int x, int y});
typedef AtlasTile = ({AtlasIndex index, List<AtlasFeature> features});
typedef AtlasFeature = ({
  String layer,
  String kind,
  double? heightMeters,
  String name,
  int type,
  List<Float32List> paths,
  double left,
  double top,
  double right,
  double bottom,
});

List<AtlasIndex> areaTiles(AtlasIndex center) => [
  for (int dy = -1; dy <= 1; dy++)
    if (center.y + dy >= 0 && center.y + dy < tileCount)
      for (int dx = -1; dx <= 1; dx++)
        (x: (center.x + dx) % tileCount, y: center.y + dy),
];

/// Existing encrypted bundles contain row-major tile indices. A clipped
/// polar area has two rows, with its center on the outer row.
AtlasIndex? savedAreaCenter(List<AtlasIndex> indices) {
  if (indices.isEmpty) return null;
  if (indices.length == 6) {
    if (indices.first.y == 0) return indices[1];
    if (indices.last.y == tileCount - 1) return indices[4];
  }
  return indices[indices.length ~/ 2];
}

/// Slot zero keeps the original filename. No coordinates in file names.
/// A damaged bundle still occupies its slot until explicitly removed.
class AtlasAreas {
  static const capacity = 3;
  final _areas = <int, List<AtlasTile>>{};
  int _selected = 0;
  int get selected => _selected;
  Iterable<int> get slots => _areas.keys;
  List<AtlasTile> tiles = const [];
  String filename(int slot) =>
      slot == 0 ? 'atlas-v1.bin' : 'atlas-v1-$slot.bin';
  AtlasIndex? center(int slot) => savedAreaCenter([
    for (final tile in _areas[slot] ?? const <AtlasTile>[]) tile.index,
  ]);

  int? destination(AtlasIndex index) {
    for (final slot in slots) {
      if (center(slot) == index) return slot;
    }
    for (var i = 0; i < capacity; i++) {
      if (!_areas.containsKey(i)) return i;
    }
    return null;
  }

  void select(int slot) {
    if (!_areas.containsKey(slot)) return;
    _selected = slot;
    _merge();
  }

  void put(int slot, List<AtlasTile> bundle) {
    RangeError.checkValueInInterval(slot, 0, capacity - 1);
    _areas[slot] = bundle;
    select(slot);
  }

  void removeSelected() {
    _areas.remove(_selected);
    _selected = slots.isEmpty ? 0 : slots.first;
    _merge();
  }

  void _merge() {
    final unique = <AtlasIndex, AtlasTile>{};
    for (final slot in [...slots.where((s) => s != selected), selected]) {
      for (final tile in _areas[slot] ?? const <AtlasTile>[]) {
        unique[tile.index] = tile;
      }
    }
    tiles = List.unmodifiable(unique.values);
  }
}

// Bounded reader for the protobuf subset used by Mapbox Vector Tiles.
class _Reader {
  _Reader(this.bytes);
  final Uint8List bytes;
  int i = 0;
  bool get more => i < bytes.length;
  int number() {
    var n = 0;
    for (var shift = 0; shift < 64 && more; shift += 7) {
      final b = bytes[i++];
      n |= (b & 127) << shift;
      if (b < 128) return n;
    }
    throw const FormatException('varint');
  }

  int signed() {
    final n = number();
    return (n >> 1) ^ -(n & 1);
  }

  Uint8List block() {
    final n = number();
    if (n < 0 || n > bytes.length - i) throw const FormatException('length');
    return Uint8List.sublistView(bytes, i, i += n);
  }

  String text() => utf8.decode(block());
  void skip(int key) {
    switch (key & 7) {
      case 0:
        number();
      case 1:
        i += 8;
      case 2:
        block();
      case 5:
        i += 4;
      default:
        throw const FormatException('wire');
    }
    if (i > bytes.length) throw const FormatException('truncated');
  }
}

const _layers = {
  'water',
  'waterway',
  'landcover',
  'landuse',
  'park',
  'transportation',
  'transportation_name',
  'building',
  'housenumber',
  'poi',
  'place',
  'water_name',
  'aeroway',
};
String _value(_Reader r) {
  while (r.more) {
    final k = r.number();
    if (k == 10) return r.text();
    if (k == 48) return r.signed().toString();
    if (k == 21 || k == 25) {
      final n = k == 21 ? 4 : 8;
      if (r.bytes.length - r.i < n) throw const FormatException('numeric tag');
      final data = ByteData.sublistView(r.bytes, r.i, r.i + n);
      return (k == 21 ? data.getFloat32(0, Endian.little)
          : data.getFloat64(0, Endian.little)).toString();
    }
    if (k == 32 || k == 40) return r.number().toString();
    r.skip(k);
  }
  return '';
}

AtlasFeature? _feature(
  _Reader r,
  String layer,
  int extent,
  List<String> keys,
  List<String> values,
) {
  var type = 0;
  var kind = '', name = '', ref = '';
  double? height, levels;
  _Reader? geometry;
  while (r.more) {
    final key = r.number();
    switch (key) {
      case 18:
        final tags = _Reader(r.block());
        while (tags.more) {
          final k = tags.number(), v = tags.number();
          if (k < 0 || v < 0 || k >= keys.length || v >= values.length) {
            throw const FormatException('index');
          }
          final value = values[v];
          switch (keys[k]) {
            case 'render_height':
            case 'height':
              final meters = double.tryParse(value);
              if (meters != null && meters > 0 && meters <= 1200) height = meters;
            case 'building:levels':
              final count = double.tryParse(value);
              if (count != null && count > 0 && count <= 300) levels = count;
            case 'class':
              kind = value;
            case 'name':
            case 'housenumber':
              name = value;
            case 'ref':
              ref = value;
          }
        }
      case 24:
        type = r.number();
      case 34:
        geometry = _Reader(r.block());
      default:
        r.skip(key);
    }
  }
  if (name.isEmpty) name = ref;
  if (name.length > 120 || name.contains(RegExp(r'[\x00-\x1f]'))) name = '';
  if (geometry == null || type < 1 || type > 3 || (type == 1 && name.isEmpty)) {
    return null;
  }
  final paths = <Float32List>[];
  var coords = <double>[];
  var x = 0, y = 0;
  var left = 2.0, top = 2.0, right = -1.0, bottom = -1.0;
  while (geometry.more) {
    final cmd = geometry.number(), op = cmd & 7, count = cmd >> 3;
    if (op == 7 && count == 1) continue;
    if ((op != 1 && op != 2) || count < 1 || count > 100000) {
      throw const FormatException('command');
    }
    for (int j = 0; j < count; j++) {
      if (op == 1 && coords.isNotEmpty) {
        paths.add(Float32List.fromList(coords));
        coords = [];
      }
      x += geometry.signed();
      y += geometry.signed();
      final u = x / extent, v = y / extent;
      if (u.abs() > 16 || v.abs() > 16) {
        throw const FormatException('coordinate');
      }
      if (u < left) left = u;
      if (u > right) right = u;
      if (v < top) top = v;
      if (v > bottom) bottom = v;
      coords
        ..add(u)
        ..add(v);
    }
  }
  if (coords.isEmpty) return null;
  paths.add(Float32List.fromList(coords));
  return (
    layer: layer,
    kind: kind,
    heightMeters: height ?? (levels == null ? null : levels * 3.0),
    name: name,
    type: type,
    paths: paths,
    left: left,
    top: top,
    right: right,
    bottom: bottom,
  );
}

AtlasTile parseAtlasTile(AtlasIndex index, Uint8List bytes) {
  final tile = _Reader(bytes);
  final features = <AtlasFeature>[];
  while (tile.more) {
    final key = tile.number();
    if (key != 26) {
      tile.skip(key);
      continue;
    }
    final r = _Reader(tile.block());
    var layer = '', extent = 4096;
    final keys = <String>[], values = <String>[], raw = <Uint8List>[];
    while (r.more) {
      final k = r.number();
      switch (k) {
        case 10:
          layer = r.text();
        case 18:
          raw.add(r.block());
        case 26:
          keys.add(r.text());
        case 34:
          values.add(_value(_Reader(r.block())));
        case 40:
          extent = r.number();
        default:
          r.skip(k);
      }
      if (raw.length + keys.length + values.length > 80000) {
        throw const FormatException('layer');
      }
    }
    if (!_layers.contains(layer)) continue;
    if (extent <= 0 || extent > 65536) throw const FormatException('extent');
    for (final f in raw) {
      final item = _feature(_Reader(f), layer, extent, keys, values);
      if (item != null) features.add(item);
      if (features.length > 40000) throw const FormatException('features');
    }
  }
  const order = [
    'landuse',
    'landcover',
    'park',
    'water',
    'waterway',
    'building',
    'aeroway',
    'transportation',
    'place',
    'water_name',
    'transportation_name',
    'poi',
    'housenumber',
  ];
  features.sort(
    (a, b) => order.indexOf(a.layer).compareTo(order.indexOf(b.layer)),
  );
  return (index: index, features: features);
}

const maxAreaBytes = 16 * 1024 * 1024;
Future<List<AtlasTile>> decodeArea(Uint8List bytes) => Isolate.run(() {
  if (bytes.length > maxAreaBytes) throw const FormatException();
  final view = ByteData.sublistView(bytes);
  final result = <AtlasTile>[];
  int offset = 0;
  while (offset < bytes.length) {
    if (result.length >= 9 || bytes.length - offset < 8) {
      throw const FormatException();
    }
    final index = (x: view.getUint16(offset), y: view.getUint16(offset + 2));
    final size = view.getUint32(offset + 4);
    offset += 8;
    if (index.x >= tileCount ||
        index.y >= tileCount ||
        size > bytes.length - offset) {
      throw const FormatException();
    }
    result.add(
      parseAtlasTile(
        index,
        Uint8List.sublistView(bytes, offset, offset + size),
      ),
    );
    offset += size;
  }
  if (!result.any((t) => t.features.isNotEmpty)) {
    throw const FormatException('empty area');
  }
  return result;
});

/// Only user-requested areas, never background prefetch. One request at a time.
class AtlasDownload {
  AtlasDownload(this.allowed);
  final bool Function() allowed;
  final _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = 'Messenger-Android/1.0 (github.com/lwxifer10000/Messenger-)';
  bool cancelled = false;
  void close() => _http.close(force: true);
  void cancel() {
    cancelled = true;
    close();
  }

  Future<Uint8List> _get(Uri uri, int limit) async {
    if (cancelled || !allowed()) throw const FormatException('cancelled');
    final req = await _http.getUrl(uri);
    // The user can change privacy profiles during connection setup.
    if (cancelled || !allowed()) {
      req.abort();
      throw const FormatException('cancelled');
    }
    req.followRedirects = false;
    final response = await req.close();
    if (cancelled || !allowed()) throw const FormatException('cancelled');
    if (response.statusCode != 200) {
      throw const HttpException('Map unavailable');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (cancelled || !allowed() || bytes.length + chunk.length > limit) {
        throw const FormatException('size');
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  Future<Uint8List> fetch(
    AtlasIndex center, {
    void Function(int, int)? progress,
  }) => _fetch(center, progress).timeout(
    const Duration(seconds: 60),
    onTimeout: () {
      cancel();
      throw TimeoutException('atlas');
    },
  );

  Future<Uint8List> _fetch(
    AtlasIndex center,
    void Function(int, int)? progress,
  ) async {
    try {
      final manifest = jsonDecode(
        utf8.decode(
          await _get(
            Uri.https('tiles.openfreemap.org', '/planet'),
            512000,
          ).timeout(const Duration(seconds: 15)),
        ),
      );
      final pattern = manifest['tiles'][0] as String;
      if (!RegExp(
        r'^https://tiles\.openfreemap\.org/planet/[a-zA-Z0-9_-]+/\{z\}/\{x\}/\{y\}\.pbf$',
      ).hasMatch(pattern)) {
        throw const FormatException('source');
      }
      final data = BytesBuilder(copy: false);
      final cells = areaTiles(center);
      var count = 0;
      for (final p in cells) {
        final uri = Uri.parse(
          pattern
              .replaceFirst('{z}', '14')
              .replaceFirst('{x}', p.x.toString())
              .replaceFirst('{y}', p.y.toString()),
        );
        final tile = await _get(
          uri,
          maxAreaBytes - data.length - 8,
        ).timeout(const Duration(seconds: 18));
        final header = ByteData(8)
          ..setUint16(0, p.x)
          ..setUint16(2, p.y)
          ..setUint32(4, tile.length);
        data
          ..add(header.buffer.asUint8List())
          ..add(tile);
        if (cancelled) throw const FormatException('cancelled');
        progress?.call(++count, cells.length);
      }
      return data.takeBytes();
    } finally {
      close();
    }
  }
}
