import 'dart:convert';

import 'native.dart';

typedef SxContact = ({
  int id,
  int connection,
  int latest,
  String name,
  int unread,
});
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
  SimplexChat(this._transport);
  final SimplexTransport _transport;
  int? _uid;
  String? name;
  bool running = false;

  Future<Map> _ask(String cmd, Set<String> expected) async {
    final raw = await _transport.command(cmd);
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
    if (enabled.isEmpty || text.isEmpty) {
      throw const SxException('sxUnavailable');
    }
    return (
      id: rules['usageConditions']['conditionsId'] as int,
      text: text,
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
    if (policy.requiredIds.isEmpty) return;
    await _ask(
      '/_accept_conditions ${policy.id} ${policy.requiredIds.join(',')}',
      {'serverOperatorConditions'},
    );
  }

  Future<void> start() async {
    if (_uid == null) throw const SxException('sxBadName');
    await _ask('/_start main=on', {'chatStarted', 'chatRunning'});
    running = true;
  }

  Future<void> stop() async {
    if (!running) return;
    await _ask('/_stop', {'chatStopped'});
    running = false;
  }

  Future<bool> changed() => _transport.drain();

  Future<({int connection, String link})> invite() async {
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

  Future<int> join(String raw) async {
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

  Future<List<SxText>> history(int id, {int? after}) async {
    final page = after == null ? '' : 'after=$after ';
    final r = await _ask('/_get chat @$id ${page}count=100', {'apiChat'});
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
      texts.add((
        id: meta['itemId'] as int,
        mine: content['type'] == 'sndMsgContent',
        body: text['type'] == 'text' ? text['text'] as String : '',
        status: meta['itemStatus']['type'] as String,
        time: DateTime.parse(meta['itemTs'] as String).toLocal(),
      ));
    }
    return texts;
  }

  // Include non-message rows in the cursor so a page of control events
  // cannot block messages that arrived while this phone was disconnected.
  Future<({int cursor, List<String> frames})> packets(int id, int after) async {
    // after=0 is not a valid item ID. On first contact find the oldest
    // pending page instead of discarding messages beyond the newest 100.
    Future<List> page(String range) async {
      final result = await _ask('/_get chat @$id ${range}count=100', {
        'apiChat',
      });
      return result['chat']['chatItems'] as List;
    }

    var items = await page('');
    while (items.length == 100 && items.first['meta']['itemId'] > after) {
      final older = await page('before=${items.first['meta']['itemId']} ');
      if (older.isEmpty || older.last['meta']['itemId'] <= after) break;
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
      if (message['type'] != 'text') continue;
      final text = message['text'] as String;
      if (text.startsWith('M1.') && text.length <= 12000) {
        out.add(text.substring(3));
      }
    }
    return (cursor: cursor, frames: out);
  }

  Future<void> send(int id, String text) async {
    if (text.trim().isEmpty || text.length > 12000) {
      throw const SxException('sxInvalidText');
    }
    final msg = jsonEncode([
      {
        'msgContent': {'type': 'text', 'text': text},
      },
    ]);
    await _ask('/_send @$id live=off ttl=default sign=off json $msg', {
      'newChatItems',
    });
  }

  Future<void> read(int id, Iterable<int> ids) async {
    if (ids.isNotEmpty) {
      await _ask('/_read chat items @$id ${ids.join(',')}', {
        'cmdOk',
        'itemsReadForChat',
      });
    }
  }
}
