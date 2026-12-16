import 'package:material_ui/material_ui.dart';
import '../../mesh/meshtastic.dart';
import '../../mesh/native_mesh_bridge.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import 'radio_layout.dart';

class RadioChannels extends StatefulWidget {
  const RadioChannels(this.mesh, {super.key});
  final Mesh mesh;

  @override
  State<RadioChannels> createState() => _ChannelState();
}

class _ChannelState extends State<RadioChannels> {
  final name = TextEditingController();
  RadioSnapshot? radio;
  MeshChannel? selected;
  bool stop = false, review = false, busy = false;
  String result = '';

  @override
  void initState() {
    super.initState();
    refresh();
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    if (busy) return;
    setState(() {
      busy = true;
      selected = null;
      result = '';
    });
    RadioSnapshot? next;
    try {
      final info = await widget.mesh.loraInfo();
      if (info.state == 'connected') next = info.radio;
    } catch (_) {
      next = null;
    }
    if (!mounted) return;
    setState(() {
      radio = next;
      busy = false;
    });
  }

  void select(MeshChannel? c) {
    if (busy) return;
    setState(() {
      selected = c;
      name.text = c?.name ?? '';
      review = stop = false;
    });
  }

  Future<void> save(RadioSnapshot r, MeshChannel c) async {
    if (busy || !review) return;
    setState(() => busy = true);
    var status = 'unverified';
    try {
      status = await (widget.mesh as ChannelRadio).editChannel(
        r.session,
        c.index,
        name.text.trim(),
        stop,
      );
    } catch (_) {
      // Loss of the bridge after writing is not proof of failure.
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      selected = null;
      result = switch (status) {
        'verified' => 'channelOK',
        'unchanged' => 'channelFail',
        _ => 'channelUnknown',
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = radio;
    final c = selected;
    if (busy) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const RSpin(child: Lucide(LucideIcons.refreshCw)),
          if (c != null) RSheetText(t('channelProgress')),
        ],
      );
    }
    if (result.isNotEmpty || r == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RSheetText(t(result.isEmpty ? 'loraOff' : result)),
          const SizedBox(height: 12),
          RBtn(text: t('refresh'), kind: RBtnKind.ghost, onTap: refresh),
        ],
      );
    }
    final station = r.nodes[r.self]?.label ?? radioId(r.self);
    final canEdit = r.canEdit && r.enabled && widget.mesh is ChannelRadio;
    if (c == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          RCard(
            children: [
              RadioEntry(
                LucideIcons.radioTower,
                station,
                trailing: RIconBtn(
                  icon: LucideIcons.refreshCw,
                  label: t('refresh'),
                  onTap: refresh,
                ),
              ),
              for (final entry in r.channels) item(entry, canEdit),
            ],
          ),
          if (!canEdit || r.channels.isEmpty) const SizedBox(height: 12),
          if (!canEdit) RSheetText(t('channelRead')),
          if (r.channels.isEmpty) RSheetText(t('radioNoChannel')),
        ],
      );
    }
    final next = name.text.trim();
    final count = radioBytes(next);
    final valid =
        count > 0 &&
        count <= 11 &&
        RegExp(r'^[\p{L}\p{Nd} _-]+$', unicode: true).hasMatch(next);
    final used =
        next.toLowerCase() == 'admin' ||
        r.channels.any(
          (other) =>
              other.index != c.index &&
              other.name.toLowerCase() == next.toLowerCase(),
        );
    final changed = next != c.name;
    final allowed = canEdit && valid && !used && (changed || stop);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        RCard(
          children: [
            RadioEntry(
              LucideIcons.radioTower,
              station,
              subtitle: RHint(t(review ? 'channelReview' : 'radioSelf')),
            ),
            RadioEntry(
              LucideIcons.channelSliders,
              c.label,
              subtitle: RHint(t('channelSecondary')),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (review) ...[
          if (changed)
            Text(
              '${t("channelName")} · $next',
              style: rs(context, RipploText.body),
            ),
          if (c.uplink) RSheetText(t(stop ? 'channelStop' : 'channelKeep')),
          const SizedBox(height: 10),
          Text(
            t(changed ? 'channelRisk' : 'channelClear'),
            style: rs(context, RipploText.body, context.rc.warn),
          ),
        ] else ...[
          RField(
            controller: name,
            label: t('channelName'),
            hint: t('channelName'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 6),
          Text(
            '$count / 11 B · ${t(used ? "channelReserved" : "channelRule")}',
            style: rs(
              context,
              RipploText.sub,
              valid && !used ? context.rc.text2 : context.rc.danger,
            ),
          ),
          if (c.uplink) ...[
            const SizedBox(height: 12),
            RCard(
              children: [
                RadioEntry(
                  LucideIcons.cloudOff,
                  t('channelStop'),
                  trailing: RSwitch(
                    label: t('channelStop'),
                    value: stop,
                    onChanged: (v) => setState(() => stop = v),
                  ),
                ),
              ],
            ),
          ],
        ],
        const SizedBox(height: 14),
        RSheetActions(
          children: [
            RBtn(
              text: t(review ? 'back' : 'cancel'),
              block: true,
              kind: RBtnKind.ghost,
              onTap: () {
                if (review) {
                  setState(() => review = false);
                } else {
                  select(null);
                }
              },
            ),
            RBtn(
              text: t(review ? 'save' : 'continue'),
              block: true,
              onTap: !allowed
                  ? null
                  : () {
                      if (review) {
                        save(r, c);
                      } else {
                        FocusScope.of(context).unfocus();
                        setState(() => review = true);
                      }
                    },
            ),
          ],
        ),
      ],
    );
  }

  Widget item(MeshChannel c, bool canEdit) {
    final editable =
        canEdit && !c.primary && c.index > 0 && c.name.toLowerCase() != 'admin';
    return RadioEntry(
      c.primary ? LucideIcons.waves : LucideIcons.channelSliders,
      c.label,
      opens: editable,
      onTap: editable ? () => select(c) : null,
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RHint(t(c.primary ? 'channelPrimary' : 'channelSecondary')),
          if (c.uplink) RHint(t('radioUplink'), color: context.rc.warn),
        ],
      ),
    );
  }
}
