import '../components/transport_icon.dart';
import '../components/scene_background.dart';
import '../../services/private_clipboard.dart';
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../components/backup_card.dart';
import '../components/session_key_badge.dart';
import '../components/app_icon.dart' show AppIcon;
import '../components/connection_diagnostics.dart';
import '../components/relay_consent.dart';
import '../components/portraits.dart';
import '../components/radio_survey.dart';
import '../components/radio_layout.dart';
import '../components/radio_atlas.dart';
import '../components/offline_atlas.dart' show AtlasSettings;
import '../components/radio_health.dart';
import '../components/radio_chat.dart';
import '../components/radio_alerts.dart';
import '../components/radio_history.dart';
import '../components/radio_channels.dart';
import '../components/fractional_text_and_section_head.dart';
import '../../core/app_instances.dart' as api;
import '../../core/diagnostic_log.dart';
import '../../core/messenger_core.dart' show AutomaticRoutes;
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

enum _Panel {
  calls('setCalls', LucideIcons.phone),
  alerts('setAlerts', LucideIcons.bell),
  profile('profile', LucideIcons.pencil),
  privacy('security', LucideIcons.shieldCheck),
  chats('setChats', LucideIcons.messageCircle),
  appearance('appearance', LucideIcons.quietMoon),
  network('network', LucideIcons.wifi),
  radio('setRadio', LucideIcons.radioTower),
  power('power_title', LucideIcons.batteryCharging),
  backup('setBackup', LucideIcons.historyClock),
  atlas('atlasDetails', LucideIcons.foldedMap),
  about('setAbout', LucideIcons.download),
  developer('developer', LucideIcons.channelSliders);

  const _Panel(this.title, this.icon);
  final String title;
  final LucideData icon;
}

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
  final Future<void> Function(String?)? onRestored;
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
        if (mounted && !_powerSaving && !_powerChanged) {
          setState(() => _power = m);
        }
      }),
    );

    if (_loraShown) {
      _offLora = _mesh.on('lora', (e) {
        if (!mounted) return;
        _radioRevision++;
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
      unawaited(_readRadio());
    }
  }

  @override
  void dispose() {
    _offStage?.call();
    _offLora?.call();
    _logTimer?.cancel();
    _devTimer?.cancel();
    _homeScroll.dispose();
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
                return '$via${js.truthy(n['card']) ? '' : '/nocard'}';
              }).join(' ') : 'none'}\n';
    return out;
  }

  Future<void> _sendLogs() async {
    _logTimer = null;
    final native = await _mesh.getDiag();
    final head =
        'Messenger ${_state.update.current.isEmpty ? '?' : _state.update.current} ${DateTime.fromMillisecondsSinceEpoch(js.now(), isUtc: true).toIso8601String()}\n';
    final text = privateDiagnostic(
      '$head${await _summary()}--- native log ---\n${native.isNotEmpty ? '$native\n--- JS ---\n' : ''}${diagText()}',
    );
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
    final ok = await _mesh.usbLog(privateDiagnostic(l.text));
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
      await copySensitive(privateDiagnostic(text));
      toast(t('copiedLog'));
    } catch (_) {
      toast(t('err_bad_link'));
    }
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
    required Widget leading,
  }) => RRow(
    onTap: () => on(!value),
    children: [
      leading,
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
            if (hasPhoto)
              ProfilePicture(name: p?.name, photo: p?.avatar, size: 76)
            else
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
                        child: Row(
                          children: [
                            Expanded(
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
                            const SizedBox(width: 8),
                            Lucide(
                              LucideIcons.pencil,
                              size: 22,
                              color: c.actionText,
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
          REntry(LucideIcons.picture, t('changePhoto'), onTap: _pickPhoto),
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
            const CharacterAvatar(3, size: kIconFrameSize),
            Expanded(child: _lbl(t('portraits'))),
            Lucide(LucideIcons.chevronRight, size: 18, color: c.text2),
          ],
        ),
        _toggle(
          t('visibility10'),
          t(s.settings.nearbyOff ? 'nearbyOffHint' : 'visibilityHint'),
          !s.settings.hidden,
          (on) => s.settings.nearbyOff
              ? toast(t('nearbyOff'))
              : _saveOption('hidden', !on),
          leading: const RIconFrame(LucideIcons.users),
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

  int? _artLevel;
  Widget _appearance() {
    final th = widget.theme;
    final custom = !kAccents.contains(th.accent);
    final level = _artLevel ?? th.art?.intensity ?? 0;
    Widget section(String title, LucideData icon, List<Widget> controls) =>
        RCard(
          pad: true,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: gapped(
                [
                  Row(
                    children: [
                      Lucide(icon, size: 20, color: context.rc.actionText),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            t(title),
                            style: rs(context, RipploText.titleMedium),
                          ),
                        ),
                      ),
                    ],
                  ),
                  ...controls,
                ],
                12,
                vertical: true,
              ),
            ),
          ],
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        section('language', LucideIcons.messageCircle, [
          RSeg<String>(
            options: const [('en', 'English'), ('ro', 'Română')],
            value: locale.value,
            onChanged: setLocale,
          ),
        ]),
        const SizedBox(height: 12),
        section('displayTheme', LucideIcons.quietMoon, [
          _choices<String>(
            [
              for (final m in const ['system', 'dark', 'light', 'amoled'])
                (m, t('mode_$m')),
            ],
            th.mode,
            th.setMode,
            86,
          ),
        ]),
        const SizedBox(height: 12),
        section('accent', LucideIcons.pencil, [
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
        ]),
        const SizedBox(height: 12),
        section('background', LucideIcons.picture, [
          RSwatches(
            children: [
              for (final g in kGradients)
                g.isEmpty
                    ? RSwatch(
                        kind: RSwatchKind.none,
                        label: t('none'),
                        selected: th.art == null && th.gradient == g,
                        onTap: () => th.setGradient(g),
                      )
                    : RSwatch(
                        color: hexColor(g),
                        label: g,
                        selected: th.art == null && th.gradient == g,
                        onTap: () => th.setGradient(g),
                      ),
            ],
          ),

          if (th.art case final art?) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(
                height: 144,
                child: ColoredBox(
                  color: const Color(0xff171929),
                  child: AnimatedSwitcher(
                    duration: motion(context, kMotion),
                    child: SizedBox.expand(
                      key: ValueKey(art),
                      child: SceneBackground(art, vivid: true),
                    ),
                  ),
                ),
              ),
            ),
            Text(
              t(art.label),
              style: rs(context, RipploText.rowLabel),
              textAlign: TextAlign.center,
            ),
          ],
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (index, key) in [
                'artStill',
                'artAnimated',
                'artUltra',
              ].indexed)
                Pressable(
                  selected: level == index,
                  radius: 24,
                  onTap: () => setState(() => _artLevel = index),
                  builder: (ctx, down) => AnimatedContainer(
                    duration: motion(ctx, kMotion),
                    curve: kMotionCurve,
                    constraints: const BoxConstraints(minHeight: 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      color: level == index
                          ? ctx.rc.action
                          : ctx.rc.surface2.withValues(alpha: down ? 0.55 : 1),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          t(key),
                          textAlign: TextAlign.center,
                          style: rs(
                            ctx,
                            RipploText.rowHint,
                            level == index ? ctx.rc.onAction : ctx.rc.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          AnimatedSwitcher(
            duration: motion(context, kMotion),
            child: KeyedSubtree(
              key: ValueKey(level),
              child: LayoutBuilder(
                builder: (ctx, bounds) {
                  final columns = (bounds.maxWidth / 132).floor().clamp(1, 4);
                  final width = (bounds.maxWidth - (columns - 1) * 8) / columns;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 10,
                    children: [
                      for (final art in BackdropArt.values.where(
                        (art) => art.intensity == level,
                      ))
                        Semantics(
                          selected: th.art == art,
                          child: Pressable(
                            label: t(art.label),
                            onTap: () => th.setArt(art),
                            builder: (context, down) => AnimatedScale(
                              scale: down ? 0.95 : 1,
                              duration: motion(context, kMotion),
                              child: SizedBox(
                                width: width,
                                child: Column(
                                  children: [
                                    AnimatedContainer(
                                      duration: motion(context, kMotion),
                                      height: 86,
                                      clipBehavior: Clip.antiAlias,
                                      decoration: BoxDecoration(
                                        color: context.rc.bg,
                                        borderRadius: BorderRadius.circular(16),
                                        border: Border.all(
                                          width: 2,
                                          color: th.art == art || down
                                              ? context.rc.actionText
                                              : context.rc.divider,
                                        ),
                                      ),
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          SceneBackground(art, preview: true),
                                          if (th.art == art || art.animated)
                                            Positioned(
                                              right: 6,
                                              top: 6,
                                              child: DecoratedBox(
                                                decoration: const BoxDecoration(
                                                  color: Color(0x99000000),
                                                  shape: BoxShape.circle,
                                                ),
                                                child: Padding(
                                                  padding: const EdgeInsets.all(
                                                    5,
                                                  ),
                                                  child: Lucide(
                                                    th.art == art
                                                        ? LucideIcons.check
                                                        : LucideIcons.play,
                                                    color: const Color(
                                                      0xffffffff,
                                                    ),
                                                    size: 14,
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      t(art.label),
                                      style: rs(context, RipploText.rowHint),
                                      textAlign: TextAlign.center,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ]),
      ],
    );
  }

  void _portraits() {
    final selected = Portrait.selectedStudioId(_state.profile?.avatar);
    final currentCategory = selected == null
        ? null
        : Portrait.studioCategory(selected);
    Widget option(
      BuildContext ctx,
      int id,
      String name,
      String key,
      double size,
    ) {
      final active = selected == id;
      final colors = ctx.rc;
      return Pressable(
        label: '$name · ${t(key)}',
        selected: active,
        radius: size / 2,
        onLongPress: () => previewCharacter(ctx, id, name),
        onTap: () async {
          Navigator.pop(ctx);
          if (active) return;
          try {
            await api.setAvatar(await Portrait(id).avatar());
          } catch (_) {
            toast(t('err_bad_avatar'));
          }
        },
        builder: (context, pressed) => AnimatedScale(
          duration: motion(context, kMotion),
          curve: kMotionCurve,
          scale: pressed ? kPressScale : 1,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              CharacterAvatar(id, size: size, gallery: true),
              if (active) ...[
                Positioned.fill(
                  left: -3,
                  top: -3,
                  right: -3,
                  bottom: -3,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(width: 2, color: colors.actionText),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  bottom: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: colors.action,
                        border: Border.all(width: 2, color: colors.surface),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Lucide(
                          LucideIcons.check,
                          size: 14,
                          color: colors.onAction,
                          strokeWidth: 3,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    // Move the selection rather than duplicating it in a separate section.
    List<int> ordered(int count, int? first) => [
      ?first,
      for (var i = 0; i < count; i++)
        if (i != first) i,
    ];
    Widget cast(
      BuildContext ctx,
      String key,
      int category,
      List<String> names,
    ) {
      final current = category == currentCategory
          ? names.indexed
                .firstWhere(
                  (entry) => Portrait.studioId(category, entry.$1) == selected,
                )
                .$1
          : null;
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Semantics(
              header: true,
              child: Text(t(key), style: rs(ctx, RipploText.rowLabel)),
            ),
          ),
          LayoutBuilder(
            builder: (context, bounds) {
              const gap = 10.0;
              // Keep complete rows even in split-screen, with at least 48 dp per target.
              final columns = const [6, 4, 3, 2, 1].firstWhere(
                (count) =>
                    count == 1 ||
                    count * (count == 6 ? 68 : 48) + (count - 1) * gap <=
                        bounds.maxWidth,
              );
              final size = ((bounds.maxWidth - (columns - 1) * gap) / columns)
                  .clamp(48.0, 68.0)
                  .floorToDouble();
              return Center(
                child: SizedBox(
                  width: columns * size + (columns - 1) * gap,
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: gap,
                    runSpacing: 8,
                    children: [
                      for (final index in ordered(names.length, current))
                        option(
                          ctx,
                          Portrait.studioId(category, index),
                          names[index],
                          key,
                          size,
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      );
    }

    _loraSheet(
      t('portraits'),
      t('portraitHint'),
      body: Builder(
        builder: (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final index in ordered(
              Portrait.studio.length,
              currentCategory,
            ))
              cast(
                ctx,
                Portrait.studio[index].$1,
                index,
                Portrait.studio[index].$2,
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _diagnostics() async {
    final platform = _mesh;
    Map<String, bool> health = const {};
    if (platform is bridge.MeshBridge && _android) {
      try {
        health = await platform.deliveryHealth().timeout(
          const Duration(seconds: 2),
        );
      } catch (_) {
        if (!mounted) return;
        toast(t('diagUnavailable'));
      }
    }
    if (!mounted) return;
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
            final restricted =
                health['restricted'] == true ||
                health['dataSaver'] == true ||
                health['idle'] == true;
            return ConnectionDiagnostics(
              pending: _state.outbox.length,
              deliveryInfo: relay == null
                  ? null
                  : [
                      if (relay.enabled && !radioOnly && !relay.offline)
                        t('diagQueues', {
                          'active': relay.subscribed,
                          'pending': relay.suspended,
                          'missing': relay.unpaired,
                        }),
                      if (health['alerts'] == false) t('diagAlertsOff'),
                      if (restricted ||
                          relay.suspended > 0 ||
                          _state.outbox.isNotEmpty)
                        t('diagBackground'),
                      t('diagPrivate'),
                    ].join('\n'),
              copyDelivery: relay == null
                  ? null
                  : () async {
                      final report = [
                        relay.deliveryReport(),
                        for (final f in health.entries) '${f.key}=${f.value}',
                      ].join('\n');
                      try {
                        await copySensitive(report);
                        if (mounted) toast(t('copiedLog'));
                      } catch (_) {
                        if (mounted) toast(t('diagUnavailable'));
                      }
                    },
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
                          !relay.reconnecting &&
                          !relay.failed &&
                          relay.subscribed > 0 &&
                          relay.suspended == 0,
                      error:
                          relay.enabled &&
                          !radioOnly &&
                          (relay.failed || relay.suspended > 0),
                      reconnect:
                          relay.enabled &&
                              !radioOnly &&
                              !relay.offline &&
                              (relay.failed || relay.suspended > 0)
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
      RIconFrame(LucideIcons.wifi),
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

  Widget _radioTools(
    List<(LucideData, String, VoidCallback)> links,
  ) => LayoutBuilder(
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
        return RRows(
          children: [
            RRow(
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
            ),
          ],
        );
      }

      return Table(
        defaultVerticalAlignment: TableCellVerticalAlignment.intrinsicHeight,
        border: TableBorder(
          top: BorderSide(color: c.divider, width: kBorderWidth),
          verticalInside: BorderSide(color: c.divider, width: kBorderWidth),
          horizontalInside: BorderSide(color: c.divider, width: kBorderWidth),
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
            if (on) RChip(t('loraConnected'), kind: RChipKind.ok),
          ],
        ),
        _loraAutoRow(l, _autoRadio),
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
      if (mounted) toast(t(enable ? 'mobileError' : 'mobileOffError'));
    } finally {
      if (mounted) setState(() => _mobileBusy = false);
    }
  }

  Future<void> _changeTransport(String key, bool enable) async {
    if (_mobileBusy) return;
    final core = api.core;
    final relay = core.mobile;
    final prefs = core.state.settings;
    final onion = key == 'onionTransport';
    setState(() => _mobileBusy = true);
    try {
      if (enable) {
        final description = onion
            ? [
                t('monitor_maximum'),
                t('torConsent'),
                t('onionHint'),
                t('onionPolicy'),
              ].join('\n\n')
            : t(
                key == 'nostrTransport'
                    ? 'nostrDisclosure'
                    : 'brambleDisclosure',
              );
        final accepted = await showGeneralDialog<bool>(
          context: context,
          barrierDismissible: false,
          barrierColor: const Color(0x00000000),
          transitionDuration: Duration.zero,
          pageBuilder: (ctx, _, _) => RadioSheet(
            t(key),
            description,
            body: RBtn(
              text: onion ? t('monitorApply') : t('mobileOn'),
              block: true,
              onTap: () => Navigator.of(ctx).pop(true),
            ),
          ),
        );
        if (accepted != true || !mounted || core != api.core) return;
      }
      if (onion) {
        await core.changeSecurityProfile(
          SecurityProfile.maximum,
          useTor: true,
          onion: enable,
          bridges: prefs.torBridges,
          snowflake: prefs.torSnowflake,
          webTunnel: relay.webTunnel,
        );
        if (!mounted || core != api.core) return;
      }
      if (enable && !relay.enabled) {
        await enableSimplexRelay(context);
        if (!mounted || core != api.core || !relay.enabled) return;
      }
      if (!onion) {
        await relay.setTransports(
          nostr: key == 'nostrTransport' ? enable : null,
          bramble: key == 'brambleTransport' ? enable : null,
        );
      }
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
    final preview = widget.offlinePreview != null && !identical(s, api.state);
    final nostr = preview || (relay?.nostrEnabled ?? false);
    final bramble = preview || (relay?.brambleEnabled ?? false);
    final onion = s.settings.torOnion && s.settings.torSmp;
    String status(bool selected, int count, {bool paused = false}) {
      if (!selected) return t('transportOff');
      if (paused) return t('transportPause');
      if (!preview && relay?.enabled != true) return t('transportNeedsSimplex');
      if (relay?.offline == true) return t('net_offline');
      return count == 0
          ? t('automaticWaiting')
          : t('mobileCount', {'n': count});
    }

    ValueChanged<bool> change(String key) =>
        preview ? (_) {} : (v) => _changeTransport(key, v);
    Widget transport(
      String label,
      LucideData icon,
      String hint,
      bool active,
      ValueChanged<bool> change,
    ) {
      final running =
          active &&
          (preview ||
              (relay != null &&
                  relay.enabled &&
                  !relay.offline &&
                  !api.core.internet.radioOnly &&
                  switch (icon) {
                    LucideIcons.nostrRelays => !s.settings.maximum,
                    LucideIcons.bramblePeers =>
                      s.settings.maximum
                          ? onion && relay.torReady
                          : !s.settings.nearbyOff,
                    LucideIcons.torLayers => relay.onionAvailable,
                    _ => !relay.failed && !relay.reconnecting,
                  }));
      return _toggle(
        t(label),
        hint,
        active,
        change,
        leading: TransportIcon(icon, active: running),
      );
    }

    return RCard(
      children: [
        if (s.settings.maximum && !s.settings.torSmp)
          REntry(
            LucideIcons.lock,
            t('mobileFallback'),
            subtitle: RHint(t('monitorPaused')),
          )
        else if (relay != null)
          transport(
            'mobileFallback',
            LucideIcons.simplexChat,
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
          )
        else if (preview)
          transport(
            'mobileFallback',
            LucideIcons.simplexChat,
            t('mobileCount', {'n': widget.offlinePreview!}),
            true,
            (_) {},
          )
        else if (Platform.isAndroid && !s.devCrypto)
          _hintRow(t('netSettings')),
        if (relay != null || preview) ...[
          transport(
            'nostrTransport',
            LucideIcons.nostrRelays,
            status(
              nostr,
              widget.offlinePreview ?? relay!.nostrCount,
              paused: s.settings.maximum,
            ),
            nostr,
            change('nostrTransport'),
          ),
          transport(
            'brambleTransport',
            LucideIcons.bramblePeers,
            status(
              bramble,
              widget.offlinePreview ?? relay!.brambleCount,
              paused: s.settings.maximum && !onion,
            ),
            bramble,
            change('brambleTransport'),
          ),
          transport(
            'onionTransport',
            LucideIcons.torLayers,
            onion ? status(true, relay?.onionCount ?? 0) : t('onionOff'),
            onion,
            change('onionTransport'),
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
            onTap: _powerSaving ? null : () => _selectPower(m),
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

  Widget _privacyOption(
    RipploState s,
    String key,
    LucideData icon,
    bool value,
  ) => _toggle(
    t(key),
    t(
      s.settings.maximum && (key == 'directMesh' || key == 'relayOnly')
          ? (s.settings.torSmp ? 'torHint' : 'monitorPaused')
          : '${key}Hint',
    ),
    value,
    (on) async {
      if (const {'nearbyOff', 'directMesh', 'relayOnly'}.contains(key) &&
          (s.call != null || api.core.documents.busy)) {
        toast(t('privacyBusy'));
        return;
      }
      await _saveOption(key, on);
    },
    leading: RIconFrame(icon),
  );

  Future<void> _saveOption(String key, bool on) async {
    if (_state.settings.maximum &&
        const {
          'privateAlerts',
          'readReceipts',
          'autoAttachments',
          'expandedChat',
          'autoVideoPreview',
          'autoUpdate',
          'hidden',
          'relayOnly',
          'directMesh',
        }.contains(key)) {
      toast(t('monitorLocked'));
      return;
    }
    try {
      await api.saveSettings({key: on});
    } catch (error) {
      diagLog('setting write failed ${error.runtimeType}');
      if (mounted) toast(t('saveFailed'));
    }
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
      ],
    );
  }

  List<Widget> _chats(RipploState s) => [
    RCard(
      children: [
        _toggle(
          t('readReceipts'),
          t('readReceiptsHint'),
          s.settings.readReceipts,
          (on) => _saveOption('readReceipts', on),
          leading: const RIconFrame(LucideIcons.checkCheck),
        ),
      ],
    ),
    RCard(
      children: [
        RRow(
          children: [
            const RIconFrame(LucideIcons.lock),
            _twoLine(context, t('privatePhotos'), t('privatePhotosHint')),
          ],
        ),
        _privacyOption(
          s,
          'fullGallery',
          LucideIcons.picture,
          s.settings.fullGallery,
        ),
        _toggle(
          t('autoAttachments'),
          t('autoAttachmentsHint'),
          s.settings.autoAttachments,
          (on) => _saveOption('autoAttachments', on),
          leading: const RIconFrame(LucideIcons.download),
        ),
        _privacyOption(s, 'askVideo', LucideIcons.play, s.settings.askVideo),
        if (!s.settings.askVideo)
          _toggle(
            t('autoVideoPreview'),
            t('autoVideoHint'),
            s.settings.autoVideoPreview,
            (on) => _saveOption('autoVideoPreview', on),
            leading: const RIconFrame(LucideIcons.play),
          ),
      ],
    ),
  ];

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
                RIconFrame(LucideIcons.info),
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
            (on) => _saveOption('autoUpdate', on),
          ),
      ],
    );
  }

  Widget _toggle2(String label, bool value, ValueChanged<bool> on) => RRow(
    onTap: () => on(!value),
    children: [
      RIconFrame(LucideIcons.refreshCw),
      Expanded(child: _lbl(label)),
      RSwitch(value: value, onChanged: on, label: label),
    ],
  );

  Widget _about() {
    return RCard(
      children: [
        RRow(
          onTap: _aboutTap,
          children: [
            RIconFrame(LucideIcons.messageCircle),
            _twoLine(context, 'Messenger', t('tagline')),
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
              RChip(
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
            RChip(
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
              _sm(t('devLogCopy'), () => _copy(l.text)),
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

  _Panel? _panel;
  final _homeScroll = ScrollController();
  bool _powerChanged = false;
  bool _powerSaving = false;
  bool _autoSaving = false;
  int _radioRevision = 0;

  void _visit(_Panel? panel) {
    if (_panel == panel) return;
    FocusScope.of(context).unfocus();
    _devTimer?.cancel();
    _devTaps = 0;
    setState(() {
      _panel = panel;
      _draft = null;
      _draftCtl.clear();
    });
    if (panel == _Panel.developer) unawaited(_loadDev());
  }

  Future<void> _selectPower(PowerMode next) async {
    if (_powerSaving || next == _power) return;
    setState(() => _powerSaving = true);
    try {
      await _powerService.write(next);
      if (mounted) {
        setState(() {
          _powerChanged = true;
          _power = next;
        });
      }
    } catch (error) {
      diagLog('power setting failed ${error.runtimeType}');
      if (mounted) toast(t('saveFailed'));
    } finally {
      if (mounted) setState(() => _powerSaving = false);
    }
  }

  Future<void> _autoRadio(bool enabled) async {
    if (_autoSaving) return;
    setState(() => _autoSaving = true);
    try {
      await _mesh.loraAuto(enabled);
      if (mounted) await _readRadio();
    } catch (error) {
      diagLog('radio discovery setting failed ${error.runtimeType}');
      if (mounted) toast(t('saveFailed'));
    } finally {
      if (mounted) setState(() => _autoSaving = false);
    }
  }

  Future<void> _readRadio() async {
    final revision = ++_radioRevision;
    try {
      final status = await _mesh.loraStatus();
      if (mounted && revision == _radioRevision) setState(() => _lora = status);
    } catch (error) {
      diagLog('radio status failed ${error.runtimeType}');
      if (mounted && revision == _radioRevision) toast(t('radioHealth'));
    }
  }

  Widget _shortcut(_Panel panel, String hint) {
    final c = context.rc;
    final ink = SettingsStyle.tint(context, panel.icon);
    return Pressable(
      key: ValueKey('settings.${panel.name}'),
      radius: 18,
      onTap: () => _visit(panel),
      builder: (context, pressed) => AnimatedScale(
        duration: motion(context, kMotion),
        scale: pressed ? .97 : 1,
        child: AnimatedContainer(
          duration: motion(context, kMotion),
          curve: kMotionCurve,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.alphaBlend(
                  ink.withValues(alpha: pressed ? .2 : .1),
                  c.surface,
                ),
                c.surface,
              ],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: ink.withValues(alpha: pressed ? .55 : .18),
            ),
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  RIconFrame(panel.icon, color: ink),
                  const Spacer(),
                  Lucide(LucideIcons.chevronRight, size: 17, color: c.text2),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                t(panel.title),
                style: rs(
                  context,
                  RipploText.rowLabel,
                ).copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 3),
              Text(hint, style: rs(context, RipploText.rowHint, c.text2)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _personal() => LayoutBuilder(
    builder: (context, bounds) {
      if (bounds.maxWidth < MediaQuery.textScalerOf(context).scale(308)) {
        return RCard(
          children: [
            _menuItem(_Panel.privacy, t('setPrivacyHint'), first: true),
            _menuItem(_Panel.appearance, t('setLookHint')),
          ],
        );
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _shortcut(_Panel.privacy, t('setPrivacyHint'))),
            const SizedBox(width: 10),
            Expanded(child: _shortcut(_Panel.appearance, t('setLookHint'))),
          ],
        ),
      );
    },
  );

  Widget _account(RipploState s) {
    final c = context.rc;
    final p = s.profile;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.actionText.withValues(alpha: .21)),
        gradient: LinearGradient(
          colors: [
            Color.alphaBlend(c.action.withValues(alpha: .15), c.surface),
            c.surface,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Pressable(
              key: const ValueKey('settings.profile'),
              label: t('setProfile'),
              onTap: () => _visit(_Panel.profile),
              builder: (_, pressed) => ColoredBox(
                color: c.accent.withValues(alpha: pressed ? .12 : 0),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 4, 14),
                  child: Row(
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Avatar(name: p?.name, photo: p?.avatar, size: 56),
                          Positioned(
                            bottom: -2,
                            right: -2,
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: c.action,
                                border: Border.all(color: c.surface, width: 2),
                              ),
                              child: Lucide(
                                LucideIcons.pencil,
                                size: 12,
                                color: c.onAction,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p == null || p.name.isEmpty
                                  ? t('profile')
                                  : p.name,
                              style: rs(
                                context,
                                RipploText.titleMedium,
                              ).copyWith(fontWeight: FontWeight.w600),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              t('setEditHint'),
                              style: rs(context, RipploText.rowHint, c.text2),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 10),
            child: DecoratedBox(
              decoration: c.control(c.accentSoft, radius: kRadiusButton),
              child: RIconBtn(
                icon: LucideIcons.qrCode,
                label: t('myCode'),
                color: c.actionText,
                onTap: widget.onMyCode ?? () => ui.add = const AddRequest(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _menuItem(
    _Panel panel,
    String hint, {
    bool first = false,
    bool highlight = false,
  }) {
    final c = context.rc;
    return Pressable(
      key: ValueKey('settings.${panel.name}'),
      onTap: () => _visit(panel),
      builder: (_, pressed) => AnimatedContainer(
        duration: motion(context, const Duration(milliseconds: 130)),
        color: c.accent.withValues(alpha: pressed ? .1 : 0),
        padding: const EdgeInsets.symmetric(horizontal: kRowPadX),
        child: Row(
          children: [
            RIconFrame(panel.icon),
            const SizedBox(width: kRowGap),
            Expanded(
              child: Container(
                constraints: const BoxConstraints(minHeight: 62),
                decoration: first
                    ? null
                    : BoxDecoration(
                        border: Border(
                          top: BorderSide(color: c.divider, width: .6),
                        ),
                      ),
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t(panel.title),
                            style: rs(context, RipploText.rowLabel),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            hint,
                            style: rs(
                              context,
                              RipploText.rowHint,
                              highlight ? c.actionText : c.text2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (highlight)
                      Container(
                        width: 8,
                        height: 8,
                        margin: const EdgeInsetsDirectional.only(end: 5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.accent,
                        ),
                      ),
                    Lucide(
                      LucideIcons.chevronRight,
                      size: 18,
                      color: c.text2.withValues(alpha: .78),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _home(RipploState s) {
    final update = s.update.available && !s.fromPlay;
    return [
      RHdr(
        children: [
          Expanded(
            child: Text(
              t('settings'),
              style: rs(
                context,
                RipploText.h1,
              ).copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      _account(s),
      const SizedBox(height: 8),
      _personal(),
      SectionHead(t('setCommunication')),
      RCard(
        children: [
          _menuItem(_Panel.chats, t('setChatsHint'), first: true),
          _menuItem(_Panel.calls, t('relayOnly')),
          _menuItem(_Panel.alerts, t('alertMenuHint')),
        ],
      ),
      SectionHead(t('setConnection')),
      RCard(
        children: [
          _menuItem(_Panel.network, t('setNetworkHint'), first: true),
          if (_loraShown) _menuItem(_Panel.radio, t('setRadioHint')),
        ],
      ),
      SectionHead(t('setSystem')),
      RCard(
        children: [
          _menuItem(_Panel.backup, t('setBackupHint'), first: true),
          _menuItem(_Panel.atlas, t('atlasAreaHint')),
          if (_android && _mesh.isNative)
            _menuItem(_Panel.power, t(_power.titleKey)),
          _menuItem(
            _Panel.about,
            update ? t('setNew') : 'Messenger ${s.update.current}'.trim(),
            highlight: update,
          ),
          if (s.settings.dev) _menuItem(_Panel.developer, t('setDevHint')),
        ],
      ),
    ];
  }

  List<Widget> _detail(_Panel panel, RipploState s) => switch (panel) {
    _Panel.profile => [_profile(s)],
    _Panel.appearance => [_appearance()],
    _Panel.privacy => [
      if (identical(s, api.state)) SecurityProfiles(api.core),
      if (_mesh.isNative) ...[
        SectionHead(t('setDevice')),
        RCard(
          children: [
            _toggle(
              t('appLock'),
              t('appLockHint'),
              s.settings.appLock,
              (v) => widget.onSetAppLock?.call(v),
              leading: const AppIcon(size: kIconFrameSize),
            ),
            if (s.settings.appLock)
              _privacyOption(
                s,
                'lockNow',
                LucideIcons.lock,
                s.settings.lockNow,
              ),
          ],
        ),
      ],
      SectionHead(t('setDetails')),
      _security(s),
    ],
    _Panel.alerts => [
      RCard(
        children: [
          _privacyOption(
            s,
            'privateAlerts',
            LucideIcons.bell,
            s.settings.privateAlerts,
          ),
          if (_android && _mesh.isNative) ...[
            _toggle('Buzz', t('buzzHint'), s.settings.buzzAlerts, (on) async {
              if (s.settings.maximum) {
                toast(t('monitorLocked'));
                return;
              }
              await _saveOption('buzzAlerts', on);
            }, leading: const RIconFrame(LucideIcons.bell)),
          ],
        ],
      ),
    ],
    _Panel.calls => [
      RCard(
        children: [
          _privacyOption(
            s,
            'relayOnly',
            LucideIcons.phone,
            s.settings.relayOnly,
          ),
        ],
      ),
    ],
    _Panel.chats => _chats(s),
    _Panel.network => [
      _network(s),
      SectionHead(t('setLocal')),
      RCard(
        children: [
          _privacyOption(
            s,
            'nearbyOff',
            LucideIcons.wifi,
            s.settings.nearbyOff,
          ),
          if (!s.settings.nearbyOff)
            _privacyOption(
              s,
              'directMesh',
              LucideIcons.radioTower,
              s.settings.directMesh,
            ),
        ],
      ),
    ],
    _Panel.radio => [_loraCard()],
    _Panel.power => [_powerCard()],
    _Panel.atlas => [const AtlasSettings()],
    _Panel.backup => [
      BackupCard(
        mesh: widget.mesh,
        backupMeta: widget.backupMeta,
        onRestored: widget.onRestored,
        showTitle: false,
      ),
    ],
    _Panel.about => [
      SectionHead(t('updates')),
      _updates(s),
      SectionHead(t('about')),
      _about(),
    ],
    _Panel.developer => [if (s.settings.dev) _developer(s)],
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_state, locale, widget.theme, ui]),
    builder: (context, _) {
      final panel = _panel;
      final home = panel == null;
      // The app guard can dismiss the sheet before our callback is invoked.
      final covered = ui.hasSheet;
      final page = RPage(
        key: PageStorageKey(panel?.name ?? 'settings-home'),
        controller: home ? widget.controller ?? _homeScroll : null,
        keepClearOfBars: true,
        fadeEdges: false,
        fixedHeader: panel == null
            ? null
            : Row(
                children: [
                  RIconBtn(
                    key: const ValueKey('settings.back'),
                    icon: LucideIcons.chevronLeft,
                    label: t('back'),
                    onTap: () => _visit(null),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      t(panel.title),
                      style: rs(
                        context,
                        RipploText.titleLarge,
                      ).copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
        children: panel == null ? _home(_state) : _detail(panel, _state),
      );
      return PopScope(
        canPop: home,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !home && !covered && !ui.hasSheet) _visit(null);
        },
        child: SettingsStyle(
          child: GestureDetector(
            onHorizontalDragEnd: home
                ? null
                : (d) {
                    if (!ui.hasSheet && (d.primaryVelocity ?? 0) > 400) {
                      _visit(null);
                    }
                  },
            child: TweenAnimationBuilder<double>(
              key: ValueKey(panel),
              duration: motion(context, const Duration(milliseconds: 190)),
              curve: Curves.easeOutCubic,
              tween: Tween(begin: 0, end: 1),
              child: panel == _Panel.appearance
                  ? SceneViewport(child: page)
                  : page,
              builder: (_, v, child) => Transform.translate(
                offset: Offset((home ? -10 : 14) * (1 - v), 0),
                child: Opacity(opacity: .65 + .35 * v, child: child),
              ),
            ),
          ),
        ),
      );
    },
  );
}

String _radioLink(String? link) =>
    link == 'usb' ? 'USB' : t(link == 'tcp' ? 'loraWifi' : 'loraBluetooth');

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
        decoration: c.field(),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _specNames[value]!,
                style: rs(context, RipploText.body),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            RotatedBox(
              quarterTurns: 1,
              child: Lucide(LucideIcons.chevronRight, size: 20, color: c.text2),
            ),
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
