import 'package:flutter/widgets.dart';

import '../core/messenger_core.dart';
import '../mesh/native_mesh_bridge.dart';
import '../translations.dart';
import '../util/js_compat.dart' as js;

class Notifications {
  Notifications({
    required this.mesh,
    bool Function()? visible,
    this.hidePreview,
    this.conversation,
    this.conversationPhoto,
    this.allowChat,
  }) : _visible = visible ?? foreground;

  final Mesh mesh;
  final bool Function() _visible;
  final bool Function()? hidePreview;
  final bool Function(String)? conversation;
  final String? Function(String)? conversationPhoto;
  final bool Function(String)? allowChat;
  String? _openChat;

  bool _suppress(String? id) =>
      (_visible() && _openChat == id) ||
      (id != null && allowChat?.call(id) == false);
  Future<bool>? _granted;
  void Function(String chatId)? _onTap;

  static bool foreground() {
    final s = WidgetsBinding.instance.lifecycleState;
    return s == null || s == AppLifecycleState.resumed;
  }

  void setOpenChat(String? id) => _openChat = id;

  set onTap(void Function(String chatId)? cb) => _onTap = cb;

  Future<void> takeTap() async {
    final chatId = (await mesh.takeOpen())?['chatId'];
    final cb = _onTap;
    if (chatId is String && chatId.isNotEmpty && cb != null) cb(chatId);
  }

  Notifier get notifier => notify;

  void notify(Notice n) {
    if (_suppress(n.chatId)) return;
    js.fire(_send(n));
  }

  void buzz(Notice n) {
    final id = n.chatId;
    if (id == null || allowChat?.call(id) == false) return;
    js.fire(_send(n, buzz: true));
  }

  Future<void> _send(Notice n, {bool buzz = false}) async {
    try {
      if (mesh.isNative) {
        // Permission prompts belong to the permissions screen. Only share the
        // in-flight check so a later change in Android settings takes effect.
        final check = _granted ??= _check().whenComplete(() => _granted = null);
        if (!await check || (!buzz && _suppress(n.chatId))) return;
      }
      final redact = hidePreview?.call() == true;
      final id = n.chatId;
      if (mesh is MeshBridge && id != null && conversation?.call(id) == true) {
        if (allowChat?.call(id) == false) return;
        await (mesh as MeshBridge).notifyConversation(
          redact ? 'Messenger' : n.title,
          redact ? t('newMessage') : n.body,
          id,
          buzz: buzz,
          pulseOnly: buzz && _visible() && _openChat == id,
          avatar: redact ? null : conversationPhoto?.call(id),
        );
        return;
      }
      await mesh.notify(
        redact ? 'Messenger' : n.title,
        redact ? t('newMessage') : n.body,
        n.chatId,
      );
    } catch (_) {}
  }

  Future<bool> _check() async =>
      (await mesh.checkPermissions())['notifications'] == 'granted';
}
