import 'dart:convert';

const broadcast = 0xffffffff;
const radioTextLimit = 200;
int radioBytes(String text) => utf8.encode(text.trim()).length;
String radioId(int node) => '!${node.toRadixString(16).padLeft(8, '0')}';

abstract interface class RadioTools {
  Future<void> retryRadioText(String session, int index, int to, int id);
  Future<void> sendRadioPoint(
    String session,
    int index,
    int to,
    int lat,
    int lon,
  );
  Future<Map<String, Object?>> radioArchive([int? node]);
  Future<void> clearRadioArchive(int node);
}

abstract interface class AlertRadio {
  Future<Map<String, Object?>> radioAlerts([Map<String, Object?>? policy]);
  Future<void> radioNotificationSettings();
  Future<void> readRadio(String session, List<String> ids);
}

abstract interface class PhotoRadio {
  Future<void> radioPhoto(
    String session,
    int channel,
    int to,
    String action, {
    String id = '',
    String data = '',
    String original = '',
  });
}

int _bits(int mask) => mask.toRadixString(2).replaceAll('0', '').length;

class RadioPhoto {
  RadioPhoto(Map m)
    : unread = m['unread'] as String? ?? '',
      id = m['id'] as String,
      peer = m['peer'] as int,
      channel = m['channel'] as int,
      size = m['size'] as int,
      original = m['original'] as String,
      data = m['data'] as String,
      have = _bits(m['have'] as int),
      missing = _bits(m['missing'] as int),
      retries = m['retries'] as int,
      reports = m['reports'] as int,
      confirmed = m['confirmed'] == true,
      requested = m['requested'] == true,
      active = m['active'] == true,
      corrupt = m['corrupt'] == true,
      time = DateTime.fromMillisecondsSinceEpoch(m['time'] as int);
  final String id, original, data, unread;
  final int peer, channel, have, size, missing, retries, reports;
  final bool confirmed, requested, active, corrupt;
  final DateTime time;
  bool get outgoing => original.isNotEmpty;
}

abstract interface class TextRadio {
  Future<void> sendRadioText(String session, int channel, int to, String text);
}

abstract interface class ChannelRadio {
  Future<String> editChannel(
    String session,
    int index,
    String name,
    bool stopUplink,
  );
}

class MeshChannel {
  const MeshChannel(this.index, this.name, this.primary, this.uplink);
  final int index;
  final String name;
  final bool primary;
  final bool uplink;
  String get label => '#$index${name.isEmpty ? '' : ' · $name'}';
}

abstract interface class AtlasRadio {
  Future<RadioSnapshot?> radioAtlas();
  Future<String?> pickGeoJson();
}

typedef SignalSample = ({int time, int? rssi, double? snr});
List<SignalSample> _samples(Object? data) {
  final list = <SignalSample>[];
  if (data is List) {
    for (final item in data.reversed.take(32)) {
      if (item is! List || item.length != 3) continue;
      final at = item[0], rx = item[1], sn = item[2];
      if (at is! int || at < 1 || at > 8640000000000000) continue;
      final rssi = rx is int && rx >= -200 && rx <= 0 ? rx : null;
      final snr = sn is num && sn >= -60 && sn <= 60 ? sn.toDouble() : null;
      if (rssi != null || snr != null) {
        list.add((time: at, rssi: rssi, snr: snr));
      }
    }
  }
  return list.reversed.toList();
}

class MeshNode {
  MeshNode(this.id, Map m)
    : name = m['name'] is String ? m['name'] as String : '',
      geo = m['geo'] is String ? m['geo'] as String : null,
      fixAt = m['fixAt'] as int? ?? 0,
      altitude = m['altitude'] as int?,
      temperature = m['temperature'] as num?,
      humidity = m['humidity'] as num?,
      pressure = m['pressure'] as num?,
      uptime = m['uptime'] as int?,
      metricsAt = m['metricsAt'] as int? ?? 0,
      environmentAt = m['environmentAt'] as int? ?? 0,
      samples = _samples(m['samples']),
      battery = m['battery'] as int?,
      voltage = m['voltage'] as num?,
      utilization = m['utilization'] as num?,
      airTx = m['airTx'] as num?,
      snr = m['snr'] as num?,
      rssi = m['rssi'] as int?,
      hops = m['hops'] as int?;
  final int id;
  final String name;
  final num? voltage, utilization, airTx, snr;
  final int? battery, rssi, hops, altitude, uptime;
  final int fixAt, metricsAt, environmentAt;
  final num? temperature, humidity, pressure;
  final String? geo;
  final List<SignalSample> samples;
  String get label => name.isEmpty ? radioId(id) : '$name · ${radioId(id)}';
}

class RadioLine {
  RadioLine(Map m)
    : unread = m['unread'] as String? ?? '',
      id = m['id'] as int? ?? 0,
      retries = m['retries'] as int? ?? 0,
      point = m['point'] == true,
      from = m['from'] as int,
      to = m['to'] as int,
      channel = m['channel'] as int,
      text = m['text'] as String,
      ackMs = m['ackMs'] as int?,
      state = m['state'] as String,
      time = DateTime.fromMillisecondsSinceEpoch(m['time'] as int);
  final int id, from, to, channel, retries;
  final bool point;

  bool canRetry(int me) =>
      from == me &&
      to != broadcast &&
      id > 0 &&
      retries < 2 &&
      (state == 'failed' || state == 'unconfirmed') &&
      !point &&
      !text.startsWith('geo:');
  final String text, state, unread;
  final int? ackMs;
  final DateTime time;
  bool matches(int selected, int peer, int self) {
    if (channel != selected) return false;
    if (peer == broadcast) return to == broadcast;
    return (from == peer && to == self) || (from == self && to == peer);
  }
}

class RadioSnapshot {
  RadioSnapshot(Map raw)
    : session = raw['session'] as String,
      self = raw['self'] as int,
      congested = raw['congested'] == true,
      historyError = raw['historyError'] == true,
      canEdit = raw['canEdit'] == true,
      enabled = raw['enabled'] == true {
    final details = raw['nodes'];
    if (details is Map) {
      for (final entry in details.entries) {
        final node = int.tryParse(entry.key.toString());
        if (node != null &&
            node > 0 &&
            node < broadcast &&
            entry.value is Map) {
          nodes[node] = MeshNode(node, entry.value as Map);
        }
      }
    }
    for (final c in (raw['channels'] as List).whereType<Map>()) {
      final i = c['index'];
      if (i is int && i >= 0 && i < 8) {
        channels.add(
          MeshChannel(
            i,
            c['name'] as String,
            c['primary'] == true,
            c['uplink'] == true,
          ),
        );
      }
    }
    if (enabled) {
      final transfers = raw['photos'];
      if (transfers is List) {
        photos.addAll(transfers.whereType<Map>().take(12).map(RadioPhoto.new));
      }
      messages.addAll(
        (raw['messages'] as List).whereType<Map>().map(RadioLine.new),
      );
    }
  }

  final String session;
  final int self;
  final bool enabled, canEdit, historyError, congested;
  final photos = <RadioPhoto>[];
  final nodes = <int, MeshNode>{};
  final channels = <MeshChannel>[];
  final messages = <RadioLine>[];

  // Receipts are local and unique even when the station reported packet ID 0.
  Map<(int, int), List<String>> get unread {
    final groups = <(int, int), List<String>>{};
    void add(int channel, int peer, String id) {
      if (id.isEmpty || !channels.any((c) => c.index == channel)) return;
      (groups[(channel, peer)] ??= <String>[]).add(id);
    }

    for (final m in messages.reversed) {
      if (m.from != self && (m.to == self || m.to == broadcast)) {
        add(m.channel, m.to == self ? m.from : broadcast, m.unread);
      }
    }
    for (final p in photos.reversed) {
      add(p.channel, p.peer, p.unread);
    }
    return groups;
  }
}
