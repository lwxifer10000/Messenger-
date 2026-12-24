import 'dart:async';
import 'package:flutter/services.dart' show MethodChannel;
import 'call_overlay.dart' show groupPipAction, callInPip;
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import '../../core/messenger_core.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart';
import 'call_controls.dart';

Future<void> pickParticipants(
  BuildContext context,
  Core core,
  String id,
  bool video,
) async {
  final group = core.chatOf(id);
  if (group == null) return;
  final calls = core.groupCalls;
  var online = core.state.settings.relayOnly;
  final selected = <String>{};
  final choice = await showGeneralDialog<List<String>>(
    context: context,
    pageBuilder: (ctx, _, _) => StatefulBuilder(
      builder: (ctx, refresh) {
        final members = group.members?.whereType<String>().toList() ?? [];
        final available = members
            .where((p) => calls.eligible(id, p, online: online))
            .toList();
        return RSheet(
          onDismiss: () => Navigator.pop(ctx),
          children: [
            RSheetTitle(t(video ? 'gcVideo' : 'gcVoice')),
            RSeg<bool>(
              options: [(false, t('gcLocal')), (true, 'Internet')],
              value: online,
              onChanged: (value) => refresh(() {
                online = value;
                selected.clear();
              }),
            ),
            RSheetText(t(online ? 'gcNetInfo' : 'gcInfo')),
            if (available.length >= 2 && available.length <= 3)
              RBtn(
                kind: RBtnKind.ghost,
                text: t('gcAll'),
                onTap: () => refresh(() => selected.addAll(available)),
              ),
            for (final peer in members)
              RListRow(
                onTap: !available.contains(peer)
                    ? null
                    : () => refresh(() {
                        if (!selected.remove(peer) && selected.length < 3) {
                          selected.add(peer);
                        }
                      }),
                children: [
                  Avatar(
                    name: core.contactOf(peer)?.name,
                    photo: core.contactOf(peer)?.avatar,
                  ),
                  Expanded(
                    child: RListName(core.contactOf(peer)?.name ?? peer),
                  ),
                  if (!available.contains(peer))
                    Lucide(LucideIcons.phoneOff, color: ctx.rc.text2)
                  else if (selected.contains(peer))
                    Lucide(LucideIcons.selected, color: ctx.rc.actionText),
                ],
              ),
            RBtn(
              block: true,
              text: t('gcStart', {'n': selected.length}),
              onTap: selected.length >= 2
                  ? () => Navigator.pop(ctx, selected.toList())
                  : null,
            ),
            RBtn(
              block: true,
              kind: RBtnKind.ghost,
              text: t('cancel'),
              onTap: () => Navigator.pop(ctx),
            ),
          ],
        );
      },
    ),
  );
  if (choice == null || !context.mounted) return;
  try {
    await calls.start(id, choice, video, online: online);
  } catch (_) {
    toast(t('gcUnavailable'));
  }
}

Widget _image(Uint8List frame) => RotatedBox(
  quarterTurns: frame.first,
  child: Image.memory(
    Uint8List.sublistView(frame, 1),
    fit: BoxFit.contain,
    gaplessPlayback: true,
    cacheWidth: 640,
    errorBuilder: (_, _, _) => const SizedBox.shrink(),
  ),
);

class GroupOverlay extends StatefulWidget {
  const GroupOverlay(this.core, {super.key});
  final Core core;
  @override
  State<GroupOverlay> createState() => _GroupOverlayState();
}

class _GroupOverlayState extends State<GroupOverlay> {
  GroupCalls get calls => widget.core.groupCalls;
  late final AppLifecycleListener life;
  String? removing;
  bool adding = false;
  static const pip = MethodChannel('messenger/callPip');
  String? mini;
  bool lastMute = false, finishing = false;
  Map<String, Object?> get params => {
    'id': mini,
    'muted': calls.muted,
    'mic': t(calls.muted ? 'callUnmute' : 'callMute'),
    'end': t('gcLeave'),
  };
  void restore() {
    final id = mini;
    if (id == null) return;
    mini = null;
    callInPip.value = false;
    finishing = false;
    if (mounted) setState(() {});
  }

  Future<bool> updatePip(String method, Map<String, Object?> options) async {
    try {
      return await pip.invokeMethod<bool>(method, options) == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> minimize() async {
    if (!calls.live || mini != null || widget.core.state.lockedCall) {
      return;
    }
    final id = calls.sessionId;
    lastMute = calls.muted;
    setState(() => mini = id);
    callInPip.value = true;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || mini != id) return;
    if (!await updatePip('enter', params) && mounted && mini == id) {
      restore();
      toast(t('callPipError'));
    }
  }

  bool action(String name, Object? id) {
    if (mini == null || mini != id) return false;
    switch (name) {
      case 'exit':
        restore();
      case 'dismiss':
      case 'end':
        calls.leave();
      case 'mute':
      case 'unmute':
        if (calls.muted != (name == 'mute')) calls.mute();
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    groupPipAction = action;
    life = AppLifecycleListener(
      onPause: () {
        if (calls.group != null && mini == null) calls.leave();
      },
    );
    calls.addListener(changed);
  }

  void changed() {
    if (mini != null) {
      if (calls.sessionId != mini) {
        // Keep the opaque group surface until Android has left PiP.
        if (!finishing) {
          finishing = true;
          unawaited(updatePip('finish', {'id': mini}));
        }
      } else if (calls.candidate != null) {
        calls.answerAddition(false);
      } else if (lastMute != calls.muted) {
        lastMute = calls.muted;
        unawaited(updatePip('update', params));
      }
    }
    if (calls.group == null) {
      adding = false;
      removing = null;
    }
    if (calls.problem != null) {
      toast(t(calls.problem!));
      calls.problem = null;
    }
  }

  @override
  void dispose() {
    if (groupPipAction == action) groupPipAction = null;
    if (mini != null) {
      unawaited(updatePip('finish', params));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        callInPip.value = false;
      });
    }
    life.dispose();
    calls.removeListener(changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: calls,
    builder: (context, _) {
      final group = calls.group;
      if (group == null) {
        return mini == null
            ? const SizedBox.shrink()
            : ColoredBox(color: context.rc.bg, child: const SizedBox.expand());
      }
      final core = widget.core;
      final c = context.rc;
      if (mini != null) {
        final peers = calls.participants.skip(1).toList();
        return Material(
          color: c.bg,
          child: Row(
            children: [
              for (final p in peers)
                Expanded(
                  child: Center(
                    child: calls.image(p) != null
                        ? _image(calls.image(p)!)
                        : FittedBox(
                            child: Avatar(name: core.contactOf(p)?.name),
                          ),
                  ),
                ),
            ],
          ),
        );
      }
      final candidates =
          core
              .chatOf(group)
              ?.members
              ?.whereType<String>()
              .where(
                (p) =>
                    !calls.participants.contains(p) &&
                    calls.eligible(group, p, online: calls.online),
              )
              .toList() ??
          [];
      final host = core.contactOf(calls.initiator)?.name ?? 'Messenger';
      return Material(
        color: c.bg,
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    RSheetTitle(core.chatOf(group)?.name ?? 'Messenger'),
                    RSheetText(t(calls.video ? 'gcVideo' : 'gcVoice')),
                    if (calls.incoming)
                      RSheetText(
                        t(calls.online ? 'gcNetInvite' : 'gcInvitation', {
                          'name': host,
                        }),
                      ),
                    if (!calls.live && !calls.incoming)
                      RSheetText(
                        t(calls.online ? 'gcNetConnecting' : 'gcConnecting'),
                      ),
                    if (calls.recovering) RSheetText(t('gcRestoring')),
                    if (calls.candidate case final String id) ...[
                      RSheetText(
                        t('gcAdmission', {
                          'name': core.contactOf(id)?.name ?? 'Messenger',
                        }),
                      ),
                      if (!calls.approvedAddition)
                        RBtn(
                          text: t('gcAllow'),
                          onTap: () => calls.answerAddition(true),
                        ),
                      RBtn(
                        text: t('cancel'),
                        onTap: () => calls.answerAddition(false),
                      ),
                    ],
                    if (calls.canAdd && adding)
                      for (final p in candidates)
                        RBtn(
                          text: core.contactOf(p)!.name,
                          onTap: () {
                            setState(() => adding = false);
                            calls.addParticipant(p);
                          },
                        ),
                    const SizedBox(height: 12),
                    LayoutBuilder(
                      builder: (context, b) => Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final peer in calls.participants)
                            Container(
                              width: (b.maxWidth - 8) / 2,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: c.surface2,
                                borderRadius: BorderRadius.circular(
                                  kRadiusCard,
                                ),
                              ),
                              child: Column(
                                children: [
                                  AspectRatio(
                                    aspectRatio: 1.3,
                                    child: Center(
                                      child: calls.image(peer) != null
                                          ? _image(calls.image(peer)!)
                                          : Avatar(
                                              name: peer == core.me.id
                                                  ? core.me.name
                                                  : core.contactOf(peer)?.name,
                                              photo: core
                                                  .contactOf(peer)
                                                  ?.avatar,
                                            ),
                                    ),
                                  ),
                                  RListName(
                                    peer == core.me.id
                                        ? t('you')
                                        : core.contactOf(peer)?.name ?? peer,
                                  ),
                                  if (calls.host && peer != core.me.id)
                                    RBtn(
                                      sm: true,
                                      kind: RBtnKind.danger,
                                      text: t(
                                        removing == peer
                                            ? 'gcConfirm'
                                            : 'gcRemove',
                                      ),
                                      onTap: () {
                                        if (removing == peer) {
                                          calls.removeParticipant(peer);
                                          setState(() => removing = null);
                                        } else {
                                          setState(() => removing = peer);
                                        }
                                      },
                                    ),
                                  if (!calls.connected(peer))
                                    Text(
                                      t('gcWaiting'),
                                      style: rs(
                                        context,
                                        RipploText.listMeta,
                                        c.text2,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (calls.incoming)
                      RBtn(block: true, text: t('gcJoin'), onTap: calls.accept),
                    if (calls.live)
                      Wrap(
                        alignment: WrapAlignment.center,
                        children: [
                          RIconBtn(
                            label: t(calls.muted ? 'callUnmute' : 'callMute'),
                            icon: calls.muted
                                ? LucideIcons.micOff
                                : LucideIcons.mic,
                            onTap: calls.mute,
                          ),
                          if (calls.video)
                            RIconBtn(
                              label: t(
                                calls.cameraOn
                                    ? 'callCameraOff'
                                    : 'callCameraOn',
                              ),
                              child: CallGlyph(
                                calls.cameraOn
                                    ? CallSymbol.videoOff
                                    : CallSymbol.video,
                                c.text,
                                size: 24,
                              ),
                              onTap: () => calls.camera(),
                            ),
                          if (calls.cameraOn)
                            RIconBtn(
                              label: t('callCameraSwitch'),
                              icon: LucideIcons.refreshCw,
                              onTap: () => calls.camera(flip: true),
                            ),
                          if (calls.candidate == null)
                            RIconBtn(
                              label: t('callPip'),
                              onTap: minimize,
                              child: CallGlyph(
                                CallSymbol.pip,
                                c.text,
                                size: 24,
                              ),
                            ),
                          if (calls.canAdd && candidates.isNotEmpty)
                            RBtn(
                              sm: true,
                              text: t('gcAdd'),
                              onTap: () => setState(() => adding = !adding),
                            ),
                        ],
                      ),
                    const SizedBox(height: 12),
                    RBtn(
                      block: true,
                      text: t(calls.incoming ? 'decline' : 'gcLeave'),
                      kind: RBtnKind.danger,
                      onTap: calls.leave,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
