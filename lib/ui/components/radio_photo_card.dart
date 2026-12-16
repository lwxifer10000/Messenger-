import 'package:flutter/foundation.dart' show Uint8List;
import 'package:material_ui/material_ui.dart';
import '../../mesh/meshtastic.dart';
import '../../translations.dart';
import '../../util/byte_encoding.dart';
import '../../util/radio_photo.dart';
import '../shared_widgets.dart';

class PhotoTile extends StatefulWidget {
  const PhotoTile(this.data, {super.key, this.width = 150});
  final String data;
  final double width;
  @override
  State<PhotoTile> createState() => _Tile();
}

class _Tile extends State<PhotoTile> {
  String? cached;
  Uint8List? bytes;
  @override
  Widget build(BuildContext context) {
    if (cached != widget.data) {
      cached = widget.data;
      try {
        bytes = previewPng(unhex(widget.data));
      } on FormatException {
        bytes = null;
      }
    }
    if (bytes == null) return RSheetText(t('picBad'));
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.memory(
        bytes!,
        width: widget.width,
        height: widget.width * .78,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.low,
        semanticLabel: t('picTitle'),
      ),
    );
  }
}

class RadioPhotoCard extends StatelessWidget {
  const RadioPhotoCard(
    this.item, {
    super.key,
    this.action,
    this.congested = false,
    this.locked = false,
  });
  final RadioPhoto item;
  final ValueChanged<String>? action;
  final bool congested, locked;

  @override
  Widget build(BuildContext context) {
    final p = item;
    final total = photoFragments(p.size);
    final done = p.have == total;
    final c = context.rc;
    final status = switch ((p.outgoing, p.active, done)) {
      (_, true, _) when congested => t('picLoad'),
      (true, true, _) => t('picAir'),
      (false, true, _) => t('picPending'),
      (true, _, _) when p.confirmed => t('picConfirmed'),
      (true, _, true) when p.missing > 0 => t('picMissing', {'n': p.missing}),
      (true, _, true) => t('picWaiting'),
      (true, _, false) => t('picPaused'),
      (false, _, true) => t('picReceived'),
      (false, _, false) => t(p.corrupt ? 'picBad' : 'picPartial'),
    };
    Widget button(String label, String op, {bool primary = false}) =>
        IntrinsicWidth(
          child: RBtn(
            sm: true,
            kind: primary
                ? RBtnKind.primary
                : op == 'remove'
                ? RBtnKind.danger
                : RBtnKind.ghost,
            text: t(label),
            onTap: locked ? null : () => action!(op),
          ),
        );
    final peer = radioId(p.peer);
    final address = p.outgoing ? t('archiveTo', {'to': peer}) : peer;
    final date = p.time.toString();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: RCard(
        pad: true,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '$address  ·  #${p.channel}  ·  ${date.substring(8, 10)}.${date.substring(5, 7)}  ${date.substring(11, 16)}',
                style: rs(context, RipploText.sub, c.text2),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  if (p.data.isNotEmpty) ...[
                    PhotoTile(p.data, width: 100),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          status,
                          style: rs(
                            context,
                            RipploText.body,
                            p.corrupt ? c.danger : c.text,
                          ),
                        ),
                        const SizedBox(height: 7),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: ColoredBox(
                            color: c.surface2,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: FractionallySizedBox(
                                widthFactor: (p.have / total).clamp(0, 1),
                                child: SizedBox(
                                  height: 5,
                                  child: ColoredBox(color: c.accent),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '${p.have}/$total  ·  ${p.size} B',
                          style: rs(context, RipploText.sub, c.text2),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (p.unread.isNotEmpty)
                Text(
                  t('raUnread'),
                  style: rs(context, RipploText.sub, c.accent),
                ),
              if (p.requested)
                Text(
                  t(p.outgoing ? 'picAsked' : 'picAskedByMe'),
                  style: rs(context, RipploText.body, c.accent),
                ),
              if (action != null) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (p.active)
                      button('picPause', 'pause')
                    else ...[
                      if (p.outgoing) ...[
                        if (!done)
                          button('picResume', 'resume', primary: true)
                        else if (!p.confirmed && p.retries < 2)
                          button(
                            p.missing > 0 ? 'picRepair' : 'picRepeat',
                            'repair',
                          ),
                        if (p.unread.isNotEmpty)
                          Text(
                            t('raUnread'),
                            style: rs(context, RipploText.sub, c.accent),
                          ),
                        if (p.requested)
                          button('picSendFull', 'sendFull', primary: true),
                      ] else if (p.reports < 5) ...[
                        button(
                          done ? 'picConfirm' : 'picRecover',
                          'report',
                          primary: p.reports == 0 || !done,
                        ),
                        if (done) button('picAskFull', 'original'),
                      ],
                      button('delete', 'remove'),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
