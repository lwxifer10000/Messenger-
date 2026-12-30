import 'dart:async';

import 'package:flutter/services.dart' show MethodChannel;

import 'call_overlay.dart' show groupPipAction, callInPip;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/messenger_core.dart';
import '../../core/call_archive.dart';
import '../../core/group_media.dart';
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

Widget _image(Uint8List frame, {int width = 640}) => RotatedBox(
  quarterTurns: frame.first,
  child: Image.memory(
    Uint8List.sublistView(frame, 1),
    fit: BoxFit.contain,
    gaplessPlayback: true,
    cacheWidth: width,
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
  int days = 7;
  bool choosing = false;
  String? removing, focused;
  bool followVoice = false;
  bool adding = false;
  static const pip = MethodChannel('messenger/callPip');
  String? mini;
  int pipRequest = 0;
  bool pipConfirmed = false, pipLocked = false;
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
    pipRequest++;
    pipConfirmed = false;
    pipLocked = false;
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
    if (!calls.live ||
        mini != null ||
        calls.requested ||
        widget.core.state.lockedCall) {
      return;
    }
    final id = calls.sessionId;
    if (id == null) return;
    final request = ++pipRequest;
    lastMute = calls.muted;
    setState(() => mini = id);
    callInPip.value = true;
    await WidgetsBinding.instance.endOfFrame;
    bool current() => mounted && request == pipRequest && mini == id;
    if (!current()) return;
    if (calls.sessionId != id || widget.core.state.lockedCall) {
      restore();
      return;
    }
    final entered = await updatePip('enter', params);
    if (!current()) {
      // The lock screen may have cancelled this request while Android was
      // answering. Never dismiss a newer request for the same group.
      if (entered && mounted && mini != id) {
        await updatePip('finish', {'id': id});
      }
      return;
    }
    pipConfirmed = entered;
    if (!entered) {
      restore();
      toast(t('callPipError'));
    }
  }

  bool action(String name, Object? id) {
    if (mini == null || mini != id) return false;
    // The old compact surface can still exist while Android is finishing it.
    // Its controls must never act on the next room.
    if (name != 'exit' && calls.sessionId != id) return true;
    switch (name) {
      case 'exit':
        restore();
      case 'lock':
        // Keep the compact surface until Android confirms PiP exit. Preserve
        // incoming audio and invalidate any pending microphone/camera grant.
        pipLocked = true;
        calls.backgroundAudio();
      case 'dismiss':
      case 'end':
        calls.leave();
      case 'mute':
      case 'unmute':
        if (name == 'unmute' && (pipLocked || widget.core.state.lockedCall)) return true;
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
        // An explicit break has its own two-minute deadline. Keep the mic
        // muted and the camera off until a manual rejoin.
        // Painting the PiP surface is not confirmation from Android.
        if (!pipConfirmed) {
          restore();
          calls.backgroundAudio();
        }
      },
      onResume: calls.foregroundAudio,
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
      } else if (calls.requested) {
        calls.stopRecording();
      } else if (lastMute != calls.muted) {
        lastMute = calls.muted;
        unawaited(updatePip('update', params));
      }
    }
    if (calls.group == null) {
      adding = false;
      removing = null;
      choosing = false;
      days = 7;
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

  final _picker = GlobalKey<CallOutputPickerState>();

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      _callSurface(context),
      CallOutputPicker(key: _picker),
    ],
  );

  Widget _callSurface(BuildContext context) => ListenableBuilder(
    listenable: calls,
    builder: (context, _) {
      if (calls.away) {
        return SafeArea(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.only(bottom: RTabBar.clearance(context) + 8),
              child: Material(
                color: context.rc.surface,
                borderRadius: BorderRadius.circular(20),
                child: Wrap(
                  children: [
                    RBtn(
                      text: locale.value == 'ro'
                          ? 'Reintră în apel'
                          : 'Rejoin call',
                      onTap: calls.rejoin,
                    ),
                    RBtn(
                      text: t('gcLeave'),
                      kind: RBtnKind.danger,
                      onTap: calls.leave,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }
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
                        ? _image(calls.image(p)!, width: 240)
                        : FittedBox(
                            child: Avatar(name: core.contactOf(p)?.name),
                          ),
                  ),
                ),
            ],
          ),
        );
      }
      final speaking = followVoice ? calls.participants.where((id) =>
          calls.speaking(id) && calls.image(id) != null).firstOrNull : null;
      final target = focused ?? speaking;
      final pinned = target != null && calls.participants.contains(target) &&
          calls.image(target) != null ? target : null;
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
              if (calls.recording)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Row(
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: c.danger,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'REC',
                        style: rs(context, RipploText.listName, c.danger),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: RBtn(
                          text: t('gcStop'),
                          kind: RBtnKind.danger,
                          onTap: calls.stopRecording,
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    RSheetTitle(core.chatOf(group)?.name ?? 'Messenger'),
                    RSheetText(t(calls.video ? 'gcVideo' : 'gcVoice')),
                    if (calls.requested && !calls.recording) ...[
                      Text(
                        t(
                          calls.manualRecordingRequest != null
                              ? 'gcReady'
                              : calls.approved
                              ? 'gcApproved'
                              : 'gcPending',
                        ),
                        style: rs(context, RipploText.listName, c.danger),
                      ),
                      RSheetText(
                        t('gcNotice', {'name': host, 'n': calls.retention}),
                      ),
                      if (calls.manualRecordingRequest
                          case final String request)
                        RBtn(
                          text: t('gcStartManual'),
                          onTap: () => calls.startRecording(request),
                        ),
                      if (!calls.approved)
                        RBtn(text: t('gcAgree'), onTap: calls.agree),
                      RBtn(
                        text: t(calls.approved ? 'gcStop' : 'decline'),
                        kind: RBtnKind.danger,
                        onTap: calls.stopRecording,
                      ),
                    ],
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
                    if (calls.live && calls.participants.any((id) => calls.image(id) != null))
                      RBtn(sm: true,
                        text: locale.value == 'ro'
                            ? (followVoice ? 'Oprește urmărirea' : 'Urmărește vorbitorul')
                            : (followVoice ? 'Stop following' : 'Follow speaker'),
                        onTap: () => setState(() {
                          followVoice = !followVoice;
                          focused = null;
                        })),
                    const SizedBox(height: 12),
                    LayoutBuilder(
                      builder: (context, b) => Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final peer in [
                            ?pinned,
                            ...calls.participants.where((id) => id != pinned),
                          ])
                            Container(
                              width: peer == pinned ? b.maxWidth : (b.maxWidth - 8) / 2,
                              padding: const EdgeInsets.all(12),
                              foregroundDecoration: calls.speaking(peer)
                                  ? BoxDecoration(
                                      border: Border.all(color: c.accent, width: 2),
                                      borderRadius: BorderRadius.circular(kRadiusCard),
                                    )
                                  : null,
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
                                          ? Semantics(
                                              button: true,
                                              label: locale.value == 'ro'
                                                  ? (peer == pinned ? 'Micșorează' : 'Mărește')
                                                  : (peer == pinned ? 'Collapse' : 'Enlarge'),
                                              child: GestureDetector(
                                                onTap: () => setState(() {
                                                  followVoice = false;
                                                  focused = peer == pinned ? null : peer;
                                                }),
                                                child: _image(calls.image(peer)!,
                                                    width: peer == pinned ? 640 : 320),
                                              ),
                                            )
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
                                  if (calls.mediaRoute(peer) case final route?)
                                    Text(route, style: rs(context, RipploText.listMeta, c.text2)),
                                  if (calls.roundTripMs(peer) case final ms?)
                                    Text(t('callRoundTrip', {'ms': ms}),
                                      style: rs(context, RipploText.listMeta, c.text2)),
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
                          if (calls.speaker case final enabled?)
                            GestureDetector(
                              onLongPress: () => _picker.currentState?.open(
                                calls.outputs(),
                                Listenable.merge([calls, core.state, callInPip]),
                                () => mounted && core.state.ready && !core.state.lockedCall &&
                                    !callInPip.value && calls.live && !calls.away &&
                                    calls.speaker == enabled,
                              ),
                              child: RIconBtn(
                                label: t('callSpeaker'),
                                child: CallGlyph(CallSymbol.speaker, enabled ? c.accent : c.text, size: 24),
                                onTap: () => calls.routeAudio(!enabled),
                              ),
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
                          if (!calls.requested && calls.candidate == null)
                            RIconBtn(
                              label: t('callPip'),
                              onTap: minimize,
                              child: CallGlyph(
                                CallSymbol.pip,
                                c.text,
                                size: 24,
                              ),
                            ),
                          if (calls.candidate == null && !calls.requested)
                            RBtn(
                              sm: true,
                              kind: RBtnKind.ghost,
                              text: locale.value == 'ro'
                                  ? 'Pauză · 2 min'
                                  : 'Pause · 2 min',
                              onTap: calls.stepOut,
                            ),
                          if (calls.canAdd && candidates.isNotEmpty)
                            RBtn(
                              sm: true,
                              text: t('gcAdd'),
                              onTap: () => setState(() => adding = !adding),
                            ),
                          if (calls.canRequest)
                            RBtn(
                              text: t('gcRecord'),
                              sm: true,
                              kind: RBtnKind.ghost,
                              onTap: () => setState(() => choosing = !choosing),
                            ),
                        ],
                      ),
                    if (choosing && calls.canRequest) ...[
                      RSheetText(t('gcExplain')),
                      RSeg<int>(
                        options: [
                          for (final n in CallArchive.days)
                            (n, t('gcDays', {'n': n})),
                        ],
                        value: days,
                        onChanged: (n) => setState(() => days = n),
                      ),
                      RBtn(
                        text: t('gcAsk'),
                        onTap: () {
                          setState(() => choosing = false);
                          calls.requestRecording(days);
                        },
                      ),
                    ],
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

Future<void> recordings(
  BuildContext context,
  Core core, {
  Set<String>? ids,
}) async {
  final calls = core.groupCalls, store = calls.archive;
  if (store == null || calls.busy || core.state.call != null) return;
  try {
    if (!await core.mesh.authenticate(t('gcUnlock')) ||
        !context.mounted ||
        calls.busy ||
        store != calls.archive ||
        core.state.call != null) {
      return;
    }
    calls.playing = true;
    try {
      var unreadable = false;
      final files = await store.list(onUnreadable: (_) => unreadable = true);
      files.removeWhere(
        (f) =>
            core.state.hidesChat(f.group) ||
            (ids != null && !ids.contains(f.id)),
      );
      if (context.mounted && store == calls.archive) {
        if (unreadable) toast(t('gcArchiveError'));
        await showGeneralDialog<void>(
          context: context,
          pageBuilder: (ctx, _, _) => _Library(core, store, files),
        );
      }
    } finally {
      calls.playing = false;
    }
  } catch (_) {
    toast(t('gcArchiveError'));
  }
}

class _Library extends StatefulWidget {
  const _Library(this.core, this.store, this.files);
  final Core core;
  final CallArchive store;
  final List<RecordingInfo> files;
  @override
  State<_Library> createState() => _LibraryState();
}

class _LibraryState extends State<_Library> {
  late final AppLifecycleListener life;
  final frames = <int, Uint8List>{};
  GroupPlayout? player;
  String? active, confirm;
  @override
  void initState() {
    super.initState();
    life = AppLifecycleListener(
      onInactive: () {
        stop();
        if (mounted) Navigator.pop(context);
      },
    );
  }

  void stop() {
    final old = player;
    player = null;
    active = null;
    frames.clear();
    if (old != null) {
      unawaited(
        old.close().catchError((Object e) => toast(t('gcArchiveError'))),
      );
    }
  }

  @override
  void dispose() {
    life.dispose();
    stop();
    super.dispose();
  }

  Future<void> play(String id) async {
    stop();
    final current = GroupPlayout();
    setState(() {
      player = current;
      active = id;
      confirm = null;
    });
    final clock = Stopwatch()..start();
    try {
      await for (final f in widget.store.play(id)) {
        if (current != player) break;
        final wait = f.ms - clock.elapsedMilliseconds;
        if (wait > 0) await Future<void>.delayed(Duration(milliseconds: wait));
        if (current != player ||
            widget.store != widget.core.groupCalls.archive) {
          break;
        }
        if (f.video) {
          setState(() => frames[f.source] = f.bytes);
        } else {
          await current.play(f.source, f.bytes);
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    } catch (_) {
      if (mounted) toast(t('gcArchiveError'));
    } finally {
      if (mounted && player == current) setState(stop);
    }
  }

  @override
  Widget build(BuildContext context) => RSheet(
    onDismiss: () => Navigator.pop(context),
    children: [
      RSheetTitle(t('gcLibrary')),
      if (widget.files.isEmpty) RSheetText(t('gcEmpty')),
      if (frames.isNotEmpty)
        Wrap(
          children: [
            for (final f in frames.values)
              SizedBox(width: 135, height: 120, child: _image(f)),
          ],
        ),
      for (final info in widget.files) ...[
        RListRow(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RListName(
                    widget.core.chatOf(info.group)?.name ?? t('gcLibrary'),
                  ),
                  Text(
                    DateTime.fromMillisecondsSinceEpoch(info.created)
                        .toString()
                        .substring(0, 16),
                  ),
                  Text(
                    '${(info.size / 1048576).toStringAsFixed(1)} MB · ${locale.value == "ro" ? "Expiră" : "Expires"} ${DateTime.fromMillisecondsSinceEpoch(info.expires).toString().substring(0, 16)}',
                  ),
                ],
              ),
            ),
            RIconBtn(
              label: t(active == info.id ? 'gcStopPlay' : 'gcPlay'),
              icon: active == info.id ? LucideIcons.x : LucideIcons.play,
              onTap: () {
                if (active == info.id) {
                  setState(stop);
                } else {
                  play(info.id);
                }
              },
            ),
            RIconBtn(
              label: t('delete'),
              icon: LucideIcons.bin,
              onTap: () =>
                  setState(() => confirm = confirm == info.id ? null : info.id),
            ),
          ],
        ),
        if (confirm == info.id)
          RBtn(
            text: t('gcDelete'),
            kind: RBtnKind.danger,
            onTap: () async {
              if (active == info.id) setState(stop);
              try {
                await widget.store.delete(info.id);
                if (mounted) setState(() => widget.files.remove(info));
              } catch (_) {
                toast(t('gcArchiveError'));
              }
            },
          ),
      ],
      RBtn(
        text: t('close'),
        kind: RBtnKind.ghost,
        onTap: () => Navigator.pop(context),
      ),
    ],
  );
}
