import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../../services/native_sms.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../translations.dart';
import '../ui_request_state.dart';
import '../shared_widgets.dart';
import '../components/outbox_sheet.dart';
import '../../util/js_compat.dart' as js;

String formatChatTime(int ts) {
  if (ts == 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  final n = DateTime.fromMillisecondsSinceEpoch(js.now());
  final ro = locale.value == 'ro';
  String two(int v) => v.toString().padLeft(2, '0');
  if (d.year == n.year && d.month == n.month && d.day == n.day) {
    if (ro) return '${two(d.hour)}:${two(d.minute)}';
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    return '${two(h)}:${two(d.minute)} ${d.hour < 12 ? 'AM' : 'PM'}';
  }
  const en = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  const rom = [
    'ian.',
    'feb.',
    'mar.',
    'apr.',
    'mai',
    'iun.',
    'iul.',
    'aug.',
    'sept.',
    'oct.',
    'nov.',
    'dec.',
  ];
  return ro ? '${d.day} ${rom[d.month - 1]}' : '${en[d.month - 1]} ${d.day}';
}

class ChatsView extends StatefulWidget {
  const ChatsView({
    super.key,
    this.state,
    this.radioShortcut,
    this.onSms,
    this.sms,
    this.onOpenSettings,
    this.onOpenChat,
    this.onAddContact,
    this.onNewChat,
  });

  final RipploState? state;
  final Widget? radioShortcut;
  final VoidCallback? onSms;
  final NativeSms? sms;
  final VoidCallback? onOpenSettings;
  final ValueChanged<String>? onOpenChat;
  final VoidCallback? onAddContact;
  final VoidCallback? onNewChat;

  @override
  State<ChatsView> createState() => _ChatsViewState();
}

class _ChatsViewState extends State<ChatsView> with WidgetsBindingObserver {
  late final _sms = widget.sms ?? nativeSms;
  final _threads = <int, SmsRow>{};
  final _unread = <int, int>{};
  Set<int> _pins = {};
  Map<String, SmsPerson> _names = {};
  bool _older = false;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    if (widget.onSms != null) {
      WidgetsBinding.instance.addObserver(this);
      _sms.addListener(_refresh);
      _refresh();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    _revision++;
    if (widget.onSms != null) {
      WidgetsBinding.instance.removeObserver(this);
      _sms.removeListener(_refresh);
      unawaited(_sms.observe(this, false));
    }
    super.dispose();
  }

  Future<void> _refresh() async {
    final rev = ++_revision;
    bool current() => mounted && rev == _revision;
    try {
      final status = await _sms.status();
      if (!current()) return;
      if (status.ready) {
        unawaited(_sms.observe(this, true));
        final rows = await _sms.list(0);
        final pins = status.pins.isEmpty ? <SmsRow>[] : await _sms.pinned('');
        if (!current()) return;
        final first = <int, SmsRow>{};
        final unread = <int, int>{};
        final seen = <int>{};
        for (final row in [...pins, ...rows]) {
          if (!seen.add(row.id) || row.thread <= 0) continue;
          first.putIfAbsent(row.thread, () => row);
          if (row.unread) unread[row.thread] = (unread[row.thread] ?? 0) + 1;
        }
        final names = status.contacts
            ? await _sms.people(first.values.map((r) => r.address))
            : <String, SmsPerson>{};
        if (!current()) return;
        setState(() {
          _names = names;
          _threads
            ..clear()
            ..addAll(first);
          _unread
            ..clear()
            ..addAll(unread);
          _pins = status.pins;
          _older = rows.length == NativeSms.page;
        });
        return;
      }
    } catch (_) {}
    if (!current()) return;
    unawaited(_sms.observe(this, false));
    setState(() {
      _threads.clear();
      _unread.clear();
      _names = {};
      _pins = {};
      _older = false;
    });
  }

  Widget _smsRow(BuildContext context, SmsRow row) {
    final name =
        _names[row.address]?.name ??
        (row.address.isEmpty ? t('smsUnknown') : row.address);
    final count = _unread[row.thread] ?? 0;
    return RListRow(
      onTap: () {
        _sms.openThread(row);
        widget.onSms!();
      },
      children: [
        Avatar(name: name),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              RListName(name),
              RListPrev(children: [Text('SMS  ·  ${row.body}')]),
            ],
          ),
        ),
        RListMeta(
          children: [
            Text(formatChatTime(row.time)),
            if (count > 0) RBadge('$count'),
          ],
        ),
      ],
    );
  }

  String _q = '';
  bool _archive = false;

  RipploState get _state => widget.state ?? api.state;

  void _add() => (widget.onAddContact ?? () => ui.add = const AddRequest())();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_state, locale]),
    builder: (context, _) {
      final s = _state;
      final q = _q.toLowerCase();
      final list = [
        for (final pinned in [true, false])
          for (final c in s.chats)
            if ((c['pinned'] == true) == pinned &&
                (c['archived'] == true) == _archive &&
                c.name.toLowerCase().contains(q))
              c,
      ];
      final merged = <({int ts, bool pin, Widget row})>[
        for (final c in list)
          (ts: c.lastTs, pin: c['pinned'] == true, row: _row(context, s, c)),
        if (!_archive)
          for (final row in _threads.values)
            if (q.isEmpty ||
                row.address.contains(q) ||
                row.body.toLowerCase().contains(q) ||
                (_names[row.address]?.name.toLowerCase().contains(q) ?? false))
              (
                ts: row.time,
                pin: _pins.contains(row.thread),
                row: _smsRow(context, row),
              ),
      ];
      if (_threads.isNotEmpty) {
        merged.sort(
          (a, b) => a.pin == b.pin
              ? b.ts.compareTo(a.ts)
              : a.pin
              ? -1
              : 1,
        );
      }
      final requests = [
        for (final id in s.contacts.keys)
          if (s.contact(id) case final c?
              when c.request == 'in' && c.name.toLowerCase().contains(q))
            c,
      ];
      final profile = s.profile;
      final queued = s.outbox.values.where((m) => m.waiting).length;
      final mq = MediaQuery.of(context);
      final centerH =
          mq.size.height -
          (mq.padding.top + kPageTop) -
          (mq.padding.bottom + kPageBottomReserve);
      return RPage(
        children: [
          RHdr(
            children: [
              RIconBtn(
                label: t('profile'),
                onTap: widget.onOpenSettings,
                child: Avatar(
                  name: profile?.name,
                  photo: profile?.avatar,
                  size: 36,
                ),
              ),
              RHdrTitle(t('chats')),
              RIconBtn(
                icon: LucideIcons.qrCode,
                label: t('addContact'),
                onTap: _add,
              ),
              RIconBtn(
                icon: LucideIcons.pencil,
                label: t('newChat'),
                onTap: widget.onNewChat ?? () => ui.newChat = 'chat',
              ),
            ],
          ),
          RField(
            search: true,
            hint: t('search'),
            label: t('search'),
            onChanged: (v) => setState(() => _q = v),
          ),
          if (!_archive && q.isEmpty && queued > 0)
            RListRow(
              onTap: () => showGeneralDialog<void>(
                context: context,
                transitionDuration: Duration.zero,
                pageBuilder: (ctx, _, _) => OutboxSheet(
                  state: s,
                  time: formatChatTime,
                  openChat: widget.onOpenChat,
                ),
              ),
              children: [
                const RIconFrame(LucideIcons.send),
                Expanded(child: RListName(t('outTitle'))),
                RBadge('$queued'),
              ],
            ),
          if (!_archive && q.isEmpty && widget.radioShortcut != null)
            widget.radioShortcut!,
          if (_archive || s.chats.any((c) => c['archived'] == true))
            RBtn(
              text: t(_archive ? 'chats' : 'archivedChats'),
              kind: RBtnKind.ghost,
              onTap: () => setState(() => _archive = !_archive),
            ),
          if (requests.isNotEmpty && !_archive)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: RBlock(
                children: [
                  RSection('${t('requests')} · ${requests.length}'),
                  const SizedBox(height: 1),
                  for (final c in requests)
                    RListRow(
                      children: [
                        Avatar(name: c.name, photo: c.avatar, shield: true),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              RListName(
                                c['pinned'] == true ? '★ ${c.name}' : c.name,
                              ),
                              RListPrev(children: [Text(t('wantsToAdd'))]),
                            ],
                          ),
                        ),
                        RBtn(
                          text: t('decline'),
                          kind: RBtnKind.ghost,
                          sm: true,
                          onTap: () => api.declineRequest(c.id),
                        ),
                        RBtn(
                          text: t('accept'),
                          sm: true,
                          onTap: () => api.acceptRequest(c.id),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          if (s.chats.isEmpty && requests.isEmpty && _threads.isEmpty)
            SizedBox(
              height: centerH,
              child: DefaultTextStyle(
                style: rs(context, RipploText.body),
                textAlign: TextAlign.center,
                child: Padding(
                  padding: const EdgeInsets.all(kCenterPad),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: gapped(
                      [
                        Lucide(
                          LucideIcons.waves,
                          size: 72,
                          strokeWidth: 1,
                          color: context.rc.accent,
                        ),
                        RCenterText(t('emptyChats')),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [RBtn(text: t('addContact'), onTap: _add)],
                        ),
                      ],
                      kCenterGap,
                      vertical: true,
                    ),
                  ),
                ),
              ),
            ),
          for (final item in merged) item.row,
          if (_older && !_archive)
            RBtn(
              text: t('smsOlder'),
              kind: RBtnKind.ghost,
              onTap: widget.onSms,
            ),
        ],
      );
    },
  );

  Widget _row(BuildContext context, RipploState s, Chat c) {
    final contact = s.contact(c.id);
    final shield = c.type == 'direct' && contact?.verification == 'none';
    final kind = c.lastKind;
    final prev = c['draft'] is String
        ? [Text('${t("draftLabel")} · ${c["draft"]}')]
        : kind == 'file'
        ? [Text(t('documentLabel'))]
        : kind == 'voice'
        ? [Lucide(LucideIcons.mic, size: 14), Text(t('voiceMessage'))]
        : kind != null
        ? [Text(t(kind == 'video' ? 'videoMessage' : 'photoMessage'))]
        : c.lastText.isEmpty
        ? null
        : [Text(c.lastText)];
    return RListRow(
      onTap: () => widget.onOpenChat?.call(c.id),
      children: [
        Avatar(
          name: c.name,
          photo: contact?.avatar,
          group: c.type == 'group',
          shield: shield,
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              RListName(c.name),
              if (prev != null) RListPrev(children: prev),
            ],
          ),
        ),
        RListMeta(
          children: [
            Text(formatChatTime(c.lastTs)),
            if (c.unread > 0) RBadge('${c.unread}'),
          ],
        ),
      ],
    );
  }
}
