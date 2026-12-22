import 'package:material_ui/material_ui.dart';
import '../../core/app_state.dart';
import '../../core/messenger_core.dart' show Core, maxText;
import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart' show toast;

Color? rankColor(String role, bool light) => switch (role) {
  'admin' => light ? const Color(0xffbb2032) : const Color(0xffff6775),
  'moderator' => light ? const Color(0xff087644) : const Color(0xff44dc98),
  'visitor' => const Color(0xff90949c),
  _ => null,
};

String restrictionTime(int until) {
  final seconds = ((until - DateTime.now().millisecondsSinceEpoch) / 1000)
      .ceil()
      .clamp(0, 2592000);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${seconds ~/ 3600}:${two(seconds ~/ 60 % 60)}:${two(seconds % 60)}';
}

Future<void> groupDialog(
  BuildContext context,
  Core core,
  Chat g,
  String target,
  String name, {
  Msg? msg,
  String? action,
}) async {
  final self = core.me.id;
  final admin = g['owner'] == self;
  final revision = g.revision;
  var role = g.baseRole(target);
  var minutes = 5;
  var value = msg?.text ?? '';
  var busy = false;
  String? error;
  await showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: ctx.rc.bg,
      child: StatefulBuilder(
        builder: (ctx, update) {
          Future<void> run(String op, [Object? v]) async {
            if (busy) return;
            update(() => busy = true);
            try {
              if (g.revision != revision || core.chatOf(g.id) != g) {
                throw StateError('changed');
              }
              await core.moderate(
                g.id,
                op,
                target,
                value: v,
                message: msg?.id.split('.').last,
              );
              if (ctx.mounted) Navigator.pop(ctx);
              if (!admin) toast(t('modRequested'));
            } catch (_) {
              if (ctx.mounted) {
                update(() {
                  busy = false;
                  error = t('modFailed');
                });
              }
            }
          }

          Widget button(
            String label,
            VoidCallback tap, {
            bool danger = false,
          }) => Padding(
            padding: const EdgeInsets.only(top: 10),
            child: RBtn(
              text: t(label),
              block: true,
              kind: danger ? RBtnKind.danger : RBtnKind.primary,
              onTap: busy ? null : tap,
            ),
          );
          return SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RActionHeader(name, () => Navigator.pop(ctx), t('close')),
                if (action == 'edit') ...[
                  _EditField(initial: value, onChanged: (v) => value = v),
                  button('modEdit', () => run('edit', value.trim())),
                ] else if (action == 'hide') ...[
                  RHint(t('modConfirm')),
                  button('modHide', () => run('hide'), danger: true),
                ] else if (action == 'posting') ...[
                  for (final mode in ['all', 'staff', 'admin'])
                    RRow(
                      onTap: () => run('posting', mode),
                      children: [
                        Expanded(child: RLabel(t('post_$mode'))),
                        if (g.posting == mode) const Lucide(LucideIcons.check),
                      ],
                    ),
                ] else if (action == 'log') ...[
                  ListenableBuilder(
                    listenable: core.state,
                    builder: (ctx, child) {
                      if (!identical(core.chatOf(g.id), g) ||
                          !['admin', 'moderator'].contains(g.role(self))) {
                        return RHint(t('modFailed'));
                      }
                      String who(String id) => id == self
                          ? core.me.name
                          : core.contactOf(id)?.name ?? t('groupMember');
                      return Column(
                        children: [
                          for (final e in (g['modLog'] as List? ?? const []))
                            RSheetText(
                              '${t("log_${e["op"]}")} · ${who(e["actor"])} → ${who(e["target"])}\n${DateTime.fromMillisecondsSinceEpoch(e["at"]).toLocal().toString().split(".").first}',
                            ),
                        ],
                      );
                    },
                  ),
                ] else ...[
                  if (admin) ...[
                    for (final r in ['member', 'moderator', 'visitor'])
                      RRow(
                        onTap: () => update(() => role = r),
                        children: [
                          Expanded(child: RLabel(t('role_$r'))),
                          if (role == r) const Lucide(LucideIcons.check),
                        ],
                      ),
                    if (role != g.baseRole(target))
                      button('modRole', () => run('role', role)),
                  ],
                  if (g.mutedUntil(target) >
                      DateTime.now().millisecondsSinceEpoch) ...[
                    RHint(
                      '${t("modExpires")} ${restrictionTime(g.mutedUntil(target))}',
                    ),
                    if (admin) button('modLift', () => run('mute', 0)),
                  ],
                  RSection(t('modMute')),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final m in muteMinutes)
                        RBtn(
                          sm: true,
                          text: t('mute_$m'),
                          kind: minutes == m
                              ? RBtnKind.primary
                              : RBtnKind.ghost,
                          onTap: () => update(() => minutes = m),
                        ),
                    ],
                  ),
                  button('modApply', () => run('mute', minutes)),
                ],
                if (!admin && action != 'log') RHint(t('modReview')),
                if (error != null) RHint(error!),
              ],
            ),
          );
        },
      ),
    ),
  );
}

class _EditField extends StatefulWidget {
  const _EditField({required this.initial, required this.onChanged});
  final String initial;
  final ValueChanged<String> onChanged;
  @override
  State<_EditField> createState() => _EditFieldState();
}

class _EditFieldState extends State<_EditField> {
  late final editor = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    editor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RField(
    hint: t('modEdit'),
    maxLength: maxText,
    maxLines: 5,
    controller: editor,
    onChanged: widget.onChanged,
  );
}
