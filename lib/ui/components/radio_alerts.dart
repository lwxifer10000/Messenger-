import 'package:material_ui/material_ui.dart';
import '../../mesh/meshtastic.dart';
import '../../mesh/native_mesh_bridge.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import 'radio_layout.dart';
import 'radio_chat.dart';
import 'radio_history.dart';

/// The badge uses small status events only, without polling the encrypted archive.
class RadioShortcut extends StatefulWidget {
  const RadioShortcut(this.mesh, this.open, {super.key});
  final Mesh mesh;
  final VoidCallback open;
  @override
  State<RadioShortcut> createState() => _Shortcut();
}

class _Shortcut extends State<RadioShortcut> {
  late final Unsub off;
  late final AppLifecycleListener life;
  int revision = 0;
  bool visible = false;
  int unread = 0;
  @override
  void initState() {
    super.initState();
    off = widget.mesh.on('lora', (event) {
      revision++;
      update(LoraStatus.fromJson(event));
    });
    life = AppLifecycleListener(onResume: refresh);
    refresh();
  }

  Future<void> refresh() async {
    final before = ++revision;
    try {
      final status = await widget.mesh.loraStatus();
      if (mounted && before == revision) update(status);
    } catch (_) {
      if (mounted && before == revision) update(LoraStatus.off);
    }
  }

  void update(LoraStatus status) {
    final show = status.selected && status.state == 'connected' && status.own;
    if (!mounted || visible == show && unread == status.unread) return;
    setState(() {
      visible = show;
      unread = status.unread;
    });
  }

  @override
  void dispose() {
    off();
    life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !visible
      ? const SizedBox.shrink()
      : RCard(
          children: [
            REntry(
              LucideIcons.messageCircle,
              t('radioChat'),
              onTap: widget.open,
              opens: true,
              trailing: unread > 0
                  ? RChip('$unread', kind: RChipKind.ok)
                  : null,
            ),
          ],
        );
}

/// The notification does not contain sender details or a chat address.
class RadioArrivalView extends StatelessWidget {
  const RadioArrivalView(this.mesh, this.back, {super.key});
  final Mesh mesh;
  final VoidCallback back;

  @override
  Widget build(BuildContext context) => RPage(
    children: [
      RHdr(
        children: [
          RIconBtn(
            icon: LucideIcons.chevronLeft,
            label: t('back'),
            onTap: back,
          ),
          RHdrTitle(t('radioChat')),
        ],
      ),
      RSheetText(t('radioPrivacy')),
      if (mesh case final RadioTools tools)
        RCard(
          children: [
            REntry(
              LucideIcons.historyClock,
              t('raArchive'),
              opens: true,
              onTap: () => showGeneralDialog<void>(
                context: context,
                transitionDuration: Duration.zero,
                pageBuilder: (_, _, _) => RadioSheet(
                  t('archiveTitle'),
                  t('archiveInfo'),
                  body: RadioHistoryView(tools),
                ),
              ),
            ),
          ],
        ),
      RadioChat(mesh),
    ],
  );
}

String _time(int value) =>
    '${(value ~/ 60).toString().padLeft(2, '0')}:${(value % 60).toString().padLeft(2, '0')}';

int? alertMinute(String input) {
  final match = RegExp(r'^([0-9]{1,2}):?([0-9]{2})$').firstMatch(input.trim());
  if (match == null) return null;
  final hour = int.parse(match[1]!), minute = int.parse(match[2]!);
  return hour < 24 && minute < 60 ? hour * 60 + minute : null;
}

class RadioAlertSettings extends StatefulWidget {
  const RadioAlertSettings(this.station, {super.key});
  final AlertRadio station;
  @override
  State<RadioAlertSettings> createState() => _Settings();
}

class _Settings extends State<RadioAlertSettings> {
  final start = TextEditingController(), end = TextEditingController();
  bool loading = true,
      saving = false,
      enabled = false,
      channels = false,
      photos = true,
      quiet = false,
      allowed = true;
  String status = '';
  late final AppLifecycleListener life;

  @override
  void initState() {
    super.initState();
    life = AppLifecycleListener(onResume: refreshPermission);
    load();
  }

  @override
  void dispose() {
    life.dispose();
    start.dispose();
    end.dispose();
    super.dispose();
  }

  Future<void> refreshPermission() async {
    if (loading || saving) return;
    try {
      final config = await widget.station.radioAlerts();
      if (mounted) setState(() => allowed = config['enabled'] == true);
    } catch (_) {
      if (mounted) setState(() => status = 'archiveError');
    }
  }

  Future<void> load() async {
    try {
      final config = await widget.station.radioAlerts();
      if (!mounted) return;
      setState(() {
        enabled = config['mode'] != 'off';
        channels = config['mode'] == 'all';
        photos = config['photos'] == true;
        allowed = config['enabled'] == true;
        quiet = config['quiet'] == true;
        start.text = _time(config['start'] as int);
        end.text = _time(config['end'] as int);
        loading = false;
        status = '';
      });
    } catch (_) {
      if (mounted) setState(() => status = 'archiveError');
    }
  }

  Future<void> save() async {
    if (saving || loading) return;
    var a = alertMinute(start.text), b = alertMinute(end.text);
    if (a == null || b == null || a == b) {
      if (enabled && quiet) {
        setState(() => status = 'raTimeError');
        return;
      }
      a = 1320;
      b = 420;
    }
    setState(() {
      saving = true;
      status = '';
    });
    try {
      final result = await widget.station.radioAlerts({
        'mode': !enabled
            ? 'off'
            : channels
            ? 'all'
            : 'direct',
        'photos': photos,
        'quiet': quiet,
        'start': a,
        'end': b,
      });
      if (!mounted) return;
      start.text = _time(a);
      end.text = _time(b);
      allowed = result['enabled'] == true;
      status = 'raSaved';
    } catch (_) {
      status = 'saveFailed';
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget toggle(
    LucideData icon,
    String label,
    bool value,
    ValueChanged<bool> change,
  ) => REntry(
    icon,
    t(label),
    trailing: RSwitch(
      value: value,
      label: t(label),
      onChanged: saving
          ? null
          : (v) => setState(() {
              status = '';
              change(v);
            }),
    ),
  );

  Widget field(String label, TextEditingController controller) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RLabel(t(label)),
        const SizedBox(height: 6),
        RField(
          controller: controller,
          enabled: !saving,
          label: t(label),
          hint: '00:00',
          maxLength: 5,
          keyboardType: TextInputType.datetime,
          onChanged: (_) => setState(() => status = ''),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (loading) {
      if (status.isNotEmpty) {
        return Column(
          children: [
            RSheetText(t(status)),
            const SizedBox(height: 12),
            RBtn(text: t('refresh'), onTap: load),
          ],
        );
      }
      return const Center(child: RSpin(child: Lucide(LucideIcons.refreshCw)));
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RCard(
          children: [
            toggle(LucideIcons.bell, 'raEnabled', enabled, (v) => enabled = v),
            if (enabled) ...[
              toggle(
                LucideIcons.channelSliders,
                'raChannels',
                channels,
                (v) => channels = v,
              ),
              toggle(
                LucideIcons.picture,
                'raPhotos',
                photos,
                (v) => photos = v,
              ),
              toggle(LucideIcons.quietMoon, 'raQuiet', quiet, (v) => quiet = v),
            ],
          ],
        ),
        if (enabled && quiet) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              field('raStart', start),
              const SizedBox(width: 16),
              field('raEnd', end),
            ],
          ),
          const SizedBox(height: 6),
          RSheetText(t('raLocal')),
        ],
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Lucide(LucideIcons.shieldCheck, size: 19, color: context.rc.ok),
              const SizedBox(width: 9),
              Expanded(child: RHint(t('raPrivate'))),
            ],
          ),
        ),
        if (enabled && !allowed)
          Text(
            t('raBlocked'),
            style: rs(context, RipploText.body, context.rc.warn),
          ),
        if (status.isNotEmpty)
          Text(
            t(status),
            style: rs(
              context,
              RipploText.body,
              status == 'raSaved' ? context.rc.accent : context.rc.danger,
            ),
          ),
        if (enabled) ...[
          const SizedBox(height: 12),
          RCard(
            children: [
              REntry(
                LucideIcons.settings,
                t('raSettings'),
                trailing: Lucide(
                  LucideIcons.externalLink,
                  size: 18,
                  color: context.rc.text2,
                ),
                onTap: saving
                    ? null
                    : () async {
                        try {
                          await widget.station.radioNotificationSettings();
                        } catch (_) {
                          if (mounted) setState(() => status = 'raBlocked');
                        }
                      },
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        RBtn(
          icon: LucideIcons.check,
          text: t('save'),
          onTap: saving ? null : save,
        ),
      ],
    );
  }
}
