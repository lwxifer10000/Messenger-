import 'package:material_ui/material_ui.dart';

import '../../translations.dart';
import '../shared_widgets.dart';
import '../ui_request_state.dart' show toast;
import 'composer_panel.dart';
import 'sim_tools.dart';

/// Plain text fallback is readable on older versions of Messenger. Parse only
/// a whole card, never a phone number embedded in an ordinary chat message.
class SharedPhone {
  const SharedPhone._(this.name, this.number);
  final String name, number;
  String get message => '👤 $name\n☎ $number';

  static SharedPhone? from(Object? name, Object? number) {
    if (name is! String || number is! String) return null;
    final value = normalizePhone(number);
    if (value == null) return null;
    final safe = name
        .replaceAll(
          RegExp(r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]'),
          ' ',
        )
        .trim();
    if (safe.length > 80) return null;
    return SharedPhone._(safe.isEmpty ? value : safe, value);
  }

  static SharedPhone? parse(String? text) {
    if (text == null || !text.startsWith('👤 ') || text.length > 110) {
      return null;
    }
    final fields = text.substring('👤 '.length).split('\n☎ ');
    if (fields.length != 2) return null;
    final card = from(fields.first, fields.last);
    return card?.message == text ? card : null;
  }

  static Future<SharedPhone?> pick() async {
    final row = await SimTools.channel.invokeMapMethod<String, String>(
      'pickCard',
    );
    if (row == null) return null;
    final card = from(row['name'], row['number']);
    if (card == null) throw const FormatException();
    return card;
  }

  Future<void> save() async {
    try {
      await SimTools.channel.invokeMethod<bool>('saveCard', {
        'name': name,
        'number': number,
      });
    } on Object {
      toast(t('simPickError'));
    }
  }
}

class PhoneBubble extends StatelessWidget {
  const PhoneBubble(this.card, this.color, {super.key});
  final SharedPhone card;
  final Color color;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 226,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            ComposerGlyph(ComposerIcon.contact, color, size: 34),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    card.name,
                    style: TextStyle(
                      color: color,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (card.name != card.number)
                    SelectableText(
                      card.number,
                      textDirection: TextDirection.ltr,
                      style: TextStyle(color: color, fontSize: 14),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Pressable(
          onTap: card.save,
          builder: (_, pressed) => Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: color.withValues(alpha: pressed ? 0.19 : .09),
            ),
            child: Text(
              t('smsAddContact'),
              style: TextStyle(color: color, fontSize: 14),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    ),
  );
}
