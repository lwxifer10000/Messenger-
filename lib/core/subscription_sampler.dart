/// A single health sweep spends at most four native queries. Even if every
/// busy peer stays busy, the independent cursor still visits all other paths.
class SubscriptionSampler {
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
