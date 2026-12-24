import 'dart:async';
import 'package:flutter/foundation.dart' show compute, Uint8List;
import 'package:image_picker/image_picker.dart';
import '../../util/byte_encoding.dart';
import '../../util/radio_photo.dart';
import '../../core/app_instances.dart' as api;
import 'radio_photo_card.dart';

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
  bool picking = false, review = false, expandUnread = false;
  String query = '', error = '', notice = '';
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
      query = error = notice = '';
      limit = 12;
    });
  }

  Future<void> markRead(RadioSnapshot current, List<String> ids) async {
    if (busy || ids.isEmpty) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await (widget.mesh as AlertRadio).readRadio(current.session, ids);
      if (mounted) await refresh();
    } catch (_) {
      if (mounted) setState(() => error = t('radioRecheck'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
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

  Future<bool> confirmPhoto(
    String title,
    String detail, {
    String? preview,
  }) async =>
      await panel<bool>(
        (ctx) => RSheet(
          onDismiss: () => Navigator.pop(ctx, false),
          children: [
            RSheetTitle(title),
            if (preview != null) Center(child: PhotoTile(preview, width: 208)),
            RSheetText(detail),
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
      ) ==
      true;

  Future<Uint8List?> pickPhoto() async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      requestFullMetadata: false,
    );
    if (file == null) return null;
    if (await file.length() > api.maxFile) throw const FormatException('size');
    return file.readAsBytes();
  }

  bool fastContact(Contact c) {
    if (c.ik == null ||
        c.conflict ||
        c.verification == 'none' ||
        !api.core.consented(c) ||
        (c.addedVia != 'incoming' && !c.cardAck)) {
      return false;
    }
    final link = api.core.neighborOf(c.id, api.nodeOf(c.id));
    return link != null &&
        !link.bridge &&
        const {'wifi-aware', 'wifi-direct', 'lan'}.contains(link.medium);
  }

  Future<void> sendFull(RadioPhoto p) async {
    final contacts = [
      for (final id in api.state.contacts.keys)
        if (api.state.contact(id) case final c? when fastContact(c)) c,
    ];
    if (contacts.isEmpty) {
      setState(() => error = t('picFast'));
      return;
    }
    final chosen = await panel<Contact>(
      (ctx) => RSheet(
        onDismiss: () => Navigator.pop(ctx),
        children: [
          RSheetTitle(t('picSendFull')),
          RSheetText(t('picCheckId', {'id': radioId(p.peer)})),
          for (final c in contacts)
            RListRow(
              onTap: () => Navigator.pop(ctx, c),
              children: [Expanded(child: Text('${c.name}\n${c.id}'))],
            ),
        ],
      ),
    );
    if (!mounted || chosen == null) return;
    final key = chosen.ik;
    final id = chosen.id;
    final bytes = await pickPhoto();
    if (bytes == null || !mounted) return;
    final hash = await compute(originalHash, bytes);
    if (!mounted) return;
    if (hash != p.original) {
      setState(() => error = t('picWrong'));
      return;
    }
    final yes = await confirmPhoto(
      t('picSendFull'),
      t('picMeta', {'name': '${chosen.name} · $id', 'n': bytes.length}),
      preview: p.data,
    );
    if (!mounted || !yes) return;
    final contact = api.state.contact(id);
    if (contact == null || contact.ik != key || !fastContact(contact)) {
      setState(() => error = t('picFast'));
      return;
    }
    await api.sendAttachment(
      id,
      (bytes: bytes, type: originalMime(bytes), duration: null),
      'image',
      caption: 'Meshtastic · ${p.id.substring(0, 8)}',
    );
    if (mounted) setState(() => notice = t('picOutbox'));
  }

  Future<void> photoAction(
    RadioSnapshot current,
    MeshChannel channel,
    String op, [
    RadioPhoto? p,
  ]) async {
    if (busy || review || target == broadcast) return;
    notice = '';
    final peer = target;
    final who = current.nodes[peer]?.label ?? radioId(peer);
    final address = '${channel.label} / $who';
    setState(() {
      busy = true;
      error = '';
    });
    try {
      if (op == 'sendFull') {
        await sendFull(p!);
        return;
      }
      var data = '', original = '';
      if (op == 'start') {
        final bytes = await pickPhoto();
        if (bytes == null || !mounted) return;
        final node = current.nodes[peer];
        final weak = (node?.snr ?? 0) < -8 || (node?.hops ?? 0) > 1;
        final load = current.nodes[current.self]?.utilization;
        final edge = weak || (load ?? 0) >= 15
            ? 48
            : (node?.snr ?? -10) >= 0
            ? 80
            : 64;
        final pic = await compute(preparePhoto, (bytes: bytes, edge: edge));
        if (!mounted) return;
        data = hex(pic.pixels);
        original = pic.original;
        final n = photoFragments(pic.pixels.length);
        if (!await confirmPhoto(
          t('picTitle'),
          [
            address,
            '${pic.pixels[0]} × ${pic.pixels[1]} px · ${pic.pixels.length} B',
            t('picTiming', {'n': n, 's': (n - 1) * 30}),
            t('picPrivacy'),
            if (channel.uplink) t('radioUplink'),
          ].join('\n'),
          preview: data,
        )) {
          return;
        }
      } else if (op != 'pause') {
        final label = switch (op) {
          'resume' => 'picResume',
          'repair' => p!.missing > 0 ? 'picRepair' : 'picRepeat',
          'report' => p!.data.isEmpty ? 'picRecover' : 'picConfirm',
          'original' => 'picAskFull',
          _ => 'delete',
        };
        if (!await confirmPhoto(
          t(label),
          [
            address,
            if (op == 'remove')
              t('picRemove')
            else ...[
              if (op == 'original') t('picRequestInfo'),
              t('picPrivacy'),
              if (channel.uplink) t('radioUplink'),
            ],
          ].join('\n'),
        )) {
          return;
        }
      }
      if (!mounted || radio?.session != current.session) return;
      await (widget.mesh as PhotoRadio).radioPhoto(
        current.session,
        channel.index,
        peer,
        op,
        id: p?.id ?? '',
        data: data,
        original: original,
      );
    } on FormatException {
      if (mounted) setState(() => error = t('picFormat'));
    } catch (_) {
      if (mounted) setState(() => error = t('radioRecheck'));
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
        (ctx) => ChatRadar(
          list,
          state,
          initial,
          () => Navigator.pop(ctx),
          radio: true,
        ),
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
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: own ? c.action : c.surface2,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              row.unread.isEmpty
                  ? '$name · $time'
                  : '$name · $time · ${t('raUnread')}',
              style: rs(context, RipploText.sub, own ? c.onAction : c.text2),
            ),
            const SizedBox(height: 3),
            if (point != null) ...[
              DefaultTextStyle(
                style: rs(context, RipploText.body, own ? c.onAction : c.text),
                child: LocationBubble(
                  point,
                  own ? c.onAction : c.text,
                  compact: true,
                  radar: () => radar(data, row),
                ),
              ),
              if (row.point)
                Text(
                  t('radioPositionLive'),
                  style: rs(
                    context,
                    RipploText.sub,
                    own ? c.onAction : c.text2,
                  ),
                ),
            ] else
              Text(
                row.text,
                style: rs(context, RipploText.body, own ? c.onAction : c.text),
              ),
            if (row.retries > 0)
              Text(
                t('radioRetries', {'n': row.retries}),
                style: rs(context, RipploText.sub, own ? c.onAction : c.text2),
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
                style: rs(context, RipploText.sub, own ? c.onAction : c.text2),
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
          const SizedBox(height: 12),
          RBtn(text: t('refresh'), onTap: refresh, kind: RBtnKind.ghost),
        ],
      );
    }
    final channel = data.channels.where((c) => c.index == selected).firstOrNull;
    final recipient = target == broadcast
        ? t('radioEveryone')
        : data.nodes[target]?.label ?? radioId(target);
    final photos = data.photos.reversed
        .where((p) => p.channel == selected && p.peer == target)
        .toList();
    final unread = data.unread;
    final here = unread[(selected, target)] ?? const <String>[];
    final other = unread.entries
        .where((e) => e.key != (selected, target))
        .toList();
    final direct = <(int, int)>{
      for (final p in data.photos.reversed) (p.channel, p.peer),
      for (final m in data.messages.reversed)
        if (m.to == data.self && data.channels.any((c) => c.index == m.channel))
          (m.channel, m.from),
    };
    direct.removeAll(unread.keys);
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
        RCard(
          children: [
            REntry(
              LucideIcons.channelSliders,
              t('radioChannels'),
              trailing: RIconBtn(
                icon: LucideIcons.refreshCw,
                label: t('refresh'),
                onTap: refresh,
              ),
            ),
            if (data.channels.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in data.channels)
                      Semantics(
                        selected: c.index == selected,
                        child: IntrinsicWidth(
                          child: RBtn(
                            text: c.label,
                            sm: true,
                            icon: c.index == selected
                                ? LucideIcons.check
                                : null,
                            kind: c.index == selected
                                ? RBtnKind.primary
                                : RBtnKind.ghost,
                            onTap: busy || review
                                ? null
                                : () => choose(c.index, broadcast),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
        if (!review && !picking && other.isNotEmpty) ...[
          const SizedBox(height: 12),
          RSection(
            t('raNew', {'n': other.fold<int>(0, (n, e) => n + e.value.length)}),
          ),
          const SizedBox(height: 6),
          RCard(
            children: [
              for (final e in other.take(expandUnread ? other.length : 3))
                REntry(
                  LucideIcons.messageCircle,
                  '#${e.key.$1}  /  ${e.key.$2 == broadcast ? t('radioEveryone') : data.nodes[e.key.$2]?.label ?? radioId(e.key.$2)}',
                  onTap: busy ? null : () => choose(e.key.$1, e.key.$2),
                  trailing: RChip('${e.value.length}', kind: RChipKind.ok),
                  opens: true,
                ),
              if (other.length > 3 && !expandUnread)
                REntry(
                  LucideIcons.plus,
                  t('raMore'),
                  onTap: () => setState(() => expandUnread = true),
                ),
            ],
          ),
        ],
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
          const SizedBox(height: 6),
          RCard(
            children: [
              REntry(
                target == broadcast
                    ? LucideIcons.users
                    : LucideIcons.messageCircle,
                '${channel.label}  /  $recipient',
                subtitle: review
                    ? null
                    : RHint(
                        t(picking ? 'cancel' : 'radioPeer'),
                        color: context.rc.actionText,
                      ),
                opens: !review && !picking,
                trailing: picking
                    ? const Lucide(LucideIcons.x, size: 18)
                    : null,
                onTap: review || busy
                    ? null
                    : () => setState(() {
                        if (draft.text.isNotEmpty) {
                          error = t('radioDraft');
                          return;
                        }
                        picking = !picking;
                        query = '';
                        limit = 12;
                      }),
              ),
              if (!review && target != broadcast)
                REntry(
                  LucideIcons.users,
                  t('radioEveryone'),
                  onTap: busy ? null : () => choose(channel.index, broadcast),
                ),
              if (!review &&
                  !picking &&
                  here.isNotEmpty &&
                  widget.mesh is AlertRadio)
                REntry(
                  LucideIcons.checkCheck,
                  t('raRead', {'n': here.length}),
                  onTap: busy ? null : () => markRead(data, here),
                ),
            ],
          ),
          if (!picking &&
              !review &&
              target == broadcast &&
              direct.isNotEmpty) ...[
            const SizedBox(height: 10),
            RSection(t('radioDirect')),
            const SizedBox(height: 6),
            RCard(
              children: [
                for (final (index, id) in direct.take(
                  data.photos.isEmpty ? 3 : 15,
                ))
                  REntry(
                    LucideIcons.messageCircle,
                    '#$index  /  ${data.nodes[id]?.label ?? radioId(id)}',
                    opens: true,
                    onTap: busy ? null : () => choose(index, id),
                  ),
              ],
            ),
          ],
          if (picking) ...[
            const SizedBox(height: 10),
            RField(
              search: true,
              hint: t('radioSearch'),
              onChanged: (s) => setState(() {
                query = s.trim().toLowerCase();
                limit = 12;
              }),
            ),
            const SizedBox(height: 10),
            if (candidates.isEmpty)
              RSheetText(t('noHeard'))
            else
              RCard(
                children: [
                  for (final node in candidates.take(limit))
                    REntry(
                      LucideIcons.waves,
                      node.label,
                      onTap: busy ? null : () => choose(channel.index, node.id),
                    ),
                  if (candidates.length > limit)
                    REntry(
                      LucideIcons.plus,
                      t('moreNodes'),
                      onTap: () => setState(() => limit += 12),
                    ),
                ],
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
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Text(
                  '$count / $radioTextLimit B',
                  style: rs(
                    context,
                    RipploText.sub,
                    count > radioTextLimit
                        ? context.rc.danger
                        : context.rc.text2,
                  ),
                ),
                if (!review &&
                    target != broadcast &&
                    widget.mesh is PhotoRadio &&
                    draft.text.isEmpty)
                  IntrinsicWidth(
                    child: RBtn(
                      sm: true,
                      kind: RBtnKind.ghost,
                      icon: LucideIcons.picture,
                      text: t('picTitle'),
                      onTap:
                          busy ||
                              data.historyError ||
                              data.photos.any((p) => p.active)
                          ? null
                          : () => photoAction(data, channel, 'start'),
                    ),
                  ),
                if (!review && widget.mesh is RadioTools && draft.text.isEmpty)
                  RIconBtn(
                    icon: locationPin,
                    label: t('radioPoint'),
                    onTap: busy ? null : () => share(data, channel, recipient),
                  ),
                if (review)
                  IntrinsicWidth(
                    child: RBtn(
                      sm: true,
                      kind: RBtnKind.ghost,
                      text: t('cancel'),
                      onTap: busy ? null : () => setState(() => review = false),
                    ),
                  ),
                IntrinsicWidth(
                  child: RBtn(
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
                ),
              ],
            ),
            if (notice.isNotEmpty)
              Text(
                notice,
                style: rs(context, RipploText.sub, context.rc.actionText),
              ),
            if (error.isNotEmpty)
              Text(
                error,
                style: rs(context, RipploText.sub, context.rc.danger),
              ),
            const SizedBox(height: 10),
            for (final p in photos)
              RadioPhotoCard(
                p,
                key: ValueKey(p.id),
                congested: data.congested,
                locked:
                    busy ||
                    review ||
                    (!p.active && data.photos.any((v) => v.active)),
                action: (op) => photoAction(data, channel, op, p),
              ),
            if (rows.isEmpty && photos.isEmpty) RSheetText(t('radioEmpty')),
            for (final row in rows) line(data, row),
          ],
        ],
      ],
    );
  }
}
