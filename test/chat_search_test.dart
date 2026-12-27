import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/ui/components/chat_history_search.dart';

void main() {
  test(
    'local search distinguishes file type, name, link and calendar date',
    () {
      final row = <String, Object?>{
        'id': 'm1',
        'ts': DateTime(2026, 12, 28, 12).millisecondsSinceEpoch,
        'text': 'https://example.org',
        'att': {'kind': 'image', 'name': 'Vacanță.jpg'},
      };
      expect(historyMatch(row, 'vacanță', 'photo'), isTrue);
      expect(historyMatch(row, '28.12.2026', 'links'), isTrue);
      expect(historyMatch(row, '2026-12-27', 'all'), isFalse);
      row['att'] = {'kind': 'file', 'mime': 'video/mp4'};
      expect(historyMatch(row, '', 'file'), isFalse);
      expect(historyMatch(row, '', 'video'), isTrue);
      row['unsent'] = true;
      expect(historyMatch(row, '', 'video'), isFalse);
    },
  );
}
