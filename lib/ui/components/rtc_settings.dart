import 'package:material_ui/material_ui.dart';

import '../../simplex/rtc.dart';
import '../../core/messenger_core.dart' show SimplexCalls;
import '../ui_request_state.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

Future<void> showRtcSettings(
  BuildContext context,
  SimplexCalls rtc,
  String id,
) async {
  final hidden = ui.hideTabs;
  ui.hideTabs = true;
  try {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: const Color(0x00000000),
      transitionDuration: Duration.zero,
      pageBuilder: (context, _, _) => RtcSettings(
        requireRelay: rtc.requireRelay,
        initial: rtc.options(id),
        networkRevision: () => rtc.networkRevision,
        remember: (revision) => rtc.rememberRelay(id, revision),
        apply: (options) => rtc.configure(id, options),
      ),
    );
  } finally {
    ui.hideTabs = hidden;
  }
}

class RtcSettings extends StatefulWidget {
  const RtcSettings({
    super.key,
    required this.initial,
    required this.apply,
    this.networkRevision,
    this.remember,
    this.requireRelay = false,
  });
  final int Function()? networkRevision;
  final ValueChanged<int>? remember;
  final bool requireRelay;
  final RtcOptions? initial;
  final Future<void> Function(RtcOptions?) apply;

  @override
  State<RtcSettings> createState() => _RtcSettingsState();
}

class _RtcSettingsState extends State<RtcSettings> {
  late final host = TextEditingController(text: widget.initial?.address);
  late final user = TextEditingController(text: widget.initial?.user);
  late final password = TextEditingController(text: widget.initial?.password);
  late bool wifiHandover =
      widget.initial?.wifiHandover ?? RtcOptions.defaultWifiHandover;
  bool busy = false;
  String? error;
  bool checking = false;
  bool? verified;
  int? checkedOn;
  Stopwatch? checkedAt;
  @override
  void initState() {
    super.initState();
    for (final field in [host, user, password]) {
      field.addListener(edited);
    }
  }

  void edited() {
    if (mounted && (verified != null || error != null)) {
      setState(() {
        verified = null;
        error = null;
      });
    }
  }

  RtcOptions relayOptions() {
    if (widget.requireRelay && !host.text.trim().startsWith('turns:')) {
      throw const FormatException('TURN');
    }
    return RtcOptions.turn(
      host.text.trim(),
      user.text.trim(),
      password.text,
      wifiHandover: wifiHandover,
    );
  }

  Future<void> checkRelay() async {
    if (busy) return;
    final input = [host.text, user.text, password.text];
    setState(() {
      busy = checking = true;
      verified = null;
      error = null;
    });
    try {
      checkedOn = widget.networkRevision?.call();
      checkedAt = Stopwatch()..start();
      final ok = await AndroidRtcLink.checkRelay(relayOptions());
      if (mounted &&
          input[0] == host.text &&
          input[1] == user.text &&
          input[2] == password.text) {
        setState(() => verified = ok);
      }
    } on FormatException {
      if (mounted) setState(() => error = 'rtcInvalid');
    } finally {
      if (mounted) {
        setState(() {
          busy = checking = false;
        });
      }
    }
  }

  @override
  void dispose() {
    host.dispose();
    user.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> save({bool disable = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final settings = disable ? null : relayOptions();
      await widget.apply(settings);
      if (settings != null &&
          verified == true &&
          checkedOn != null &&
          checkedAt!.elapsed < const Duration(seconds: 30)) {
        widget.remember?.call(checkedOn!);
      }
      if (mounted) Navigator.of(context).pop();
    } on FormatException {
      if (mounted) setState(() => error = 'rtcInvalid');
    } catch (_) {
      if (mounted) setState(() => error = 'mobileError');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  bool confirmStop = false;

  void close() {
    if (!busy) Navigator.of(context).pop();
  }

  Widget option(
    LucideData icon,
    String name,
    bool value,
    ValueChanged<bool> change, {
    String? hint,
    List<Widget> children = const [],
  }) => RCard(
    children: [
      REntry(
        icon,
        t(name),
        trailing: RSwitch(
          label: t(name),
          value: value,
          onChanged: busy ? null : change,
        ),
      ),
      if (hint != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: RHint(t(hint)),
        ),
      ...children,
    ],
  );

  @override
  Widget build(BuildContext context) {
    final c = context.rc;
    void cancelStop() => setState(() {
      confirmStop = false;
      error = null;
    });
    if (confirmStop) {
      return RSheet(
        label: t('rtcForgetConfirm'),
        onDismiss: cancelStop,
        children: [
          RActionHeader(
            t('rtcForgetConfirm'),
            cancelStop,
            t('cancel'),
            leading: RIconFrame(LucideIcons.phoneOff, color: c.danger),
          ),
          RSheetText(t('rtcForgetHint')),
          if (error != null) RHint(t(error!), color: c.warn),
          RBtn(
            text: t('rtcForgetConfirm'),
            kind: RBtnKind.danger,
            block: true,
            onTap: busy ? null : () => save(disable: true),
          ),
          RBtn(
            text: t('cancel'),
            kind: RBtnKind.ghost,
            block: true,
            onTap: busy ? null : cancelStop,
          ),
        ],
      );
    }

    return RSheet(
      label: t('rtcTitle'),
      onDismiss: close,
      children: [
        RActionHeader(
          t('rtcTitle'),
          close,
          t('close'),
          leading: RIconFrame(LucideIcons.phone),
        ),
        RHint(t(widget.requireRelay ? 'relayOnlyHint' : 'rtcIntro')),
        const SizedBox(height: 14),
        RHint(t('rtcRelayHint')),
        RCard(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: gapped(
                  [
                    RHint(t('rtcPrivacyHint')),
                    RField(
                      controller: host,
                      enabled: !busy,
                      hint: 'turns:turn.example.org:5349',
                      keyboardType: TextInputType.url,
                      maxLength: 261,
                    ),
                    RField(
                      controller: user,
                      enabled: !busy,
                      hint: t('rtcUser'),
                      maxLength: 256,
                    ),
                    RField(
                      controller: password,
                      enabled: !busy,
                      hint: t('rtcPassword'),
                      obscure: true,
                      maxLength: 512,
                    ),
                    RBtn(
                      text: t(checking ? 'rtcChecking' : 'rtcCheck'),
                      icon: LucideIcons.pulse,
                      kind: RBtnKind.ghost,
                      block: true,
                      onTap: busy ? null : checkRelay,
                    ),
                    if (verified != null)
                      RHint(
                        t(verified! ? 'rtcVerified' : 'rtcUnverified'),
                        color: verified! ? c.ok : c.warn,
                      ),
                  ],
                  10,
                  vertical: true,
                ),
              ),
            ),
          ],
        ),
        option(
          LucideIcons.radioTower,
          'rtcWifiHandover',
          wifiHandover,
          (v) => setState(() => wifiHandover = v),
          hint: 'rtcWifiHint',
        ),
        if (error != null) RHint(t(error!), color: c.warn),
        RBtn(
          text: t(widget.initial == null ? 'mobileOn' : 'save'),
          icon: LucideIcons.check,
          block: true,
          onTap: busy ? null : () => save(),
        ),
        if (widget.initial != null)
          REntry(
            LucideIcons.phoneOff,
            t('rtcStop'),
            color: c.danger,
            onTap: busy
                ? null
                : () => setState(() {
                    confirmStop = true;
                    error = null;
                  }),
          ),
      ],
    );
  }
}
