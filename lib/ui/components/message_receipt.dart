import 'package:flutter/widgets.dart';

import '../../core/app_state.dart';
import '../shared_widgets.dart' show RSpin;

part 'signal_receipt_paths.dart';

/// An outlined pair means delivered. A filled pair means read.
enum ReceiptState {
  pending,
  sent,
  delivered,
  read,
  failed;

  static ReceiptState forMessage(Msg m) {
    if (m.status == 'xftpSent') return sent;
    if (m.status == 'xftpFailed') return failed;
    if (m.waiting && m.attachmentMissing) return failed;
    if (m.awaitingRelay) return m.relaySubmitted ? sent : pending;
    if (m.status == 'failed') return failed;
    if (m.status == 'delivered' && (m.undelivered?.isEmpty ?? true)) {
      return m['readByPeer'] == true ? read : delivered;
    }
    if (m.delivered > 0) return sent;
    return pending;
  }
}

class MessageReceipt extends StatelessWidget {
  const MessageReceipt({
    super.key,
    required this.state,
    required this.color,
    this.label,
    this.readColor = const Color(0xffffffff),
    this.sending = false,
  });

  final ReceiptState state;
  final Color color;
  final String? label;
  final Color readColor;
  final bool sending;

  @override
  Widget build(BuildContext context) {
    Widget glyph = CustomPaint(
      size: Size(
        state == ReceiptState.delivered || state == ReceiptState.read ? 18 : 12,
        12,
      ),
      painter: _ReceiptPainter(
        state,
        state == ReceiptState.read ? readColor : color,
      ),
    );
    if (state == ReceiptState.pending && sending) {
      glyph = RSpin(duration: const Duration(milliseconds: 1500), child: glyph);
    }
    // Signal Android's DeliveryStatusView reserves a constant 20dp, with
    // 8dp start padding for a single symbol and 2dp for the delivered pair.
    return Semantics(
      label: label,
      child: SizedBox(
        width: 20,
        height: 12,
        child: AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 100),
          child: Align(
            key: ValueKey(state),
            alignment: AlignmentDirectional.centerEnd,
            child: glyph,
          ),
        ),
      ),
    );
  }
}

class _ReceiptPainter extends CustomPainter {
  const _ReceiptPainter(this.state, this.color);

  final ReceiptState state;
  final Color color;

  // Cut out the existing delivered checks so the bubble shows through.
  static final Path _readGlyph = _filledPair();

  static Path _filledPair() {
    final back = Path.combine(
      PathOperation.difference,
      Path()..addOval(const Rect.fromLTWH(0, 0, 12, 12)),
      Path()..addOval(const Rect.fromLTWH(5, -1, 14, 14)),
    );
    final pair = back..addOval(const Rect.fromLTWH(6, 0, 12, 12));
    final checks = Path()
      ..addPath(_deliveredGlyph[1], Offset.zero)
      ..addPath(_deliveredGlyph[2], Offset.zero);
    return Path.combine(PathOperation.difference, pair, checks);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    if (state == ReceiptState.read) {
      canvas.drawPath(_readGlyph, paint);
      return;
    }
    if (state == ReceiptState.failed) {
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..strokeCap = StrokeCap.round;
      canvas.drawCircle(const Offset(6, 6), 5.45, paint);
      canvas.drawLine(const Offset(6, 3), const Offset(6, 6.4), paint);
      canvas.drawCircle(
        const Offset(6, 8.5),
        .7,
        paint..style = PaintingStyle.fill,
      );
      return;
    }
    final paths = switch (state) {
      ReceiptState.sent => _sentGlyph,
      ReceiptState.delivered => _deliveredGlyph,
      _ => _sendingGlyph,
    };
    for (final path in paths) {
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_ReceiptPainter oldDelegate) =>
      oldDelegate.state != state || oldDelegate.color != color;
}
