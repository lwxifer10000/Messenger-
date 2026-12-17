import 'dart:async';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/app_instances.dart' as app;
import '../../simplex/account.dart';
import '../../simplex/chat.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import '../qr_code_encoder.dart';
import '../components/qr_scanner.dart';
import 'chat_list_view.dart' show formatChatTime;

class SimplexView extends StatefulWidget {
  const SimplexView({super.key, required this.onBack, this.open});
  final VoidCallback onBack;
  final Future<SimplexChat> Function()? open;
  @override
  State<SimplexView> createState() => _SimplexViewState();
}

class _SimplexViewState extends State<SimplexView> with WidgetsBindingObserver {
  final alias = TextEditingController();
  final link = TextEditingController();
  final draft = TextEditingController();
  final scroll = ScrollController();
  final drafts = <int, String>{};
  SimplexChat? chat;
  SxPolicy? policy;
  SxContact? peer;
  List<SxContact> people = [];
  List<SxText> messages = [];
  String? invitation, error, notice;
  bool busy = false,
      polling = false,
      terms = false,
      blocked = false,
      visible = true;
  bool more = false, scan = false;
  Timer? timer;
  VoidCallback? unsubscribe;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.open == null) {
      unsubscribe = app.core.mesh.on('radioOnly', (event) {
        if (event['enabled'] != true || !mounted) return;
        setState(() => blocked = true);
        disconnect();
      });
    }
    run(prepare);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    visible = state == AppLifecycleState.resumed;
    if (visible) poll(force: true);
  }

  Future<void> disconnect() async {
    timer?.cancel();
    try {
      await chat?.stop();
    } catch (_) {
      if (mounted) setState(() => error = 'sxRequestFailed');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unsubscribe?.call();
    disconnect();
    for (final c in [alias, link, draft, scroll]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get allowed => mounted && !blocked;

  Future<void> run(Future<void> Function() task) async {
    if (busy || !allowed) return;
    setState(() {
      busy = true;
      error = notice = null;
    });
    try {
      await task();
    } catch (e) {
      error = e is SxException ? e.code : 'sxUnavailable';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> prepare() async {
    chat = await (widget.open ?? openSimplex)();
    policy = await chat!.prepare();
  }

  Future<void> connect() async {
    final client = chat!;
    if (client.name == null) await client.create(alias.text);
    if (!allowed) return;
    if (policy!.requiredIds.isNotEmpty) await client.accept(policy!);
    if (!allowed) return;
    await client.start();
    if (!allowed) {
      await disconnect();
      return;
    }
    timer = Timer.periodic(const Duration(seconds: 1), (_) => poll());
    await refresh();
  }

  Future<void> poll({bool force = false}) async {
    if (!allowed || polling || busy || chat?.running != true) return;
    polling = true;
    try {
      final changed = await chat!.changed();
      if (allowed && visible && !busy && (force || changed)) await refresh();
    } catch (_) {
      if (allowed) setState(() => error = 'sxRequestFailed');
    } finally {
      polling = false;
    }
  }

  Future<void> refresh({bool earlier = false}) async {
    final target = peer;
    if (target == null) {
      final contacts = await chat!.contacts();
      if (!allowed || peer != null) return;
      if (contacts.any((c) => !people.any((p) => p.id == c.id))) {
        invitation = notice = null;
      }
      setState(() => people = contacts);
      return;
    }
    final page = await chat!.history(
      target.id,
      before: earlier ? messages.first.id : null,
    );
    if (!allowed || peer != target) return;
    setState(() {
      if (earlier) {
        messages = [...page, ...messages];
        more = page.isNotEmpty;
      } else {
        final keep = page.length == 100
            ? messages.where((m) => m.id < page.first.id)
            : const <SxText>[];
        messages = [...keep, ...page];
        more = messages.length >= 100;
      }
    });
    if (visible && !earlier) {
      await chat!.read(
        target.id,
        page.where((m) => m.status == 'rcvNew').map((m) => m.id),
      );
    }
  }

  void select(SxContact? contact) {
    scan = false;
    if (peer != null) drafts[peer!.id] = draft.text;
    setState(() {
      peer = contact;
      messages = [];
      more = false;
      draft.text = drafts[contact?.id] ?? '';
    });
    run(refresh);
  }

  void back() {
    if (terms) {
      setState(() => terms = false);
      return;
    }
    if (peer != null && !blocked) {
      if (!busy) select(null);
      return;
    }
    widget.onBack();
  }

  Widget action(
    String key,
    Future<void> Function() fn, {
    bool primary = false,
  }) => RBtn(
    text: t(key),
    kind: primary ? RBtnKind.primary : RBtnKind.ghost,
    block: true,
    onTap: busy ? null : () => run(fn),
  );

  Widget section(List<Widget> children) => ListView(
    key: ValueKey(terms),
    padding: const EdgeInsets.only(bottom: 24),
    children: gapped(children, 12, vertical: true),
  );

  Widget setup() {
    final info = policy;
    if (info == null) {
      return section([
        if (busy) RHint(t('sxWaiting')) else action('sxRetry', prepare),
      ]);
    }
    if (terms) {
      return section([Text(info.text, style: rs(context, RipploText.body))]);
    }
    return section([
      RCard(
        children: [
          RRow(
            children: [
              const RIconFrame(LucideIcons.shieldCheck),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RLabel(t('sxSetup')),
                    const SizedBox(height: 6),
                    RHint(t('sxAbout')),
                  ],
                ),
              ),
            ],
          ),
          RRow(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [RLabel(info.providers), RHint(t('sxProviders'))],
                ),
              ),
            ],
          ),
          RRow(
            onTap: () => setState(() => terms = true),
            children: [
              Expanded(child: RLabel(t('sxPolicy'))),
              arrow(),
            ],
          ),
        ],
      ),
      RHint(t('sxNetwork')),
      if (chat!.name == null)
        RField(
          controller: alias,
          hint: t('sxAlias'),
          label: t('sxAlias'),
          maxLength: 40,
          enabled: !busy,
        )
      else
        RLabel(chat!.name!),
      action(
        info.requiredIds.isEmpty ? 'sxOpen' : 'sxAccept',
        connect,
        primary: true,
      ),
    ]);
  }

  Widget arrow() => RotatedBox(
    quarterTurns: 2,
    child: Lucide(LucideIcons.chevronLeft, size: 18, color: context.rc.text2),
  );

  Widget inbox() => section([
    if (people.isNotEmpty)
      RCard(
        children: [
          for (final p in people)
            RRow(
              onTap: busy ? null : () => select(p),
              children: [
                Avatar(name: p.name, size: 38),
                const SizedBox(width: 12),
                Expanded(child: RListName(p.name)),
                if (p.unread > 0) RVal('${p.unread}'),
                arrow(),
              ],
            ),
        ],
      )
    else
      RHint(t('sxEmpty')),
    if (invitation == null)
      action('sxInvite', () async {
        invitation = await chat!.invite();
      }, primary: true)
    else ...[
      if (invitation!.length <= 2500)
        Center(child: QrView(invitation!, width: 232, padding: 12, radius: 14)),
      RHint(t('sxInviteHint')),
      action('sxCopy', () async {
        await Clipboard.setData(ClipboardData(text: invitation!));
        notice = 'sxCopied';
      }),
    ],
    if (scan)
      ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          height: 224,
          child: QrScanner(
            onCode: (s) {
              if (!allowed || !scan) return;
              setState(() {
                scan = false;
                if (SimplexChat.validLink(s)) {
                  link.text = s;
                  error = null;
                } else {
                  error = 'sxBadLink';
                }
              });
            },
            onError: () {
              if (allowed) {
                setState(() {
                  scan = false;
                  error = 'cameraDenied';
                });
              }
            },
          ),
        ),
      ),
    Row(
      children: [
        Expanded(
          child: RField(
            controller: link,
            hint: t('sxPaste'),
            label: t('sxPaste'),
            enabled: !busy,
          ),
        ),
        RIconBtn(
          icon: LucideIcons.qrCode,
          label: t('scan'),
          onTap: busy ? null : () => setState(() => scan = !scan),
        ),
      ],
    ),
    action('sxJoin', () async {
      scan = false;
      await chat!.join(link.text);
      if (!allowed) return;
      link.clear();
      notice = 'sxJoining';
      await refresh();
    }),
  ]);

  Widget bubble(SxText m) {
    final c = context.rc;
    final fg = m.mine ? c.onAccent : c.text;
    final status = switch (m.status) {
      'sndRcvd' => 'sxDelivered',
      'sndSent' => 'sxSent',
      'sndError' || 'sndAuthError' || 'sndWarning' => 'sxError',
      _ => 'sxPending',
    };
    final stamp = formatChatTime(m.time.millisecondsSinceEpoch);
    return Align(
      alignment: m.mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * .78,
        ),
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: m.mine ? c.accent : c.surface2,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              m.body.isEmpty ? t('sxOther') : m.body,
              style: rs(context, RipploText.body, fg),
            ),
            const SizedBox(height: 4),
            Text(
              m.mine ? '$stamp · ${t(status)}' : stamp,
              style: rs(context, RipploText.sub, fg.withValues(alpha: .78)),
            ),
          ],
        ),
      ),
    );
  }

  Widget thread() => ListView.builder(
    controller: scroll,
    reverse: true,
    itemCount: messages.length + (more ? 1 : 0),
    itemBuilder: (_, i) => i == messages.length
        ? action('sxOlder', () => refresh(earlier: true))
        : bubble(messages[messages.length - i - 1]),
  );

  Future<void> send() async {
    final text = draft.text;
    await chat!.send(peer!.id, text);
    if (!allowed) return;
    if (draft.text == text) draft.clear();
    await refresh();
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final active = chat?.running == true && !blocked;
    final target = peer;
    return PopScope(
      canPop: !terms && target == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) back();
      },
      child: Padding(
        padding: EdgeInsets.only(
          bottom:
              MediaQuery.viewInsetsOf(context).bottom +
              MediaQuery.paddingOf(context).bottom +
              8,
        ),
        child: RPage(
          full: true,
          children: [
            RHdr(
              children: [
                RIconBtn(
                  icon: LucideIcons.chevronLeft,
                  label: t('back'),
                  onTap: back,
                ),
                if (target != null)
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [RListName(target.name), RHint(t('sxActive'))],
                    ),
                  )
                else
                  RHdrTitle(
                    terms ? t('sxPolicy') : t('sxTitle'),
                    sub: active ? chat!.name : null,
                  ),
                if (active)
                  RIconBtn(
                    icon: LucideIcons.refreshCw,
                    label: t('sxRetry'),
                    onTap: busy ? null : () => run(refresh),
                    spin: busy,
                  ),
              ],
            ),
            if (error != null || notice != null)
              RHint(
                t((error ?? notice)!),
                color: error != null ? context.rc.danger : null,
              ),
            Expanded(
              child: blocked
                  ? RHint(t('sxRadio'))
                  : !active
                  ? setup()
                  : target == null
                  ? inbox()
                  : thread(),
            ),
            if (active && target != null)
              Row(
                children: [
                  Expanded(
                    child: RField(
                      controller: draft,
                      hint: t('sxMessage'),
                      label: t('sxMessage'),
                      maxLength: 1000,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => run(send),
                    ),
                  ),
                  const SizedBox(width: 8),
                  RIconBtn(
                    icon: LucideIcons.send,
                    label: t('sxSend'),
                    color: context.rc.accent,
                    onTap: busy ? null : () => run(send),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
