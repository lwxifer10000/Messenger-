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
    return Padding(
      padding: const EdgeInsets.only(left: 20, right: 8),
      child: Row(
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
                    Avatar(name: peer.name, photo: peer.avatar, size: 40),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            peer.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: rs(
                              context,
                              RipploText.listName,
                              c.text,
                            ).copyWith(fontWeight: FontWeight.w500),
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
      ),
    );
  }

  Widget header(BuildContext context) {
    final c = context.rc;
    final profile = widget.state.profile;
    return Material(
      color: c.surface,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              if (picking || searching)
                IconButton(
                  tooltip: t('back'),
                  onPressed: reset,
                  icon: Lucide(LucideIcons.chevronLeft, color: c.text),
                )
              else
                IconButton(
                  tooltip: t('profile'),
                  onPressed: widget.openSettings,
                  icon: Avatar(
                    name: profile?.name,
                    photo: profile?.avatar,
                    size: 30,
                  ),
                ),
              const SizedBox(width: 10),
              Expanded(
                child: searching
                    ? TextField(
                        autofocus: true,
                        decoration: InputDecoration(
                          hintText: t('search'),
                          border: InputBorder.none,
                        ),
                        onChanged: (v) => setState(() => query = v),
                      )
                    : Text(
                        picking
                            ? t('newCall')
                            : filter == filters.first
                            ? 'Messenger'
                            : t(filter),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: rs(
                          context,
                          RipploText.titleLarge,
                          c.text,
                        ).copyWith(fontSize: 21, fontWeight: FontWeight.w500),
                      ),
              ),
              if (!searching)
                IconButton(
                  tooltip: t('search'),
                  onPressed: () => setState(() => searching = true),
                  icon: Lucide(LucideIcons.search, size: 22, color: c.text),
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
                  initialValue: filter,
                  onSelected: (v) => setState(() => filter = v),
                  itemBuilder: (_) => [
                    for (final key in filters)
                      CheckedPopupMenuItem(
                        value: key,
                        checked: filter == key,
                        child: Text(t(key)),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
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
                leading: Avatar(name: peer.name, photo: peer.avatar, size: 40),
                title: Text(peer.name),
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
        final c = context.rc;
        return PopScope(
          canPop: !picking && !searching,
          onPopInvokedWithResult: (popped, _) {
            if (!popped) reset();
          },
          child: Material(
            color: c.bg,
            child: Column(
              children: [
                header(context),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      bottom:
                          MediaQuery.paddingOf(context).bottom +
                          RTabBar.clearance(context),
                    ),
                    child: Stack(
                      children: [
                        ListView(
                          padding: const EdgeInsets.only(top: 6, bottom: 84),
                          children: items,
                        ),
                        if (!picking && widget.core != null)
                          Positioned(
                            right: 16,
                            bottom: 16,
                            child: FloatingActionButton(
                              heroTag: null,
                              tooltip: t('newCall'),
                              backgroundColor: Color.alphaBlend(
                                c.accent.withValues(alpha: .14),
                                c.surface2,
                              ),
                              foregroundColor: c.text,
                              elevation: 1,
                              onPressed: () => setState(() {
                                picking = true;
                                searching = false;
                                query = '';
                              }),
                              child: Stack(
                                children: [
                                  Lucide(
                                    LucideIcons.phone,
                                    size: 25,
                                    color: c.text,
                                  ),
                                  Positioned(
                                    right: 0,
                                    top: 0,
                                    child: Lucide(
                                      LucideIcons.plus,
                                      size: 13,
                                      color: c.text,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
