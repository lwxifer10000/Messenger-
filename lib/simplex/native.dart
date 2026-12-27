abstract interface class SimplexTransport {
  Future<Map> command(String command);
  Future<bool> drain();
}

abstract interface class ActivityTransport implements SimplexTransport {
  Stream<void> get activity;
}
