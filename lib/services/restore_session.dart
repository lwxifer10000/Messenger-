/// The Android journal remains reversible until Flutter has opened the
/// restored profile and reloaded its contacts and session reset instructions.
/// Called inside AppLock.restoreProfile. A failed rollback must stay covered.
Future<bool> restoreSession({
  required Future<void> Function() close,
  required Future<void> Function() activate,
  required Future<void> Function() openCandidate,
  required Future<void> Function() reopenPrevious,
  required Future<void> Function() accept,
  required Future<void> Function() rollback,
}) async {
  try {
    await close();
  } catch (_) {
    // Drop the staged archive immediately. Never reopen over a half-closed
    // session. If the second shutdown fails AppLock keeps the screen covered.
    await rollback();
    await close();
    await reopenPrevious();
    return false;
  }
  var activated = false;
  try {
    await activate();
    activated = true;
    await openCandidate();
    await accept();
    return true;
  } catch (_) {
    if (activated) {
      // Even if disposing a partially initialized session fails, the
      // persistent journal must be reverted before another profile opens.
      try {
        await close();
      } catch (_) {
        await rollback();
        rethrow;
      }
    }
    await rollback();
    await reopenPrevious();
    return false;
  }
}
