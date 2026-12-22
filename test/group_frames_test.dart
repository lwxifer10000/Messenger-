import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/group_frames.dart';

void main() {
  final body = {
    't': 'groupMod1',
    'g': 'teamDemo',
    'event': {
      'op': 'welcome',
      'cards': {'a': '🕊' * 6500},
    },
  };
  final frames = GroupFrames.split(body);
  test('group invitation parts tolerate duplicates and reverse order', () {
    final receiver = GroupFrames();
    expect(frames.length, greaterThan(2));
    for (final f in frames.skip(1).toList().reversed) {
      expect(receiver.accept('owner', f, 10), isNull);
      expect(receiver.accept('owner', f, 11), isNull);
    }
    expect(receiver.accept('other', frames.first, 12), isNull);
    expect(receiver.accept('owner', frames.first, 13), body);
  });
  test(
    'corruption, stale assemblies and cross-group splicing never complete',
    () {
      final receiver = GroupFrames();
      for (final f in frames.skip(1)) {
        receiver.accept('owner', f, 0);
      }
      expect(
        receiver.accept('owner', {...frames.first, 'g': 'notMine'}, 1),
        isNull,
      );
      expect(
        receiver.accept('owner', {...frames.first, 'n': 99999}, 1),
        isNull,
      );
      expect(
        receiver.accept('owner', {...frames.first, 'data': 'A' * 4200}, 1),
        isNull,
      );
      for (final f in frames.skip(1)) {
        receiver.accept('owner', f, 1);
      }
      expect(receiver.accept('owner', frames.first, 120002), isNull);
      receiver.clear();
      for (final f in frames.skip(1)) {
        expect(receiver.accept('owner', f, 120003), isNull);
      }
    },
  );
  test(
    'ordinary messages stay single and initial group roster can be split',
    () {
      final message = {'t': 'msg', 'text': 'x' * 9000};
      expect(GroupFrames.split(message).single, same(message));
      final roster = {
        't': 'group',
        'g': 'group123',
        'savedV1': true,
        'members': ['x' * 20000],
      };
      final parts = GroupFrames.split(roster);
      expect(parts.length, greaterThan(1));
      final receiver = GroupFrames();
      for (final part in parts.take(parts.length - 1)) {
        expect(receiver.accept('alice', part, 1), isNull);
      }
      expect(receiver.accept('alice', parts.last, 1), roster);
    },
  );
}
