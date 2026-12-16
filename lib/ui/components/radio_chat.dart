import 'dart:async';

import 'package:material_ui/material_ui.dart';
import '../../mesh/meshtastic.dart';
import '../../core/app_state.dart';
import 'location_sheet.dart';
import 'radar.dart';
import '../../mesh/native_mesh_bridge.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

/// Meshtastic port 1 stays independent from the encrypted Messenger outbox.
class RadioChat extends StatefulWidget {
  const RadioChat(this.mesh, {super.key});
  final Mesh mesh;

  @override
  State<RadioChat> createState() => _RadioChatState();
}

class _RadioChatState extends State<RadioChat> {
  final draft = TextEditingController();
  RadioSnapshot? radio;
  Unsub? off;
  Timer? debounce;
  String? session;
  int? selected;
  int target = broadcast;
  bool busy = false, reading = false, refreshAgain = false, loaded = false;
  bool picking = false, review = false;
  String query = '', error = '';
  int limit = 12;

  @override
  void initState() {
    super.initState();
    off = widget.mesh.on('lora', (_) {
      if (debounce?.isActive == true) return;
      debounce = Timer(const Duration(milliseconds: 350), refresh);
    });
    refresh();
  }

  @override
  void dispose() {
    debounce?.cancel();
    off?.call();
    draft.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    if (reading) {
      refreshAgain = true;
      return;
    }
    reading = true;
    try {
      final info = await widget.mesh.loraInfo();
      if (!mounted) return;
      setState(() {
        loaded = true;
        radio = info.state == 'connected' ? info.radio : null;
        final next = radio;
        if (next == null || session != null && next.session != session) {
          review = false;
          return;
        }
        session ??= next.session;
        if (selected == null && next.channels.isNotEmpty) {
          selected =
              (next.channels.where((c) => c.primary).firstOrNull ??
                      next.channels.first)
                  .index;
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          loaded = true;
          radio = null;
          review = false;
        });
      }
    } finally {
      reading = false;
      if (refreshAgain && mounted) {
        refreshAgain = false;
        unawaited(refresh());
      }
    }
  }

  void choose(int index, int to) {
    if (busy) return;
    if (draft.text.isNotEmpty && (selected != index || target != to)) {
      setState(() => error = t('radioDraft'));
      return;
    }
    setState(() {
      target = to;
      selected = index;
      picking = review = false;
      query = error = '';
      limit = 12;
    });
  }

  Future<void> submit(RadioSnapshot current, MeshChannel channel) async {
    final text = draft.text.trim();
    if (busy || !review || text.isEmpty || radioBytes(text) > radioTextLimit) {
      return;
    }
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await (widget.mesh as TextRadio).sendRadioText(
        current.session,
        channel.index,
        target,
        text,
      );
      if (!mounted) return;
      draft.clear();
      await refresh();
    } catch (_) {
      if (mounted) setState(() => error = t('radioSendFail'));
    } finally {
      if (mounted) {
        setState(() {
          busy = review = false;
        });
      }
    }
  }

  Future<T?> panel<T>(Widget Function(BuildContext) builder) =>
      showGeneralDialog<T>(
        context: context,
        barrierDismissible: false,
        barrierColor: const Color(0x00000000),
        transitionDuration: Duration.zero,
        pageBuilder: (ctx, _, _) => builder(ctx),
      );

  Future<void> resend(RadioSnapshot current, RadioLine row) async {
    if (busy ||
        review ||
        draft.text.isNotEmpty ||
        !row.canRetry(current.self)) {
      return;
    }
    final recipient = current.nodes[row.to]?.label ?? radioId(row.to);
    final channel = current.channels.firstWhere((c) => c.index == row.channel);
    final yes = await panel<bool>(
      (ctx) => RSheet(
        onDismiss: () => Navigator.pop(ctx, false),
        children: [
          RSheetTitle(t('radioCheck')),
          RSheetText(
            t('radioRepeat', {
              'to': recipient,
              'channel': channel.label,
              'n': row.retries + 1,
            }),
          ),
          Text(row.text, style: rs(ctx, RipploText.body)),
          if (channel.uplink) RSheetText(t('radioUplink')),
          RSheetActions(
            children: [
              RBtn(
                text: t('cancel'),
                kind: RBtnKind.ghost,
                onTap: () => Navigator.pop(ctx, false),
              ),
              RBtn(text: t('confirm'), onTap: () => Navigator.pop(ctx, true)),
            ],
          ),
        ],
      ),
    );
    if (!mounted || busy || yes != true) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await (widget.mesh as RadioTools).retryRadioText(
        current.session,
        row.channel,
        row.to,
        row.id,
      );
    } catch (_) {
      if (mounted) setState(() => error = t('radioRecheck'));
    } finally {
      if (mounted) {
        setState(() => busy = false);
        await refresh();
      }
    }
  }

  Future<void> share(
    RadioSnapshot current,
    MeshChannel channel,
    String recipient,
  ) async {
    if (busy || review || draft.text.isNotEmpty) return;
    final to = target;
    final point = await panel<ChatPoint>(
      (ctx) => AttachmentSheet(
        recipient: '${channel.label} / $recipient',
        radioWarning: [
          t('radioPointWarning'),
          if (channel.uplink) t('radioUplink'),
        ].join(' '),
        dismiss: () => Navigator.pop(ctx),
        pickMedia: () {},
        sendPoint: (p) => Navigator.pop(ctx, p),
      ),
    );
    if (!mounted || point == null || busy) return;
    // Do not transmit more decimal places than the user reviewed.
    final reviewed = ChatPoint.parse(point.message)!;
    final lat = (reviewed.lat * 1e7).round();
    final lon = (reviewed.lon * 1e7).round();
    if (lat == 0 && lon == 0) {
      setState(() => error = t('radioNoPoint'));
      return;
    }
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await (widget.mesh as RadioTools).sendRadioPoint(
        current.session,
        channel.index,
        to,
        lat,
        lon,
      );
    } catch (_) {
      if (mounted) setState(() => error = t('radioSendFail'));
    } finally {
      if (mounted) {
        setState(() => busy = false);
        await refresh();
      }
    }
  }

  Future<void> radar(RadioSnapshot current, RadioLine focus) async {
    final state = RipploState();
    final list = <Msg>[];
    String initial = '';
    for (final m in current.messages) {
      if (!m.matches(focus.channel, target, current.self) ||
          ChatPoint.parse(m.text) == null) {
        continue;
      }
      final id = 'radio-${list.length}';
      if (identical(m, focus)) initial = id;
      list.add(
        Msg(
          state.map({
            'id': id,
            'from': m.from == current.self
                ? 'me'
                : current.nodes[m.from]?.label ?? radioId(m.from),
            'ts': m.time.millisecondsSinceEpoch,
            'text': m.text,
          }),
        ),
      );
    }
    try {
      await panel<void>(
        (ctx) => ChatRadar(list, state, initial, () => Navigator.pop(ctx)),
      );
    } finally {
      state.dispose();
    }
  }

  Widget line(RadioSnapshot data, RadioLine row) {
    final own = row.from == data.self;
    final point = ChatPoint.parse(row.text);
    final name = own
        ? t('radioSelf')
        : data.nodes[row.from]?.label ?? radioId(row.from);
    final status = switch (row.state) {
      'queued' => t('radioQueued'),
      'radio' => t('radioWritten'),
      'ack' =>
        row.ackMs == null
            ? t('radioAck')
            : '${t("radioAck")} · ${row.ackMs} ms',
      'unconfirmed' => t('radioTimeout'),
      'failed' => t('status_failed'),
      _ => '',
    };
    String two(int v) => v.toString().padLeft(2, '0');
    final today = DateTime.now();
    final date =
        today.year == row.time.year &&
            today.month == row.time.month &&
            today.day == row.time.day
        ? ''
        : '${two(row.time.day)}.${two(row.time.month)}.${row.time.year} ';
    final time = '$date${two(row.time.hour)}:${two(row.time.minute)}';
    final c = context.rc;
    return Align(
      alignment: own ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 290),
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: own ? c.accent : c.surface2,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$name · $time',
              style: rs(context, RipploText.sub, own ? c.onAccent : c.text2),
            ),
            const SizedBox(height: 3),
            if (point != null) ...[
              DefaultTextStyle(
                style: rs(context, RipploText.body, own ? c.onAccent : c.text),
                child: LocationBubble(
                  point,
                  own ? c.onAccent : c.text,
                  radar: () => radar(data, row),
                ),
              ),
              if (row.point)
                Text(
                  t('radioPositionLive'),
                  style: rs(
                    context,
                    RipploText.sub,
                    own ? c.onAccent : c.text2,
                  ),
                ),
            ] else
              Text(
                row.text,
                style: rs(context, RipploText.body, own ? c.onAccent : c.text),
              ),
            if (row.retries > 0)
              Text(
                t('radioRetries', {'n': row.retries}),
                style: rs(context, RipploText.sub, own ? c.onAccent : c.text2),
              ),
            if (row.canRetry(data.self) &&
                widget.mesh is RadioTools &&
                data.nodes.containsKey(row.to) &&
                !review &&
                draft.text.isEmpty)
              RBtn(
                sm: true,
                kind: RBtnKind.ghost,
                text: t('radioResend'),
                onTap: busy ? null : () => resend(data, row),
              ),
            if (status.isNotEmpty)
              Text(
                status,
                style: rs(context, RipploText.sub, own ? c.onAccent : c.text2),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = radio;
    if (!loaded) {
      return const Center(child: RSpin(child: Lucide(LucideIcons.refreshCw)));
    }
    if (data == null ||
        !data.enabled ||
        data.session != session ||
        data.self == 0) {
      return Column(
        children: [
          RSheetText(
            t(
              data == null
                  ? 'loraOff'
                  : data.session != session
                  ? 'radioSession'
                  : 'radioOwn',
            ),
          ),
          RBtn(text: t('refresh'), onTap: refresh, kind: RBtnKind.ghost),
        ],
      );
    }
    final channel = data.channels.where((c) => c.index == selected).firstOrNull;
    final recipient = target == broadcast
        ? t('radioEveryone')
        : data.nodes[target]?.label ?? radioId(target);
    final direct = <(int, int)>{
      for (final m in data.messages.reversed)
        if (m.to == data.self && data.channels.any((c) => c.index == m.channel))
          (m.channel, m.from),
    };
    final candidates = data.nodes.values
        .where(
          (n) => n.id != data.self && n.label.toLowerCase().contains(query),
        )
        .toList();
    final count = radioBytes(draft.text);
    final valid =
        count > 0 && count <= radioTextLimit && !draft.text.contains('\u0000');
    final rows = data.messages.reversed
        .where((m) => m.matches(selected ?? -1, target, data.self))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (data.historyError)
          Text(
            t('archiveError'),
            style: rs(context, RipploText.body, context.rc.warn),
          ),
        RRow(
          children: [
            Expanded(child: RLabel(t('radioChannels'))),
            RIconBtn(
              icon: LucideIcons.refreshCw,
              label: t('refresh'),
              onTap: refresh,
            ),
          ],
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final c in data.channels)
              RBtn(
                text: c.label,
                sm: true,
                kind: c.index == selected ? RBtnKind.primary : RBtnKind.ghost,
                onTap: busy || review ? null : () => choose(c.index, broadcast),
              ),
          ],
        ),
        if (channel == null)
          RSheetText(t('radioNoChannel'))
        else ...[
          if (channel.uplink)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                t('radioUplink'),
                style: rs(context, RipploText.sub, context.rc.warn),
              ),
            ),
          const SizedBox(height: 12),
          RSection(t(review ? 'radioReview' : 'radioTarget')),
          Text(
            '${channel.label}  /  $recipient',
            style: rs(context, RipploText.body),
          ),
          if (!review) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (target != broadcast)
                  RBtn(
                    text: t('radioEveryone'),
                    sm: true,
                    kind: RBtnKind.ghost,
                    onTap: () => choose(channel.index, broadcast),
                  ),
                RBtn(
                  text: t(picking ? 'cancel' : 'radioPeer'),
                  sm: true,
                  kind: RBtnKind.ghost,
                  onTap: () => setState(() {
                    if (draft.text.isNotEmpty) {
                      error = t('radioDraft');
                      return;
                    }
                    picking = !picking;
                    query = '';
                    limit = 12;
                  }),
                ),
              ],
            ),
          ],
          if (!picking &&
              !review &&
              target == broadcast &&
              direct.isNotEmpty) ...[
            const SizedBox(height: 10),
            RSection(t('radioDirect')),
            for (final (index, id) in direct.take(3))
              RListRow(
                onTap: () => choose(index, id),
                children: [
                  Expanded(
                    child: Text(
                      '#$index  /  ${data.nodes[id]?.label ?? radioId(id)}',
                    ),
                  ),
                  const RotatedBox(
                    quarterTurns: 2,
                    child: Lucide(LucideIcons.chevronLeft, size: 16),
                  ),
                ],
              ),
          ],
          if (picking) ...[
            RField(
              search: true,
              hint: t('radioSearch'),
              onChanged: (s) => setState(() {
                query = s.trim().toLowerCase();
                limit = 12;
              }),
            ),
            if (candidates.isEmpty) RSheetText(t('noHeard')),
            for (final node in candidates.take(limit))
              RListRow(
                onTap: () => choose(channel.index, node.id),
                children: [Expanded(child: Text(node.label))],
              ),
            if (candidates.length > limit)
              RBtn(
                text: t('moreNodes'),
                kind: RBtnKind.ghost,
                onTap: () => setState(() => limit += 12),
              ),
          ] else ...[
            const SizedBox(height: 10),
            if (review)
              RSheetText(draft.text.trim())
            else
              RField(
                controller: draft,
                label: t('message'),
                hint: t('message'),
                maxLines: 2,
                onChanged: (_) => setState(() => error = ''),
              ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '$count / $radioTextLimit B',
                    style: rs(
                      context,
                      RipploText.sub,
                      count > radioTextLimit
                          ? context.rc.danger
                          : context.rc.text2,
                    ),
                  ),
                ),
                if (!review && widget.mesh is RadioTools && draft.text.isEmpty)
                  RIconBtn(
                    icon: locationPin,
                    label: t('radioPoint'),
                    onTap: busy ? null : () => share(data, channel, recipient),
                  ),
                if (review)
                  RBtn(
                    sm: true,
                    kind: RBtnKind.ghost,
                    text: t('cancel'),
                    onTap: busy ? null : () => setState(() => review = false),
                  ),
                const SizedBox(width: 6),
                RBtn(
                  sm: true,
                  text: t(review ? 'send' : 'continue'),
                  icon: LucideIcons.send,
                  onTap: !valid || busy
                      ? null
                      : () {
                          if (review) {
                            unawaited(submit(data, channel));
                          } else {
                            FocusScope.of(context).unfocus();
                            setState(() {
                              error = '';
                              review = true;
                            });
                          }
                        },
                ),
              ],
            ),
            if (error.isNotEmpty)
              Text(
                error,
                style: rs(context, RipploText.sub, context.rc.danger),
              ),
            const SizedBox(height: 10),
            if (rows.isEmpty) RSheetText(t('radioEmpty')),
            for (final row in rows) line(data, row),
          ],
        ],
      ],
    );
  }
}
