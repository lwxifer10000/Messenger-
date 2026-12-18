import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../components/backup_card.dart';
import '../components/connection_diagnostics.dart';
import '../components/relay_consent.dart';
import '../components/portraits.dart';
import '../components/radio_survey.dart';
import '../components/radio_layout.dart';
import '../components/radio_atlas.dart';
import '../components/radio_health.dart';
import '../components/radio_chat.dart';
import '../components/radio_alerts.dart';
import '../components/radio_history.dart';
import '../components/radio_channels.dart';
import '../components/fractional_text_and_section_head.dart';
import '../../core/app_instances.dart' as api;
import '../../core/diagnostic_log.dart';
import '../../core/app_state.dart';
import '../../crypto/contact_card_codec.dart' show RipploError;
import '../../services/app_updater.dart' show projectUrl;
import '../../services/power_mode.dart';
import '../../translations.dart';
import '../../simplex/account.dart' show simplexSupported;
import '../../mesh/native_mesh_bridge.dart' as bridge;
import '../../mesh/dev/desktop_loopback_mesh.dart' show DevMesh;
import '../theme.dart';
import '../ui_request_state.dart';
import '../shared_widgets.dart';
import '../../util/js_compat.dart' as js;
import '../../util/coded_link_check.dart';

const List<String> _specs = [
  'lan',
  'wifi-direct',
  'wifi-aware',
  'ble:1m',
  'ble:coded',
  'lora',
];
const Map<String, String> _specNames = {
  'lan': 'LAN',
  'wifi-direct': 'Wi-Fi Direct',
  'wifi-aware': 'Wi-Fi Aware',
  'ble:1m': 'BLE 1M PHY',
  'ble:coded': 'BLE Coded PHY',
  'lora': 'LoRa',
};
final RegExp _hex6 = RegExp(r'^#[0-9a-fA-F]{6}$');

String _linkLabel(Map l) => isCodedLink(l)
    ? 'BLE Coded'
    : l['medium'] == 'lora'
    ? 'LoRa'
    : (l['medium'] == null ? 'UNDEFINED' : '${l['medium']}'.toUpperCase());

String _num(Object? v) => v is num
    ? (v == v.truncate() ? '${v.truncate()}' : '$v')
    : '${v ?? 'undefined'}';

String _kbps(Neighbor n) => n.kbps >= 1000
    ? '${(n.kbps / 1000).toStringAsFixed(1)} Mbps'
    : '${_num(n.kbps)} kbps';

String _nodeName(Neighbor n) {
  if (n.lora) return n.loraName.isEmpty ? t('loraTitle') : n.loraName;
  if (n.bridge) return t('bridge');
  final card = n['card'];
  final name = card is Map ? card['name'] : null;
  return js.truthy(name)
      ? '$name'
      : n.node.substring(0, n.node.length.clamp(0, 8));
}

List<Map> _links(Object? v) =>
    v is List && v.isNotEmpty ? [for (final l in v) l as Map] : const [];

String _clock(int at) {
  final d = DateTime.fromMillisecondsSinceEpoch(at);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
}

Color _lineColor(RipploColors c, String ln) {
  if (RegExp(r' ! |\bfailed\b|\brejected\b').hasMatch(ln)) return c.danger;
  if (RegExp(r'\bclosed\b|\btimeout\b').hasMatch(ln)) return c.warn;
  if (RegExp(
    r'\bstarted\b|\blinked\b|\bconnected\b|advertising',
  ).hasMatch(ln)) {
    return c.ok;
  }
  return c.text2;
}

Color _stageColor(RipploColors c, String? s) => switch (s) {
  'started' || 'linked' || 'connected' => c.ok,
  'closed' || 'timeout' => c.warn,
  'failed' || 'rejected' => c.danger,
  _ => c.text2,
};

class SettingsView extends StatefulWidget {
  const SettingsView({
    super.key,
    required this.theme,
    this.state,
    this.mesh,
    this.controller,
    this.android,
    this.backupMeta,
    this.onCheckUpdate,
    this.onInstall,
    this.onSetAppLock,
    this.onPickAvatar,
    this.onRestored,
    this.onPickColor,
    this.onOpenUrl,
    this.onMyCode,
    this.offlinePreview,
  });

  final ThemeController theme;
  @visibleForTesting
  final int? offlinePreview;
  final RipploState? state;
  final bridge.Mesh? mesh;
  final ScrollController? controller;
  final bool? android;
  final Map<String, Object?> Function()? backupMeta;
  final Future<void> Function(bool manual)? onCheckUpdate;
  final Future<void> Function()? onInstall;
  final Future<void> Function(bool on)? onSetAppLock;
  final Future<String?> Function()? onPickAvatar;
  final VoidCallback? onRestored;
  final Future<String?> Function(String current)? onPickColor;
  final ValueChanged<String>? onOpenUrl;
  final VoidCallback? onMyCode;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  String? _draft;
  final _draftCtl = TextEditingController();
  Timer? _logTimer;
  final PowerModeService _powerService = PowerModeService();
  PowerMode _power = PowerMode.balanced;
  Timer? _devTimer;
  int _devTaps = 0;
  String? _openId;
  String? _openNode;
  List<String> _detail = const [];
  String _devLog = '';
  ({bool coded, bool extended}) _bleCaps = (coded: false, extended: false);
  List<Map<String, Object?>> _devTransports = const [];
  List<Map<String, Object?>> _stageLog = const [];
  final Map<String, String> _forceSpec = {};
  bridge.Unsub? _offStage;
  bridge.Unsub? _offLora;
  bridge.LoraStatus _lora = bridge.LoraStatus.off;
  bridge.LoraInfo _loraInfo = bridge.LoraInfo.empty;
  bool _loraOnly = false;

  RipploState get _state => widget.state ?? api.state;
  bridge.Mesh get _mesh => widget.mesh ?? bridge.mesh;
  bool get _android => widget.android ?? (!kIsWeb && Platform.isAndroid);
  bool get _loraShown => _mesh is DevMesh || (_android && _mesh.isNative);

  @override
  void initState() {
    super.initState();
    _offStage = _mesh.on('devStage', (e) {
      if (!mounted) return;
      final at = e['at'];
      final row = {...e, 'time': _clock(at is num ? at.toInt() : js.now())};
      setState(() => _stageLog = [row, ...(_stageLog)].take(100).toList());
    });
    unawaited(
      _powerService.read().then((m) {
        if (mounted) setState(() => _power = m);
      }),
    );
    if (_state.settings.dev) _loadDev();
    if (_loraShown) {
      _offLora = _mesh.on('lora', (e) {
        if (!mounted) return;
        final n = bridge.LoraStatus.fromJson(e);
        final was = _lora;
        setState(() => _lora = n);
        if (n.state == 'connected' && was.state != 'connected') {
          toast(t('loraConnected'));
        } else if (n.error.isNotEmpty &&
            n.error != was.error &&
            n.health.failures <= 1) {
          toast(t('loraFailed', {'err': radioIssue(n.error)}));
        }
      });
      unawaited(
        _mesh.loraStatus().then((v) {
          if (mounted) setState(() => _lora = v);
        }),
      );
    }
  }

  @override
  void dispose() {
    _offStage?.call();
    _offLora?.call();
    _logTimer?.cancel();
    _devTimer?.cancel();
    _draftCtl.dispose();
    super.dispose();
  }

  void _open(String url) {
    final f = widget.onOpenUrl;
    if (f != null) {
      f(url);
      return;
    }
    unawaited(launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication));
  }

  Future<String> _summary() async {
    var out = '--- summary ---\n';
    try {
      out += await _mesh.getDeviceInfo();
    } catch (_) {}
    try {
      final tr = await _mesh.getTransports();
      out +=
          'transports ${tr.map((x) => '${x['name']}:${js.truthy(x['running'])
              ? 'running'
              : js.truthy(x['unsupported'])
              ? 'unsupported'
              : 'stopped'}').join(' ')}\n';
    } catch (_) {}
    final nb = _state.neighbors;
    out +=
        'neighbors ${nb.isNotEmpty ? nb.map((n) {
                final links = _links(n['links']);
                final via = links.isNotEmpty ? links.map((l) => l['medium']).join('+') : n.medium;
                return '${n.node.substring(0, n.node.length.clamp(0, 8))}/$via${js.truthy(n['card']) ? '' : '/nocard'}';
              }).join(' ') : 'none'}\n';
    return out;
  }

  Future<void> _sendLogs() async {
    _logTimer = null;
    final native = await _mesh.getDiag();
    final head =
        'Messenger ${_state.update.current.isEmpty ? '?' : _state.update.current} ${DateTime.fromMillisecondsSinceEpoch(js.now(), isUtc: true).toIso8601String()}\n';
    final text =
        '$head${await _summary()}--- native log ---\n${native.isNotEmpty ? '$native\n--- JS ---\n' : ''}${diagText()}';
    if (await _mesh.usbLog(text)) {
      toast(t('logSent'));
      return;
    }
    if (!mounted) return;
    final to = await _pickLogRecipient();
    if (to == null) return;
    final c = _state.contact(to);
    final near = c != null && _isNearby(to);
    if (near) {
      try {
        final r = await api.sendDevLog(to, text);
        if (r.ok) {
          toast(t('logSent'));
          return;
        }
      } catch (_) {}
    }
    try {
      await api.queueDevLog(to, text);
      toast(t('logQueued'));
    } catch (_) {
      toast(t('logNotSent'));
    }
  }

  bool _isNearby(String id) {
    for (final n in _state.neighbors) {
      final card = n['card'];
      if (card is Map && card['id'] == id) return true;
    }
    return false;
  }

  Future<String?> _pickLogRecipient() {
    final people = <({String id, String name, bool near})>[
      for (final id in _state.contacts.keys.toList())
        if (_state.contact(id) case final c? when !js.truthy(c.request))
          (
            id: c.id,
            name: c.name.isNotEmpty ? c.name : c.id,
            near: _isNearby(c.id),
          ),
    ]..sort((a, b) => a.near == b.near ? 0 : (a.near ? -1 : 1));
    String? sel;
    return showDialog<String>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: ctx.rc.bg,
        child: StatefulBuilder(
          builder: (ctx, set) => Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RLabel(t('logPickTitle')),
                const SizedBox(height: 8),
                if (people.isEmpty)
                  REmpty(t('logNoContacts'))
                else
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final p in people)
                          RRow(
                            onTap: () => set(() => sel = p.id),
                            children: [
                              Expanded(child: RLabel(p.name)),
                              RVal(
                                sel == p.id
                                    ? '✓'
                                    : (p.near ? t('logNearby') : ''),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                RBtn(
                  text: t('logSend'),
                  block: true,
                  onTap: sel == null ? null : () => Navigator.pop(ctx, sel),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _usbSend(DevLog l) async {
    final ok = await _mesh.usbLog(
      'RECEIVED LOG ${localeDateTime(l.ts, 'en')}\n${l.text}',
    );
    toast(t(ok ? 'logSent' : 'logNotSent'));
  }

  void _aboutTap() {
    _devTaps++;
    _devTimer?.cancel();
    _devTimer = Timer(const Duration(seconds: 2), () => _devTaps = 0);
    if (_devTaps < 5) return;
    _devTaps = 0;
    final on = !_state.settings.dev;
    api.saveSettings({'dev': on});
    toast(t(on ? 'devOn' : 'devOff'));
    if (on) _loadDev();
  }

  bool _loraScanning = false;

  Future<void> _setLoraOnly(bool on) async {
    setState(() => _loraOnly = on);
    await _mesh.setLoraOnly(on);
  }

  Future<void> _loraDevScan() async {
    setState(() => _loraScanning = true);
    await _mesh.loraScan();
    if (mounted) setState(() => _loraScanning = false);
    await _loadDev();
  }

  Future<void> _loraDevConnect(String id) async {
    await _mesh.loraConnect(id);
    toast(t('loraConnecting'));
    await _loadDev();
  }

  Future<void> _loadDev() async {
    final tr = await _mesh.getTransports();
    final caps = await _mesh.getBleCaps();
    final native = await _mesh.getDiag();
    final li = _loraShown ? await _mesh.loraInfo() : bridge.LoraInfo.empty;
    final only = _loraShown ? await _mesh.loraOnly() : false;
    if (!mounted) return;
    setState(() {
      _loraInfo = li;
      _loraOnly = only;
      _devTransports = tr;
      _bleCaps = caps;
      _devLog =
          '${native.isNotEmpty ? '$native\n--- JS ---\n' : ''}${diagText()}';
    });
  }

  String _specOf(Neighbor n) => _forceSpec[n.node] ?? 'lan';

  Future<void> _forceConnect(Neighbor n) async {
    toast(t('devForceRunning'));
    final ok = await _mesh.devConnect(n.node, _specOf(n));
    toast(t(ok ? 'devForceOk' : 'devForceFailed'));
    await _loadDev();
  }

  Future<void> _forceClose(Neighbor n) async {
    await _mesh.devDisconnect(n.node, _specOf(n).split(':').first);
    unawaited(Future.delayed(const Duration(milliseconds: 500), _loadDev));
  }

  Future<void> _clearDev() async {
    await _mesh.clearDiag();
    diagClear();
    await _loadDev();
  }

  Future<void> _copy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      toast(t('copiedLog'));
    } catch (_) {
      toast(t('err_bad_link'));
    }
  }

  Future<void> _toggleNet(Neighbor n) async {
    if (_openNode == n.node) {
      setState(() => _openNode = null);
      return;
    }
    setState(() => _openNode = n.node);
    Map? fresh;
    try {
      for (final x in await _mesh.getNeighbors()) {
        if (x['node'] == n.node) {
          fresh = x;
          break;
        }
      }
    } catch (_) {}
    var links = _links(fresh?['links']);
    if (links.isEmpty) links = _links(n['links']);
    if (links.isEmpty) links = [n];
    final card = n['card'];
    final detail = [
      'node ${n.node}',
      'card ${card is Map ? '${card['id']} (${card['name']})' : 'none'}',
      'unsupported ${js.truthy(n['unsupported'])}',
      for (final l in links)
        '${_linkLabel(l)} ${_num(l['kbps'])} kbps${js.truthy(l['rttMs']) ? ' rtt ${_num(l['rttMs'])} ms' : ''}${l['outbound'] == null
            ? ''
            : js.truthy(l['outbound'])
            ? ' out'
            : ' in'}',
    ];
    if (mounted) setState(() => _detail = detail);
  }

  Future<void> _saveName() async {
    try {
      await api.setName(_draft ?? '');
      if (mounted) setState(() => _draft = null);
    } catch (e) {
      toast(t('err_${e is RipploError ? e.code : 'bad_name'}'));
    }
  }

  Future<void> _pickPhoto() async {
    final pick = widget.onPickAvatar;
    if (pick == null) return;
    try {
      final r = await pick();
      if (r != null) await api.setAvatar(r);
    } catch (_) {
      toast(t('err_bad_avatar'));
    }
  }

  Future<void> _customColor() async {
    final pick = widget.onPickColor ?? (cur) => _pickHex(context, cur);
    final hex = await pick(widget.theme.accent);
    if (hex != null && _hex6.hasMatch(hex)) widget.theme.setAccent(hex);
  }

  Widget _twoLine(
    BuildContext context,
    String label,
    String hint, {
    Color? color,
    FontWeight? weight,
    double lift = 0,
    String? detail,
  }) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Transform.translate(
          offset: Offset(0, -1 - lift),
          child: Text(
            label,
            style: rs(
              context,
              RipploText.rowLabel.copyWith(fontWeight: weight),
              color,
            ),
          ),
        ),
        Transform.translate(
          offset: Offset(0, -1 - lift),
          child: Text(
            hint,
            style: rs(context, RipploText.rowHint, context.rc.text2),
          ),
        ),
        if (detail != null) RHint(detail, color: context.rc.warn),
      ],
    ),
  );

  Widget _hint(String text, {double extra = 0, double dy = -2}) => FracText(
    text,
    rs(context, RipploText.rowHint, context.rc.text2),
    dy: dy,
    extra: extra,
  );

  Widget _sm(String text, VoidCallback? onTap, {bool ghost = false}) =>
      IntrinsicWidth(
        child: RBtn(
          text: text,
          kind: ghost ? RBtnKind.ghost : RBtnKind.primary,
          onTap: onTap,
        ),
      );

  Widget _lbl(String text) =>
      Transform.translate(offset: const Offset(0, -1), child: RLabel(text));

  Widget _val(String text) =>
      Transform.translate(offset: const Offset(0, -1), child: RVal(text));

  Widget _oneLine(BuildContext context, String label) => Expanded(
    child: Transform.translate(
      offset: const Offset(0, -1),
      child: Text(label, style: rs(context, RipploText.rowLabel)),
    ),
  );

  Widget _acts(List<Widget> kids, {bool start = false}) => Expanded(
    child: Wrap(
      alignment: start ? WrapAlignment.start : WrapAlignment.end,
      spacing: kRowGap,
      runSpacing: kRowGap,
      children: kids,
    ),
  );

  Widget _hintRow(String text, {double extra = 0}) => RRow(
    children: [
      Expanded(
        child: _hint(text, extra: extra, dy: extra > 0 ? -2 : -1),
      ),
    ],
  );

  Widget _toggle(
    String label,
    String hint,
    bool value,
    ValueChanged<bool> on, {
    required LucideData icon,
  }) => RRow(
    children: [
      RIconFrame(icon),
      _twoLine(context, label, hint),
      RSwitch(value: value, onChanged: on, label: label),
    ],
  );

  Widget _profile(RipploState s) {
    final p = s.profile;
    final c = context.rc;
    final hasPhoto = (p?.avatar ?? '').isNotEmpty;
    return RCard(
      children: [
        RRow(
          children: [
            Pressable(
              label: t('changePhoto'),
              onTap: _pickPhoto,
              builder: (_, _) =>
                  Avatar(name: p?.name, photo: p?.avatar, size: 52),
            ),
            Expanded(
              child: _draft == null
                  ? Pressable(
                      label: t('changeName'),
                      onTap: () => setState(() {
                        _draft = p?.name ?? '';
                        _draftCtl.text = _draft!;
                      }),
                      builder: (_, _) => ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 52),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p?.name ?? '',
                              style: rs(context, RipploText.rowLabel),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              p?.ripploId ?? '',
                              style: monoStyle(
                                context,
                                RipploText.rowHint,
                                c.text2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : RField(
                      controller: _draftCtl,
                      maxLength: 40,
                      label: t('yourName'),
                      onChanged: (v) => _draft = v,
                      onSubmitted: (_) => _saveName(),
                    ),
            ),
            if (_draft == null)
              RIconBtn(
                icon: LucideIcons.pencil,
                label: t('changeName'),
                onTap: () => setState(() {
                  _draft = p?.name ?? '';
                  _draftCtl.text = _draft!;
                }),
              ),
          ],
        ),
        if (_draft != null)
          RRow(
            children: [
              _acts([
                _sm(
                  t('cancel'),
                  () => setState(() => _draft = null),
                  ghost: true,
                ),
                _sm(t('save'), _saveName),
              ]),
            ],
          ),
        if (hasPhoto && _draft == null)
          REntry(
            LucideIcons.bin,
            t('removePhoto'),
            color: c.danger,
            onTap: () => api.setAvatar(''),
          ),
        _hintRow(t('photoHint'), extra: .6),
        RRow(
          onTap: _portraits,
          children: [
            const CustomPaint(
              size: Size.square(kIconFrameSize),
              painter: Portrait(3),
            ),
            Expanded(child: _lbl(t('portraits'))),
            Lucide(LucideIcons.chevronRight, size: 18, color: c.text2),
          ],
        ),
        _toggle(
          t('discoverable'),
          t('discoverableHint'),
          !s.settings.hidden,
          (_) => api.saveSettings({'hidden': !s.settings.hidden}),
          icon: LucideIcons.users,
        ),
        RRow(
          onTap: widget.onMyCode ?? () => ui.add = const AddRequest(),
          children: [
            RIconFrame(LucideIcons.qrCode),
            Expanded(child: _lbl(t('myCode'))),
            Lucide(LucideIcons.chevronRight, size: 18, color: c.text2),
          ],
        ),
      ],
    );
  }

  Widget _choices<T>(
    List<(T, String)> options,
    T value,
    ValueChanged<T> change,
    double minWidth,
  ) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final columns = box.maxWidth >= minWidth * 4 * scale ? 4 : 2;
      return Column(
        children: gapped(
          [
            for (var i = 0; i < options.length; i += columns)
              RSeg<T>(
                options: options.skip(i).take(columns).toList(),
                value: value,
                onChanged: change,
              ),
          ],
          6,
          vertical: true,
        ),
      );
    },
  );

  Widget _appearance() {
    final th = widget.theme;
    final custom = !kAccents.contains(th.accent);
    return RCard(
      pad: true,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: gapped(
            [
              _choices<String>(
                [
                  for (final m in const ['system', 'dark', 'light', 'amoled'])
                    (m, t('mode_$m')),
                ],
                th.mode,
                th.setMode,
                86,
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _hint(t('textSize')),
                  const SizedBox(height: 6),
                  _choices<int>(
                    [for (final size in kReadingSizes) (size, '$size%')],
                    th.textPercent,
                    th.setTextPercent,
                    56,
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _hint(t('accent')),
                  RSwatches(
                    children: [
                      for (final a in kAccents)
                        RSwatch(
                          color: hexColor(a),
                          label: a,
                          selected: th.accent == a,
                          onTap: () => th.setAccent(a),
                        ),
                      RSwatch(
                        kind: RSwatchKind.rainbow,
                        label: t('customColor'),
                        selected: custom,
                        onTap: _customColor,
                      ),
                    ],
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _hint(t('background')),
                  RSwatches(
                    children: [
                      for (final g in kGradients)
                        g.isEmpty
                            ? RSwatch(
                                kind: RSwatchKind.none,
                                label: t('none'),
                                selected: th.gradient == g,
                                onTap: () => th.setGradient(g),
                              )
                            : RSwatch(
                                color: hexColor(g),
                                label: g,
                                selected: th.gradient == g,
                                onTap: () => th.setGradient(g),
                              ),
                    ],
                  ),
                ],
              ),
              RSeg<String>(
                options: const [('en', 'English'), ('ro', 'Română')],
                value: locale.value,
                onChanged: setLocale,
              ),
            ],
            16,
            vertical: true,
          ),
        ),
      ],
    );
  }

  void _portraits() {
    _loraSheet(
      t('portraits'),
      t('portraitHint'),
      body: Builder(
        builder: (ctx) => Wrap(
          alignment: WrapAlignment.center,
          spacing: 6,
          runSpacing: 8,
          children: [
            for (var i = 0; i < Portrait.count; i++)
              Pressable(
                label: '${t("portraits")} ${i + 1}',
                onTap: () async {
                  Navigator.pop(ctx);
                  try {
                    await api.setAvatar(await Portrait(i).avatar());
                  } catch (_) {
                    toast(t('err_bad_avatar'));
                  }
                },
                builder: (_, _) => CustomPaint(
                  size: const Size.square(52),
                  painter: Portrait(i),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _diagnostics() async {
    ui.hideTabs = true;
    try {
      await showGeneralDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierColor: const Color(0x00000000),
        transitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => ListenableBuilder(
          listenable: _state,
          builder: (_, _) {
            final relay =
                simplexSupported &&
                    _state.ready &&
                    identical(_state, api.state) &&
                    !_state.devCrypto &&
                    !_state.insecureStorage &&
                    api.core.mobile.supported
                ? api.core.mobile
                : null;
            final radioOnly = relay != null && api.core.internet.radioOnly;
            final queued = [
              for (final key in _state.messages.keys)
                for (final m in _state.msgs(key) ?? const <Msg>[])
                  if (m.from == 'me' &&
                      const {'out_of_range', 'failed'}.contains(m.status))
                    m,
            ].length;
            return ConnectionDiagnostics(
              pending: queued,
              status: _lora,
              refresh: _loraShown ? _mesh.loraInfo : null,
              relay: relay == null
                  ? null
                  : (
                      label: !relay.enabled
                          ? t('net_off')
                          : radioOnly
                          ? t('netRadioOnly')
                          : relay.offline
                          ? t('net_offline')
                          : relay.failed
                          ? t('net_retry')
                          : relay.reconnecting
                          ? t('net_switching')
                          : t('diagSimplex', {'n': relay.count}),
                      active:
                          relay.enabled &&
                          !relay.offline &&
                          !radioOnly &&
                          !relay.reconnecting,
                      error: relay.enabled && !radioOnly && relay.failed,
                      reconnect:
                          relay.enabled &&
                              !radioOnly &&
                              !relay.offline &&
                              relay.failed
                          ? relay.reconnect
                          : null,
                    ),
              links: [
                for (final n in _state.neighbors)
                  (
                    name: _nodeName(n),
                    medium: n.lora ? 'LoRa' : _linkLabel(n),
                    speed: n.kbps > 0 ? _kbps(n) : '',
                    latency: n.rttMs,
                    radio: n.lora,
                  ),
              ],
            );
          },
        ),
      );
    } finally {
      ui.hideTabs = false;
    }
  }

  void _loraSheet(String title, String text, {Widget? body}) {
    ui.hideTabs = true;
    unawaited(
      _loraDialog(title, text, body).whenComplete(() => ui.hideTabs = false),
    );
  }

  Future<void> _loraDialog(String title, String text, Widget? body) =>
      showGeneralDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierColor: const Color(0x00000000),
        transitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => RadioSheet(title, text, body: body),
      );

  void _loraSetup() => _loraSheet(
    t('loraSetup'),
    t('loraSetupText'),
    body: _LoraRadios(
      mesh: _mesh,
      onPick: (id) {
        Navigator.of(context, rootNavigator: true).pop();
        toast(t('loraConnecting'));
        unawaited(_mesh.loraConnect(id));
      },
    ),
  );

  Widget _loraAutoRow(bridge.LoraStatus l, ValueChanged<bool> on) => RRow(
    children: [
      RIconFrame(LucideIcons.refreshCw),
      _oneLine(context, t('loraAuto')),
      RSwitch(value: l.auto, onChanged: on, label: t('loraAuto')),
    ],
  );

  void _survey(bridge.LoraStatus radio) => _loraSheet(
    radio.radioName ?? 'Meshtastic',
    '${t("loraHopLimit")} · ${radio.hopLimit}\n${t("nodeHint")}',
    body: RadioSurvey(_mesh),
  );

  Widget _settingsLink(LucideData icon, String label, VoidCallback open) =>
      RRow(
        onTap: open,
        children: [
          RIconFrame(icon),
          _oneLine(context, t(label)),
          Lucide(LucideIcons.chevronRight, size: 18, color: context.rc.text2),
        ],
      );

  Widget _radioTools(List<(LucideData, String, VoidCallback)> links) =>
      LayoutBuilder(
        builder: (context, box) {
          final c = context.rc;
          final paired =
              box.maxWidth >= 316 &&
              box.maxWidth >= MediaQuery.textScalerOf(context).scale(14) * 23;
          if (!paired) {
            return RRows(
              children: [
                for (final (icon, label, open) in links)
                  _settingsLink(icon, label, open),
              ],
            );
          }
          Widget tile((LucideData, String, VoidCallback) item) {
            final (icon, label, open) = item;
            return RRow(
              compact: true,
              onTap: open,
              children: [
                RIconFrame(icon),
                Expanded(
                  child: Text(
                    t(label),
                    style: rs(
                      context,
                      RipploText.rowHint.copyWith(fontWeight: FontWeight.w600),
                      c.text,
                    ),
                  ),
                ),
                Lucide(LucideIcons.chevronRight, size: 15, color: c.text2),
              ],
            );
          }

          return Table(
            defaultVerticalAlignment:
                TableCellVerticalAlignment.intrinsicHeight,
            border: TableBorder(
              verticalInside: BorderSide(color: c.divider, width: kBorderWidth),
            ),
            children: [
              for (var i = 0; i < links.length; i += 2)
                TableRow(
                  children: [
                    tile(links[i]),
                    if (i + 1 < links.length)
                      tile(links[i + 1])
                    else
                      const SizedBox.shrink(),
                  ],
                ),
            ],
          );
        },
      );

  Widget _loraCard() {
    final l = _lora;
    final on = l.state == 'connected';
    final failed = !on && l.error.isNotEmpty;
    final issue = failed ? radioIssue(l.error) : '';
    final stateText = t(switch (l.state) {
      'waiting' => 'radioWaiting',
      'scanning' => 'loraSearching',
      'connecting' => 'loraConnecting',
      'connected' => 'loraConnected',
      _ => 'loraOff',
    });
    return RCard(
      children: [
        RRow(
          onTap: on ? () => _survey(l) : null,
          children: [
            RIconFrame(
              failed ? LucideIcons.triangleAlert : LucideIcons.waves,
              color: failed
                  ? context.rc.warn
                  : on
                  ? context.rc.ok
                  : null,
            ),
            _twoLine(
              context,
              l.radioName ?? t('loraTitle'),
              on
                  ? (l.link == null ? '' : _radioLink(l.link))
                  : l.state == 'waiting' && l.health.retryAt > 0
                  ? t(l.health.paused ? 'radioPausedUntil' : 'radioRetryAt', {
                      'time': _clock(l.health.retryAt),
                    })
                  : stateText,
              detail: issue.isEmpty
                  ? null
                  : issue[0].toUpperCase() + issue.substring(1),
            ),
            if (on) _Chip(t('loraConnected'), kind: RChipKind.ok),
          ],
        ),
        _loraAutoRow(l, (v) {
          setState(
            () => _lora = bridge.LoraStatus(
              state: l.state,
              radioName: l.radioName,
              selected: l.selected,
              health: l.health,
              error: l.error,
              link: l.link,
              own: l.own,
              auto: v,
              hopLimit: l.hopLimit,
              nearby: l.nearby,
              surveyAt: l.surveyAt,
            ),
          );
          unawaited(_mesh.loraAuto(v));
        }),
        if (_mesh case final bridge.MeshBridge station)
          _radioTools([
            if (on) ...[
              (
                LucideIcons.messageCircle,
                'radioChat',
                () => _loraSheet(
                  t('radioChat'),
                  t('radioPrivacy'),
                  body: RadioChat(station),
                ),
              ),
              (
                LucideIcons.channelSliders,
                'channelsTitle',
                () => _loraSheet(
                  t('channelsTitle'),
                  t('channelsInfo'),
                  body: RadioChannels(station),
                ),
              ),
            ],
            (
              LucideIcons.foldedMap,
              'atlasTitle',
              () => showGeneralDialog<void>(
                context: context,
                transitionDuration: Duration.zero,
                pageBuilder: (ctx, _, _) => RadioAtlas(station),
              ),
            ),
            (
              LucideIcons.radioTower,
              'radioHealth',
              () => _loraSheet(
                t('radioHealth'),
                t('radioHealthInfo'),
                body: RadioHealthView(
                  station,
                  station.retryConnection,
                  l,
                  pause: station.pauseConnection,
                ),
              ),
            ),
            (
              LucideIcons.bell,
              'raTitle',
              () => _loraSheet(
                t('raTitle'),
                t('raInfo'),
                body: RadioAlertSettings(station),
              ),
            ),
            (
              LucideIcons.historyClock,
              'archiveTitle',
              () => _loraSheet(
                t('archiveTitle'),
                t('archiveInfo'),
                body: RadioHistoryView(station),
              ),
            ),
          ]),
        if (on)
          _settingsLink(LucideIcons.users, 'nodeDirectory', () => _survey(l)),
        if (!on && (l.radioName == null || l.state == 'off'))
          RRow(
            children: [
              Expanded(
                child: RBtn(
                  text: t('loraAbout'),
                  kind: RBtnKind.ghost,
                  sm: true,
                  onTap: () => _loraSheet(
                    t('loraAbout'),
                    "${t('loraIntro')}\n\n${t('loraAboutText')}",
                  ),
                ),
              ),
              Expanded(
                child: RBtn(text: t('loraSetup'), sm: true, onTap: _loraSetup),
              ),
            ],
          ),
        if (on || l.selected || (l.radioName != null && l.state != 'off'))
          RRow(
            onTap: _mesh.loraDisconnect,
            children: [
              RIconFrame(LucideIcons.cloudOff, color: context.rc.danger),
              Expanded(
                child: RLabel(t('loraDisconnect'), color: context.rc.danger),
              ),
            ],
          ),
      ],
    );
  }

  bool _mobileBusy = false;

  Future<void> _changeMobile(bool enable) async {
    if (_mobileBusy) return;
    final relay = api.core.mobile;
    setState(() => _mobileBusy = true);
    try {
      if (!enable) {
        await relay.disable();
        return;
      }
      await enableSimplexRelay(context);
    } catch (_) {
      if (mounted) toast(t('mobileError'));
    } finally {
      if (mounted) setState(() => _mobileBusy = false);
    }
  }

  Widget _network(RipploState s) {
    final relay =
        simplexSupported &&
            s.ready &&
            identical(s, api.state) &&
            !s.devCrypto &&
            !s.insecureStorage &&
            api.core.mobile.supported
        ? api.core.mobile
        : null;
    final c = context.rc;
    return RCard(
      children: [
        if (relay != null)
          _toggle(
            t('mobileFallback'),
            _mobileBusy
                ? t('mobileBusy')
                : !relay.enabled
                ? t('mobileHint')
                : api.core.internet.radioOnly
                ? t('mobileRadio')
                : relay.offline
                ? t('net_offline')
                : relay.failed
                ? t('mobileError')
                : relay.reconnecting
                ? t('net_switching')
                : relay.count == 0
                ? t('mobilePairing')
                : t('mobileCount', {'n': relay.count}),
            relay.enabled,
            _changeMobile,
            icon: LucideIcons.messageCircle,
          )
        else if (widget.offlinePreview != null && !identical(s, api.state))
          _toggle(
            t('mobileFallback'),
            t('mobileCount', {'n': widget.offlinePreview!}),
            true,
            (_) {},
            icon: LucideIcons.messageCircle,
          )
        else if (Platform.isAndroid && !s.devCrypto)
          _hintRow(t('netSettings')),
        _toggle(
          t('backgroundRelay'),
          t('relayHint'),
          s.settings.backgroundRelay,
          (_) => api.saveSettings({
            'backgroundRelay': !s.settings.backgroundRelay,
          }),
          icon: LucideIcons.refreshCw,
        ),
        if (s.neighbors.isEmpty) _hintRow(t('noNeighbors')),
        for (final n in s.neighbors) ...[
          RRow(
            onTap: () => _toggleNet(n),
            children: [
              _twoLine(
                context,
                _nodeName(n),
                '${{
                  for (final l in _links(n['links']).isEmpty ? [n] : _links(n['links'])) _linkLabel(l),
                }.join(' + ')} · ${_kbps(n)}',
              ),
              if (js.truthy(n['unsupported']))
                _Chip(t('updateNeeded'))
              else
                _Chip(t('connected'), kind: RChipKind.ok),
            ],
          ),
          if (_openNode == n.node)
            RRow(
              children: [
                Expanded(
                  child: Text(
                    _detail.join('\n'),
                    style: monoStyle(context, RipploText.rowHint, c.text2),
                  ),
                ),
              ],
            ),
        ],
        _settingsLink(LucideIcons.pulse, 'diagnose', _diagnostics),
      ],
    );
  }

  Widget _powerCard() {
    final c = context.rc;
    return RCard(
      children: [
        for (final m in PowerMode.values)
          RRow(
            color: _power == m ? c.actionText : null,
            onTap: () {
              setState(() => _power = m);
              unawaited(_powerService.write(m));
            },
            children: [
              RIconFrame(switch (m) {
                PowerMode.always => LucideIcons.batteryCharging,
                PowerMode.balanced => LucideIcons.refreshCw,
                PowerMode.saver => LucideIcons.pause,
              }, color: _power == m ? null : c.text2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t(m.titleKey),
                      style: rs(context, RipploText.rowLabel, null),
                    ),
                    Text(
                      t(m.descKey),
                      style: rs(context, RipploText.rowHint, c.text2),
                    ),
                  ],
                ),
              ),
              if (_power == m)
                Lucide(LucideIcons.check, size: 23, color: c.actionText),
            ],
          ),
      ],
    );
  }

  Widget _security(RipploState s) {
    final c = context.rc;
    final (icon, hint) = switch (s.integrity.status) {
      'ok' => (LucideIcons.shieldCheck, 'integrityOk'),
      'mismatch' => (LucideIcons.shieldAlert, 'integrityBad'),
      _ => (LucideIcons.shieldQuestion, 'integrityUnknown'),
    };
    return RCard(
      children: [
        if (s.devCrypto)
          RRow(
            color: c.danger,
            children: [
              RIconFrame(LucideIcons.triangleAlert, color: c.danger),
              Expanded(
                child: Transform.translate(
                  offset: const Offset(0, -1),
                  child: Text(
                    t('devCryptoWarn'),
                    style: rs(
                      context,
                      RipploText.body.copyWith(fontWeight: FontWeight.w600),
                      c.danger,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: RRow(
            children: [
              RIconFrame(icon),
              _twoLine(context, t('integrity'), t(hint), lift: 1),
            ],
          ),
        ),
        RRow(
          color: s.insecureStorage ? c.warn : null,
          children: [
            if (s.insecureStorage)
              RIconFrame(LucideIcons.triangleAlert, color: c.warn)
            else
              RIconFrame(LucideIcons.shieldCheck),
            _twoLine(
              context,
              t('dbEncryption'),
              t(s.insecureStorage ? 'dbInsecure' : 'dbSecure'),
              color: s.insecureStorage ? c.warn : null,
            ),
          ],
        ),
        RRow(
          children: [
            RIconFrame(LucideIcons.lock),
            _twoLine(context, t('signal'), t('signalInfo')),
          ],
        ),
        _toggle(
          t('readReceipts'),
          t('readReceiptsHint'),
          s.settings.readReceipts,
          (on) => api.saveSettings({'readReceipts': on}),
          icon: LucideIcons.checkCheck,
        ),
        _toggle(
          t('autoVideoPreview'),
          t('autoVideoHint'),
          s.settings.autoVideoPreview,
          (on) => api.saveSettings({'autoVideoPreview': on}),
          icon: LucideIcons.play,
        ),
        if (_mesh.isNative)
          _toggle(
            t('appLock'),
            t('appLockHint'),
            s.settings.appLock,
            (v) => widget.onSetAppLock?.call(v),
            icon: LucideIcons.keyRound,
          ),
      ],
    );
  }

  Widget _updates(RipploState s) {
    final u = s.update;
    final c = context.rc;
    final fromPlay = s.fromPlay;
    final progress = u.progress?.toDouble().clamp(0.0, 1.0);
    final direct = u.available && _android && (u.apkUrl ?? '').isNotEmpty;
    final busy = u.checking || u.installing;
    return RCard(
      children: [
        RawGestureDetector(
          gestures: {
            LongPressGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  LongPressGestureRecognizer
                >(
                  () => LongPressGestureRecognizer(
                    duration: const Duration(seconds: 2),
                  ),
                  (r) => r.onLongPress = _sendLogs,
                ),
          },
          child: Semantics(
            tooltip: t('holdToSendLogs'),
            child: RRow(
              children: [
                RIconFrame(LucideIcons.settings),
                Expanded(child: _lbl(t('currentVersion'))),
                _val(u.current.isEmpty ? '–' : u.current),
              ],
            ),
          ),
        ),
        if (!fromPlay)
          RRow(
            children: [
              RIconFrame(LucideIcons.download),
              Expanded(child: _lbl(t('latestVersion'))),
              _val((u.latest ?? '').isEmpty ? '–' : u.latest!),
            ],
          ),
        if (!fromPlay && js.truthy(u.error)) _hintRow(u.error!),
        if (!fromPlay && u.installing && progress != null)
          if (progress >= 1)
            _hintRow(t('updateConfirm'))
          else
            RRow(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progress > 0 ? progress : null,
                      backgroundColor: c.surface2,
                      color: c.accent,
                      minHeight: 6,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                _val('${(progress * 100).round()}%'),
              ],
            ),
        if (!fromPlay && !u.installing)
          RRow(
            children: [
              _acts([
                if (direct)
                  _sm(
                    t('install'),
                    busy ? null : () => widget.onInstall?.call(),
                  ),
                _sm(
                  t(u.checking ? 'checking' : 'checkNow'),
                  busy ? null : () => widget.onCheckUpdate?.call(true),
                  ghost: direct,
                ),
                if (u.available && !direct)
                  _sm(t('openRelease'), () => _open(u.url ?? '')),
              ], start: true),
            ],
          ),
        if (_android && !fromPlay)
          _toggle2(
            t('autoUpdate'),
            s.settings.autoUpdate,
            (_) => api.saveSettings({'autoUpdate': !s.settings.autoUpdate}),
          ),
      ],
    );
  }

  Widget _toggle2(String label, bool value, ValueChanged<bool> on) => RRow(
    children: [
      RIconFrame(LucideIcons.refreshCw),
      Expanded(child: _lbl(label)),
      RSwitch(value: value, onChanged: on, label: label),
    ],
  );

  Widget _about(RipploState s) {
    final cur = s.update.current.isEmpty ? '–' : s.update.current;
    return RCard(
      children: [
        RRow(
          onTap: _aboutTap,
          children: [
            RIconFrame(LucideIcons.messageCircle),
            _twoLine(context, 'Messenger', t('tagline')),
            _val(cur),
          ],
        ),
        RRow(
          onTap: () => _open(projectUrl),
          children: [
            RIconFrame(LucideIcons.externalLink),
            Expanded(child: _lbl('GitHub')),
            Lucide(LucideIcons.chevronRight, size: 18, color: context.rc.text2),
          ],
        ),
        RRow(
          children: [
            RIconFrame(LucideIcons.shieldCheck),
            Expanded(child: _lbl(t('license'))),
            _val('AGPL-3.0'),
          ],
        ),
      ],
    );
  }

  Widget _scrollBox(double max, Widget child) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: max),
    child: SingleChildScrollView(child: child),
  );

  List<Widget> _loraDev() {
    final i = _loraInfo;
    return [
      _hintRow(t('devLoraTitle')),
      RRow(
        children: [
          Expanded(
            child: _lbl(
              i.seen.isEmpty
                  ? t('devLoraNone')
                  : t('devLoraSeen', {
                      'n': '${i.seen.length}',
                      'list': i.seen
                          .map((r) => '${r.name} (${r.link})')
                          .join(', '),
                    }),
            ),
          ),
        ],
      ),
      for (final r in i.seen)
        RRow(
          children: [
            Expanded(
              child: _lbl(
                '${r.name} · ${t(r.link == 'tcp' ? 'loraWifi' : 'loraBluetooth')}',
              ),
            ),
            _sm(t('devConnectBtn'), () => _loraDevConnect(r.id)),
          ],
        ),
      RRow(
        children: [
          _acts([
            _sm(
              t('devLoraScanNow'),
              _loraScanning ? null : _loraDevScan,
              ghost: true,
            ),
          ]),
        ],
      ),
      _toggle2(t('devLoraOnly'), _loraOnly, _setLoraOnly),
      if (_loraOnly) _hintRow(t('devLoraOnlyHint')),
      RRow(
        children: [
          Expanded(child: _lbl(t('devLoraState'))),
          _val(i.state),
        ],
      ),
      RRow(
        children: [
          Expanded(child: _lbl(t('devLoraScan'))),
          _val(i.scannedAt == 0 ? t('devLoraNever') : _clock(i.scannedAt)),
        ],
      ),
      RRow(
        children: [
          Expanded(child: _lbl(t('devLoraPerm'))),
          _val(t(i.permitted ? 'devLoraPermitted' : 'devLoraMissing')),
        ],
      ),
      if (i.error.isNotEmpty)
        RRow(
          children: [
            Expanded(child: _lbl(t('devLoraError'))),
            _val(i.error),
          ],
        ),
      RRow(
        children: [
          Expanded(
            child: _lbl(
              t('devLoraCounters', {'tx': '${i.tx}', 'rx': '${i.rx}'}),
            ),
          ),
        ],
      ),
    ];
  }

  Widget _developer(RipploState s) {
    final c = context.rc;
    final mono11 = RipploText.rowHint.copyWith(fontSize: 11);
    final openLog = [
      for (final l in s.devLogs)
        if (l.id == _openId) l,
    ].firstOrNull;
    final caps = _bleCaps.coded && _bleCaps.extended;
    return RCard(
      children: [
        for (final x in _devTransports)
          RRow(
            children: [
              Expanded(child: _lbl('${x['name']}')),
              _Chip(
                js.truthy(x['running'])
                    ? 'running'
                    : js.truthy(x['unsupported'])
                    ? 'unsupported'
                    : 'stopped',
                kind: js.truthy(x['running'])
                    ? RChipKind.ok
                    : js.truthy(x['unsupported'])
                    ? RChipKind.bad
                    : RChipKind.warn,
              ),
            ],
          ),
        RRow(
          children: [
            Expanded(child: _lbl('ble coded')),
            _Chip(
              caps ? 'supported' : 'unsupported',
              kind: caps ? RChipKind.ok : RChipKind.bad,
            ),
          ],
        ),
        _hintRow(t('devStageTitle')),
        if (_stageLog.isNotEmpty)
          _scrollBox(
            340,
            RRows(
              children: [
                for (final e in _stageLog)
                  RRow(
                    children: [
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            style: monoStyle(
                              context,
                              mono11,
                              _stageColor(c, e['stage'] as String?),
                            ),
                            children: [
                              TextSpan(
                                text:
                                    '${e['time']} ${e['medium']} ${e['node']} ',
                              ),
                              TextSpan(
                                text: t('devStage_${e['stage']}'),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              TextSpan(text: ' ${e['detail']}'),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          )
        else
          _hintRow('–'),
        _hintRow('${t('devLogsTitle')} (${s.devLogs.length})'),
        for (final l in s.devLogs)
          RRow(
            children: [
              _twoLine(
                context,
                l.name.isNotEmpty
                    ? l.name
                    : l.from.substring(0, l.from.length.clamp(0, 8)),
                '${localeDateTime(l.ts, 'en')} · ${(l.text.length / 1024).toStringAsFixed(1)} KB',
              ),
              _sm(
                t('devLogCopy'),
                () => _copy(
                  '${l.name.isNotEmpty ? l.name : l.from.substring(0, l.from.length.clamp(0, 8))} ${localeDateTime(l.ts, 'en')}\n${l.text}',
                ),
              ),
              _sm(t('devLogUsb'), () => _usbSend(l)),
              _sm(
                t(_openId == l.id ? 'devLogClose' : 'devLogOpen'),
                () => setState(() => _openId = _openId == l.id ? null : l.id),
              ),
              _sm(t('devLogDelete'), () => api.deleteDevLog(l.id), ghost: true),
            ],
          ),
        if (openLog != null)
          RRow(
            children: [
              Expanded(
                child: _scrollBox(
                  280,
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final ln in openLog.text.split('\n'))
                        Text(
                          ln,
                          style: rs(
                            context,
                            mono11.copyWith(fontFamily: debugFontFamily),
                            _lineColor(c, ln),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        if (_loraShown) ..._loraDev(),
        _hintRow(t('devForce')),
        for (final n in s.neighbors) ...[
          RRow(
            children: [
              Expanded(child: _lbl(_nodeName(n))),
              SizedBox(
                width: 120,
                child: _Select(
                  value: _specOf(n),
                  label: t('devForce'),
                  onChanged: (v) => setState(() => _forceSpec[n.node] = v),
                ),
              ),
              _acts([
                _sm(t('devConnectBtn'), () => _forceConnect(n)),
                _sm(t('devClose'), () => _forceClose(n), ghost: true),
              ]),
            ],
          ),
          if (_specOf(n) == 'lora') _hintRow(t('devLoraForceHint')),
        ],
        RRow(
          children: [
            Expanded(
              child: _scrollBox(
                280,
                Text(
                  _devLog.isEmpty ? '–' : _devLog,
                  style: monoStyle(context, mono11, c.text2),
                ),
              ),
            ),
          ],
        ),
        RRow(
          children: [
            _acts([
              _sm(t('refresh'), _loadDev, ghost: true),
              _sm(t('copyLog'), () async {
                await _loadDev();
                _copy(_devLog);
              }, ghost: true),
              _sm(t('clearLog'), _clearDev, ghost: true),
            ]),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_state, locale, widget.theme]),
    builder: (context, _) {
      final s = _state;
      final kids = <Widget>[
        RHdr(
          children: [
            Expanded(
              child: Transform.translate(
                offset: const Offset(0, -.5),
                child: Text(t('settings'), style: rs(context, RipploText.h1)),
              ),
            ),
          ],
        ),
        SectionHead(t('profile')),
        _profile(s),
        SectionHead(t('appearance')),
        _appearance(),
        SectionHead(t('network')),
        _network(s),
        if (_loraShown) ...[SectionHead(t('loraTitle')), _loraCard()],
        SectionHead(t('power_title')),
        _powerCard(),
        SectionHead(t('security')),
        _security(s),
        BackupCard(
          mesh: widget.mesh,
          backupMeta: widget.backupMeta,
          onRestored: widget.onRestored,
        ),
        SectionHead(t('updates')),
        _updates(s),
        SectionHead(t('about')),
        _about(s),
        if (s.settings.dev) ...[SectionHead(t('developer')), _developer(s)],
      ];
      return RPage(
        controller: widget.controller,
        keepClearOfBars: true,
        children: kids,
      );
    },
  );
}

String _radioLink(String? link) =>
    link == 'usb' ? 'USB' : t(link == 'tcp' ? 'loraWifi' : 'loraBluetooth');

class _Chip extends StatelessWidget {
  const _Chip(this.text, {this.kind = RChipKind.plain});

  final String text;
  final RChipKind kind;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    final fg = switch (kind) {
      RChipKind.plain => c.text2,
      RChipKind.ok => c.ok,
      RChipKind.bad => c.danger,
      RChipKind.warn => c.warn,
    };
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: kChipPadX,
        vertical: kChipPadY,
      ),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(kRadiusPill),
      ),
      child: Transform.translate(
        offset: const Offset(0, -1.5),
        child: Text(text, style: rs(context, RipploText.chip, fg)),
      ),
    );
  }
}

class _Select extends StatelessWidget {
  const _Select({
    required this.value,
    required this.label,
    required this.onChanged,
  });

  final String value;
  final String label;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    return PopupMenuButton<String>(
      tooltip: label,
      initialValue: value,
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final s in _specs)
          PopupMenuItem(value: s, child: Text(_specNames[s]!)),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: kFieldMin),
        padding: const EdgeInsets.symmetric(horizontal: kFieldPadX),
        decoration: BoxDecoration(
          color: c.surface,
          border: c.outline,
          borderRadius: BorderRadius.circular(kRadiusField),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _specNames[value]!,
                style: rs(context, RipploText.body),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            CustomPaint(size: const Size(9, 5), painter: _Chevron(c.text)),
          ],
        ),
      ),
    );
  }
}

class _LoraRadios extends StatefulWidget {
  const _LoraRadios({required this.mesh, required this.onPick});

  final bridge.Mesh mesh;
  final void Function(String id) onPick;

  @override
  State<_LoraRadios> createState() => _LoraRadiosState();
}

class _LoraRadiosState extends State<_LoraRadios> {
  List<bridge.LoraRadio> _radios = const [];
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    unawaited(_scan());
  }

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    List<bridge.LoraRadio> results;
    try {
      results = await widget.mesh.loraScan();
    } catch (_) {
      results = const [];
    }
    if (!mounted) return;
    setState(() {
      _radios = results;
      _scanning = false;
    });
  }

  @override
  Widget build(BuildContext context) => RCard(
    children: [
      if (_scanning)
        REntry(
          LucideIcons.search,
          t('loraScanning'),
          trailing: const RSpin(child: Lucide(LucideIcons.refreshCw, size: 18)),
        )
      else ...[
        if (_radios.isEmpty) REntry(LucideIcons.waves, t('loraNoRadios')),
        for (final radio in _radios)
          REntry(
            switch (radio.link) {
              'usb' => LucideIcons.usbPlug,
              'tcp' => LucideIcons.wifi,
              _ => LucideIcons.bluetooth,
            },
            radio.name,
            subtitle: RHint(_radioLink(radio.link)),
            onTap: () => widget.onPick(radio.id),
          ),
        REntry(LucideIcons.refreshCw, t('refresh'), onTap: _scan),
      ],
    ],
  );
}

class _Chevron extends CustomPainter {
  _Chevron(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    Path()
      ..moveTo(0, 0)
      ..lineTo(size.width / 2, size.height)
      ..lineTo(size.width, 0),
    Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round,
  );

  @override
  bool shouldRepaint(_Chevron old) => old.color != color;
}

Future<String?> _pickHex(BuildContext context, String current) {
  final ctl = TextEditingController(text: current);
  return showDialog<String>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: ctx.rc.bg,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: gapped(
            [
              RField(
                controller: ctl,
                maxLength: 7,
                label: t('customColor'),
                onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
              ),
              RBtn(
                text: t('save'),
                block: true,
                onTap: () => Navigator.pop(ctx, ctl.text.trim()),
              ),
            ],
            12,
            vertical: true,
          ),
        ),
      ),
    ),
  );
}
