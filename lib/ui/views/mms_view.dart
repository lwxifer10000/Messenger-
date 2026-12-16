import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import '../../services/native_mms.dart';
import '../../services/native_sms.dart';
import '../../translations.dart';
import '../shared_widgets.dart';
import '../components/carrier_controls.dart';
import '../components/sim_tools.dart';
import '../components/chat_document.dart';
import '../../util/radio_photo.dart' show originalMime;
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
  List<Uint8List> originals = [], photos = [];
  int selected = 0, viewing = 0;
  Uint8List? opened;
  String? exportStatus;
  bool get fits =>
      photos.isNotEmpty && albumBytes(photos) + mmsReserve <= limit;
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
    originals = photos = [];
    selected = 0;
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
    if (max == 0) {
      setState(() => issue = 'mmsSim');
      return;
    }
    await fit(originals, selected, max, version);
  }

  Future<void> fit(
    List<Uint8List> next,
    int index,
    int max,
    int version,
  ) async {
    List<Uint8List> ready;
    try {
      ready = albumBytes(next) + mmsReserve <= max
          ? next
          : await compute(fitMmsPhotos, (photos: next, limit: max));
    } catch (_) {
      // Retain every selection so the user can remove one or change SIM.
      ready = next;
    }
    if (!mounted || version != revision) return;
    setState(() {
      limit = max;
      selected = index;
      originals = next;
      photos = ready;
      issue = next.isNotEmpty && !fits ? 'mmsFit' : null;
    });
  }

  Future<void> pick({bool replace = false}) => action(() async {
    final stamp = revision;
    if (limit <= 0 || (!replace && originals.length >= maxMmsPhotos)) return;
    final photo = await widget.pickPhoto(limit);
    if (!mounted || stamp != revision || photo == null) return;
    final next = [...originals];
    if (replace) {
      next[selected] = photo;
    } else {
      next.add(photo);
    }
    await fit(next, replace ? selected : next.length - 1, limit, stamp);
  }, 'mmsPhotoError');

  Future<void> remove() => action(() async {
    final next = [...originals]..removeAt(selected);
    await fit(
      next,
      next.isEmpty ? 0 : selected.clamp(0, next.length - 1),
      limit,
      revision,
    );
  });

  Future<void> view(MmsRow row, int index) => action(() async {
    if (index < 0 || index >= row.photos) return;
    final data = await api.mmsPhoto(row.id, index);
    if (!mounted) return;
    if (data == null) throw const FormatException();
    opened = data;
    viewing = index;
    exportStatus = null;
    show(_Sheet.photo, row);
  }, 'mmsPhotoError');

  Future<void> savePhoto() => action(() async {
    final data = opened!;
    setState(() => exportStatus = null);
    try {
      final ext = originalMime(data) == 'image/jpeg' ? 'jpg' : 'png';
      final saved = await ChatDocuments.saveBytes(
        'MMS-${target!.date}-${viewing + 1}.$ext',
        data,
      );
      if (mounted && saved) setState(() => exportStatus = 'documentSaved');
    } catch (_) {
      if (mounted) setState(() => exportStatus = 'saveFailed');
    }
  });

  void closeEditor() {
    revision++;
    setState(() {
      composing = false;
      sheet = null;
      issue = null;
      originals = photos = [];
      selected = 0;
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
    } else if (composing && (photos.isNotEmpty || body.text.isNotEmpty)) {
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
      if (mode != _Sheet.photo) opened = null;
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

  Widget preview(Uint8List bytes, double height, {bool zoom = false}) {
    final image = Image(
      image: ResizeImage(
        MemoryImage(bytes),
        width: 900,
        height: 1200,
        policy: ResizeImagePolicy.fit,
      ),
      fit: BoxFit.contain,
      width: double.infinity,
      height: height,
      errorBuilder: (_, _, _) =>
          RHint(t('mmsPhotoError'), color: context.rc.warn),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: zoom
          ? InteractiveViewer(key: ValueKey(viewing), child: image)
          : image,
    );
  }

  String position(int index, int total) =>
      t('mmsIndex', {'i': index + 1, 'n': total});
  String get summary => photos.length == 1
      ? t('mmsPhoto', {'n': (photos.first.length + 1023) ~/ 1024})
      : t('mmsAlbumSize', {
          'n': photos.length,
          'size': size(albumBytes(photos)),
        });

  Widget album(double height) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      preview(photos[selected], height),
      if (photos.length > 1) ...[
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          alignment: WrapAlignment.center,
          children: [
            for (var i = 0; i < photos.length; i++)
              Pressable(
                radius: 12,
                label: position(i, photos.length),
                selected: selected == i,
                onTap: busy ? null : () => setState(() => selected = i),
                builder: (context, pressed) => Container(
                  width: 48,
                  height: 48,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    border: Border.all(
                      width: 2,
                      color: selected == i || pressed
                          ? context.rc.accent
                          : context.rc.border,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image(
                      image: ResizeImage(
                        MemoryImage(photos[i]),
                        width: 120,
                        height: 120,
                        policy: ResizeImagePolicy.fit,
                      ),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
      const SizedBox(height: 8),
      RHint(summary),
    ],
  );

  Widget viewer(MmsRow row) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: gapped(
      [
        RLabel(position(viewing, row.photos)),
        preview(opened!, 256, zoom: true),
        if (row.photos > 1)
          Row(
            children: [
              Expanded(
                child: RBtn(
                  text: t('mmsPrev'),
                  sm: true,
                  kind: RBtnKind.ghost,
                  onTap: busy || viewing == 0
                      ? null
                      : () => view(row, viewing - 1),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: RBtn(
                  text: t('mmsNext'),
                  sm: true,
                  kind: RBtnKind.ghost,
                  onTap: busy || viewing + 1 == row.photos
                      ? null
                      : () => view(row, viewing + 1),
                ),
              ),
            ],
          ),
        RHint(t('mmsExportHint')),
        RBtn(text: t('documentSave'), onTap: busy ? null : savePhoto),
        if (exportStatus != null)
          RHint(
            t(exportStatus!),
            color: exportStatus == 'saveFailed'
                ? context.rc.danger
                : context.rc.accent,
          ),
      ],
      8,
      vertical: true,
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
                SimChoice(
                  simName(id),
                  selected: sim == id,
                  onTap: busy ? null : () => choose(id),
                ),
            ],
          ),
          if (limit > 0) RHint(t('mmsLimit', {'n': limit ~/ 1024})),
        ],
      ),
      panel(
        children: [
          if (photos.isNotEmpty) album(photos.length > 1 ? 116 : 156),
          RRows(
            children: [
              if (photos.length < maxMmsPhotos)
                REntry(
                  LucideIcons.plus,
                  t(photos.isEmpty ? 'mmsAdd' : 'mmsAnother'),
                  color: limit > 0 ? context.rc.accent : context.rc.text2,
                  onTap: busy || limit == 0 ? null : () => pick(),
                ),
              if (photos.isNotEmpty) ...[
                REntry(
                  LucideIcons.picture,
                  t('mmsReplace'),
                  onTap: busy || limit == 0 ? null : () => pick(replace: true),
                ),
                REntry(
                  LucideIcons.bin,
                  t('mmsDrop'),
                  color: context.rc.danger,
                  onTap: busy || limit == 0 ? null : remove,
                ),
              ],
            ],
          ),
          if (photos.isEmpty) RHint(t('mmsMax')),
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
        onTap: busy || !fits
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

  Widget card(MmsRow row) {
    final c = context.rc;
    final meta = [
      if (widget.access.sims.containsKey(row.sim)) simName(row.sim),
      size(row.size),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: RCard(
        children: [
          REntry(
            LucideIcons.messageCircle,
            sender(row),
            subtitle: RHint(meta),
            trailing: RHint(formatChatTime(row.date)),
          ),
          RRow(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: gapped(
                    [
                      RLabel(
                        t(row.label),
                        color: row.available || row.pending ? c.accent : null,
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
                      if (row.partial) RHint(t('mmsPartial'), color: c.warn),
                    ],
                    4,
                    vertical: true,
                  ),
                ),
              ),
            ],
          ),
          if (!row.pending) ...[
            if (row.available)
              REntry(
                LucideIcons.download,
                t('mmsGet'),
                opens: true,
                onTap: busy ? null : () => checkDownload(row),
              ),
            if (row.photos > 0)
              REntry(
                LucideIcons.picture,
                row.photos == 1
                    ? t('mmsOpen')
                    : t('mmsAlbum', {'n': row.photos}),
                opens: true,
                onTap: busy ? null : () => view(row, 0),
              ),
            REntry(
              LucideIcons.bin,
              t('delete'),
              color: c.danger,
              onTap: busy ? null : () => show(_Sheet.delete, row),
            ),
          ],
        ],
      ),
    );
  }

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
              if (!widget.access.mmsReceive) ...[
                const SizedBox(height: 12),
                RCard(
                  children: [
                    REntry(
                      LucideIcons.shieldCheck,
                      t('mmsPermission'),
                      onTap: busy
                          ? null
                          : () => action(() async {
                              await api.request('mmsReceive');
                              if (mounted) api.notifyAccessChanged();
                            }),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      }
      if (index <= rows.length) return card(rows[index - 1]);
      if (rows.isEmpty) return RHint(t('mmsEmpty'));
      if (rows.length == count && count < 1000) {
        return RCard(
          children: [
            REntry(
              LucideIcons.plus,
              t('smsOlder'),
              onTap: busy
                  ? null
                  : () {
                      count = (count + 30).clamp(0, 1000);
                      refresh();
                    },
            ),
          ],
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
          photos,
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
      _Sheet.photo => ('mmsTitle', 'back'),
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
              album(152),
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
              if (mode == _Sheet.photo && opened != null) viewer(row),
            ],
          ),
        if (sending || downloading) RHint(t('mmsCost'), color: context.rc.warn),
        const SizedBox(height: 12),
        if (mode == _Sheet.photo)
          RBtn(text: t('back'), kind: RBtnKind.ghost, onTap: busy ? null : back)
        else
          CarrierActions(
            cancel: RBtn(
              text: t('cancel'),
              kind: RBtnKind.ghost,
              onTap: busy ? null : back,
            ),
            confirm: RBtn(
              text: t(actionLabel),
              kind: sending || downloading ? RBtnKind.primary : RBtnKind.danger,
              onTap: busy ? null : () => confirm(mode),
            ),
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
              Expanded(
                child: SafeArea(
                  top: false,
                  child: composing ? editor() : history(),
                ),
              ),
            ],
          ),
        ),
        if (sheet != null) dialog(sheet!),
      ],
    ),
  );
}
