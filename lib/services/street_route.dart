import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../ui/components/location_sensors.dart' show ChatPoint;

/// One explicitly requested driving itinerary. Never log or cache coordinates.
class StreetRoute {
  const StreetRoute(this.meters, this.path, this.steps);
  final double meters;
  final List<ChatPoint> path;
  final List<({String street, String turn, double meters})> steps;

  static StreetRoute parse(Object? data) {
    if (data is! Map || data['code'] != 'Ok') throw const FormatException();
    final list = data['routes'];
    if (list is! List || list.isEmpty || list.first is! Map) {
      throw const FormatException();
    }
    final Map route = list.first;
    double distance(Object? n) {
      if (n is! num || !n.isFinite || n < 0 || n > 50000000) {
        throw const FormatException();
      }
      return n.toDouble();
    }

    final geometry = route['geometry'];
    if (geometry is! Map || geometry['type'] != 'LineString') {
      throw const FormatException();
    }
    final xy = geometry['coordinates'];
    if (xy is! List || xy.length < 2 || xy.length > 30000) {
      throw const FormatException();
    }
    final path = <ChatPoint>[];
    for (final pair in xy) {
      if (pair case [num lon, num lat]) {
        final point = ChatPoint.checked(lat.toDouble(), lon.toDouble());
        if (point == null) throw const FormatException();
        path.add(point);
      } else {
        throw const FormatException();
      }
    }
    final legs = route['legs'];
    if (legs is! List || legs.length != 1 || legs.first is! Map) {
      throw const FormatException();
    }
    final turns = legs.first['steps'];
    if (turns is! List || turns.isEmpty || turns.length > 1000) {
      throw const FormatException();
    }
    final steps = <({String street, String turn, double meters})>[];
    for (final step in turns) {
      if (step is! Map || step['maneuver'] is! Map) {
        throw const FormatException();
      }
      final Map maneuver = step['maneuver'];
      final name = step['name'];
      final turn = switch (maneuver['type']) {
        'arrive' => 'routeArrive',
        'depart' => 'routeStart',
        'roundabout' || 'rotary' => 'routeRound',
        _ => switch (maneuver['modifier']) {
          'uturn' => 'routeBack',
          'slight left' => 'routeSlightLeft',
          'left' || 'sharp left' => 'routeLeft',
          'slight right' => 'routeSlightRight',
          'right' || 'sharp right' => 'routeRight',
          _ => 'routeStraight',
        },
      };
      steps.add((
        street: name is String && name.length <= 180
            ? name
                  .replaceAll(
                    RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]'),
                    ' ',
                  )
                  .trim()
            : '',
        turn: turn,
        meters: distance(step['distance']),
      ));
    }
    return StreetRoute(distance(route['distance']), path, steps);
  }
}

class RouteRequest {
  HttpClient? _client;
  static final _throttle = Stopwatch();
  void cancel() {
    _client?.close(force: true);
    _client = null;
  }

  Future<StreetRoute> driving(ChatPoint from, ChatPoint to) async {
    if (_throttle.isRunning && _throttle.elapsedMilliseconds < 1200) {
      throw const FormatException();
    }
    _throttle
      ..reset()
      ..start();
    String coords(ChatPoint p) =>
        '${p.lon.toStringAsFixed(5)},${p.lat.toStringAsFixed(5)}';
    final uri = Uri.https(
      'router.project-osrm.org',
      '/route/v1/driving/${coords(from)};${coords(to)}',
      {'steps': 'true', 'geometries': 'geojson', 'overview': 'simplified'},
    );
    final client = HttpClient()
      ..userAgent = 'Messenger Android (github.com/lwxifer10000/Messenger-)'
      ..connectionTimeout = const Duration(seconds: 6);
    _client = client;
    Future<StreetRoute> fetch() async {
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      final response = await request.close();
      if (response.statusCode != 200) throw const FormatException();
      final bytes = <int>[];
      await for (final block in response) {
        if (bytes.length + block.length > 1500000) {
          throw const FormatException();
        }
        bytes.addAll(block);
      }
      return StreetRoute.parse(jsonDecode(utf8.decode(bytes)));
    }

    try {
      return await fetch().timeout(const Duration(seconds: 12));
    } finally {
      client.close(force: true);
      if (identical(_client, client)) _client = null;
    }
  }
}
