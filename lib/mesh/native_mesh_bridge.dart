import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/services.dart';

import '../util/byte_encoding.dart';
import 'meshtastic.dart';

typedef Unsub = void Function();

typedef RecoveryWrite = ({
  String key, Uint8List sealed, String id, String peer,
  Uint8List expected, Uint8List? updated,
});

sealed class InboxItem {
  const InboxItem();
}

final class InboxPacket extends InboxItem {
  const InboxPacket(this.packet, this.from, [this.rawReceipt]);
  final String? rawReceipt;

  final Uint8List packet;
  final String from;
}

final class InboxOpened extends InboxItem {
  const InboxOpened(this.opened);

  final Map<String, Object?> opened;
}

class MeshError implements Exception {
  const MeshError(this.code, this.message, [this.data]);

  final String code;
  final String message;
  final Object? data;

  @override
  String toString() => 'MeshError($code): $message';
}

@immutable
class LoraRadio {
  const LoraRadio({required this.id, required this.name, required this.link});

  final String id;
  final String name;
  final String link;
}

@immutable
class RadioHealth {
  const RadioHealth({
    this.reconnects = 0,
    this.searchProfile = '',
    this.paused = false,
    this.failures = 0,
    this.drops = 0,
    this.lastIssue = '',
    this.issueAt = 0,
    this.onlineSince = 0,
    this.retryAt = 0,
    this.ticket = '',
  });
  final bool paused;
  final String searchProfile;
  final int reconnects, failures, drops, issueAt, onlineSince, retryAt;
  final String lastIssue, ticket;

  factory RadioHealth.parse(Object? raw) {
    if (raw is! Map) return const RadioHealth();
    int number(String key) {
      final n = raw[key];
      return n is int && n >= 0 && n <= 8640000000000000 ? n : 0;
    }

    final ticket = raw['ticket'];
    final issue = raw['lastIssue'];
    return RadioHealth(
      reconnects: number('reconnects'),
      searchProfile: switch (raw['searchProfile']) {
        'normal' => 'normal',
        'quiet' => 'quiet',
        'saver' => 'saver',
        _ => '',
      },
      paused: raw['paused'] == true && number('retryAt') > 0,
      failures: number('failures'),
      drops: number('drops'),
      issueAt: number('issueAt'),
      onlineSince: number('onlineSince'),
      retryAt: number('retryAt'),
      lastIssue: issue is String ? issue : '',
      ticket: ticket is String && int.tryParse(ticket) != null ? ticket : '',
    );
  }
}

@immutable
class LoraStatus {
  const LoraStatus({
    required this.state,
    this.radioName,
    this.unread = 0,
    this.selected = false,
    this.health = const RadioHealth(),
    this.link,
    this.own = false,
    this.auto = false,
    this.hopLimit = 5,
    this.error = '',
    this.nearby = 0,
    this.surveyAt = 0,
  });

  factory LoraStatus.fromJson(Map m) {
    final radio = m['radio'];
    return LoraStatus(
      state: m['state'] as String? ?? 'off',
      unread: (m['unread'] as int? ?? 0).clamp(0, 112),
      selected: m['selected'] == true,
      health: RadioHealth.parse(m['recovery']),
      radioName: radio is Map ? radio['name'] as String? : null,
      link: m['link'] as String?,
      own: m['own'] == true,
      auto: m['auto'] == true,
      hopLimit: (m['hopLimit'] as num?)?.toInt() ?? 5,
      error: m['error'] as String? ?? '',
      nearby: (m['nearby'] as num?)?.toInt() ?? 0,
      surveyAt: (m['surveyAt'] as num?)?.toInt() ?? 0,
    );
  }

  static const off = LoraStatus(state: 'off');

  final String state;
  final String? radioName;
  final int unread;
  final bool selected;
  final RadioHealth health;
  final String? link;
  final bool own;
  final bool auto;
  final int hopLimit;
  final String error;
  final int nearby;
  final int surveyAt;
}

@immutable
class RadioNode {
  const RadioNode(this.id, this.heardAt);
  final String id;
  final int heardAt;
  bool hasTime(int now) => heardAt >= 1577836800000 && heardAt <= now;
  bool isRecent(int now) => hasTime(now) && now - heardAt <= 7200000;
  String? timestampLabel(int now) {
    if (!hasTime(now)) return null;
    final dt = DateTime.fromMillisecondsSinceEpoch(heardAt);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(dt.day)}.${two(dt.month)}.${dt.year} ${two(dt.hour)}:${two(dt.minute)}';
  }

  static List<RadioNode> parse(Object? raw) {
    if (raw is! Map) return const [];
    final result = <RadioNode>[];
    for (final e in raw.entries) {
      final num = int.tryParse(e.key.toString(), radix: 10);
      if (num == null || num <= 0 || num >= 0xffffffff || e.value is! int) {
        continue;
      }
      result.add(
        RadioNode('!${num.toRadixString(16).padLeft(8, "0")}', e.value as int),
      );
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    result.sort((a, b) {
      final byTime = (b.hasTime(now) ? b.heardAt : 0).compareTo(
        a.hasTime(now) ? a.heardAt : 0,
      );
      return byTime == 0 ? a.id.compareTo(b.id) : byTime;
    });
    return List.unmodifiable(result);
  }
}

@immutable
class LoraInfo {
  final RadioSnapshot? radio;
  final List<RadioNode> nodes;
  final int? radioHops;
  const LoraInfo({
    this.radio,
    this.nodes = const [],
    this.radioHops,
    required this.state,
    required this.permitted,
    required this.scannedAt,
    required this.seen,
    required this.error,
    required this.tx,
    required this.rx,
  });

  factory LoraInfo.fromJson(Map m) => LoraInfo(
    radio: m['meshtastic'] is Map
        ? RadioSnapshot(m['meshtastic'] as Map)
        : null,
    nodes: RadioNode.parse(m['nodeTimes']),
    radioHops: switch (m['radioHops']) {
      final int v when v >= 0 && v <= 7 => v,
      _ => null,
    },
    state: m['state'] as String? ?? 'off',
    permitted: m['permitted'] == true,
    scannedAt: (m['scannedAt'] as num?)?.toInt() ?? 0,
    seen: [
      for (final r in m['seen'] is List ? m['seen'] as List : const [])
        if (r is Map)
          LoraRadio(
            id: r['id'] as String? ?? '',
            name: r['name'] as String? ?? '',
            link: r['link'] as String? ?? '',
          ),
    ],
    error: m['error'] as String? ?? '',
    tx: (m['tx'] as num?)?.toInt() ?? 0,
    rx: (m['rx'] as num?)?.toInt() ?? 0,
  );

  static const empty = LoraInfo(
    state: 'off',
    permitted: false,
    scannedAt: 0,
    seen: [],
    error: '',
    tx: 0,
    rx: 0,
  );

  final String state;
  final bool permitted;
  final int scannedAt;
  final List<LoraRadio> seen;
  final String error;
  final int tx;
  final int rx;
}

abstract interface class Mesh {
  bool get isNative;
  bool get devCrypto;
  Future<({Uint8List bundle, Uint8List ik})> signalInit();
  Future<String> signalAddContact(Uint8List bundle);
  Future<Uint8List> signalSeal(String tag, Uint8List plaintext);
  Future<({String tag, Uint8List ik, Uint8List plaintext})> signalOpen(
    Uint8List payload,
  );
  Future<Uint8List> signalProof(
    Uint8List ik,
    Uint8List n,
    Uint8List challengerTag,
    Uint8List proverTag,
  );
  Future<String> signalSafetyNumber(Uint8List ik);
  Future<void> signalForget(String tag);
  Future<String> start(Uint8List selfTag);
  Future<int> send(Uint8List packet);
  Future<void> sendApp(String node, Uint8List payload);
  Future<List<Map<String, Object?>>> getNeighbors();
  Future<String> getDiag();
  Future<void> clearDiag();
  Future<void> setHello(String card, bool hidden);
  Future<bool> usbLog(String text);
  Future<List<Map<String, Object?>>> getTransports();
  Future<bool> devConnect(String node, String spec);
  Future<void> devDisconnect(String node, String medium);
  Future<String> getDeviceInfo();
  Future<({bool coded, bool extended})> getBleCaps();
  Future<LoraStatus> loraStatus();
  Future<LoraInfo> loraInfo();
  Future<List<LoraRadio>> loraScan();
  Future<void> loraConnect(String id);
  Future<void> loraDisconnect();
  Future<void> loraAuto(bool enabled);
  Future<bool> loraOnly();
  Future<void> setLoraOnly(bool enabled);
  Future<List<InboxItem>> drainInbox();
  Future<bool> isLocked();
  Future<void> keepAwake(bool on);
  Future<void> endLockedCall();
  Future<Map<String, Object?>?> takeOpen();
  Future<({Uint8List key, bool insecure})> getDbKey();
  Future<String?> selfHash();
  Future<bool> fromPlay();
  Future<void> playUpdate();
  Future<void> installUpdate(String url, String sha256, bool prompt);
  Future<void> requestBatteryExemption();
  Future<void> setAutoUpdate(bool enabled);
  Future<void> requestFullScreen();
  Future<void> startRing();
  Future<void> stopRing();
  Future<Map<String, Object?>?> takeShare();
  Future<Map<String, String>> checkPermissions();
  Future<Map<String, String>> requestPermissions();
  Future<void> dbPut(String store, String key, String? idx, Uint8List value);
  Future<Uint8List?> dbGet(String store, String key);
  Future<bool> dbHas(String store, String key);
  Future<void> dbDel(String store, String key);
  Future<List<String>> dbKeys(String store, {String? prefix});
  Future<List<(String, Uint8List)>> dbAll(String store);
  Future<List<(String, Uint8List)>> dbByIdx(String store, String idx);
  Future<({bool biometric, bool deviceCredential})> authAvailable();
  Future<bool> authenticate(String reason);
  Future<void> setSecure(bool on);
  Future<Map<String, Object?>> backupStatus();
  Future<String> backupEnable();
  Future<String> backupShowCode();
  Future<void> backupDisable();
  Future<String> backupChooseFolder();
  Future<Map<String, Object?>> backupCreate(
    String mode,
    Map<String, Object?> meta,
  );
  Future<Map<String, Object?>> backupRestore(String code);
  Future<void> notify(String title, String body, String? chatId);
  Unsub on(String event, void Function(Map<String, Object?> data) cb);
}

Map<String, Object?> _map(Object? v) => Map<String, Object?>.from(v as Map);

List<Map<String, Object?>> _maps(Object? v) => (v as List).map(_map).toList();

List<(String, Uint8List)> _rows(Object? v) => (v as List)
    .map((r) => ((r as Map)['key'] as String, unb64(r['value'] as String)))
    .toList();

Map<String, Object?> _inbound(Map<String, Object?> e) => {
  'packet': unb64(e['packet'] as String),
  'from': e['from'],
  if (e['rawReceipt'] is String) 'rawReceipt': e['rawReceipt'],
};

/// Android supplies an opaque receipt for retained texts and attachment descriptors.
abstract interface class InboxReceipts {
  Future<void> confirmInbox(String receipt);
}

abstract interface class SignalSessionUpgrade {
  Future<bool> signalSingle(Uint8List peer);
  Future<({String step, Uint8List data})?> signalUpgrade(
    Uint8List peer,
    String step,
    Uint8List data,
  );
}

abstract interface class SignalPreKeys {
  Future<({Uint8List card, Uint8List single})> signalInvite(Uint8List peer);
  Future<String> signalAccept(Uint8List card, Uint8List single);
  Future<bool> signalProtected(Uint8List peer);
  Future<bool> signalValidate(Uint8List card);
}

abstract interface class RecoveryPrivacy {
  Future<void> secureRecovery(bool on);
  Future<void> copyRecovery(String code);
}

/// Restricts the first hop to a known neighbor, the local mesh, or the radio.
abstract interface class RoutedMesh {
  Future<int> sendVia(Uint8List packet, String via);
}

abstract interface class RelayCallAlerts {
  bool get supportsRelayAlerts;
  Future<void> relayCallAlert(
    String peer,
    String id,
    String phase,
    String? title,
    int remaining,
  );
}

abstract interface class SignalEvidence {
  Future<int> signalEvidence(Uint8List peer);
}

abstract interface class PagedHistory {
  Stream<List<(String, Uint8List)>> messagePages(String chatId);
}

class MeshBridge
    implements
        PagedHistory,
        SignalEvidence,
        SignalPreKeys,
        SignalSessionUpgrade,
        RecoveryPrivacy,
        RelayCallAlerts,
        RoutedMesh,
        InboxReceipts,
        Mesh,
        TextRadio,
        ChannelRadio,
        RadioTools,
        AtlasRadio,
        AlertRadio,
        PhotoRadio {
  Future<void> groupNotice(int remaining) async {
    await _call('groupNotice', {'remaining': remaining.toString()});
  }

  MeshBridge({MethodChannel? channel, EventChannel? events})
    : _ch = channel ?? const MethodChannel('ripplo/mesh', JSONMethodCodec()),
      _events =
          events ?? const EventChannel('ripplo/mesh/events', JSONMethodCodec());

  final MethodChannel _ch;
  final EventChannel _events;
  Stream<dynamic>? _stream;

  @override
  bool get isNative => true;

  @override
  bool get devCrypto => false;

  Future<Object?> _call(String method, [Map<String, Object?>? args]) async {
    try {
      return await _ch.invokeMethod<Object?>(
        method,
        args ?? <String, Object?>{},
      );
    } on PlatformException catch (e) {
      throw MeshError(e.code, e.message ?? e.code, e.details);
    }
  }

  Future<void> _ignore(String method, [Map<String, Object?>? args]) async {
    try {
      await _call(method, args);
    } catch (_) {
      return;
    }
  }

  Future<void> _unlessMissing(
    String method, [
    Map<String, Object?>? args,
  ]) async {
    try {
      await _call(method, args);
    } on MissingPluginException {
      return;
    }
  }

  @override
  Future<({Uint8List bundle, Uint8List ik})> signalInit() async {
    final r = _map(await _call('signalInit'));
    return (bundle: unb64(r['bundle'] as String), ik: unb64(r['ik'] as String));
  }

  @override
  Future<({Uint8List card, Uint8List single})> signalInvite(
    Uint8List peer,
  ) async {
    final r = _map(await _call('signalInvite', {'ik': b64(peer)}));
    return (
      card: unb64(r['card'] as String),
      single: unb64(r['single'] as String),
    );
  }

  @override
  Future<String> signalAccept(Uint8List card, Uint8List single) async =>
      _map(
            await _call('signalAccept', {
              'card': b64(card),
              'single': b64(single),
            }),
          )['tag']
          as String;

  @override
  Future<bool> signalProtected(Uint8List peer) async =>
      _map(await _call('signalProtected', {'ik': b64(peer)}))['ok'] == true;

  @override
  Future<int> signalEvidence(Uint8List peer) async =>
      _map(await _call('signalEvidence', {'ik': b64(peer)}))['flags'] as int;

  @override
  Future<bool> signalSingle(Uint8List peer) async =>
      _map(await _call('signalSingle', {'ik': b64(peer)}))['ok'] == true;

  @override
  Future<({String step, Uint8List data})?> signalUpgrade(
    Uint8List peer,
    String step,
    Uint8List data,
  ) async {
    final r = _map(
      await _call('signalUpgrade', {
        'ik': b64(peer),
        'step': step,
        'data': b64(data),
      }),
    );
    if (r['step'] == null) return null;
    return (step: r['step'] as String, data: unb64(r['data'] as String));
  }

  @override
  Future<bool> signalValidate(Uint8List card) async =>
      _map(await _call('signalValidate', {'card': b64(card)}))['ok'] == true;

  @override
  Future<String> signalAddContact(Uint8List bundle) async =>
      _map(await _call('signalAddContact', {'bundle': b64(bundle)}))['tag']
          as String;

  @override
  Future<Uint8List> signalSeal(String tag, Uint8List plaintext) async => unb64(
    _map(
          await _call('signalSeal', {'tag': tag, 'plaintext': b64(plaintext)}),
        )['payload']
        as String,
  );

  @override
  Future<({String tag, Uint8List ik, Uint8List plaintext})> signalOpen(
    Uint8List payload,
  ) async {
    final r = _map(await _call('signalOpen', {'payload': b64(payload)}));
    return (
      tag: r['tag'] as String,
      ik: unb64(r['ik'] as String),
      plaintext: unb64(r['plaintext'] as String),
    );
  }

  @override
  Future<Uint8List> signalProof(
    Uint8List ik,
    Uint8List n,
    Uint8List challengerTag,
    Uint8List proverTag,
  ) async {
    final r = await _call('signalProof', {
      'ik': b64(ik),
      'n': b64(n),
      'challengerTag': b64(challengerTag),
      'proverTag': b64(proverTag),
    });
    return unb64(_map(r)['mac'] as String);
  }

  @override
  Future<String> signalSafetyNumber(Uint8List ik) async =>
      _map(await _call('signalSafetyNumber', {'ik': b64(ik)}))['digits']
          as String;

  @override
  Future<void> signalForget(String tag) async {
    await _call('signalForget', {'tag': tag});
  }

  @override
  Future<String> start(Uint8List selfTag) =>
      startPrivate(selfTag, true, false, false);

  Future<String> startPrivate(
    Uint8List selfTag,
    bool background,
    bool nearbyOff,
    bool directMesh,
  ) async =>
      _map(
            await _call('start', {
              'selfTag': b64(selfTag),
              'background': background,
              'nearbyOff': nearbyOff,
              'directMesh': directMesh,
            }),
          )['nodeTag']
          as String;

  @override
  Future<int> sendVia(Uint8List packet, String via) async =>
      (_map(
                await _call('send', {'packet': b64(packet), 'via': via}),
              )['neighbors']
              as num)
          .toInt();

  @override
  Future<int> send(Uint8List packet) async =>
      (_map(await _call('send', {'packet': b64(packet)}))['neighbors'] as num)
          .toInt();

  @override
  Future<void> sendApp(String node, Uint8List payload) async {
    await _call('sendApp', {'node': node, 'payload': b64(payload)});
  }

  @override
  Future<List<Map<String, Object?>>> getNeighbors() async =>
      _maps(_map(await _call('getNeighbors'))['neighbors']);

  Future<Map<String, Object?>> usageSample(bool reset) async =>
      _map(await _call('usageSample', {'reset': reset}));

  Future<Map<String, Object?>> deviceCheck({required bool media}) async =>
      _map(await _call('deviceCheck212', {'media': media}));

  Future<Map<String, Object?>> inspectArchive(String code, {Map<String, Object?>? attachment}) async {
    final report = _map(await _call('backupRestore', {
      'code': code, 'verifyOnly': true, 'attachment': ?attachment,
    }));
    return report['verified'] == true && !report.containsKey('trial') ? report : const {};
  }

  Future<bool> verifyArchive(String code) async =>
      (await inspectArchive(code))['verified'] == true;

  Future<bool> dbRestoreBlob(String key, Uint8List sealed, String id, String peer,
      Uint8List expected, Uint8List? updated) async =>
      _map(await _call('dbRestoreBlob', {
        'key': key, 'value': b64(sealed), 'id': id, 'peer': peer,
        'expected': b64(expected), if (updated != null) 'message': b64(updated),
      }))['inserted'] == true;

  Future<bool> dbRestoreBlobs(List<RecoveryWrite> rows) async =>
      _map(await _call('dbRestoreBlobs', {
        'rows': [
          for (final row in rows) {
            'key': row.key, 'value': b64(row.sealed), 'id': row.id, 'peer': row.peer,
            'expected': b64(row.expected), if (row.updated != null) 'message': b64(row.updated!),
          },
        ],
      }))['inserted'] == true;

  Future<bool> dbXftpIntent(String id, String peer, Uint8List message,
      Uint8List marker, String key, Uint8List? previous, Uint8List next,
      {required bool undo}) async =>
      _map(await _call('dbXftpIntent', {
        'id': id, 'peer': peer, 'message': b64(message), 'marker': b64(marker),
        'key': key, if (previous != null) 'previous': b64(previous),
        'next': b64(next), 'undo': undo,
      }))['committed'] == true;

  Future<Map<String, bool>> deliveryHealth() async {
    final snapshot = _map(await _call('deliveryHealth'));
    return {
      for (final key in const [
        'meshService',
        'restricted',
        'dataSaver',
        'alerts',
        'idle',
      ])
        if (snapshot[key] case final bool value) key: value,
    };
  }

  @override
  Future<String> getDiag() async {
    try {
      return _map(await _call('getDiag'))['log'] as String;
    } catch (_) {
      return '';
    }
  }

  @override
  Future<void> clearDiag() => _ignore('clearDiag');

  @override
  Future<void> setHello(String card, bool hidden) =>
      _ignore('setHello', {'card': card, 'hidden': hidden});

  @override
  Future<bool> usbLog(String text) async {
    try {
      return _map(await _call('usbLog', {'text': text}))['usb'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<Map<String, Object?>>> getTransports() async {
    try {
      return _maps(_map(await _call('getTransports'))['transports']);
    } catch (_) {
      return [];
    }
  }

  @override
  Future<bool> devConnect(String node, String spec) async {
    try {
      return _map(
            await _call('devConnect', {'node': node, 'spec': spec}),
          )['started'] ==
          true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> devDisconnect(String node, String medium) =>
      _ignore('devDisconnect', {'node': node, 'medium': medium});

  @override
  Future<String> getDeviceInfo() async {
    try {
      return _map(await _call('getDeviceInfo'))['text'] as String;
    } catch (_) {
      return '';
    }
  }

  @override
  Future<({bool coded, bool extended})> getBleCaps() async {
    try {
      final r = _map(await _call('getBleCaps'));
      return (coded: r['coded'] == true, extended: r['extended'] == true);
    } catch (_) {
      return (coded: false, extended: false);
    }
  }

  @override
  Future<LoraStatus> loraStatus() async {
    try {
      return LoraStatus.fromJson(_map(await _call('loraStatus')));
    } catch (_) {
      return LoraStatus.off;
    }
  }

  @override
  Future<LoraInfo> loraInfo() async {
    try {
      return LoraInfo.fromJson(_map(await _call('loraInfo')));
    } catch (_) {
      return LoraInfo.empty;
    }
  }

  @override
  Future<List<LoraRadio>> loraScan() async {
    try {
      return _maps(_map(await _call('loraScan'))['radios'])
          .map(
            (r) => LoraRadio(
              id: r['id'] as String,
              name: r['name'] as String,
              link: r['link'] as String? ?? 'ble',
            ),
          )
          .toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> retryRadioText(String session, int index, int to, int id) async {
    await _call('radioRetry', {
      'session': session,
      'channel': '$index',
      'to': '$to',
      'id': '$id',
    });
  }

  @override
  Future<Map<String, Object?>> radioAlerts([
    Map<String, Object?>? policy,
  ]) async => _map(
    await _call(
      'radioAlerts',
      policy == null ? null : {'save': true, 'policy': policy},
    ),
  );

  Future<bool> screenShield([bool? value]) async {
    final result = _map(await _call('screenShield', {
      if (value != null) 'write': true,
      'enabled': ?value,
    }));
    return result['enabled'] == true;
  }

  Future<Map<String, Object?>> alertStatus({
    bool test = false,
    bool ro = false,
    bool preview = false,
  }) async => _map(await _call('alertStatus', {
    'test': test, 'ro': ro, 'preview': preview,
  }));

  Future<void> notificationOptions(String channel) async {
    await _call('notificationOptions', {'channel': channel});
  }

  @override
  Future<void> radioNotificationSettings() async {
    await _call('radioAlerts', {'settings': true});
  }

  @override
  Future<void> readRadio(String session, List<String> ids) async {
    await _call('readRadio', {'session': session, 'ids': ids});
  }

  @override
  Future<void> radioPhoto(
    String session,
    int channel,
    int to,
    String action, {
    String id = '',
    String data = '',
    String original = '',
  }) async {
    await _call('radioPhoto', {
      'session': session,
      'channel': '$channel',
      'to': '$to',
      'action': action,
      'id': id,
      'data': data,
      'original': original,
    });
  }

  @override
  Future<void> sendRadioPoint(
    String session,
    int index,
    int to,
    int lat,
    int lon,
  ) async {
    await _call('radioPoint', {
      'session': session,
      'channel': '$index',
      'to': '$to',
      'lat': '$lat',
      'lon': '$lon',
    });
  }

  @override
  Future<Map<String, Object?>> radioArchive([int? node]) async =>
      _map(await _call('radioArchive', {if (node != null) 'node': '$node'}));

  @override
  Future<void> clearRadioArchive(int node) async {
    await _call('clearRadioArchive', {'node': '$node'});
  }

  @override
  Future<String> editChannel(
    String session,
    int index,
    String name,
    bool stopUplink,
  ) async {
    final r = _map(
      await _call('editChannel', {
        'session': session,
        'channel': '$index',
        'name': name,
        'stopUplink': stopUplink,
      }).timeout(const Duration(seconds: 35)),
    );
    return r['status'] as String? ?? 'unverified';
  }

  @override
  Future<void> sendRadioText(
    String session,
    int channel,
    int to,
    String text,
  ) async {
    await _call('meshtasticText', {
      'session': session,
      'channel': '$channel',
      'to': '$to',
      'text': text,
    });
  }

  @override
  Future<RadioSnapshot?> radioAtlas() async {
    final raw = _map(await _call('loraAtlas'));
    return raw['session'] is String ? RadioSnapshot(raw) : null;
  }

  @override
  Future<String?> pickGeoJson() async {
    final result = await _call('pickGeoJson');
    return result is Map ? result['geojson'] as String? : null;
  }

  Future<bool> pauseConnection(String ticket) =>
      _changeRetry('loraPauseConnection', ticket);

  Future<bool> retryConnection(String ticket) =>
      _changeRetry('loraRetryConnection', ticket);

  Future<bool> _changeRetry(String method, String ticket) async {
    if ((int.tryParse(ticket) ?? 0) <= 0) return false;
    try {
      return _map(await _call(method, {'ticket': ticket}))['accepted'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> loraConnect(String id) => _ignore('loraConnect', {'id': id});

  @override
  Future<void> loraDisconnect() => _ignore('loraDisconnect');

  @override
  Future<void> loraAuto(bool enabled) =>
      _ignore('loraAuto', {'enabled': enabled});

  @override
  Future<bool> loraOnly() async {
    try {
      return _map(await _call('loraOnly'))['enabled'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> setLoraOnly(bool enabled) =>
      _ignore('setLoraOnly', {'enabled': enabled});

  @override
  Future<void> confirmInbox(String receipt) async {
    await _call('confirmInbox', {'receipt': receipt});
  }

  @override
  Future<List<InboxItem>> drainInbox() async {
    final list = _map(await _call('drainInbox'))['packets'] as List;
    return list.map<InboxItem>((e) {
      final m = _map(e);
      final o = m['opened'];
      if (o is Map) return InboxOpened(_map(o));
      return InboxPacket(
        unb64(m['packet'] as String),
        m['from'] as String,
        m['rawReceipt'] as String?,
      );
    }).toList();
  }

  @override
  Future<bool> isLocked() async {
    try {
      return _map(await _call('isLocked'))['locked'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> keepAwake(bool on) => _ignore('keepAwake', {'on': on});

  @override
  Future<void> endLockedCall() => _ignore('endLockedCall');

  @override
  Future<Map<String, Object?>?> takeOpen() async {
    try {
      final o = _map(await _call('takeOpen'))['open'];
      return o is Map ? _map(o) : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<({Uint8List key, bool insecure})> getDbKey() async => (
    key: unb64(_map(await _call('getDbKey'))['key'] as String),
    insecure: false,
  );

  @override
  Future<String?> selfHash() async =>
      _map(await _call('selfHash'))['sha256'] as String?;

  @override
  Future<bool> fromPlay() async {
    try {
      return _map(await _call('fromPlay'))['play'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> playUpdate() async {
    try {
      await _call('playUpdate');
    } catch (_) {}
  }

  @override
  Future<void> installUpdate(String url, String sha256, bool prompt) async {
    await _call('installUpdate', {
      'url': url,
      'sha256': sha256,
      'prompt': prompt,
    });
  }

  @override
  Future<void> requestBatteryExemption() async {
    await _call('requestBatteryExemption');
  }

  Future<void> setUpdatePolicy(bool enabled, bool wifi) =>
      _unlessMissing('setAutoUpdate', {'enabled': enabled, 'wifiOnly': wifi});

  @override
  Future<void> setAutoUpdate(bool enabled) =>
      _unlessMissing('setAutoUpdate', {'enabled': enabled});

  @override
  Future<void> requestFullScreen() => _unlessMissing('requestFullScreen');

  @override
  Future<void> startRing() => _unlessMissing('startRing');
  Future<void> startRingFor(int ms) =>
      _unlessMissing('startRing', {'remaining': '$ms'});

  @override
  Future<void> stopRing() => _ignore('stopRing');

  @override
  Future<Map<String, Object?>?> takeShare() async {
    try {
      final o = _map(await _call('takeShare'))['share'];
      return o is Map ? _map(o) : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Map<String, String>> checkPermissions() async =>
      Map<String, String>.from(_map(await _call('checkPermissions')));

  @override
  Future<Map<String, String>> requestPermissions() async =>
      Map<String, String>.from(_map(await _call('requestPermissions')));

  @override
  Future<void> dbPut(
    String store,
    String key,
    String? idx,
    Uint8List value,
  ) async {
    await _call('dbPut', {
      'store': store,
      'key': key,
      'idx': ?idx,
      'value': b64(value),
    });
  }

  @override
  Future<Uint8List?> dbGet(String store, String key) async {
    final v = _map(await _call('dbGet', {'store': store, 'key': key}))['value'];
    return v == null ? null : unb64(v as String);
  }

  @override
  Future<bool> dbHas(String store, String key) async {
    final r = _map(await _call('dbHas', {'store': store, 'key': key}));
    return r['found'] as bool;
  }

  @override
  Future<void> dbDel(String store, String key) async {
    await _call('dbDel', {'store': store, 'key': key});
  }

  @override
  Future<List<String>> dbKeys(String store, {String? prefix}) async {
    final r = _map(await _call('dbKeys', {'store': store, 'prefix': ?prefix}));
    return List<String>.from(r['keys'] as List);
  }

  @override
  Future<List<(String, Uint8List)>> dbAll(String store) async =>
      _rows(_map(await _call('dbAll', {'store': store}))['rows']);

  Future<List<bool>> dbGallerySeen(String token, List<String> ids, {bool start = false}) async {
    final result = _map(await _call('dbGallerySeen', {
      'token': token, 'ids': ids, if (start) 'start': true,
    }));
    final repeated = List<bool>.from(result['repeated'] as List);
    if (repeated.length != ids.length) throw const FormatException('Invalid duplicate flags');
    return repeated;
  }

  Future<void> dbGalleryClose(String token) async {
    await _call('dbGallerySeen', {'token': token, 'close': true});
  }

  Future<Uint8List?> dbGalleryHeader(String key) async {
    final data = _map(await _call('dbGet', {
      'store': 'kv', 'key': key, 'galleryHeader': true,
    }))['value'];
    return data == null ? null : unb64(data as String);
  }

  Future<List<String>> dbFileVersions(String peer, List<String> ids) async {
    final result = _map(await _call('dbFileVersions', {'peer': peer, 'ids': ids}));
    final versions = List<String>.from(result['versions'] as List);
    if (versions.length != ids.length ||
        versions.any((v) => v.isNotEmpty && (v.length != 44 || unb64(v).length != 32))) {
      throw const FormatException('Invalid file versions');
    }
    return versions;
  }

  // Only resume with an opaque index token from this query. The database
  // uses SQLite BINARY order on unpadded base64url HMACs.
  @override
  Stream<List<(String, Uint8List)>> messagePages(String chatId) => _messagePages(chatId);

  Stream<List<(String, Uint8List)>> recoveryPages() => _messagePages(null);

  Stream<List<(String, Uint8List)>> _messagePages(String? chatId) async* {
    String? cursor;
    do {
      final result = _map(
        await _call(chatId == null ? 'dbRecoveryPage' : 'dbByIdx', {
          if (chatId != null) ...{
            'store': 'messages',
            'idx': chatId,
            'paged': true,
          },
          'after': ?cursor,
        }),
      );
      final rows = _rows(result['rows']);
      final next = result['next'];
      if (next != null &&
          (next is! String ||
              next.length != 43 ||
              !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(next) ||
              rows.isEmpty ||
              rows.length > 128 ||
              (cursor != null && next.compareTo(cursor) <= 0))) {
        throw const FormatException('Invalid history page');
      }
      yield rows;
      cursor = next as String?;
    } while (cursor != null);
  }

  @override
  Future<List<(String, Uint8List)>> dbByIdx(String store, String idx) async =>
      _rows(_map(await _call('dbByIdx', {'store': store, 'idx': idx}))['rows']);

  @override
  Future<({bool biometric, bool deviceCredential})> authAvailable() async {
    final r = _map(await _call('authAvailable'));
    return (
      biometric: r['biometric'] == true,
      deviceCredential: r['deviceCredential'] == true,
    );
  }

  @override
  Future<bool> authenticate(String reason) async =>
      _map(await _call('authenticate', {'reason': reason}))['ok'] == true;

  @override
  Future<void> setSecure(bool on) async {
    await _call('setSecure', {'on': on});
  }

  @override
  Future<void> secureRecovery(bool on) async {
    await _call('secureRecovery', {'on': on});
  }

  @override
  Future<void> copyRecovery(String code) async {
    await _call('copyRecovery', {'code': code});
  }

  @override
  Future<Map<String, Object?>> backupStatus() async =>
      _map(await _call('backupStatus'));

  @override
  Future<String> backupEnable() async =>
      _map(await _call('backupEnable'))['code'] as String;

  @override
  Future<String> backupShowCode() async =>
      _map(await _call('backupShowCode'))['code'] as String;

  @override
  Future<void> backupDisable() async {
    await _call('backupDisable');
  }

  @override
  Future<String> backupChooseFolder() async =>
      _map(await _call('backupChooseFolder'))['folder'] as String;

  @override
  Future<Map<String, Object?>> backupCreate(
    String mode,
    Map<String, Object?> meta,
  ) async => _map(await _call('backupCreate', {'mode': mode, 'meta': meta}));

  Future<void> inboxReady() async {
    await _call('inboxReady');
  }

  Future<void> backupTransition(String trial, String action) async {
    await _call('backupTransition', {'trial': trial, 'action': action});
  }

  @override
  Future<Map<String, Object?>> backupRestore(String code) async =>
      _map(await _call('backupRestore', {'code': code}));

  @override
  bool get supportsRelayAlerts => Platform.isAndroid;

  Future<void> lockedFrameReady(String id) => _ignore('lockedFrameReady', {'id': id});

  Future<String> presentInternetCall(
    String peer, String id, String? title, int remaining, {bool allowLocked = false}
  ) async {
    try {
      final result = await _call('relayCallAlert', {
        'peer': peer, 'id': id, 'phase': 'ringing', 'allowLocked': allowLocked,
        'remaining': '$remaining', 'title': ?title,
      });
      return _map(result)['presentation'] as String;
    } catch (_) {
      return 'unknown';
    }
  }

  @override
  Future<void> relayCallAlert(
    String peer,
    String id,
    String phase,
    String? title,
    int remaining,
  ) => _ignore('relayCallAlert', {
    'peer': peer,
    'id': id,
    'phase': phase,
    'remaining': '$remaining',
    'title': ?title,
  });

  @override
  Future<void> notify(String title, String body, String? chatId) async {
    await _call('notify', {'title': title, 'body': body, 'chatId': ?chatId});
  }

  Future<void> dismissConversation(String chatId) =>
      _unlessMissing('dismissConversation', {'chatId': chatId});

  Future<void> notifyBuzz(
    String title,
    String body,
    String chatId, {
    bool pulseOnly = false,
  }) async {
    await _call('notify', {
      'buzz': true,
      if (pulseOnly) 'pulseOnly': true,
      'title': title,
      'body': body,
      'chatId': chatId,
    });
  }

  @override
  Unsub on(String event, void Function(Map<String, Object?> data) cb) {
    final sub = (_stream ??= _events.receiveBroadcastStream()).listen((e) {
      if (e is! Map || e['event'] != event) return;
      final d = e['data'];
      final data = d is Map ? _map(d) : <String, Object?>{};
      cb(event == 'packet' ? _inbound(data) : data);
    }, onError: (Object _) {});
    return () => unawaited(sub.cancel());
  }
}

late Mesh mesh;

extension LocalInboxBridge on MeshBridge {
  Future<Map<String, Object?>> openLocalInbox(
    Uint8List payload,
    bool lora,
  ) async => _map(
    await _call('signalOpen', {
      'payload': b64(payload),
      'localInbox': true,
      'fromLora': lora,
    }),
  );
  Future<void> releaseInbox(String receipt) async {
    await _call('confirmInbox', {'receipt': receipt, 'release': true});
  }
}
