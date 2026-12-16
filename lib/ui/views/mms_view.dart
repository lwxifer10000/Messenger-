import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import '../../services/native_mms.dart';
import '../../services/native_sms.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import '../components/sim_tools.dart';
import 'chat_list_view.dart';

Future<Uint8List?> _pickPhoto(int limit) async {
  final file = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 1600,
    maxHeight: 1600,
    requestFullMetadata: false,
  );
  if (file == null) return null;
  if (await file.length() > 12 * 1024 * 1024) throw const FormatException();
  return compute(prepareMmsPhoto, (
    bytes: await file.readAsBytes(),
    limit: limit,
  ));
}

class MmsView extends StatefulWidget {
  const MmsView({
    super.key,
    required this.access,
    required this.service,
    required this.onBack,
    this.initialAddress,
    this.initialSim,
    this.pickPhoto = _pickPhoto,
  });
  final SmsAccess access;
  final NativeSms service;
  final VoidCallback onBack;
  final String? initialAddress;
  final int? initialSim;
  final Future<Uint8List?> Function(int limit) pickPhoto;
  @override
  State<MmsView> createState() => _MmsViewState();
}

enum _Sheet { send, download, delete, photo, discard }

class _MmsViewState extends State<MmsView> with WidgetsBindingObserver {
  final address = TextEditingController(), body = TextEditingController();
  List<MmsRow> rows = [];
  int? sim;
  int limit = 0, count = 30, generation = 0, revision = 0;
  bool busy = false, composing = false;
  String? issue;
  Uint8List? image, opened;
  MmsRow? target;
  _Sheet? sheet;
  Timer? timer;
  NativeSms get api => widget.service;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    api.addListener(refresh);
    if (widget.initialAddress != null) compose();
    refresh();
  }

  @override
  void didUpdateWidget(MmsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (sim != null && !widget.access.sims.containsKey(sim)) {
      sim = null;
      limit = 0;
      revision++;
      sheet = null;
    }
    if (sheet == _Sheet.download &&
        !widget.access.sims.containsKey(target?.sim)) {
      sheet = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  @override
  void dispose() {
    timer?.cancel();
    api.removeListener(refresh);
    WidgetsBinding.instance.removeObserver(this);
    address.dispose();
    body.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    final stamp = ++generation;
    try {
      final result = await api.mmsList(count);
      if (!mounted || stamp != generation) return;
      timer?.cancel();
      if (result.any((r) => r.pending)) {
        timer = Timer(const Duration(minutes: 1), refresh);
      }
      setState(() {
        rows = result;
        if (issue == 'mmsError' && !busy) issue = null;
      });
    } catch (_) {
      if (mounted && stamp == generation) {
        setState(() {
          rows = [];
          sheet = null;
          issue = 'mmsError';
        });
      }
    }
  }

  Future<void> action(
    Future<void> Function() work, [
    String message = 'mmsError',
  ]) async {
    if (busy) return;
    setState(() {
      busy = true;
      issue = null;
    });
    try {
      await work();
    } catch (_) {
      if (mounted) {
        setState(() {
          sheet = null;
          issue = message;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void compose() {
    composing = true;
    address.text = widget.initialAddress ?? '';
    body.clear();
    issue = null;
    image = null;
    choose(widget.initialSim ?? widget.access.preferred);
  }

  Future<void> choose(int? id) async {
    final version = ++revision;
    setState(() {
      sim = id;
      limit = 0;
      issue = null;
    });
    if (id == null) return;
    int max;
    try {
      max = await api.mmsLimit(id);
    } catch (_) {
      max = 0;
    }
    if (!mounted || version != revision) return;
    setState(() {
      limit = max;
      if (max == 0) issue = 'mmsSim';
      if (image != null && image!.length + 4096 > max) {
        image = null;
        if (max > 0) issue = 'mmsTooBig';
      }
    });
  }

  void closeEditor() {
    revision++;
    setState(() {
      composing = false;
      sheet = null;
      issue = null;
      image = null;
      body.clear();
      address.clear();
    });
  }

  void back() {
    if (busy) return;
    if (sheet != null) {
      setState(() {
        sheet = null;
        target = null;
        opened = null;
      });
    } else if (composing && (image != null || body.text.isNotEmpty)) {
      show(_Sheet.discard);
    } else if (composing && widget.initialAddress == null) {
      closeEditor();
    } else {
      widget.onBack();
    }
  }

  void show(_Sheet mode, [MmsRow? item]) {
    FocusScope.of(context).unfocus();
    setState(() {
      issue = null;
      sheet = mode;
      target = item;
    });
  }

  String simName(int id) {
    final slot = widget.access.sims[id];
    if (slot == null) return t('mmsSim');
    return slot == 0 ? t('smsDefaultSim') : 'SIM $slot';
  }

  String size(int bytes) =>
      bytes == 0 ? t('mmsSize') : '${(bytes + 1023) ~/ 1024} KiB';
  String sender(MmsRow row) =>
      row.address.isEmpty ? t('smsUnknown') : row.address;

  Widget preview(Uint8List bytes, double height) => ClipRRect(
    borderRadius: BorderRadius.circular(14),
    child: Image.memory(
      bytes,
      fit: BoxFit.contain,
      height: height,
      cacheWidth: 900,
      errorBuilder: (_, _, _) =>
          RHint(t('mmsPhotoError'), color: context.rc.warn),
    ),
  );

  Widget panel({required List<Widget> children}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: RCard(pad: true, children: gapped(children, 8, vertical: true)),
  );

  Widget editor() => ListView(
    key: const ValueKey('mms-editor'),
    children: [
      panel(
        children: [
          Row(
            children: [
              Expanded(
                child: RField(
                  controller: address,
                  enabled: !busy,
                  hint: t('simNumber'),
                  maxLength: 64,
                  keyboardType: TextInputType.phone,
                ),
              ),
              RIconBtn(
                icon: LucideIcons.users,
                label: t('simPick'),
                onTap: busy
                    ? null
                    : () => action(() async {
                        final value = await SimTools.channel
                            .invokeMethod<String>('pickPhone');
                        if (mounted && value != null) {
                          address.text = normalizePhone(value) ?? '';
                        }
                      }, 'simPickError'),
              ),
            ],
          ),
          if (widget.access.sims.isEmpty)
            RHint(t('smsNoSim'), color: context.rc.warn),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final id in widget.access.sims.keys)
                IntrinsicWidth(
                  child: RBtn(
                    text: simName(id),
                    sm: true,
                    icon: sim == id ? LucideIcons.check : null,
                    kind: sim == id ? RBtnKind.primary : RBtnKind.ghost,
                    onTap: busy ? null : () => choose(id),
                  ),
                ),
            ],
          ),
          if (limit > 0) RHint(t('mmsLimit', {'n': limit ~/ 1024})),
        ],
      ),
      panel(
        children: [
          if (image != null) ...[
            preview(image!, 190),
            RHint(t('mmsPhoto', {'n': (image!.length + 1023) ~/ 1024})),
          ],
          RBtn(
            text: t(image == null ? 'mmsAdd' : 'mmsReplace'),
            icon: LucideIcons.plus,
            kind: RBtnKind.ghost,
            onTap: busy || limit <= 0
                ? null
                : () => action(() async {
                    final version = revision;
                    final photo = await widget.pickPhoto(limit);
                    if (mounted && version == revision && photo != null) {
                      setState(() => image = photo);
                    }
                  }, 'mmsPhotoError'),
          ),
          RHint(t('mmsCompress')),
          RField(
            controller: body,
            hint: t('mmsCaption'),
            enabled: !busy,
            maxLength: 1000,
            maxLines: 3,
          ),
        ],
      ),
      RHint(t('mmsCost'), color: context.rc.warn),
      const SizedBox(height: 14),
      RBtn(
        text: t('mmsReview'),
        icon: LucideIcons.send,
        onTap: busy || image == null || limit == 0
            ? null
            : () {
                if (normalizePhone(address.text) == null) {
                  setState(() => issue = 'invalidNumber');
                } else if (body.text.length > 1000 ||
                    body.text.contains('\u0000')) {
                  setState(() => issue = 'smsInvalid');
                } else {
                  show(_Sheet.send);
                }
              },
      ),
      const SizedBox(height: 12),
    ],
  );

  Future<void> checkDownload(MmsRow row) => action(() async {
    if (!widget.access.sims.containsKey(row.sim)) {
      issue = 'mmsSim';
      return;
    }
    final max = await api.mmsLimit(row.sim);
    if (!mounted) return;
    if (max <= 0) {
      issue = 'mmsSim';
      return;
    }
    if (row.size > max) {
      issue = 'mmsTooBig';
      return;
    }
    show(_Sheet.download, row);
  }, 'mmsSim');

  Widget card(MmsRow row) => panel(
    children: [
      Row(
        children: [
          Expanded(child: RLabel(sender(row))),
          RHint(formatChatTime(row.date)),
        ],
      ),
      RHint(
        [
          if (widget.access.sims.containsKey(row.sim)) simName(row.sim),
          size(row.size),
        ].join(' · '),
      ),
      RLabel(
        t(row.label),
        color: row.available || row.pending ? context.rc.accent : null,
      ),
      if (row.available && row.expires > 0)
        RHint(
          t('mmsExpires', {
            'date': DateTime.fromMillisecondsSinceEpoch(
              row.expires,
            ).toString().substring(0, 16),
          }),
        ),
      if (row.body.isNotEmpty)
        Text(row.body, style: rs(context, RipploText.body)),
      if (row.partial) RHint(t('mmsPartial'), color: context.rc.warn),
      if (!row.pending)
        Row(
          children: [
            if (row.available)
              Expanded(
                child: RBtn(
                  text: t('mmsGet'),
                  sm: true,
                  onTap: busy ? null : () => checkDownload(row),
                ),
              ),
            if (row.photo)
              Expanded(
                child: RBtn(
                  text: t('mmsOpen'),
                  sm: true,
                  kind: RBtnKind.ghost,
                  onTap: busy
                      ? null
                      : () => action(() async {
                          final data = await api.mmsPhoto(row.id);
                          if (!mounted) return;
                          if (data == null) throw const FormatException();
                          opened = data;
                          show(_Sheet.photo, row);
                        }),
                ),
              ),
            const SizedBox(width: 8),
            RBtn(
              text: t('delete'),
              sm: true,
              kind: RBtnKind.danger,
              onTap: busy ? null : () => show(_Sheet.delete, row),
            ),
          ],
        ),
    ],
  );

  Widget history() => ListView.builder(
    key: const ValueKey('mms-list'),
    itemCount: rows.length + 2,
    itemBuilder: (context, index) {
      if (index == 0) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              RBtn(
                text: t('mmsNew'),
                icon: LucideIcons.plus,
                onTap: busy ? null : compose,
              ),
              const SizedBox(height: 10),
              RHint(t('mmsLocal')),
              if (!widget.access.mmsReceive)
                RBtn(
                  text: t('mmsPermission'),
                  kind: RBtnKind.ghost,
                  onTap: busy
                      ? null
                      : () => action(() async {
                          await api.request('mmsReceive');
                          if (mounted) api.notifyAccessChanged();
                        }),
                ),
            ],
          ),
        );
      }
      if (index <= rows.length) return card(rows[index - 1]);
      if (rows.isEmpty) return RHint(t('mmsEmpty'));
      if (rows.length == count && count < 1000) {
        return RBtn(
          text: t('smsOlder'),
          kind: RBtnKind.ghost,
          onTap: busy
              ? null
              : () {
                  count = (count + 30).clamp(0, 1000);
                  refresh();
                },
        );
      }
      return const SizedBox.shrink();
    },
  );

  Future<void> confirm(_Sheet mode) => action(() async {
    final row = target;
    switch (mode) {
      case _Sheet.send:
        await api.mmsSend(
          normalizePhone(address.text)!,
          sim!,
          body.text,
          image!,
        );
        if (mounted) closeEditor();
      case _Sheet.download:
        await api.mmsDownload(row!);
      case _Sheet.delete:
        await api.mmsDelete(row!.id);
      case _Sheet.discard:
        closeEditor();
        if (widget.initialAddress != null) widget.onBack();
        return;
      case _Sheet.photo:
        return;
    }
    if (mounted) {
      setState(() {
        sheet = null;
        target = null;
      });
      await refresh();
    }
  });

  Widget dialog(_Sheet mode) {
    final row = target;
    final (title, actionLabel) = switch (mode) {
      _Sheet.send => ('mmsConfirm', 'mmsSend'),
      _Sheet.download => ('mmsAsk', 'mmsDownload'),
      _Sheet.delete => ('mmsRemove', 'delete'),
      _Sheet.discard => ('mmsDiscard', 'smsDiscardYes'),
      _Sheet.photo => ('mmsOpen', 'back'),
    };
    final sending = mode == _Sheet.send;
    final downloading = mode == _Sheet.download;
    return RSheet(
      label: t(title),
      onDismiss: back,
      children: [
        RSheetTitle(t(title)),
        if (sending)
          panel(
            children: [
              RLabel('${normalizePhone(address.text)} · ${simName(sim!)}'),
              preview(image!, 160),
              RHint(t('mmsPhoto', {'n': (image!.length + 1023) ~/ 1024})),
              if (body.text.isNotEmpty)
                Text(body.text, style: rs(context, RipploText.body)),
            ],
          ),
        if (row != null)
          panel(
            children: [
              RLabel(sender(row)),
              RHint('${size(row.size)} · ${simName(row.sim)}'),
              if (downloading) ...[RLabel(row.host), RHint(t('mmsTrust'))],
              if (opened != null) preview(opened!, 380),
            ],
          ),
        if (sending || downloading) RHint(t('mmsCost'), color: context.rc.warn),
        const SizedBox(height: 12),
        if (mode != _Sheet.photo) ...[
          RBtn(
            text: t(actionLabel),
            kind: sending || downloading ? RBtnKind.primary : RBtnKind.danger,
            onTap: busy ? null : () => confirm(mode),
          ),
          const SizedBox(height: 8),
        ],
        RBtn(
          text: t(mode == _Sheet.photo ? 'back' : 'cancel'),
          kind: RBtnKind.ghost,
          onTap: busy ? null : back,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) back();
    },
    child: Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: RPage(
            full: true,
            children: [
              RHdr(
                children: [
                  RIconBtn(
                    icon: LucideIcons.chevronLeft,
                    label: t('back'),
                    onTap: busy ? null : back,
                  ),
                  RHdrTitle(
                    t(composing ? 'mmsNew' : 'mmsTitle'),
                    sub: t('mmsCarrier'),
                  ),
                  if (!composing)
                    RIconBtn(
                      icon: LucideIcons.refreshCw,
                      label: t('refresh'),
                      onTap: busy ? null : refresh,
                    ),
                ],
              ),
              if (issue != null) RHint(t(issue!), color: context.rc.danger),
              Expanded(child: composing ? editor() : history()),
            ],
          ),
        ),
        if (sheet != null) dialog(sheet!),
      ],
    ),
  );
}
