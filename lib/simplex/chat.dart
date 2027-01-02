import 'dart:convert';
import 'dart:io';

import 'native.dart';
import 'transport_policy.dart';

part 'relay_pool.dart';
part 'xftp.dart';

typedef SxContact = ({
  int id,
  int connection,
  int latest,
  String name,
  int unread,
});
typedef RoomRoster = ({String self, Map<String, String> names});
typedef RoomSignal = ({String member, SxText item});
const roomPrefix = 'Messenger-GroupAV1:';
typedef SxText = ({
  int id,
  bool mine,
  String body,
  String status,
  DateTime time,
});
typedef SxPolicy = ({
  int id,
  String text,
  String providers,
  List<int> requiredIds,
});

class SxException implements Exception {
  const SxException(this.code);
  final String code;
  @override
  String toString() => 'SimpleX ($code)';
}

/// Only structured values cross the command boundary. Never concatenate
/// message text or profile fields into the SimpleX CLI grammar.
class SimplexChat {
  SimplexChat(this._transport, {this.filesFolder, this.operatorTerms});
  final String? operatorTerms;
  bool _verifiedProxy = false;
  PrivateTransport? _configuredProxyTransport;
  bool Function()? _proxyCurrent;
  bool _privateStartUncertain = false;
  PrivateTransport? get configuredProxyTransport =>
      _proxyLive ? _configuredProxyTransport : null;

  // A verified readback is not a permanent authorization. A provider whose
  // generation or health is lost immediately revokes the command gate.
  // Never allow a later true value to revive a previously retired lease.
  bool get _proxyLive {
    if (!_verifiedProxy) return false;
    try {
      if (_proxyCurrent?.call() == true) return true;
    } catch (_) {
      // Loss of evidence is a closed route.
    }
    revokeProxy();
    return false;
  }
  int _proxyGeneration = 0;
  bool _proxyConfiguring = false;

  // Revocation is immediate; a stale asynchronous SDK readback cannot
  // authorize future sends after a profile or connection generation changes.
  void revokeProxy() {
    _proxyGeneration++;
    _verifiedProxy = false;
    _configuredProxyTransport = null;
    _proxyCurrent = null;
  }
  // Preset operators apply one allowance across all queues of the same
  // recipient. The production SDK may contact a public server even when
  // our own receive queue is private. Do not infer this from local hosts.
  static const presetPendingLimit = 128;
  int? get pendingLimit => presetPendingLimit;

  final String? filesFolder;
  bool filesReady = false;
  final SimplexTransport _transport;
  int? _uid;
  String? name;
  bool running = false;

  // Inspect only the structured error chain, never message or SDP text.
  static bool _restricted(Object? error) {
    if (error is! Map) return false;
    const restricted = {'quota', 'blocked', 'prohibited', 'suspended'};
    for (final key in ['type', 'errorType', 'agentError', 'error', 'smpErr', 'xftpErr']) {
      final value = error[key];
      if (value is String && restricted.contains(value.toLowerCase())) return true;
      if (value is Map && _restricted(value)) return true;
    }
    return false;
  }

  Future<Map> _ask(String cmd, Set<String> expected) async {
    // Permit local account preparation and shutdown before Tor verification.
    // Every other command (including SMP, call signaling and XFTP) needs
    // both a verified proxy and a started session on preset infrastructure.
    if (operatorTerms != null && (!running || !_proxyLive)) {
      final local = const {'/_conditions', '/_operators', '/network', '/_stop'}.contains(cmd) ||
          cmd.startsWith('/_servers ') || // Restore the SDK pool even during shutdown.
          cmd.startsWith('/_create user ') ||
          cmd.startsWith('/_accept_conditions ') ||
          cmd.startsWith('/_network {') ||
          cmd.startsWith('/_temp_folder ') ||
          cmd.startsWith('/_files_folder ') ||
          (cmd == '/_start main=on' && _proxyLive);
      if (!local) throw StateError('Tor required');
    }
    final raw = await _transport.command(cmd);
    if (_restricted(raw['error'])) throw const SxException('sxBlocked');
    final r = raw['result'];
    if (r is! Map || !expected.contains(r['type'])) {
      throw const SxException('sxRequestFailed');
    }
    return r;
  }

  Future<SxPolicy> prepare() async {
    final current = await _transport.command('/u');
    if (current['result']?['type'] == 'activeUser') {
      _identify(current['result']['user']);
    } else if (current['error']?['errorType']?['type'] != 'noActiveUser') {
      throw const SxException('sxUnavailable');
    }
    final rules = await _ask('/_conditions', {'usageConditions'});
    final ops = await _ask('/_operators', {'serverOperatorConditions'});
    final enabled = (ops['conditions']['serverOperators'] as List)
        .whereType<Map>()
        .where((o) => o['enabled'] == true)
        .toList();
    final text = rules['conditionsText'] as String;
    final ids = <int>{};
    if (enabled.isEmpty ||
        text.trim().isEmpty ||
        enabled.any((op) =>
            op['operatorId'] is! int ||
            !ids.add(op['operatorId'] as int) ||
            op['tradeName'] is! String ||
            (op['tradeName'] as String).trim().isEmpty ||
            !const {'accepted', 'required'}.contains(
              op['conditionsAcceptance']?['type'],
            ))) {
      throw const SxException('sxUnavailable');
    }
    return (
      id: rules['usageConditions']['conditionsId'] as int,
      text: operatorTerms ?? text,
      providers: enabled.map((o) => o['tradeName']).join(', '),
      requiredIds: [
        for (final op in enabled)
          if (op['conditionsAcceptance']?['type'] != 'accepted')
            op['operatorId'] as int,
      ],
    );
  }

  void _identify(Map user) {
    _uid = user['userId'] as int;
    name = user['localDisplayName'] as String;
  }

  Future<void> create(String alias) async {
    if (_uid != null ||
        alias.trim().isEmpty ||
        alias.length > 40 ||
        alias.contains(RegExp(r'[\x00-\x1f]'))) {
      throw const SxException('sxBadName');
    }
    final user = jsonEncode({
      'profile': {'displayName': alias.trim(), 'fullName': ''},
      'pastTimestamp': false,
      'userChatRelay': false,
    });
    try {
      final result = await _ask('/_create user $user', {'activeUser'});
      _identify(result['user']);
    } on SxException {
      throw const SxException('sxBadName');
    }
  }

  Future<void> accept(SxPolicy policy) async {
    // The operator set or terms can change while the dialog is open.
    final current = await prepare();
    if (policy.id != current.id ||
        policy.text != current.text ||
        policy.providers != current.providers ||
        policy.requiredIds.join(',') != current.requiredIds.join(',')) {
      throw const SxException('sxRequestFailed');
    }
    if (current.requiredIds.isEmpty) return;
    await _ask(
      '/_accept_conditions ${current.id} ${current.requiredIds.join(',')}',
      {'serverOperatorConditions'},
    );
  }

  Future<void> start() async {
    if (operatorTerms != null && !_proxyLive) throw StateError('Tor required');
    if (_uid == null) throw const SxException('sxBadName');
    // Keep SMP usable even if private attachment storage is unavailable.
    if (filesFolder != null && !filesReady) {
      try {
        await configureFiles();
      } catch (_) {
        filesReady = false;
      }
    }
    // If a protected start is dispatched but the result is uncertain, an
    // explicit native stop is still required before another proxy may start.
    _privateStartUncertain = operatorTerms != null ||
        (_configuredProxyTransport != null &&
            _configuredProxyTransport != PrivateTransport.tor);
    await _ask('/_start main=on', {'chatStarted', 'chatRunning'});
    running = true;
    _privateStartUncertain = false;
  }

  Future<void> stop() async {
    revokeProxy();
    if (!running && !_privateStartUncertain) return;
    await _ask('/_stop', {'chatStopped'});
    running = false;
    _privateStartUncertain = false;
  }

  Future<void> network(String transport, {required bool online}) async {
    if (operatorTerms != null && !online && (!running || !_proxyLive)) return;
    final info = jsonEncode({'networkType': transport, 'online': online});
    await _ask('/_network info $info', {'cmdOk'});
  }

  /// Audit the running public SDK without changing its proxy or subscriptions.
  /// A delayed readback cannot revoke a replacement engine generation.
  Future<bool> auditPublicTor(int port, Duration limit) async {
    if (operatorTerms == null || !running ||
        configuredProxyTransport != PrivateTransport.tor) { return false; }
    final generation = _proxyGeneration;
    try {
      final result = await _ask('/network', {'networkConfig'}).timeout(limit);
      if (generation != _proxyGeneration || !running) return false;
      final config = result['networkConfig'];
      if (config is Map && port > 0 && port <= 65535 &&
          SmpProxyConfig.tor(port).matches(config) &&
          configuredProxyTransport == PrivateTransport.tor) { return true; }
    } catch (_) {
      // A timeout or malformed response provides no usable route evidence.
    }
    if (generation == _proxyGeneration) revokeProxy();
    return false;
  }

  Future<void> reconnect() async {
    await _ask('/reconnect', {'cmdOk'});
  }

  Future<String> submission(int contact, int item) async {
    final reply = await _ask('/_get item info @$contact $item', {
      'chatItemInfo',
    });
    final saved = reply['chatItem']['chatItem']['meta'];
    if (saved['itemId'] != item) throw const SxException('sxRequestFailed');
    final status = saved['itemStatus'] as Map;
    if (_restricted(status['agentError'])) return 'sndQuota';
    return status['type'] as String;
  }

  Stream<void>? get activity =>
      _transport is ActivityTransport ? _transport.activity : null;

  Future<bool> changed() => _transport.drain();

  Future<void> _config = Future.value();

  Future<List<String>> relayHosts() async {
    await _config;
    final pool = await _RelayPool.load(this);
    return pool.hosts.toList();
  }

  // The list of contacts is a local snapshot. A ready connection can still
  // have a pending, failed or unknown SMP receive subscription.
  Future<bool?> subscription(int id, int connection) async {
    final info = await _ask('/_info @$id', {'contactInfo'});
    final contact = info['contact'];
    if (contact?['contactId'] != id ||
        contact?['activeConn']?['connId'] != connection) {
      return null;
    }
    final stats = info['connectionStats_'];
    final queues = stats?['rcvQueuesInfo'];
    if (queues is! List || queues.isEmpty) return null;
    final states = queues
        .whereType<Map>()
        .map((q) => q['subStatus']?['type'])
        .toList();
    if (states.contains('active')) return true;
    if (states.length != queues.length ||
        states.any(
          (x) => !const {
            'pending',
            'inactive',
            'error',
            'disconnected',
          }.contains(x),
        )) {
      return null;
    }
    return false;
  }

  Future<Set<String>> contactServers(int id) async {
    final info = await _ask('/_info @$id', {'contactInfo'});
    final stats = info['connectionStats_'] as Map;
    return {
      for (final side in ['rcv', 'snd'])
        for (final q in stats['${side}QueuesInfo'] as List)
          _host(q['${side}Server'] as String),
    };
  }

  // Serialise invitations and joins so a temporary queue selection for one
  // peer cannot influence the next. Sending uses the existing queue address.
  Future<T> _openOn<T>(String? host, Future<T> Function() open) {
    final result = _config.then((_) async {
      if (host == null) return open();
      final pool = await _RelayPool.load(this);
      return pool.onServer(this, host, open);
    });
    _config = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<({int connection, String link})> invite({String? host}) =>
      _openOn(host, _invite);

  Future<({int connection, String link})> _invite() async {
    final r = await _ask('/_connect $_uid incognito=on', {'invitation'});
    final link = r['connLinkInvitation'];
    return (
      connection: r['connection']['pccConnId'] as int,
      link: link['connFullLink'] as String,
    );
  }

  static bool validLink(String s) =>
      s.length <= 16384 &&
      RegExp(
        r'^(?:simplex:/|https://[a-zA-Z0-9.-]+(?::[0-9]{1,5})?/)(?:invitation|i)#[!-~]+$',
      ).hasMatch(s) &&
      !s.contains(RegExp(r'[\s\x00]'));

  Future<int> join(String raw, {String? host}) =>
      _openOn(host, () => _join(raw));

  Future<int> _join(String raw) async {
    final link = raw.trim();
    if (!validLink(link)) throw const SxException('sxBadLink');
    final p = await _ask('/_connect plan $_uid $link', {'connectionPlan'});
    final plan = p['connectionPlan'];
    if (plan['type'] != 'invitationLink' ||
        plan['invitationLinkPlan']?['type'] != 'ok') {
      throw const SxException('sxBadLink');
    }
    final full = p['connLink']['connFullLink'] as String;
    if (!validLink(full)) throw const SxException('sxBadLink');
    final joined = await _ask('/_connect $_uid incognito=on $full', {
      'sentConfirmation',
    });
    return joined['connection']['pccConnId'] as int;
  }

  Future<List<SxContact>> contacts() async {
    final r = await _ask('/_get chats $_uid pcc=on', {'apiChats'});
    final out = <SxContact>[];
    for (final chat in r['chats'] as List) {
      final info = chat['chatInfo'];
      if (info['type'] != 'direct') continue;
      final c = info['contact'];
      if (c['activeConn']?['connStatus']?['type'] != 'ready' ||
          c['chatDeleted'] == true) {
        continue;
      }
      out.add((
        id: c['contactId'] as int,
        connection: c['activeConn']['connId'] as int,
        latest: (chat['chatItems'] as List).isEmpty
            ? 0
            : chat['chatItems'].last['meta']['itemId'] as int,
        name: c['localDisplayName'] as String,
        unread: chat['chatStats']['unreadCount'] as int,
      ));
    }
    return out;
  }

  // Only the alternate account uses negative UI IDs for group chats.
  Future<List<SxContact>> alternateGroups() async {
    final r = await _ask('/_get chats $_uid pcc=on', {'apiChats'});
    final groups = <SxContact>[];
    for (final item in r['chats'] as List) {
      final info = item['chatInfo'];
      if (info['type'] != 'group') continue;
      final g = info['groupInfo'];
      if (!{
        'connected',
        'creator',
        'complete',
      }.contains(g['membership']['memberStatus'])) {
        continue;
      }
      final id = g['groupId'] as int;
      if (id <= 0) continue;
      final items = item['chatItems'] as List;
      groups.add((
        id: -id,
        connection: 0,
        latest: items.isEmpty ? 0 : items.last['meta']['itemId'] as int,
        name: g['localDisplayName'] as String,
        unread: item['chatStats']['unreadCount'] as int,
      ));
    }
    return groups;
  }

  Future<int> createAlternateGroup(String name) async {
    if (name.trim().isEmpty ||
        name.length > 40 ||
        name.contains(RegExp(r'[\x00-\x1f]'))) {
      throw const FormatException();
    }
    final data = jsonEncode({'displayName': name.trim(), 'fullName': ''});
    final r = await _ask('/_group $_uid incognito=on $data', {'groupCreated'});
    return -(r['groupInfo']['groupId'] as int);
  }

  Future<String> alternateGroupLink(int id, {bool create = false}) async {
    if (id >= 0) throw const FormatException();
    final r = await _ask(
      create ? '/_create link #${-id} member' : '/_get link #${-id}',
      {'groupLinkCreated', 'groupLink'},
    );
    return r['groupLink']['connLinkContact']['connFullLink'] as String;
  }

  Future<void> joinAlternateGroup(String raw) async {
    final link = raw.trim();
    if (link.length > 4096 ||
        !RegExp(r'^simplex:/contact#[!-~]+$').hasMatch(link)) {
      throw const FormatException();
    }
    final r = await _ask('/_connect plan $_uid $link', {'connectionPlan'});
    final plan = r['connectionPlan'];
    if (plan['type'] != 'groupLink' || plan['groupLinkPlan']['type'] != 'ok') {
      throw const FormatException();
    }
    await _ask('/_connect $_uid incognito=on $link', {'sentInvitation'});
  }

  static String _destination(int id) => id < 0 ? '#${-id}' : '@$id';
  Future<RoomRoster> roomRoster(int id) async {
    if (id >= 0) throw ArgumentError();
    final group = (await _ask('/_members #${-id}', {'groupMembers'}))['group'];
    final own = group['groupInfo']['membership'];
    final names = <String, String>{};
    for (final m in [own, ...group['members']]) {
      if (!{'connected', 'creator', 'complete'}.contains(m['memberStatus'])) {
        continue;
      }
      if (m['memberRole'] == 'observer') continue;
      names[m['memberId'] as String] = m['localDisplayName'] as String;
    }
    final self = own['memberId'] as String;
    if (!names.containsKey(self)) throw const SxException('inactiveMember');
    return (self: self, names: names);
  }

  Future<List<RoomSignal>> roomSignals(int id) async {
    if (id >= 0) throw ArgumentError();
    final r = await _ask('/_get chat #${-id} count=100', {'apiChat'});
    final signals = <RoomSignal>[];
    for (final row in r['chat']['chatItems']) {
      final sender = row['chatDir']?['groupMember']?['memberId'];
      final meta = row['meta'], content = row['content'];
      if (sender is! String ||
          meta['itemDeleted'] != null ||
          content['type'] != 'rcvMsgContent') {
        continue;
      }
      final msg = content['msgContent'];
      final body = msg['text'];
      if (msg['type'] != 'text' ||
          body is! String ||
          !body.startsWith(roomPrefix)) {
        continue;
      }
      signals.add((
        member: sender,
        item: (
          id: meta['itemId'] as int,
          mine: false,
          body: body,
          status: '',
          time: DateTime.parse(meta['itemTs']).toLocal(),
        ),
      ));
    }
    return signals;
  }

  Future<List<SxText>> history(int id, {int? after}) async {
    final page = after == null ? '' : 'after=$after ';
    final r = await _ask('/_get chat ${_destination(id)} ${page}count=100', {
      'apiChat',
    });
    final items = r['chat']['chatItems'] as List;
    final texts = <SxText>[];
    for (final item in items) {
      final content = item['content'];
      final meta = item['meta'];
      if (!const {'sndMsgContent', 'rcvMsgContent'}.contains(content['type']) ||
          meta['itemDeleted'] != null) {
        continue;
      }
      final text = content['msgContent'];
      if (id < 0 &&
          text['type'] == 'text' &&
          (text['text'] as String).startsWith(roomPrefix)) {
        continue;
      }
      texts.add((
        id: meta['itemId'] as int,
        mine: content['type'] == 'sndMsgContent',
        body: text['type'] != 'text'
            ? ''
            : id < 0 && content['type'] == 'rcvMsgContent'
            ? '${item['chatDir']?['groupMember']?['localDisplayName'] ?? '…'} · ${text['text']}'
            : text['text'] as String,
        status: meta['itemStatus']['type'] as String,
        time: DateTime.parse(meta['itemTs'] as String).toLocal(),
      ));
    }
    return texts;
  }

  // Include non-message rows in the cursor so a page of control events
  // cannot block messages that arrived while this phone was disconnected.
  // Only an exclusive upper bound for bootstrap. Never a delivery cursor.
  // Keep no message bodies while a slow first scan yields to the next tick.
  final _bootstrapBefore = <int, int>{};

  Future<({int cursor, List<String> frames})> packets(int id, int after) async {
    final elapsed = Stopwatch()..start();
    var lastReadMs = 0;
    Future<List> page(String range) async {
      final start = elapsed.elapsedMilliseconds;
      final result = await _ask('/_get chat @$id ${range}count=100', {
        'apiChat',
      });
      lastReadMs = elapsed.elapsedMilliseconds - start;
      return result['chat']['chatItems'] as List;
    }

    // Use the same forward range as history(). Zero is not a valid item ID.
    final resume = _bootstrapBefore.remove(id);
    var items = await page(
      after > 0
          ? 'after=$after '
          : resume == null
          ? ''
          : 'before=$resume ',
    );
    if (after == 0 && resume != null && items.isEmpty) {
      // The boundary was deleted while suspended. Rediscover it next time.
      return (cursor: 0, frames: const <String>[]);
    }
    while (after == 0 && items.length == 100) {
      final first = items.first['meta']['itemId'] as int;
      if (first <= 0) throw const SxException('sxRequestFailed');
      // Yield before the next read would exceed the 5s handoff deadline.
      if (elapsed.elapsedMilliseconds >= 4000 ||
          elapsed.elapsedMilliseconds + lastReadMs >= 4700) {
        if (_bootstrapBefore.length >= 128) {
          _bootstrapBefore.remove(_bootstrapBefore.keys.first);
        }
        // Re-read its first item so the oldest page is never skipped.
        _bootstrapBefore[id] = items[1]['meta']['itemId'] as int;
        return (cursor: 0, frames: const <String>[]);
      }
      final older = await page('before=$first ');
      if (older.isEmpty) break;
      if (older.first['meta']['itemId'] >= first) {
        throw const SxException('sxRequestFailed');
      }
      items = older;
    }
    final out = <String>[];
    var cursor = after;
    for (final item in items) {
      if (item['meta']['itemId'] <= after) continue;
      final meta = item['meta'];
      final itemId = meta['itemId'] as int;
      if (itemId > cursor) cursor = itemId;
      final content = item['content'];
      if (meta['itemDeleted'] != null || content['type'] != 'rcvMsgContent') {
        continue;
      }
      final message = content['msgContent'];
      final text = message['text'];
      if (text is! String || text.length > 12000) continue;
      if (message['type'] == 'file' &&
          text.startsWith('X1.') &&
          item['file']?['fileProtocol'] == 'xftp') {
        // Only a native file item can enter the file path. Its local IDs
        // are never taken from peer-supplied caption fields.
        out.add('X1.$itemId.${text.substring(3)}');
      } else if (message['type'] == 'text' &&
          text.startsWith('M1.') &&
          !text.substring(3).contains('.')) {
        out.add(text.substring(3));
      } else if (message['type'] == 'text' &&
          (text.startsWith('J1.') ||
              text.startsWith('A1.') ||
              text.startsWith('J2.') ||
              text.startsWith('A2.'))) {
        out.add(text);
      }
    }
    return (cursor: cursor, frames: out);
  }

  // Reserve space for the SimpleX message envelope. Count escaped UTF-8
  // bytes, not UTF-16 code units. The native engine checks the final frame.
  static bool _fitsMessage(String text) =>
      text.length <= 12000 && utf8.encode(jsonEncode(text)).length <= 12002;

  Future<int> send(int id, String text) async {
    if (text.trim().isEmpty || !_fitsMessage(text)) {
      throw const SxException('sxInvalidText');
    }
    final msg = jsonEncode([
      {
        'msgContent': {'type': 'text', 'text': text},
      },
    ]);
    final result = await _ask(
      '/_send ${_destination(id)} live=off ttl=default sign=off json $msg',
      {'newChatItems'},
    );
    return result['chatItems'].single['chatItem']['meta']['itemId'] as int;
  }

  Future<void> read(int id, Iterable<int> ids) async {
    if (ids.isNotEmpty) {
      await _ask('/_read chat items @$id ${ids.join(',')}', {
        'cmdOk',
        'itemsReadForChat',
      });
    }
  }

  /// Configure SimpleX before /_start. Never assume a command acknowledgment
  /// means the effective transport matches the requested proxy policy.
  Future<void> configureProxy(int? port) async {
    revokeProxy();
    if (operatorTerms != null && port == null) throw StateError('Tor required');
    if (running || _privateStartUncertain || (port != null && (port < 1 || port > 65535))) {
      throw StateError('invalid proxy transition');
    }
    await _configureChecked(SmpProxyConfig.tor(port), () => true);
  }

  /// Candidate activation point for a verified native provider. The caller
  /// must stop the SDK first and supply live generation/profile evidence.
  /// This is not called by the production coordinator until the provider
  /// has passed actual public-route verification.
  Future<void> configureLokinetProxy(int port, {
    required TransportProfile profile,
    required LokinetReadiness readiness,
    required String username,
    required String password,
    required bool Function() current,
  }) async {
    revokeProxy();
    if (profile == TransportProfile.maximum || running || _privateStartUncertain || !current()) {
      throw StateError('invalid protected proxy transition');
    }
    final policy = SmpProxyConfig.lokinet(port, readiness,
        username: username, password: password);
    await _configureChecked(policy, current);
  }

  /// Veilid's peer RPC alone cannot authorize an SMP/XFTP route. Only
  /// Performance may migrate to an authenticated, verified gateway, while
  /// stopped, with current generation evidence and exact SDK readback.
  Future<void> configureVeilidProxy(int port, {
    required TransportProfile profile,
    required VeilidReadiness readiness,
    required String username,
    required String password,
    required bool Function() current,
  }) async {
    revokeProxy();
    if (profile != TransportProfile.performance || running || _privateStartUncertain || !current()) {
      throw StateError('invalid protected proxy transition');
    }
    final policy = SmpProxyConfig.veilid(port, readiness,
        username: username, password: password);
    await _configureChecked(policy, current);
  }

  Future<void> _configureChecked(
      SmpProxyConfig policy, bool Function() current) async {
    if (_proxyConfiguring) throw StateError('proxy transition already pending');
    _proxyConfiguring = true;
    final generation = _proxyGeneration;
    void check() {
      if (running || generation != _proxyGeneration || !current()) {
        throw StateError('retired proxy transition');
      }
    }
    Future<Map> read() async {
      final result = await _ask('/network', {'networkConfig'});
      return result['networkConfig'] as Map;
    }

    try {
      check();
      final config = policy.apply(await read());
      check();
      await _ask('/_network ${jsonEncode(config)}', {'cmdOk'});
      check();
      final actual = await read();
      check();
      if (!policy.matches(actual)) {
        throw StateError('unconfirmed proxy policy');
      }
      _verifiedProxy = policy.port != null;
      _configuredProxyTransport = _verifiedProxy ? policy.transport : null;
      _proxyCurrent = _verifiedProxy ? current : null;
    } finally {
      _proxyConfiguring = false;
    }
  }
}

