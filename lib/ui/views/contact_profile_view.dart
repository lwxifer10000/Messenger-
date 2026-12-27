import '../components/scene_background.dart';
import '../components/private_route_card.dart';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/app_instances.dart' as api;
import '../../core/app_state.dart';
import '../../translations.dart';
import '../qr_code_encoder.dart';
import '../components/contact_internet.dart';
import '../components/relay_consent.dart';
import '../components/rtc_settings.dart';
import '../components/chat_media_viewer.dart';
import '../components/chat_video.dart';
import '../ui_request_state.dart';
import '../shared_widgets.dart';
import '../../util/js_compat.dart';
import '../components/video_preview.dart';

String _date(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  if (locale.value == 'ro') return '${two(d.day)}.${two(d.month)}.${d.year}';
  return '${d.month}/${d.day}/${d.year}';
}

List<String> _groups(String digits) => [
  for (var i = 0; i < digits.length; i += 5)
    digits.substring(i, i + 5 > digits.length ? digits.length : i + 5),
];

class _Up extends StatelessWidget {
  const _Up(this.dy, this.child);

  final double dy;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Transform.translate(offset: Offset(0, -dy), child: child);
}

class _Sec extends StatelessWidget implements Margined {
  const _Sec(this.text, {this.bottom = 8});

  final String text;
  final double bottom;

  @override
  double get marginTop => 16;

  @override
  double get marginBottom => bottom;

  @override
  Widget build(BuildContext context) => _Up(2, RSection(text));
}

class SessionProtectionCard extends StatelessWidget implements Margined {
  const SessionProtectionCard({
    super.key,
    required this.active,
    required this.onRefresh,
    this.single = false,
    this.evidence = 0,
  });

  final bool active;
  final bool single;
  final int evidence;
  final VoidCallback onRefresh;
  @override
  double get marginTop => 8;
  @override
  double get marginBottom => kCardMarginBottom;

  @override
  Widget build(BuildContext context) {
    final colors = context.rc;
    final hasEvidence = (evidence & 32) != 0;
    final missing = hasEvidence && (evidence & 12) != 0;
    final both = (evidence & 47) == 35;
    return _ContactDisclosure(
      label: t(active ? 'pqActive' : 'pqPending'),
      icon: LucideIcons.lock,
      tint: missing
          ? colors.warn
          : active
          ? colors.ok
          : colors.text2,
      summary: hasEvidence
          ? 'Triple Ratchet · ${t(missing
                ? 'trCheckShort'
                : both
                ? 'trBothShort'
                : 'trWaitingShort')}'
          : null,
      summaryColor: missing
          ? colors.warn
          : both
          ? colors.ok
          : colors.text2,
      trailing: RIconBtn(
        icon: LucideIcons.refreshCw,
        label: t('refresh'),
        onTap: onRefresh,
      ),
      details: [
        RHint(t(active ? 'pqHint' : 'pqWaiting')),
        if (hasEvidence)
          RHint(
            t(
              missing
                  ? 'trMissing'
                  : both
                  ? 'trBoth'
                  : 'trWaiting',
            ),
            color: missing ? colors.warn : colors.text2,
          ),
        if (active && single) RHint(t('pqSingle'), color: colors.ok),
      ],
    );
  }
}

class _ContactDisclosure extends StatefulWidget {
  const _ContactDisclosure({
    super.key,
    required this.label,
    required this.icon,
    required this.tint,
    required this.details,
    this.summary,
    this.summaryColor,
    this.trailing,
  });
  final String label;
  final LucideData icon;
  final Color tint;
  final List<Widget> details;
  final String? summary;
  final Color? summaryColor;
  final Widget? trailing;
  @override
  State<_ContactDisclosure> createState() => _ContactDisclosureState();
}

class _ContactDisclosureState extends State<_ContactDisclosure> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final duration = motion(context, kMotion);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AnimatedContainer(
        duration: duration,
        curve: kMotionCurve,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: widget.tint.withValues(alpha: expanded ? .4 : .14),
          ),
          gradient: LinearGradient(
            colors: [
              Color.alphaBlend(
                widget.tint.withValues(alpha: expanded ? .10 : .05),
                c.surface,
              ),
              c.surface,
            ],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    expanded: expanded,
                    child: Pressable(
                      radius: 18,
                      onTap: () => setState(() => expanded = !expanded),
                      builder: (context, pressed) => AnimatedContainer(
                        duration: duration,
                        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          color: widget.tint.withValues(
                            alpha: pressed ? .12 : 0,
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: widget.tint.withValues(alpha: .12),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Lucide(
                                widget.icon,
                                size: 19,
                                color: widget.tint,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.label,
                                    style: rs(
                                      context,
                                      RipploText.rowLabel,
                                    ).copyWith(fontWeight: FontWeight.w600),
                                  ),
                                  if (widget.summary != null)
                                    RHint(
                                      widget.summary!,
                                      color: widget.summaryColor,
                                    ),
                                ],
                              ),
                            ),
                            AnimatedRotation(
                              turns: expanded ? .25 : 0,
                              duration: duration,
                              curve: kMotionCurve,
                              child: Lucide(
                                LucideIcons.chevronRight,
                                size: 18,
                                color: c.text2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                ?widget.trailing,
              ],
            ),
            if (expanded)
              TweenAnimationBuilder<double>(
                duration: duration,
                curve: kMotionCurve,
                tween: Tween(begin: 0, end: 1),
                builder: (context, value, child) => ClipRect(
                  child: Align(
                    heightFactor: value,
                    alignment: Alignment.topCenter,
                    child: child,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: gapped(widget.details, 6, vertical: true),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class ContactView extends StatefulWidget {
  const ContactView({
    super.key,
    required this.id,
    this.state,
    this.onBack,
    this.onDeleted,
    this.safety,
    this.live = true,
    this.offlinePreview,
  });

  final String id;
  final RipploState? state;
  final VoidCallback? onBack;
  final VoidCallback? onDeleted;
  final Future<String> Function(String id)? safety;
  final bool live;
  final ContactInternet? offlinePreview;

  @override
  State<ContactView> createState() => _ContactViewState();
}

class _ContactViewState extends State<ContactView> {
  String _digits = '';
  bool _loading = false;
  Future<({bool active, int evidence})>? _protection;

  Future<({bool active, int evidence})> _sessionStatus(String id) async {
    final active = await api.core.protectedSession(id);
    return (active: active, evidence: await api.core.liveEvidence(id));
  }

  void _checkSession() {
    if (widget.live && Platform.isAndroid && !_state.devCrypto) {
      _protection = _sessionStatus(widget.id);
    }
  }

  @override
  void didUpdateWidget(ContactView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      _digits = '';
      _protection = null;
      _checkSession();
    }
  }

  Msg? _viewing;

  RipploState get _state => widget.state ?? api.state;

  @override
  void initState() {
    super.initState();
    if (widget.live) fire(api.loadMessages(widget.id));
    _checkSession();
  }

  void _ensureDigits(bool show) {
    if (!show || _digits.isNotEmpty || _loading) return;
    _loading = true;
    (widget.safety ?? api.safetyNumber)(widget.id).then(
      (d) {
        _loading = false;
        if (mounted) setState(() => _digits = d);
      },
      onError: (Object _, StackTrace _) {
        _loading = false;
      },
    );
  }

  List<Msg> _media() {
    final list = [
      for (final m in _state.msgs(widget.id) ?? const <Msg>[])
        if (m.att case final a?
            when !m.unsent &&
                (a.kind == 'image' || chatVideoMime(a) != null) &&
                (a.bytes != null ||
                    a.attId != null ||
                    (a.kind == 'image' && truthy(a.path))))
          m,
    ];
    list.sort((a, b) => b.ts.compareTo(a.ts));
    return list;
  }

  Future<void> _retry() async {
    final id = widget.id;
    final ok = await api.verifyNearby(id);
    if (!mounted || widget.id != id) return;
    toast(
      _state.contact(id)?.conflict == true
          ? t('conflictWarning')
          : ok
          ? t('verifiedOk')
          : t('verifyFailed'),
    );
  }

  void _sure() {
    ui.confirm = ConfirmRequest(
      title: t('imSure'),
      text: t('imSureConfirm'),
      ok: t('confirm'),
      onOk: () => api.markVerified(widget.id),
    );
  }

  void _delete() {
    ui.confirm = ConfirmRequest(
      title: t('deleteContact'),
      text: t('deleteContactConfirm'),
      ok: t('delete'),
      danger: true,
      onOk: () async {
        await api.deleteContact(widget.id);
        widget.onDeleted?.call();
      },
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_state, locale]),
    builder: (context, _) {
      final c = _state.contact(widget.id);
      if (c == null) return const SizedBox.shrink();
      final rc = context.rc;
      final verified = c.identityVerified;
      final conflict = c.conflict;
      final showSafety = !verified || conflict;
      _ensureDigits(showSafety);
      final media = _media();
      final hint = rs(context, RipploText.rowHint, rc.text2);
      final tint = conflict ? rc.danger : (verified ? rc.ok : rc.warn);
      final body = [
        RHdr(
          children: [
            RIconBtn(
              icon: LucideIcons.chevronLeft,
              size: 24,
              stroke: 2,
              label: t('back'),
              onTap: widget.onBack,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 8, 0, 20),
          child: Column(
            children: gapped(
              [
                ProfilePicture(name: c.name, photo: c.avatar, size: 80),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _Up(
                    1,
                    Text(
                      c.name,
                      textAlign: TextAlign.center,
                      style: rs(context, RipploText.titleLarge),
                    ),
                  ),
                ),
                if (showSafety)
                  Text(
                    c.id,
                    style: monoStyle(context, RipploText.rowHint, rc.text2),
                  ),
              ],
              6,
              vertical: true,
            ),
          ),
        ),
        if (!showSafety)
          _ContactDisclosure(
            key: ValueKey('verified-${c.id}'),
            icon: LucideIcons.shieldCheck,
            label: t('verified'),
            tint: rc.ok,
            details: [
              Text(
                [
                  t('method_${c.m['verification']}'),
                  if (c.verifiedAt != 0) _date(c.verifiedAt),
                ].join(' · '),
                style: hint,
              ),
              Text(
                c.id,
                style: monoStyle(context, RipploText.rowHint, rc.text2),
              ),
            ],
          )
        else
          _statusCard(
            context,
            c,
            verified: verified,
            conflict: conflict,
            tint: tint,
            hint: hint,
          ),
        if (_protection != null && !truthy(c.request) && !conflict)
          FutureBuilder<({bool active, int evidence})>(
            key: ValueKey('pq-${c.id}'),
            future: _protection,
            builder: (context, result) => SessionProtectionCard(
              active:
                  result.connectionState == ConnectionState.done &&
                  result.data?.active == true,
              single:
                  result.connectionState == ConnectionState.done &&
                  ((result.data?.evidence ?? 0) & 16) != 0,
              evidence: result.connectionState == ConnectionState.done
                  ? result.data?.evidence ?? 0
                  : 0,
              onRefresh: () => setState(_checkSession),
            ),
          ),
        if (!widget.live && widget.offlinePreview != null)
          widget.offlinePreview!,
        if (widget.live &&
            Platform.isAndroid &&
            !truthy(c.request) &&
            truthy(c.card) &&
            !_state.devCrypto)
          ContactInternet(
            key: ValueKey(widget.id),
            smpCount: api.core.mobile.routeCount(c.id),
            onRtc: api.core.rtc.supported && !_state.insecureStorage
                ? _rtcSettings
                : null,
            rtcEnabled: api.core.rtc.options(c.id) != null,
            relayOnly: api.core.rtc.options(c.id)?.relayOnly ?? false,
            smpEnabled: api.core.mobile.selected(c.id),
            smpPaired: api.core.mobile.paired(c.id),
            smpOffline: api.core.mobile.offline,
            smpConnecting: api.core.mobile.reconnecting,
            smpFailed: api.core.mobile.failed,
            onSmpChanged: api.core.mobile.supported && !_state.insecureStorage
                ? _selectSimplex
                : null,
            onReconnect: api.core.mobile.reconnect,
            path: api.core.internet.path,
            radioOnly: api.core.internet.radioOnly,
          ),
        if (widget.live &&
            Platform.isAndroid &&
            verified &&
            api.core.chatOf(c.id)?.vaultHidden != true &&
            !_state.devCrypto &&
            !_state.insecureStorage &&
            (!_state.settings.maximum || api.core.mobile.briarTor) &&
            api.core.mobile.selected(c.id))
          _ContactDisclosure(
            key: ValueKey('routes-${c.id}'),
            icon: LucideIcons.wifi,
            label: t('contactFallbacks'),
            tint: api.core.mobile.privateIssues(c.id).isNotEmpty
                ? rc.warn
                : rc.actionText,
            summary: api.core.mobile.privateIssues(c.id).isNotEmpty
                ? "${t('contactFallbackIssue')} · ${api.core.mobile.privateIssues(c.id)}"
                : null,
            summaryColor: rc.warn,
            details: [
              AutomaticRouteCard(api.core.mobile, c.id, key: ValueKey(c.id)),
            ],
          ),
        if (media.isNotEmpty) ...[
          _Sec('${t('media')} · ${media.length}'),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _grid(context, media),
          ),
        ],
        if (showSafety) _Sec(t('safetyNumber'), bottom: 9),
        if (showSafety) _safetyCard(context, hint),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: gapped(
            [
              if (showSafety)
                RBtn(
                  block: true,
                  text: t('verifyQr'),
                  onTap: () =>
                      ui.add = AddRequest(mode: 'verify', id: widget.id),
                ),
              if (showSafety)
                RBtn(
                  block: true,
                  kind: RBtnKind.ghost,
                  text: t(
                    c.verifyState == 'checking' ? 'checking' : 'retryNearby',
                  ),
                  onTap: c.verifyState == 'checking'
                      ? null
                      : () => fire(_retry()),
                ),
              if (!verified)
                RBtn(
                  block: true,
                  kind: RBtnKind.ghost,
                  text: t('imSure'),
                  onTap: _sure,
                ),
              RBtn(
                block: true,
                kind: RBtnKind.danger,
                text: t('deleteContact'),
                onTap: _delete,
              ),
            ],
            8,
            vertical: true,
          ),
        ),
      ];
      final mq = MediaQuery.paddingOf(context);
      return Stack(
        fit: StackFit.expand,
        children: [
          DefaultTextStyle(
            style: rs(context, RipploText.body),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: rc.bg),
                if (rc.art != null)
                  SceneBackground(rc.art!)
                else
                  Positioned(
                    left: 0,
                    top: 0,
                    right: 0,
                    height: kGlowHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(gradient: rc.pageGradient),
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.only(top: mq.top),
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      kPagePadX,
                      kPageTop,
                      kPagePadX,
                      mq.bottom + 24,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: vstack(body, edges: true),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_viewing case final m?)
            ChatMediaViewer(
              message: m,
              close: () => setState(() => _viewing = null),
            ),
        ],
      );
    },
  );

  Future<void> _rtcSettings() =>
      showRtcSettings(context, api.core.rtc, widget.id);

  Future<void> _selectSimplex(bool value) async {
    final relay = api.core.mobile;
    if (value && !relay.enabled) {
      await enableSimplexRelay(context, contact: widget.id);
    } else {
      await relay.select(widget.id, value);
    }
  }

  Widget _statusCard(
    BuildContext context,
    Contact c, {
    required bool verified,
    required bool conflict,
    required Color tint,
    required TextStyle hint,
  }) {
    final label = rs(
      context,
      RipploText.rowLabel,
    ).copyWith(fontWeight: FontWeight.w600);
    final title = conflict
        ? t('conflict')
        : (verified ? t('verified') : t('notVerified'));
    final lines = [
      if (verified)
        '${t('method_${c.m['verification']}')} · ${c.verifiedAt != 0 ? _date(c.verifiedAt) : ''}'
      else
        t('unverifiedWarning'),
      if (c.peerVerified != null && !verified)
        t('peerVerified', {
          'name': c.name,
          'method': t('method_${c.peerVerified!['level']}'),
        }),
    ];
    double width(String s, TextStyle st) {
      final p = TextPainter(
        text: TextSpan(text: s, style: st),
        textDirection: TextDirection.ltr,
      )..layout();
      final w = p.width;
      p.dispose();
      return w;
    }

    var textW = width(title, label);
    for (final l in lines) {
      final w = width(l, hint);
      if (w > textW) textW = w;
    }
    final avail =
        MediaQuery.sizeOf(context).width -
        2 * kPagePadX -
        2 * kBorderWidth -
        2 * kPad;
    final over = 28 + 12 + textW - avail;
    final iconW = over > 0 ? 28 - over * 28 / (28 + textW) : 28.0;
    return RCard(
      pad: true,
      borderColor: conflict ? context.rc.danger : null,
      children: [
        Row(
          children: gapped([
            SizedBox(
              width: iconW,
              height: 28,
              child: Center(
                child: Lucide(
                  verified && !conflict
                      ? LucideIcons.shieldCheck
                      : LucideIcons.shieldAlert,
                  size: iconW,
                  strokeWidth: 2,
                  color: tint,
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Up(1, Text(title, style: label)),
                  _Up(
                    1,
                    Text(
                      lines.join('\n'),
                      style: hint.copyWith(height: 18 / 13),
                    ),
                  ),
                ],
              ),
            ),
          ], 12),
        ),
      ],
    );
  }

  Widget _safetyCard(BuildContext context, TextStyle hint) {
    final groups = _groups(_digits);
    final rows = [
      for (var i = 0; i < groups.length; i += 4)
        groups.sublist(i, i + 4 > groups.length ? groups.length : i + 4),
    ];
    return RCard(
      pad: true,
      children: [
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 15.2),
              child: IntrinsicWidth(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: gapped(
                    [
                      for (final r in rows)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: gapped([
                            for (final g in r)
                              SizedBox(
                                height: 22,
                                child: Text(
                                  g,
                                  style: monoStyle(
                                    context,
                                    RipploText.body.copyWith(fontSize: 16),
                                  ),
                                ),
                              ),
                          ], 14),
                        ),
                    ],
                    6,
                    vertical: true,
                  ),
                ),
              ),
            ),
            if (_digits.isNotEmpty)
              QrView(
                _digits,
                width: 230,
                padding: 6,
                radius: 12,
                semanticLabel: t('safetyNumber'),
              ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 1.5),
              child: Text(
                t('safetyHint'),
                textAlign: TextAlign.center,
                style: hint,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _tile(BuildContext context, Msg m) {
    final a = m.att!;
    final rc = context.rc;
    Widget inner;
    if (a.kind == 'image') {
      inner = a.bytes != null
          ? Image.memory(
              a.bytes!,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: missingPhotoThumbnail,
            )
          : a.path != null
          ? Image.file(
              File(a.path!),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: missingPhotoThumbnail,
            )
          : Center(child: Text(t('photoMessage')));
    } else {
      inner = VideoPreview(a, compact: true);
    }
    return Pressable(
      onTap: () async {
        if (a.kind == 'image' && a.path == null && a.bytes == null) {
          final data = await api.core.readMedia(a).catchError((_) => null);
          if (!mounted || m.unsent) return;
          if (data == null) {
            toast(t('mediaMissing'));
            return;
          }
          a.bytes = data;
        }
        setState(() => _viewing = m);
      },
      label: t(a.kind == 'image' ? 'photoMessage' : 'videoMessage'),
      builder: (_, _) => ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: ColoredBox(
          color: rc.surface2,
          child: SizedBox.expand(child: inner),
        ),
      ),
    );
  }

  Widget _grid(BuildContext context, List<Msg> media) => LayoutBuilder(
    builder: (context, box) {
      final w = (box.maxWidth - 8) / 3;
      return Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          for (final m in media)
            SizedBox(width: w, height: w, child: _tile(context, m)),
        ],
      );
    },
  );
}
