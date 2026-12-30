import 'package:material_ui/material_ui.dart';
import '../../core/app_state.dart';
import '../../core/messenger_core.dart' show Core, maxText, maxGroup;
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
  final storage = core.dbOrNull;
  final originalRole = g.role(self);
  final targetKey = core.contactOf(target)?.ik;
  final revision = g.revision;
  final ticket = g.handoff?['ticket'];
  final phase = g.handoff?['phase'];
  var role = g.baseRole(target);
  var minutes = 5;
  var value = msg?.text ?? '';
  var busy = false;
  String? confirm;
  String? selected;
  final candidates = [
    for (final id in core.state.contacts.keys)
      if (action == 'invite' &&
          g.members?.contains(id) == false &&
          id != self &&
          !core.state.hidesChat(id) &&
          !g.banned(id))
        if (core.contactOf(id) case final c?
            when c.request == null && !c.conflict && c.card != null)
          c,
  ]..sort((a, b) => a.name.compareTo(b.name));

  final keys = {for (final c in candidates) c.id: c.ik};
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
              if (core.state.lockedCall || !identical(storage, core.dbOrNull) ||
                  g.revision != revision || !identical(core.chatOf(g.id), g) ||
                  g.excluded || g.role(self) != originalRole ||
                  core.contactOf(target)?.ik != targetKey ||
                  (op == 'add' && (selected == null ||
                      core.state.hidesChat(selected!) || !keys.containsKey(selected) ||
                      core.contactOf(selected!)?.ik != keys[selected] ||
                      core.contactOf(selected!)?.conflict != false))) {
                throw StateError('changed');
              }
              await core.moderate(
                g.id,
                op,
                selected ?? target,
                value: v,
                message: msg?.id.split('.').last,
              );
              if (ctx.mounted) Navigator.pop(ctx);
              if (!admin && action != 'authority') toast(t('modRequested'));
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
                if (confirm != null) ...[
                  RSheetText(
                    t('confirm_$confirm', {
                      'name': selected == null
                          ? name
                          : core.contactOf(selected!)?.name ?? selected!,
                    }),
                  ),
                  button(
                    'log_$confirm',
                    () => run(confirm!),
                    danger:
                        confirm == 'transfer' ||
                        confirm == 'ban' ||
                        confirm == 'remove',
                  ),
                  RBtn(
                    text: t('cancel'),
                    kind: RBtnKind.ghost,
                    onTap: busy
                        ? null
                        : () => update(() {
                            confirm = null;
                            selected = null;
                          }),
                  ),
                ] else if (action == 'authority') ...[
                  if (g.recoveringAuthority) ...[
                    RSheetText(t('recoverHint')),
                    button('checkOwner', () => run('checkOwner')),
                  ] else if (phase == 'invited') ...[
                    RSheetText(t('offerHint', {'name': name})),
                    button('acceptOwner', () => run('acceptOwner', ticket)),
                    button(
                      'rejectOwner',
                      () => run('rejectOwner', ticket),
                      danger: true,
                    ),
                  ] else ...[
                    RSheetText(t('transferWait')),
                    if (phase == 'offer' || phase == 'prepare')
                      button(
                        'cancelOwner',
                        () => run('cancelOwner', ticket),
                        danger: true,
                      ),
                  ],
                ] else if (action == 'invite') ...[
                  if ((g.members?.length ?? maxGroup) >= maxGroup - 1)
                    RHint(t('groupFullUltra'))
                  else if (candidates.isEmpty)
                    RHint(t('noEligibleUltra'))
                  else ...[
                    RHint(t('memberPrivacy')),
                    for (final c in candidates)
                      RRow(
                        onTap: () => update(() {
                          selected = c.id;
                          confirm = 'add';
                        }),
                        children: [
                          Expanded(child: RLabel(c.name)),
                          const Lucide(LucideIcons.plus),
                        ],
                      ),
                  ],
                ] else if (action == 'bans') ...[
                  for (final id in g['bans'] as List)
                    RRow(
                      onTap: () => update(() {
                        selected = id;
                        confirm = 'unban';
                      }),
                      children: [
                        Expanded(child: RLabel(core.contactOf(id)?.name ?? id)),
                        RHint(t('log_unban')),
                      ],
                    ),
                ] else if (action == 'edit') ...[
                  _EditField(initial: value, onChanged: (v) => value = v),
                  button('modEdit', () => run('edit', value.trim())),
                ] else if (action == 'hide') ...[
                  RHint(t('modConfirm')),
                  button('modHide', () => run('hide'), danger: true),
                ] else if (action == 'posting') ...[
                  RRow(
                    children: [
                      Expanded(child: RLabel(t('staffInvite'))),
                      RSwitch(
                        value: g['staffInvite'] == true,
                        label: t('staffInvite'),
                        onChanged: (v) => run('staffInvite', v),
                      ),
                    ],
                  ),
                  RSection(t('modPosting')),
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
                  if (g.canManage(self, target)) ...[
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
                  if (admin && g.role(target) != 'visitor')
                    button(
                      'log_transfer',
                      () => update(() => confirm = 'transfer'),
                      danger: true,
                    ),
                  if (g.canRemove(self, target))
                    button(
                      'log_remove',
                      () => update(() => confirm = 'remove'),
                      danger: true,
                    ),
                  if (admin)
                    button(
                      'log_ban',
                      () => update(() => confirm = 'ban'),
                      danger: true,
                    ),
                ],
                if (!admin && action != 'log' && action != 'authority')
                  RHint(t('modReview')),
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
