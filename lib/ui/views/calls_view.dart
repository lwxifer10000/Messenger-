import '../components/group_call.dart';

import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart';
import '../../core/messenger_core.dart';
import '../../crypto/contact_card_codec.dart' show RipploError;
import '../../data/app_database.dart';
import '../../translations.dart';
import '../components/call_controls.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart';

// Legacy rows have no quality field. Never interpolate arbitrary data
// from a restored history entry into the diagnostics panel.
String callQualityDetails(Object? raw) {
  if (raw is! Map) return '';
  int? read(String key, int limit) {
    final n = raw[key];
    return n is int && n >= 0 && n <= limit ? n : null;
  }

  final averages = [
    if (read('rtt', 30000) case final int ms) t('callRoundTrip', {'ms': ms}),
    if (read('jitter', 30000) case final int ms) t('callVoiceJitter', {'ms': ms}),
    if (read('loss', 100) case final int n) t('loss210', {'n': n}),
  ];
  final events = [
    if (read('audioPeers', 3) case final int n when n > 0)
      t('callGroupAudioPeers', {'n': n}),
    if (read('videoPeers', 3) case final int n when n > 0)
      t('callGroupVideoPeers', {'n': n}),
    if (read('groupDrops', 9999) case final int n when n > 0)
      t('callGroupDrops', {'n': n}),
    if (read('interruptions', 9999) case final int n)
      t('callInterruptions', {'n': n}),
    if (raw['stall'] == 1) t('callMediaStalled'),
    if (raw['ice'] == 1) t('callIceInterrupted'),
    if (raw['torVideoLost'] == 1) t('callOnionInterrupted'),
    if (raw['camera'] == 1) t('callCameraInterrupted'),
    if (raw['upload'] == 1) t('callUploadLimited'),
    if (raw['power'] == 1) t('callVideoDevice'),
  ];
  final cause = switch (read('cause', 5)) {
    1 => 'callPeerLost',
    2 => 'callTimeoutLost',
    3 => 'callTransportLost',
    4 => 'callSetupLost',
    5 => 'callInviteLost',
    _ => null,
  };
  final height = read('height', 1080), fps = read('fps', 60);
  final routes = [
    if (raw['webrtc'] == 1) 'WebRTC',
    if (raw['tor'] == 1) 'Tor',
  ];
  return [
    if (routes.isNotEmpty) routes.join(' · '),
    if (cause != null) t(cause),
    if (averages.isNotEmpty) [t('callAverage'), ...averages].join(' · '),
    if (read('peakLoss', 100) case final int n) t('callPeakLoss', {'n': n}),
    if (height != null && fps != null)
      t('callPeakVideo', {'h': height, 'fps': fps}),
    if (events.isNotEmpty) events.join(' · '),
  ].join('\n');
}

class CallsView extends StatefulWidget {
  const CallsView({
    super.key,
    required this.state,
    required this.core,
    required this.openChat,
    this.openSettings,
  });
  final VoidCallback? openSettings;
  final RipploState state;
  final Core? core;
  final ValueChanged<String> openChat;

  @override
  State<CallsView> createState() => _CallsViewState();
}

class _CallsViewState extends State<CallsView> {
  String filter = 'callsAll';
  bool dialing = false, preparing = false;
  bool picking = false;
  bool searching = false;
  String query = '';
  static const filters = [
    'callsAll',
    'callsMissed',
    'callsAudio',
    'galleryVideo',
  ];
  void reset() => setState(() {
    selected.clear();
    picking = searching = false;
    query = '';
  });
  Db? db;
  Future<List<HistoryRow>>? records;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    bind();
  }

  @override
  void didUpdateWidget(CallsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    bind();
  }

  int generation = 0;
  int historyLimit = 200;
  bool more = false;
  Future<List<HistoryRow>>? load() {
    final request = ++generation;
    final limit = historyLimit;
    final hidden = {
      if (limit > 200) for (final c in widget.state.chats) if (c.vaultHidden) c.id,
    };
    bool valid() => mounted && request == generation;
    return db
        ?.recentCalls(
          current: valid,
          limit: limit + 1,
          historyPeers: limit == 200
              ? null
              : {
                  ...widget.state.contacts.keys,
                  for (final g in widget.state.chats) g.id,
                }.where((id) => !hidden.contains(id)).toList(),
        )
        .then((rows) {
          if (valid()) {
            more = limit == 200
                ? db?.fullCallIndex == true
                : rows.length > limit;
          }
          return rows.take(limit).toList();
        });
  }

  void bind() {
    final next = widget.core?.dbOrNull;
    if (db != null && !identical(db, next)) {
      selected.clear();
      picking = searching = false;
      query = '';
      filter = filters.first;
    }
    if (identical(db, next)) return;
    db?.callRevision.removeListener(refresh);
    historyLimit = 200;
    more = false;
    db = next;
    db?.callRevision.addListener(refresh);
    records = load();
  }

  @override
  void initState() {
    super.initState();
    scroll.addListener(nextPage);
  }

  void nextPage() {
    if (!mounted ||
        picking ||
        !more ||
        !scroll.hasClients ||
        scroll.position.extentAfter > 320) {
      return;
    }
    more = false;
    historyLimit += 200;
    refresh();
  }

  void refresh() => setState(() {
    records = load();
  });

  @override
  void dispose() {
    db?.callRevision.removeListener(refresh);
    scroll.dispose();
    super.dispose();
  }

  Future<void> redial(
    String peer, {
    bool choose = false,
    bool video = false,
  }) async {
    final core = widget.core;
    final storage = db;
    if (core == null ||
        dialing ||
        widget.state.lockedCall ||
        storage == null ||
        widget.state.hidesChat(peer)) {
      return;
    }
    bool valid() =>
        mounted &&
        !widget.state.lockedCall &&
        !widget.state.hidesChat(peer) &&
        identical(storage, core.dbOrNull) &&
        ModalRoute.of(context)?.isCurrent != false;
    dialing = true;
    try {
      if (choose) {
        final selection = await showGeneralDialog<bool>(
          context: context,
          barrierDismissible: false,
          barrierColor: const Color(0x00000000),
          transitionDuration: Duration.zero,
          pageBuilder: (ctx, _, _) => RSheet(
            label: t('callsRedial'),
            onDismiss: () => Navigator.pop(ctx),
            children: [
              RSheetTitle(t('callsRedial')),
              RBtn(
                text: t('videoCall'),
                block: true,
                onTap: () => Navigator.pop(ctx, true),
              ),
              RBtn(
                text: t('audioCall'),
                block: true,
                onTap: () => Navigator.pop(ctx, false),
              ),
              RBtn(
                text: t('cancel'),
                block: true,
                kind: RBtnKind.ghost,
                onTap: () => Navigator.pop(ctx),
              ),
            ],
          ),
        );
        if (selection == null || !mounted || !valid()) return;
        video = selection;
      }
      if (!mounted) return;
      if (valid()) {
        if (picking) reset();
        if (core.chatOf(peer)?.type == 'group') {
          await pickParticipants(context, core, peer, video);
        } else {
          final access = core.callAccess(peer);
          if (access != null && !access.ready && core.rtc.supported) {
            if (access.simplex == SimplexCallStatus.disabled ||
                access.simplex == SimplexCallStatus.unsupported) {
              toast(t('rtcOff'));
              return;
            }
            setState(() => preparing = true);
            bool current() =>
                valid() &&
                preparing &&
                !widget.state.lockedCall &&
                WidgetsBinding.instance.lifecycleState ==
                    AppLifecycleState.resumed;
            final ready = await core.awaitCallRoute(peer, access, current);
            if (!current()) return;
            if (!ready) {
              toast(t('call_unreachable'));
              return;
            }
          }
          if (video) {
            await core.startVideoCall(peer);
          } else {
            await core.startCall(peer);
          }
        }
      }
    } catch (e) {
      if (valid()) {
        toast(t(e is RipploError ? 'err_${e.code}' : 'err_call_unsupported'));
      }
    } finally {
      dialing = false;
      if (mounted && preparing) setState(() => preparing = false);
    }
  }

  bool matches(Map call) => switch (filter) {
    'callsMissed' => call['reason'] == 'missed',
    'galleryVideo' => call['video'] == true,
    'callsAudio' => call['video'] == false,
    _ => true,
  };

  final selected = <String, String>{};
  final scroll = ScrollController();
  bool get ro => locale.value == 'ro';
  DateTime stamp(HistoryRow r) =>
      DateTime.fromMillisecondsSinceEpoch(r['ts'] as int);
  int age(DateTime time) {
    final now = DateTime.now();
    return DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime.utc(time.year, time.month, time.day)).inDays;
  }

  String day(DateTime time) => switch (age(time)) {
    0 => ro ? 'Astăzi' : 'Today',
    1 => ro ? 'Ieri' : 'Yesterday',
    >= 2 && < 7 => ro ? 'Ultimele 7 zile' : 'Last 7 days',
    _ => ro ? 'Anterior' : 'Earlier',
  };
  void erase(Map<String, String> rows) {
    final core = widget.core;
    final storage = db;
    if (core == null || storage == null) return;
    ui.confirm = ConfirmRequest(
      title: t('delete'),
      text: ro
          ? 'Ștergi ${rows.length} apeluri din istoricul local?'
          : 'Delete ${rows.length} calls from local history?',
      ok: t('delete'),
      danger: true,
      onOk: () async {
        for (final entry in rows.entries) {
          if (!mounted || !identical(storage, core.dbOrNull)) return;
          if (!widget.state.hidesChat(entry.value)) {
            await core.removeMessage(entry.value, entry.key);
          }
        }
        if (mounted) reset();
      },
    );
  }

  Future<void> details(
    List<HistoryRow> rows,
    String id,
    String name,
    bool group,
  ) async {
    final core = widget.core;
    final storage = db;
    if (core == null || storage == null || widget.state.hidesChat(id)) return;
    final clips = <String>{
      for (final r in rows)
        ...(((r['callRecord'] as Map)['clips'] as List?) ?? [])
            .whereType<String>(),
    };
    final access = group ? null : core.callAccess(id);
    final revision = storage.callRevision.value;
    final state = widget.state;
    final action = await showGeneralDialog<String>(
      context: context,
      pageBuilder: (ctx, _, _) {
        void done(String key) => Navigator.pop(ctx, key);
        final sheet = RSheet(
          label: name,
          onDismiss: () => Navigator.pop(ctx),
          children: [
            RSheetTitle(name),
            if (!group)
              Text(
                core.rtc.options(id)?.direct == true
                    ? t('directCallShort')
                    : access?.local == true
                    ? (ro ? 'Disponibil local' : 'Local connection available')
                    : core.rtc.options(id) == null
                    ? t('rtcOff')
                    : t('rtcEnabled'),
              ),
            if (!group && core.rtc.supported && !core.mobile.available(id))
              RHint(t(core.mobile.contactStatus(id))),
            RBtn(text: t('chats'), block: true, onTap: () => done('chat')),
            if (group || core.canCall(widget.state.contact(id))) ...[
              RBtn(
                text: t('audioCall'),
                block: true,
                onTap: () => done('audio'),
              ),
              RBtn(
                text: t('videoCall'),
                block: true,
                onTap: () => done('video'),
              ),
            ],
            if (clips.isNotEmpty)
              RBtn(
                text: t('gcLibrary'),
                block: true,
                onTap: () => done('clips'),
              ),
            for (final r in rows)
              RListRow(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        RListName(stamp(r).toString().split('.').first),
                        Text(
                          describe(r),
                          style: rs(
                            context,
                            RipploText.rowHint,
                            context.rc.text2,
                          ),
                        ),
                      ],
                    ),
                  ),
                  RIconBtn(
                    icon: LucideIcons.bin,
                    label: t('delete'),
                    onTap: () => done('del:${r['id']}'),
                  ),
                ],
              ),
            RBtn(
              text: t('cancel'),
              block: true,
              kind: RBtnKind.ghost,
              onTap: () => Navigator.pop(ctx),
            ),
          ],
        );
        // A modal lives above the list. Retire its snapshot as soon as the
        // source is hidden, locked, deleted or replaced.
        return ListenableBuilder(
          listenable: Listenable.merge([state, storage.callRevision]),
          child: sheet,
          builder: (context, child) {
            if (mounted &&
                identical(storage, core.dbOrNull) &&
                identical(storage, db) &&
                revision == storage.callRevision.value &&
                !state.lockedCall &&
                !state.hidesChat(id)) {
              return child!;
            }
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (context.mounted && ModalRoute.of(context)?.isCurrent == true) {
                Navigator.pop(context);
              }
            });
            return const SizedBox.shrink();
          },
        );
      },
    );
    if (!mounted ||
        action == null ||
        widget.state.lockedCall ||
        !identical(storage, core.dbOrNull) ||
        widget.state.hidesChat(id)) {
      return;
    }
    if (action == 'chat') widget.openChat(id);
    if (action == 'clips') return recordings(context, core, ids: clips);
    if (action == 'audio' || action == 'video') {
      return redial(id, video: action == 'video');
    }
    if (action.startsWith('del:')) erase({action.substring(4): id});
  }

  String describe(HistoryRow r) {
    final call = r['callRecord'] as Map;
    final quality = callQualityDetails(call['quality']);
    final description = [
      t(call['dir'] == 'in' ? 'callsIn' : 'callsOut'),
      t(call['video'] == true ? 'videoCall' : 'audioCall'),
      if (call['reason'] != 'ended') t('call_${call['reason']}'),
      fmtDur(call['ms'] as int),
      if (call['route'] != null) call['route'],
    ].join(' · ');
    return quality.isEmpty ? description : '$description\n$quality';
  }

  Widget row(List<HistoryRow> rows, String id, String name, Contact? peer) {
    final record = rows.first;
    final chosen = rows.any((r) => selected.containsKey(r['id']));
    void toggle() => setState(() {
      for (final r in rows) {
        if (chosen) {
          selected.remove(r['id']);
        } else {
          selected[r['id'] as String] = id;
        }
      }
    });
    final call = record['callRecord'] as Map;
    final missed = call['reason'] == 'missed';
    final time = DateTime.fromMillisecondsSinceEpoch(record['ts'] as int);
    final local = MaterialLocalizations.of(context);
    final date = locale.value == 'ro'
        ? '${time.day} ${const ['ian', 'feb', 'mar', 'apr', 'mai', 'iun', 'iul', 'aug', 'sept', 'oct', 'nov', 'dec'][time.month - 1]}'
        : local.formatShortMonthDay(time);
    final clock = local.formatTimeOfDay(
      TimeOfDay.fromDateTime(time),
      alwaysUse24HourFormat:
          MediaQuery.alwaysUse24HourFormatOf(context) || locale.value == 'ro',
    );
    final incoming = call['dir'] == 'in';
    final detail = [
      if (missed) t('call_missed') else t(incoming ? 'callsIn' : 'callsOut'),
      if (!missed && call['reason'] != 'ended') t('call_${call['reason']}'),
      if (rows.length > 1) '×${rows.length}',
      if (age(time) > 1) date,
      clock,
      if (call['ms'] != 0 || call['reason'] == 'ended')
        fmtDur(call['ms'] as int),
    ].join(' · ');
    final c = context.rc;
    final ink = missed ? Color.lerp(c.danger, c.text, .22)! : c.text2;
    return Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: selected.isNotEmpty
                ? toggle
                : () => details(rows, id, name, peer == null),
            onLongPress: toggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  if (chosen)
                    SizedBox(
                      width: 48,
                      child: Lucide(LucideIcons.check, color: c.actionText),
                    )
                  else if (peer != null)
                    Avatar(name: name, photo: peer.avatar, size: 48)
                  else
                    groupAvatar(name, call),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: rs(context, RipploText.listName, c.text),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Lucide(
                              callDirection(missed: missed, incoming: incoming),
                              size: 15,
                              color: ink,
                            ),
                            const SizedBox(width: 5),
                            if (call['video'] == true)
                              Padding(
                                padding: const EdgeInsets.only(right: 5),
                                child: CallGlyph(
                                  CallSymbol.video,
                                  ink,
                                  size: 15,
                                ),
                              ),
                            Flexible(
                              child: Tooltip(
                                message: '$date · $clock',
                                child: Text(
                                  detail,
                                  style: rs(context, RipploText.rowHint, ink),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (selected.isEmpty &&
            (peer == null || widget.core?.canCall(peer) == true))
          RIconBtn(
            icon: LucideIcons.phone,
            size: 22,
            label: "${t('callsRedial')} $name",
            onTap: () => redial(id, choose: call['video'] == true),
          ),
      ],
    );
  }

  Widget groupAvatar(String name, Map call) {
    final peers = [
      for (final id
          in (call['participants'] as List? ?? []).whereType<String>())
        if (!widget.state.hidesChat(id) && widget.state.contact(id) != null)
          widget.state.contact(id)!,
    ];
    if (peers.length < 2) return Avatar(name: name, size: 48);
    return SizedBox(
      width: 48,
      height: 48,
      child: Stack(
        children: [
          for (var i = 0; i < 2; i++)
            Positioned(
              top: i * 14.0,
              left: i * 14.0,
              child: Avatar(
                name: peers[i].name,
                photo: peers[i].avatar,
                size: 34,
              ),
            ),
        ],
      ),
    );
  }

  Widget header(BuildContext context) {
    if (selected.isNotEmpty) {
      return RHdr(
        children: [
          RIconBtn(icon: LucideIcons.x, label: t('cancel'), onTap: reset),
          Expanded(child: Text('${selected.length}')),
          RIconBtn(
            icon: LucideIcons.bin,
            label: t('delete'),
            onTap: () => erase(Map.of(selected)),
          ),
        ],
      );
    }
    final c = context.rc;
    return RHdr(
      children: [
        if (picking || searching)
          Tooltip(
            message: t('back'),
            child: RIconBtn(
              label: t('back'),
              onTap: reset,
              icon: LucideIcons.chevronLeft,
            ),
          ),
        if (searching)
          HeaderSearch(onChanged: (v) => setState(() => query = v))
        else ...[
          RHdrTitle(
            picking
                ? t('newCall')
                : filter == filters.first
                ? t('callsTab')
                : t(filter),
            fit: true,
          ),
          Tooltip(
            message: t('search'),
            child: RIconBtn(
              label: t('search'),
              icon: LucideIcons.search,
              onTap: () => setState(() => searching = true),
            ),
          ),
        ],
        if (!picking && !searching && widget.core?.groupCalls.archive != null)
          RIconBtn(
            icon: LucideIcons.lock,
            label: t('gcLibrary'),
            onTap: () => recordings(context, widget.core!),
          ),
        if (!picking)
          PopupMenuButton<String>(
            key: const ValueKey('calls.filters'),
            icon: Lucide(
              const LucideData('Options', [
                6,
                12,
                5,
                .65,
                .65,
                6,
                12,
                12,
                .65,
                .65,
                6,
                12,
                19,
                .65,
                .65,
              ]),
              color: c.text,
            ),
            position: PopupMenuPosition.under,
            offset: const Offset(0, 4),
            elevation: 5,
            color: c.surface,
            surfaceTintColor: const Color(0x00000000),
            shadowColor: const Color(0x4D000000),
            constraints: const BoxConstraints(minWidth: 188, maxWidth: 256),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: BorderSide(color: c.actionText.withValues(alpha: .18)),
            ),
            clipBehavior: Clip.antiAlias,
            menuPadding: const EdgeInsets.all(6),
            popUpAnimationStyle: AnimationStyle(
              duration: motion(context, kMotion),
              reverseDuration: motion(
                context,
                const Duration(milliseconds: 130),
              ),
              curve: kMotionCurve,
              reverseCurve: Curves.easeInCubic,
            ),
            onSelected: (v) => setState(() => filter = v),
            itemBuilder: (_) => [
              for (final key in filters)
                PopupMenuItem<String>(
                  padding: EdgeInsets.zero,
                  value: key,
                  child: _FilterChoice(label: key, selected: key == filter),
                ),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.state,
    builder: (context, _) => FutureBuilder<List<HistoryRow>>(
      key: ObjectKey(db),
      future: records,
      builder: (context, snapshot) {
        if (widget.state.lockedCall) return const SizedBox.shrink();
        final chats = {for (final c in widget.state.chats) c.id: c};
        final hidden = {
          for (final c in widget.state.chats)
            if (c.vaultHidden) c.id,
        };
        final search = query.trim().toLowerCase();
        bool includes(String name) =>
            search.isEmpty || name.toLowerCase().contains(search);
        final items = <Widget>[];
        if (picking) {
          for (final group in widget.state.chats) {
            if (group.type != 'group' ||
                group.excluded ||
                hidden.contains(group.id) ||
                !includes(group.name)) {
              continue;
            }
            items.add(
              ListTile(
                leading: Avatar(
                  name: group.name,
                  photo: group.groupPhoto,
                  group: true,
                  size: 44,
                ),
                title: Text(group.name),
                subtitle: Text(ro ? 'Apel de grup' : 'Group call'),
                onTap: () => redial(group.id, choose: true),
              ),
            );
          }
          final peers = [
            for (final id in widget.state.contacts.keys)
              if (widget.state.contact(id) case final peer?
                  when !hidden.contains(peer.id) &&
                      includes(peer.name) &&
                      widget.core?.canCall(peer) == true)
                peer,
          ]..sort((a, b) => a.name.compareTo(b.name));
          for (final peer in peers) {
            items.add(
              ListTile(
                leading: Avatar(name: peer.name, photo: peer.avatar, size: 44),
                title: Text(peer.name, style: rs(context, RipploText.listName)),
                trailing: Lucide(
                  LucideIcons.phone,
                  color: context.rc.text,
                  size: 22,
                ),
                onTap: () => redial(peer.id, choose: true),
              ),
            );
          }
          if (items.isEmpty) items.add(REmpty(t('noContacts')));
        } else if (snapshot.hasError) {
          items.add(REmpty(t('callsError')));
          items.add(RBtn(text: t('callsRetry'), onTap: refresh));
        } else if (!snapshot.hasData &&
            snapshot.connectionState == ConnectionState.waiting) {
          items.add(const Center(child: CircularProgressIndicator()));
        } else {
          final rows = snapshot.data ?? const <HistoryRow>[];
          String? section;
          for (var i = 0; i < rows.length;) {
            final record = rows[i++];
            final id = record['chatId'] as String;
            final peer = widget.state.contact(id);
            final group = widget.core == null ? null : chats[id];
            final name = peer?.name ?? group?.name ?? '';
            final call = record['callRecord'] as Map;
            if (hidden.contains(id) ||
                (peer == null && group?.type != 'group') ||
                !includes(name) ||
                !matches(call)) {
              continue;
            }
            final run = [record];
            final bucket = age(stamp(record));
            final label = day(stamp(record));
            while (i < rows.length &&
                rows[i]['chatId'] == id &&
                age(stamp(rows[i])) == bucket) {
              final next = rows[i]['callRecord'] as Map;
              if (['video', 'reason', 'dir'].any((k) => next[k] != call[k])) {
                break;
              }
              run.add(rows[i++]);
            }
            if (section != label) {
              section = label;
              items.add(RSection(label));
            }
            items.add(row(run, id, name, peer));
          }
          final filtered = filter != filters.first || query.trim().isNotEmpty;
          if (items.isEmpty) {
            items.add(REmpty(t(filtered ? 'callNoMatch' : 'callsEmpty')));
            if (filtered) {
              items.add(
                RBtn(
                  text: t('callsAll'),
                  onTap: () {
                    filter = filters.first;
                    reset();
                  },
                ),
              );
            }
          }
          if (more ||
              (filtered && historyLimit == 200 && widget.core != null)) {
            items.add(
              RBtn(
                text: t('olderCalls'),
                onTap: () {
                  historyLimit += 200;
                  refresh();
                },
              ),
            );
          }
        }
        return PopScope(
          canPop: !preparing && !picking && !searching && selected.isEmpty,
          onPopInvokedWithResult: (popped, _) {
            if (!popped && preparing) {
              setState(() => preparing = false);
              return;
            }
            if (!popped) reset();
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              RPage(
                controller: scroll,
                lazy: true,
                keepClearOfBars: true,
                fadeEdges: false,
                fixedHeader: header(context),
                children: [
                  ...items,
                  if (!picking && selected.isEmpty && widget.core != null)
                    const SizedBox(height: 72),
                ],
              ),
              if (!picking && selected.isEmpty && widget.core != null)
                Positioned(
                  right: kPagePadX,
                  bottom: RTabBar.actionBottom(context),
                  child: RIconBtn(
                    label: t('newCall'),
                    onTap: () => setState(() {
                      picking = true;
                      searching = false;
                      query = '';
                    }),
                    child: Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: context.rc.action,
                      ),
                      child: Stack(
                        children: [
                          Lucide(
                            LucideIcons.phone,
                            size: 23,
                            color: context.rc.onAction,
                          ),
                          Positioned(
                            right: 0,
                            top: 0,
                            child: Lucide(
                              LucideIcons.plus,
                              size: 12,
                              color: context.rc.onAction,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (preparing && widget.state.call == null)
                ColoredBox(
                  color: const Color(0xff17191f),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        t('callConnecting'),
                        style: const TextStyle(
                          color: Color(0xffffffff),
                          fontSize: 20,
                        ),
                      ),
                      const SizedBox(height: 32),
                      DecoratedBox(
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(0xffc93642),
                        ),
                        child: RIconBtn(
                          icon: LucideIcons.x,
                          label: t('cancel'),
                          onTap: () => setState(() => preparing = false),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}

class _FilterChoice extends StatelessWidget {
  const _FilterChoice({required this.label, required this.selected});
  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final tint = selected
        ? c.actionText
        : label == 'callsMissed'
        ? Color.lerp(c.danger, c.text, .22)!
        : c.text2;
    final icon = switch (label) {
      'callsAll' => LucideIcons.historyClock,
      'callsMissed' => LucideIcons.phoneOff,
      _ => LucideIcons.phone,
    };
    return Semantics(
      selected: selected,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: selected
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                gradient: LinearGradient(
                  colors: [
                    c.action.withValues(alpha: .20),
                    c.action.withValues(alpha: .07),
                  ],
                ),
                border: Border.all(color: c.actionText.withValues(alpha: .22)),
              )
            : null,
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(11),
                color: tint.withValues(alpha: .10),
              ),
              child: label == 'galleryVideo'
                  ? CallGlyph(CallSymbol.video, tint, size: 18)
                  : Lucide(icon, color: tint, size: 18),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                t(label),
                style:
                    rs(
                      context,
                      RipploText.body,
                      selected ? c.actionText : c.text,
                    ).copyWith(
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 20,
              child: selected
                  ? Lucide(LucideIcons.check, color: c.actionText, size: 18)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
