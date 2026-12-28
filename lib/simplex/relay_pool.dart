part of 'chat.dart';

// Queue identifiers and keys are bound to their SMP server. The list is
// used when creating independent queues, never to rewrite an existing URL.
String _host(String uri) => uri.split('@').last.split(',').first.toLowerCase();

class _RelayPool {
  final List groups;
  final Set<String> hosts;
  _RelayPool(this.groups, this.hosts);

  static bool _storage(Map group) {
    final operator = group['operator'];
    return operator == null ||
        (operator['enabled'] == true &&
            operator['smpRoles']?['storage'] == true);
  }

  static Iterable<Map> _servers(List groups) sync* {
    for (final group in groups.whereType<Map>().where(_storage)) {
      for (final s in (group['smpServers'] as List).whereType<Map>()) {
        if (s['deleted'] != true && s['server'] is String) yield s;
      }
    }
  }

  static Future<_RelayPool> load(SimplexChat chat) async {
    final response = await chat._ask('/_servers ${chat._uid}', {'userServers'});
    final groups = response['userServers'] as List;
    final servers = _servers(groups).toList();
    // An explicitly configured private pool must never leak to public SMP.
    final custom = servers.any(
      (s) => s['preset'] != true && s['enabled'] == true,
    );
    // Reading the pool must never opt a user into disabled servers. The
    // v7.1.7 presets reserve SMP 4/5/6 for chat relays and old short links.
    // Earlier Messenger builds enabled them for standby queues as well.
    final hosts = <String>{};
    for (final s in servers.where((s) => s['enabled'] == true)) {
      final host = _host(s['server']);
      if (custom) {
        if (s['preset'] != true) hosts.add(host);
      } else if (s['preset'] == true &&
          RegExp(
            r'^smp(8|9|10|11|12|14|15|16|17|18|19)\.simplex\.im(:[0-9]+)?$',
          ).hasMatch(host)) {
        hosts.add(host);
      }
    }
    return _RelayPool(groups, hosts);
  }

  Future<void> _apply(SimplexChat chat, List list) async {
    await chat._ask('/_servers ${chat._uid} ${jsonEncode(list)}', {'cmdOk'});
  }

  Future<T> onServer<T>(
    SimplexChat chat,
    String? host,
    Future<T> Function() open,
  ) async {
    if (host == null) return open();
    if (!hosts.contains(host)) throw const SxException('sxUnavailable');
    final pinned = jsonDecode(jsonEncode(groups)) as List;
    for (final s in _servers(pinned)) {
      s['enabled'] = _host(s['server']) == host && s['enabled'] == true;
    }
    await _apply(chat, pinned);
    try {
      return await open();
    } finally {
      await _apply(chat, groups);
    }
  }
}
