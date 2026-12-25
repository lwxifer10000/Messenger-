import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../core/app_state.dart';
import '../translations.dart' show t;

const bubbleChannel = MethodChannel('messenger/bubbles');

/// The bubble is a view of the existing authenticated session. It cannot
/// unlock the app, read the database, or select a different transport.
class ChatBubbles {
  ChatBubbles(
    this.state,
    this.guard,
    this.locked,
    this.send, {
    this.load,
    this.palette,
    this.quote,
    this.onSeen,
  });
  final Future<void> Function(String)? load;
  final Map<String, int> Function()? palette;
  final Future<Msg> Function(String, String, String)? quote;
  final void Function(String, Set<String>)? onSeen;
  List<Map<String, Object>>? _history;
  final RipploState state;
  final Listenable guard;
  final bool Function() locked;
  final Future<Msg> Function(String, String) send;
  String? _watch;
  Object? _last;
  bool _sending = false;

  Chat? _chat(String id) {
    if (!state.ready || state.profile == null || state.devCrypto) return null;
    final chat = state.chats.where((c) => c.id == id).firstOrNull;
    if (chat == null ||
        chat.vaultHidden ||
        chat.excluded ||
        chat['alerts'] == 'off') {
      return null;
    }
    if (chat.type == 'direct') {
      final peer = state.contact(id);
      if (peer == null || peer.conflict || (peer.request ?? '').isNotEmpty) {
        return null;
      }
    } else if (chat.type != 'group') {
      return null;
    }
    return chat;
  }

  bool eligible(String id) => _chat(id) != null;

  ({String name, String preview, bool canReply, String? avatar})? snapshot(
    String id, {
    bool expanded = false,
  }) {
    if (locked() ||
        state.lockedCall ||
        state.settings.maximum ||
        ((state.settings.appLock || state.settings.privateAlerts) &&
            !(expanded && state.settings.expandedChat))) {
      return null;
    }
    final chat = _chat(id);
    if (chat == null || chat['alerts'] == 'mentions') return null;
    final preview = chat.lastText.trim().isNotEmpty
        ? chat.lastText
        : switch (chat.lastKind) {
            'image' => t('photoMessage'),
            'video' => t('videoMessage'),
            'voice' => t('voiceMessage'),
            'file' => t('documentLabel'),
            _ => t('newMessage'),
          };
    final photo = chat.type == 'group'
        ? chat.groupPhoto
        : state.contact(id)?.avatar;

    return (
      name: chat.name,
      avatar: photo != null && photo.isNotEmpty && photo.length <= 24576
          ? photo
          : null,
      preview: preview.length > 500 ? '${preview.substring(0, 499)}…' : preview,
      canReply: !chat.frozen && chat.canPost(state.profile?.ripploId),
    );
  }

  Future<bool> reply(String id, String text, [String? mid]) async {
    if (mid != null &&
        (quote == null || !_recent(id).any((row) => row['id'] == mid))) {
      return false;
    }
    if (_sending ||
        text.trim().isEmpty ||
        text.length > 1000 ||
        snapshot(id, expanded: true)?.canReply != true) {
      return false;
    }
    _sending = true;
    try {
      final result = mid == null
          ? await send(id, text)
          : await quote!(id, text, mid);
      return !result.unsent && result.status != 'failed';
    } on Exception {
      return false;
    } finally {
      _sending = false;
    }
  }

  List<Map<String, Object>> _recent(String id) {
    final rows = <Map<String, Object>>[];
    final group = _chat(id)?.type == 'group';
    for (final m in state.msgs(id)?.reversed ?? const <Msg>[]) {
      if (m.unsent || m['reaction'] != null || m.chatId != id || m.errored) {
        continue;
      }
      final text = switch (m.att?.kind) {
        'image' => t('photoMessage'),
        'voice' => t('voiceMessage'),
        'video' => t('videoMessage'),
        'file' => t('documentLabel'),
        _ => m.text ?? '',
      };
      if (text.trim().isEmpty) continue;
      rows.add({
        'id': m.id,
        'ts': m.ts,
        if (m.from == 'me' && m.status == 'delivered')
          'checks': m['readByPeer'] == true ? 2 : 1,
        if (m.from == id &&
            m.att == null &&
            text.length <= 1000 &&
            m.status == 'received')
          'readable': true,
        'out': m.from == 'me',
        'text': text.length > 1000 ? '${text.substring(0, 999)}…' : text,
        if (group && m.from != 'me')
          'sender': state.contact(m.from)?.name ?? '',
      });
      if (rows.length == 30) break;
    }
    return rows.reversed.toList();
  }

  void _changed() {
    final id = _watch;
    if (id == null) return;
    final current = snapshot(id, expanded: true);
    final history = current == null ? null : _recent(id);
    final old = _history;
    if (old == null
        ? history != null
        : history == null ||
              history.length != old.length ||
              history.asMap().entries.any(
                (e) => !mapEquals(e.value, old[e.key]),
              )) {
      _history = history;
      _last = null;
      if (current == null) {
        unawaited(_refresh());
        return;
      }
    }
    if (current == _last) return;
    _last = current;
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    try {
      await bubbleChannel.invokeMethod<void>('refresh');
    } on MissingPluginException {
      _stop();
    } on PlatformException {
      _stop();
    }
  }

  void _stop() {
    state.removeListener(_changed);
    guard.removeListener(_changed);
    _watch = null;
    _history = null;
    _last = null;
  }

  void start() {
    bubbleChannel.setMethodCallHandler((call) async {
      if (call.method == 'close') {
        _stop();
        return null;
      }
      if (call.method == 'candidates') {
        // Rematch an opaque Android tag in-process only. Never hand a chat
        // identifier to a launcher or trust a peer supplied by an Intent.
        return [
          for (final chat in state.chats)
            if (snapshot(chat.id, expanded: true) != null) chat.id,
        ];
      }
      final args = call.arguments;
      if (args is! Map || args['id'] is! String) return null;
      final id = args['id'] as String;
      if (call.method == 'read') {
        if (_watch != id) {
          _stop();
          _watch = id;
          state.addListener(_changed);
          guard.addListener(_changed);
        }
        if (load != null && snapshot(id, expanded: true) != null) {
          try {
            await load!(id);
          } catch (_) {
            return null;
          }
          if (id != _watch) return null;
        }
        final data = snapshot(id, expanded: true);
        _history = data == null ? null : _recent(id);
        _last = data;
        if (data == null) return null;
        return {
          'history': _history,
          ...?palette?.call(),
          'name': data.name,
          'avatar': ?data.avatar,
          'preview': data.preview,
          'canReply': data.canReply,
        };
      }
      if (call.method == 'reply' && id == _watch && args['text'] is String) {
        final mid = args['replyTo'];
        if (mid != null && mid is! String) return false;
        return reply(id, args['text'] as String, mid as String?);
      }
      if (call.method == 'visible' &&
          id == _watch &&
          args['ids'] is List &&
          snapshot(id, expanded: true) != null) {
        final ids = (args['ids'] as List).whereType<String>().take(30).toSet();
        final seen = {
          for (final row in _recent(id))
            if (row['readable'] == true &&
                ids.contains(row['id']) &&
                _history?.any((r) => mapEquals(r, row)) == true)
              row['id'] as String,
        };
        if (seen.isNotEmpty) {
          onSeen?.call(id, seen);
        }
        return seen.isNotEmpty;
      }
      return null;
    });
  }
}
