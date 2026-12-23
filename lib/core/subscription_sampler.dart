/// A single health sweep spends at most four native queries. Even if every
/// busy peer stays busy, the independent cursor still visits all other paths.
class SubscriptionSampler {
  // Two slots are guaranteed even when urgent checks fill the other two.
  // Allow for a maintenance tick between sweeps, but never trust old evidence indefinitely.
  int freshnessMs(int paths, int gap) => paths <= 4
      ? gap * 2
      : (((paths + 1) ~/ 2) * (gap + 8000)).clamp(gap * 2, gap * 8);
  int _next = 0, _urgent = 0;

  Set<T> sample<T>(List<T> paths, bool Function(T) priority) {
    final busy = paths.where(priority).toList();
    final selected = <T>{};
    for (var i = 0; i < busy.length && i < 2; i++) {
      selected.add(busy[_urgent++ % busy.length]);
    }
    for (var i = 0; i < paths.length && selected.length < 4; i++) {
      selected.add(paths[_next++ % paths.length]);
    }
    return selected;
  }
}
