import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../core/app_state.dart';
import '../translations.dart' show t;

const bubbleChannel = MethodChannel('messenger/bubbles');

/// The bubble is a view of the existing authenticated session. It cannot
/// unlock the app, read the database, or select a different transport.
class ChatBubbles {
  ChatBubbles(this.state, this.guard, this.locked, this.send);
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
    String id,
  ) {
    if (locked() ||
        state.lockedCall ||
        state.settings.appLock ||
        state.settings.privateAlerts) {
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

  Future<bool> reply(String id, String text) async {
    if (_sending ||
        text.trim().isEmpty ||
        text.length > 1000 ||
        snapshot(id)?.canReply != true) {
      return false;
    }
    _sending = true;
    try {
      final result = await send(id, text);
      return !result.unsent && result.status != 'failed';
    } on Exception {
      return false;
    } finally {
      _sending = false;
    }
  }

  void _changed() {
    final id = _watch;
    if (id == null) return;
    final current = snapshot(id);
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
            if (snapshot(chat.id) != null) chat.id,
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
        final data = snapshot(id);
        _last = data;
        if (data == null) return null;
        return {
          'name': data.name,
          'avatar': ?data.avatar,
          'preview': data.preview,
          'canReply': data.canReply,
        };
      }
      if (call.method == 'reply' && id == _watch && args['text'] is String) {
        return reply(id, args['text'] as String);
      }
      return null;
    });
  }
}
