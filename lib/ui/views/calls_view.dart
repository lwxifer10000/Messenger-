import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart';
import '../../core/messenger_core.dart';
import '../../crypto/contact_card_codec.dart' show RipploError;
import '../../data/app_database.dart';
import '../../translations.dart';
import '../components/privacy_prompt.dart';
import '../components/call_controls.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart';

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
  bool dialing = false;
  bool picking = false;
  bool searching = false;
  String query = '';
  static const filters = [
    'callsAll',
    'callsMissed',
    'callsAudio',
    'galleryVideo',
  ];
  bool visible(Contact c) =>
      !widget.state.hidesChat(c.id) &&
      c.name.toLowerCase().contains(query.trim().toLowerCase());
  void reset() => setState(() {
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
  Future<List<HistoryRow>>? load() {
    final request = ++generation;
    return db?.recentCalls(current: () => mounted && request == generation);
  }

  void bind() {
    final next = ModalRoute.isCurrentOf(context) == false
        ? null
        : widget.core?.dbOrNull;
    if (identical(db, next)) return;
    db?.callRevision.removeListener(refresh);
    db = next;
    db?.callRevision.addListener(refresh);
    records = load();
  }

  void refresh() => setState(() {
    records = load();
  });

  @override
  void dispose() {
    db?.callRevision.removeListener(refresh);
    super.dispose();
  }

  Future<void> redial(String peer) async {
    final core = widget.core;
    final storage = db;
    if (core == null ||
        dialing ||
        storage == null ||
        widget.state.hidesChat(peer)) {
      return;
    }
    bool valid() =>
        mounted &&
        !widget.state.hidesChat(peer) &&
        identical(storage, core.dbOrNull) &&
        ModalRoute.of(context)?.isCurrent != false;
    dialing = true;
    try {
      if (core.needsCallConsent(peer)) {
        if (!await confirmPrivacy(context, 'directNotice') || !valid()) return;
        await core.saveSettings({'directConsent': true});
      }
      if (valid()) {
        if (picking) reset();
        await core.startCall(peer);
      }
    } catch (e) {
      if (valid()) {
        toast(t(e is RipploError ? 'err_${e.code}' : 'err_call_unsupported'));
      }
    } finally {
      dialing = false;
    }
  }

  bool matches(Map call) => switch (filter) {
    'callsMissed' => call['reason'] == 'missed',
    'galleryVideo' => call['video'] == true,
    'callsAudio' => call['video'] == false,
    _ => true,
  };

  Widget row(HistoryRow record, Contact peer) {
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
      date,
      if (call['ms'] != 0 || call['reason'] == 'ended')
        fmtDur(call['ms'] as int),
    ].join(' · ');
    final c = context.rc;
    final ink = missed ? Color.lerp(c.danger, c.text, .22)! : c.text2;
    return Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: () {
              if (visible(peer)) widget.openChat(peer.id);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  Avatar(name: peer.name, photo: peer.avatar, size: 44),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          peer.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: rs(context, RipploText.listName, c.text),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Lucide(
                              missed
                                  ? const LucideData('Missed', [
                                      0,
                                      3,
                                      16,
                                      1,
                                      3,
                                      6,
                                      1,
                                      13,
                                      6,
                                      0,
                                      3,
                                      6,
                                      1,
                                      12,
                                      16,
                                      1,
                                      21,
                                      6,
                                    ])
                                  : incoming
                                  ? const LucideData('Incoming', [
                                      0,
                                      19,
                                      5,
                                      1,
                                      5,
                                      19,
                                      0,
                                      5,
                                      7,
                                      1,
                                      5,
                                      19,
                                      1,
                                      17,
                                      19,
                                    ])
                                  : const LucideData('Outgoing', [
                                      0,
                                      5,
                                      19,
                                      1,
                                      19,
                                      5,
                                      0,
                                      7,
                                      5,
                                      1,
                                      19,
                                      5,
                                      1,
                                      19,
                                      17,
                                    ]),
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
        if (widget.core?.canCall(peer) == true)
          RIconBtn(
            icon: LucideIcons.phone,
            size: 22,
            label: "${t('callsRedial')} ${peer.name}",
            onTap: () => redial(peer.id),
          ),
      ],
    );
  }

  Widget header(BuildContext context) {
    final c = context.rc;
    final profile = widget.state.profile;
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
          )
        else
          RIconBtn(
            label: t('profile'),
            onTap: widget.openSettings,
            child: Avatar(
              name: profile?.name,
              photo: profile?.avatar,
              size: 36,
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
      future: records,
      builder: (context, snapshot) {
        final items = <Widget>[];
        if (picking) {
          final peers = [
            for (final id in widget.state.contacts.keys)
              if (widget.state.contact(id) case final peer?
                  when visible(peer) && widget.core?.canCall(peer) == true)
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
                onTap: () => redial(peer.id),
              ),
            );
          }
          if (items.isEmpty) items.add(REmpty(t('noContacts')));
        } else if (snapshot.hasError) {
          items.add(REmpty(t('callsError')));
          items.add(RBtn(text: t('callsRetry'), onTap: refresh));
        } else if (snapshot.connectionState == ConnectionState.waiting) {
          items.add(const Center(child: CircularProgressIndicator()));
        } else {
          for (final record in snapshot.data ?? const <HistoryRow>[]) {
            final peer = widget.state.contact(record['chatId'] as String);
            if (peer != null &&
                visible(peer) &&
                matches(record['callRecord'] as Map)) {
              items.add(row(record, peer));
            }
          }
          if (items.isEmpty) items.add(REmpty(t('callsEmpty')));
        }
        return PopScope(
          canPop: !picking && !searching,
          onPopInvokedWithResult: (popped, _) {
            if (!popped) reset();
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              RPage(
                lazy: true,
                keepClearOfBars: true,
                fixedHeader: header(context),
                children: [
                  ...items,
                  if (!picking && widget.core != null)
                    const SizedBox(height: 72),
                ],
              ),
              if (!picking && widget.core != null)
                Positioned(
                  right: kPagePadX,
                  bottom:
                      MediaQuery.paddingOf(context).bottom +
                      RTabBar.clearance(context) +
                      8,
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
