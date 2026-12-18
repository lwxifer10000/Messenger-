import 'package:material_ui/material_ui.dart';
import '../../mesh/meshtastic.dart';
import 'radio_photo_card.dart';
import '../../translations.dart';
import '../shared_widgets.dart';

/// Offline view. Always address the selected node, never an ambient radio session.
class RadioHistoryView extends StatefulWidget {
  const RadioHistoryView(this.tools, {super.key});
  final RadioTools tools;
  @override
  State<RadioHistoryView> createState() => _HistoryState();
}

class _HistoryState extends State<RadioHistoryView> {
  int? selected;
  bool busy = true, deleting = false;
  String? error;
  List<RadioPhoto> photos = [];
  List<(int, int, int)> radios = [];
  List<RadioLine> lines = [];
  int limit = 15;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load([int? node]) async {
    setState(() {
      selected = node;
      busy = true;
      deleting = false;
      error = null;
      limit = 15;
      lines = [];
      photos = [];
      radios = [];
    });
    try {
      final result = await widget.tools.radioArchive(node);
      if (!mounted) return;
      if (node == null) {
        radios = [
          for (final entry in (result['items'] as List).whereType<Map>())
            (
              entry['self'] as int,
              entry['count'] as int,
              entry['photos'] as int? ?? 0,
            ),
        ];
        if (result['unavailable'] == true) error = 'archiveError';
      } else {
        final transfers = result['photos'];
        if (transfers is List) {
          photos = transfers
              .whereType<Map>()
              .map(RadioPhoto.new)
              .toList()
              .reversed
              .toList();
        }
        lines = (result['messages'] as List)
            .whereType<Map>()
            .map(RadioLine.new)
            .toList()
            .reversed
            .toList();
      }
    } catch (_) {
      error = 'archiveError';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> clear(int node) async {
    if (busy || !deleting || selected != node) return;
    setState(() => busy = true);
    try {
      await widget.tools.clearRadioArchive(node);
      if (mounted) await load();
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          deleting = false;
          error = 'archiveBusy';
        });
      }
    }
  }

  Widget line(int node, RadioLine row) {
    final address = row.from == node
        ? t('archiveTo', {
            'to': row.to == broadcast ? t('radioEveryone') : radioId(row.to),
          })
        : radioId(row.from);
    final sub = rs(context, RipploText.sub, context.rc.text2);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '#${row.channel}  /  $address',
            style: rs(context, RipploText.sub, context.rc.accent),
          ),
          Text(row.text, style: rs(context, RipploText.body)),
          Text(row.time.toString().substring(0, 16), style: sub),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (busy) {
      return const Center(child: RSpin(child: Lucide(LucideIcons.refreshCw)));
    }
    final node = selected;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null) RSheetText(t(error!)),
        if (node == null) ...[
          if (error != null) const SizedBox(height: 12),
          RCard(
            children: [
              if (radios.isEmpty && error == null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
                  child: Column(
                    children: [
                      Lucide(
                        LucideIcons.archiveBox,
                        size: 32,
                        color: context.rc.text2,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        t('archiveEmpty'),
                        textAlign: TextAlign.center,
                        style: rs(context, RipploText.rowLabel),
                      ),
                    ],
                  ),
                ),
              for (final (id, count, n) in radios)
                REntry(
                  LucideIcons.radioTower,
                  radioId(id),
                  subtitle: RHint(
                    t('archiveCount', {'n': count}) +
                        (n > 0 ? ' · ${t('picArchive', {'n': n})}' : ''),
                  ),
                  opens: true,
                  onTap: () => load(id),
                ),
              REntry(LucideIcons.refreshCw, t('refresh'), onTap: () => load()),
            ],
          ),
        ] else if (deleting) ...[
          RSheetText(t('archiveAsk', {'id': radioId(node)})),
          const SizedBox(height: 12),
          RSheetActions(
            children: [
              RBtn(
                text: t('cancel'),
                kind: RBtnKind.ghost,
                onTap: () => setState(() => deleting = false),
              ),
              RBtn(
                text: t('delete'),
                kind: RBtnKind.danger,
                onTap: () => clear(node),
              ),
            ],
          ),
        ] else ...[
          RCard(
            children: [
              RRow(
                children: [
                  RIconBtn(
                    icon: LucideIcons.chevronLeft,
                    label: t('back'),
                    onTap: () => load(),
                  ),
                  Expanded(
                    child: Text(radioId(node), style: monoStyle(context)),
                  ),
                  RIconBtn(
                    icon: LucideIcons.refreshCw,
                    label: t('refresh'),
                    onTap: () => load(node),
                  ),
                ],
              ),
            ],
          ),
          for (final p in photos) RadioPhotoCard(p),
          if (photos.isEmpty && lines.isEmpty && error == null)
            RSheetText(t('archiveEmpty')),
          for (final m in lines.take(limit)) line(node, m),
          if (lines.isNotEmpty || photos.isNotEmpty) ...[
            const SizedBox(height: 12),
            RCard(
              children: [
                if (lines.length > limit)
                  REntry(
                    LucideIcons.plus,
                    t('olderMessages'),
                    onTap: () => setState(() => limit += 15),
                  ),
                REntry(
                  LucideIcons.bin,
                  t('archiveDelete'),
                  color: context.rc.danger,
                  onTap: () => setState(() => deleting = true),
                ),
              ],
            ),
          ],
        ],
      ],
    );
  }
}
