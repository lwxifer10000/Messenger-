import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../../services/native_sms.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import '../components/sim_tools.dart';
import 'chat_list_view.dart';

typedef _Review = ({String number, String text, int sub, int parts});

class SmsView extends StatefulWidget {
  const SmsView({super.key, required this.onBack, this.service});
  final VoidCallback onBack;
  final NativeSms? service;

  @override
  State<SmsView> createState() => _SmsViewState();
}

class _SmsViewState extends State<SmsView> with WidgetsBindingObserver {
  late final api = widget.service ?? nativeSms;
  final address = TextEditingController(), body = TextEditingController();
  final scroll = ScrollController();
  SmsAccess? access;
  List<SmsRow> rows = [];
  int? thread, selected;
  int generation = 0;
  bool busy = false, older = false, settings = false, discard = false;
  String? issue;
  _Review? review;
  bool requestReport = false;
  SmsDraft? request;
  bool get inbox => thread == null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    api.addListener(changed);
    changed();
  }

  @override
  void dispose() {
    generation++;
    api.removeListener(changed);
    WidgetsBinding.instance.removeObserver(this);
    unawaited(api.watch(false));
    address.dispose();
    body.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) changed();
  }

  void changed() {
    final d = api.take();
    if (d != null) {
      if (busy || review != null || body.text.isNotEmpty) {
        setState(() => issue = 'smsBusy');
      } else {
        request = d;
      }
    }
    unawaited(refresh());
  }

  Future<void> refresh({bool more = false}) async {
    final stamp = ++generation;
    try {
      final status = await api.status();
      if (!mounted || generation != stamp) return;
      if (!status.ready) {
        unawaited(api.watch(false));
        setState(() {
          if (access?.ready == true) reset();
          access = status;
          rows = [];
          selected = null;
        });
        return;
      }
      unawaited(api.watch(true));
      final d = request;
      request = null;
      setState(() {
        access = status;
        if (!status.sims.containsKey(selected)) {
          review = null;
          selected = status.preferred;
        }
        if (d != null) {
          reset();
          if (d.invalid) {
            issue = 'smsInvalid';
          } else if (!d.inbox) {
            thread = 0;
            address.text = d.address;
            body.text = d.body;
          }
        }
      });
      if (thread == 0) return;
      final before = more && rows.isNotEmpty ? rows.last.id : 0;
      final page = await api.list(thread ?? 0, before: before);
      if (!mounted || generation != stamp) return;
      setState(() {
        rows = before > 0 ? [...rows, ...page] : page;
        older = page.length == NativeSms.page;
      });
    } catch (_) {
      if (!mounted || generation != stamp) return;
      setState(() {
        rows = [];
        review = null;
        access = null;
        issue = 'smsErr';
      });
    }
  }

  void reset() {
    thread = null;
    rows = [];
    older = settings = discard = false;
    issue = null;
    review = null;
    address.clear();
    body.clear();
  }

  void open([SmsRow? row]) {
    setState(() {
      reset();
      thread = row?.thread ?? 0;
      address.text = row?.address ?? '';
    });
    unawaited(refresh());
  }

  void back() {
    if (busy) return;
    if (review != null || settings || discard) {
      setState(() {
        review = null;
        settings = discard = false;
      });
    } else if (!inbox) {
      if (body.text.isNotEmpty) {
        setState(() => discard = true);
      } else {
        closeThread();
      }
    } else {
      widget.onBack();
    }
  }

  void closeThread() {
    setState(reset);
    unawaited(refresh());
  }

  Future<void> action(
    Future<void> Function() task, [
    String error = 'smsErr',
  ]) async {
    if (busy) return;
    setState(() {
      busy = true;
      issue = null;
    });
    try {
      await task();
    } catch (_) {
      if (mounted) {
        setState(() {
          issue = error;
          review = null;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> ask(String key) => action(() async {
    await api.request(key);
    if (mounted) await refresh();
  });

  Future<void> pick() => action(() async {
    final value = await SimTools.channel.invokeMethod<String>('pickPhone');
    if (mounted && value != null) address.text = normalizePhone(value) ?? '';
  }, 'simPickError');

  Future<void> prepare() => action(() async {
    final n = normalizePhone(address.text), text = body.text, sim = selected;
    if (n == null) {
      issue = 'invalidNumber';
      return;
    }
    if (sim == null) {
      issue = 'smsNoSim';
      return;
    }
    if (text.trim().isEmpty || text.length > 1000) {
      issue = 'smsInvalid';
      return;
    }
    FocusScope.of(context).unfocus();
    final count = await api.segments(sim, text);
    if (!mounted || selected != sim || access?.ready != true || count < 1) {
      return;
    }
    setState(() {
      requestReport = false;
      review = (number: n, text: text, sub: sim, parts: count);
    });
  }, 'smsErrorSend');

  Future<void> send(_Review r) => action(() async {
    if (review != r || r.sub != selected || access?.ready != true) return;
    final id = await api.send(
      r.sub,
      r.number,
      r.text,
      r.parts,
      report: requestReport,
    );
    if (!mounted) return;
    setState(() {
      reset();
      if (id > 0) {
        thread = id;
        address.text = r.number;
      }
    });
    if (scroll.hasClients) scroll.jumpTo(0);
    await refresh();
  }, 'smsErrorSend');

  String simName(int id) {
    final slot = access?.sims[id] ?? 0;
    return slot > 0 ? 'SIM $slot' : t('smsDefaultSim');
  }

  Widget icon(LucideData data, String label, VoidCallback tap) =>
      RIconBtn(icon: data, label: t(label), onTap: busy ? null : tap);

  Widget setup(SmsAccess? status) {
    final c = context.rc;
    return ListView(
      padding: const EdgeInsets.only(top: 16, bottom: 40),
      children: gapped(
        [
          RCard(
            pad: true,
            children: [RLabel(t('smsSetup')), RHint(t('smsPurpose'))],
          ),
          RHint(t('smsPrivacy')),
          RHint(t('smsCaution'), color: c.warn),
          RHint(t('smsMms'), color: c.warn),
          if (status != null && !status.available)
            RHint(t('smsUnavailable'))
          else if (status != null && !status.role)
            RBtn(text: t('smsRole'), onTap: busy ? null : () => ask('role'))
          else if (status != null && !status.ready)
            RBtn(
              text: t('smsPermissions'),
              onTap: busy ? null : () => ask('permissions'),
            ),
          if (status?.ready == true) ...[
            RHint(t('smsStatusHint')),
            if (status?.phone == false) ...[
              RHint(t('smsSimHint')),
              RBtn(
                text: t('smsSimPermission'),
                kind: RBtnKind.ghost,
                onTap: busy ? null : () => ask('phone'),
              ),
            ],
          ],
          RBtn(
            text: t('smsSettings'),
            kind: RBtnKind.ghost,
            onTap: busy ? null : () => ask('settings'),
          ),
        ],
        14,
        vertical: true,
      ),
    );
  }

  Widget moreButton() => RBtn(
    text: t('smsOlder'),
    kind: RBtnKind.ghost,
    sm: true,
    onTap: busy ? null : () => action(() => refresh(more: true)),
  );

  Widget warning(MapEntry<String, int> entry) {
    final mms = entry.key == 'mms';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: RCard(
        pad: true,
        children: [
          RLabel(t(mms ? 'smsMmsMissed' : 'smsStoreFailed')),
          RHint(formatChatTime(entry.value)),
          RHint(
            t(mms ? 'smsMmsRecover' : 'smsStoreRecover'),
            color: context.rc.warn,
          ),
          if (mms)
            RBtn(
              text: t('smsSettings'),
              kind: RBtnKind.ghost,
              sm: true,
              onTap: busy ? null : () => ask('settings'),
            ),
          RBtn(
            text: t('smsDismissWarning'),
            sm: true,
            kind: RBtnKind.ghost,
            onTap: busy
                ? null
                : () => action(() async {
                    await api.acknowledge(entry.key, entry.value);
                    if (mounted) await refresh();
                  }),
          ),
        ],
      ),
    );
  }

  Widget conversations() {
    final warnings = access!.warnings.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final first = <int, SmsRow>{};
    final unread = <int, int>{};
    for (final m in rows) {
      first.putIfAbsent(m.thread, () => m);
      if (m.unread) unread[m.thread] = (unread[m.thread] ?? 0) + 1;
    }
    final list = first.values.toList();
    final c = context.rc;
    return ListView.builder(
      key: const PageStorageKey('sms-inbox'),
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: warnings.length + list.length + 1,
      itemBuilder: (context, index) {
        if (index < warnings.length) return warning(warnings[index]);
        final i = index - warnings.length;
        if (i == list.length) {
          if (older) return moreButton();
          return list.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: RHint(t('smsEmpty')),
                )
              : const SizedBox.shrink();
        }
        final row = list[i];
        final count = unread[row.thread] ?? 0;
        return RListRow(
          onTap: busy ? null : () => open(row),
          children: [
            RIconFrame(
              LucideIcons.messageCircle,
              color: count > 0 ? c.accent : c.text2,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RListName(
                    row.address.isEmpty ? t('smsUnknown') : row.address,
                  ),
                  Text(
                    row.body,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: rs(context, RipploText.rowHint, c.text2),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  formatChatTime(row.time),
                  style: rs(context, RipploText.sub, c.text2),
                ),
                if (count > 0) RBadge('$count'),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget bubble(SmsRow m) {
    final c = context.rc;
    final incoming = m.incoming;
    final label = [
      formatChatTime(m.time),
      if (access!.sims[m.sim] != null && access!.sims[m.sim]! > 0)
        simName(m.sim),
      if (!incoming) t(m.label),
    ].join(' · ');
    return Container(
      alignment: incoming ? Alignment.centerLeft : Alignment.centerRight,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: FractionallySizedBox(
        widthFactor: .86,
        child: Column(
          crossAxisAlignment: incoming
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.end,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: incoming ? c.surface2 : c.accent,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Text(
                m.body,
                style: rs(
                  context,
                  RipploText.body,
                  incoming ? c.text : c.onAccent,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: rs(
                context,
                RipploText.sub,
                m.kind == 5 || m.label == 'smsUndelivered' ? c.danger : c.text2,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget composer() {
    final c = context.rc;
    final status = access!;
    final reply = thread != 0;
    final allowed = !reply || normalizePhone(address.text) != null;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: gapped(
            [
              if (!allowed)
                RHint(t('smsNoReply'))
              else ...[
                if (!reply)
                  Row(
                    children: [
                      Expanded(
                        child: RField(
                          controller: address,
                          enabled: !busy,
                          hint: t('simNumber'),
                          keyboardType: TextInputType.phone,
                          maxLength: 64,
                        ),
                      ),
                      icon(LucideIcons.users, 'simPick', pick),
                    ],
                  ),
                if (status.sims.isEmpty) RHint(t('smsNoSim'), color: c.warn),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final id in status.sims.keys)
                      IntrinsicWidth(
                        child: RBtn(
                          text: simName(id),
                          sm: true,
                          icon: selected == id ? LucideIcons.check : null,
                          kind: selected == id
                              ? RBtnKind.primary
                              : RBtnKind.ghost,
                          onTap: busy
                              ? null
                              : () => setState(() => selected = id),
                        ),
                      ),
                    if (!status.phone)
                      IntrinsicWidth(
                        child: RBtn(
                          sm: true,
                          text: t('smsSimPermission'),
                          kind: RBtnKind.ghost,
                          onTap: busy
                              ? null
                              : () => setState(() => settings = true),
                        ),
                      ),
                  ],
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: RField(
                        controller: body,
                        hint: t('smsBody'),
                        maxLength: 1000,
                        maxLines: 3,
                        enabled: !busy,
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    RIconBtn(
                      icon: LucideIcons.send,
                      label: t('smsReview'),
                      color: c.accent,
                      onTap:
                          busy || body.text.trim().isEmpty || selected == null
                          ? null
                          : prepare,
                    ),
                  ],
                ),
              ],
            ],
            8,
            vertical: true,
          ),
        ),
      ),
    );
  }

  Widget confirmation(_Review r) => RSheet(
    label: t('smsConfirm'),
    onDismiss: back,
    children: [
      RSheetTitle(t('smsConfirm')),
      RCard(
        pad: true,
        children: [
          RLabel('${r.number} · ${simName(r.sub)}'),
          Text(r.text, style: rs(context, RipploText.body)),
          RHint(t('simSegments', {'n': r.parts})),
        ],
      ),
      Row(
        children: [
          Expanded(child: RLabel(t('smsReport'))),
          RSwitch(
            label: t('smsReport'),
            value: requestReport,
            onChanged: busy
                ? null
                : (value) => setState(() => requestReport = value),
          ),
        ],
      ),
      RHint(t('smsReportHint')),
      RHint(t('smsCaution'), color: context.rc.warn),
      const SizedBox(height: 16),
      RBtn(text: t('smsSend'), onTap: busy ? null : () => send(r)),
      const SizedBox(height: 8),
      RBtn(text: t('cancel'), kind: RBtnKind.ghost, onTap: busy ? null : back),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final status = access;
    final active = status?.ready == true && !settings;
    final inThread = active && !inbox;
    final c = context.rc;
    return PopScope(
      canPop: inbox && !settings && !busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) back();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: RPage(
              full: true,
              children: [
                RHdr(
                  children: [
                    icon(LucideIcons.chevronLeft, 'back', back),
                    if (inThread)
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            RListName(
                              thread == 0
                                  ? t('smsNew')
                                  : address.text.isEmpty
                                  ? t('smsUnknown')
                                  : address.text,
                            ),
                            RHint(t('smsCarrier')),
                          ],
                        ),
                      )
                    else
                      RHdrTitle(
                        t('smsTitle'),
                        sub: active ? t('smsHistory') : null,
                      ),
                    if (active && inbox)
                      icon(LucideIcons.pencil, 'smsNew', () => open()),
                    if (active)
                      icon(
                        LucideIcons.settings,
                        'settings',
                        () => setState(() => settings = true),
                      ),
                    if (!active || inbox)
                      icon(
                        LucideIcons.refreshCw,
                        'refresh',
                        () => action(refresh),
                      ),
                  ],
                ),
                if (issue != null) RHint(t(issue!), color: c.danger),
                if (!active)
                  Expanded(child: setup(status))
                else if (inbox)
                  Expanded(child: conversations())
                else ...[
                  if (rows.any((r) => r.unread))
                    RBtn(
                      sm: true,
                      text: t('smsRead'),
                      kind: RBtnKind.ghost,
                      onTap: busy
                          ? null
                          : () => action(() async {
                              await api.markRead(thread!, rows.first.id);
                              if (mounted) await refresh();
                            }),
                    ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, bounds) => Column(
                        children: [
                          Expanded(
                            child: ListView.builder(
                              key: ValueKey(thread),
                              controller: scroll,
                              reverse: true,
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              itemCount: rows.length + (older ? 1 : 0),
                              itemBuilder: (_, i) => i == rows.length
                                  ? moreButton()
                                  : bubble(rows[i]),
                            ),
                          ),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: bounds.maxHeight,
                            ),
                            child: SingleChildScrollView(child: composer()),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (review case final r?) confirmation(r),
          if (discard)
            RSheet(
              onDismiss: back,
              children: [
                RSheetTitle(t('smsDiscard')),
                RBtn(
                  text: t('smsDiscardYes'),
                  kind: RBtnKind.danger,
                  onTap: closeThread,
                ),
                const SizedBox(height: 8),
                RBtn(text: t('cancel'), kind: RBtnKind.ghost, onTap: back),
              ],
            ),
        ],
      ),
    );
  }
}
