import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/core/app_state.dart';
import 'package:ripplo/services/people_refresh_scheduler.dart';
import 'package:ripplo/util/js_compat.dart' as js;
import 'package:ripplo/util/refresh_slot_schedule.dart';

void main() {
  final savedClock = js.now;
  var t = 0;
  var refreshes = 0;

  setUp(() {
    t = windowStart(1768438800000);
    refreshes = 0;
    js.now = () => t;
  });

  tearDownAll(() => js.now = savedClock);

  Scheduler build(RipploState s) => Scheduler(
    state: s,
    refreshPeople: () async {
      refreshes++;
    },
  );

  RipploState profiled({String tag = '00000000'}) =>
      RipploState()..profile = {'tag': tag, 'ripploId': 'r', 'name': 'n'};

  test('refreshes people when the profile slot is due', () {
    build(profiled()).tick();
    expect(refreshes, 1);
  });

  test('does nothing without a profile', () {
    build(RipploState()).tick();
    expect(refreshes, 0);
  });

  test('does nothing while a refresh is already running', () {
    final s = profiled()..peopleRefreshing = true;
    build(s).tick();
    expect(refreshes, 0);
  });

  test('skips when refreshed less than the stale age ago', () {
    final s = profiled()..peopleRefreshedAt = t - 3600000;
    build(s).tick();
    expect(refreshes, 0);
  });

  test('skips outside the nightly window', () {
    t += windowMs;
    build(profiled()).tick();
    expect(refreshes, 0);
  });

  test('a tag with no hex slot never refreshes', () {
    build(profiled(tag: 'zzzzzzzz')).tick();
    expect(refreshes, 0);
  });

  test('the tick interval is one scheduler slot', () {
    expect(slotMs, 15000);
  });

  test('sleeps outside the nightly window and observes the exact slot', () {
    expect(nextRefreshCheck('0', 0, t + windowMs), const Duration(hours: 1));
    expect(
      nextRefreshCheck('0', 0, t - 500),
      const Duration(milliseconds: 500),
    );
    expect(nextRefreshCheck('4', 0, t), const Duration(minutes: 1));
    expect(nextRefreshCheck('4', 0, t + 60000), const Duration(seconds: 15));
    expect(nextRefreshCheck('4', t, t), const Duration(hours: 1));
    expect(
      nextRefreshCheck('0', t - staleMs, t),
      const Duration(milliseconds: 1),
    );
  });

  testWidgets('start twice only schedules one retry and dispose stops it', (
    tester,
  ) async {
    final s = build(profiled(tag: '4'));
    s.start();
    s.start();
    t += 60000;
    await tester.pump(const Duration(minutes: 1));
    expect(refreshes, 1);
    s.dispose();
    await tester.pump(const Duration(minutes: 1));
    expect(refreshes, 1);
  });
}
