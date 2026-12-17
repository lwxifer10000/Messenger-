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
    if (m.status == 'failed' || m.status == 'smsUnknown') return failed;
    if (m.status == 'smsSubmitted') return sent;
    if (m.status == 'delivered' && (m.undelivered?.isEmpty ?? true)) {
      return m['readByPeer'] == true ? read : delivered;
    }
    if (m.delivered > 0) return sent;
    return pending;
  }

  static ReceiptState forSms(String label) => switch (label) {
    'smsDelivered' => delivered,
    'smsSent' || 'smsUnconfirmed' => sent,
    'smsUndelivered' || 'smsFailed' => failed,
    _ => pending,
  };
}

class MessageReceipt extends StatelessWidget {
  const MessageReceipt({
    super.key,
    required this.state,
    required this.color,
    this.label,
    this.sending = false,
  });

  final ReceiptState state;
  final Color color;
  final String? label;
  final bool sending;

  @override
  Widget build(BuildContext context) {
    Widget glyph = CustomPaint(
      size: Size(
        state == ReceiptState.delivered || state == ReceiptState.read ? 18 : 12,
        12,
      ),
      painter: _ReceiptPainter(state, color),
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

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    if (state == ReceiptState.read) {
      // Draw a transparent tick inside each filled circle, matching the
      // background of the message bubble in either theme.
      for (final x in [6.0, 12.0]) {
        final circle = Path()
          ..addOval(Rect.fromCircle(center: Offset(x, 6), radius: 5.85));
        final tick = _sentGlyph.first.shift(Offset(x - 6, 0));
        final cut = Path.combine(PathOperation.difference, circle, tick);
        final front = Path()
          ..addOval(Rect.fromCircle(center: const Offset(12, 6), radius: 6.5));
        canvas.drawPath(
          x == 6 ? Path.combine(PathOperation.difference, cut, front) : cut,
          paint,
        );
      }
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
