/// Called only after authenticated decryption of the whole private file.
/// Persist the obligation with the message before handing it to the SMP
/// receipt queue. Retrying after a crash uses the same peer and message ID.
Future<void> commitVerifiedXftp(
  Map<String, Object?> row, {
  required Future<void> Function() persist,
  required Future<void> Function() enqueue,
}) async {
  if (row['xfSaved'] != true) {
    final prior = {
      for (final key in ['xfFailed', 'xfDownloading'])
        if (row.containsKey(key)) key: row[key],
    };
    row.remove('xfFailed');
    row.remove('xfDownloading');
    row['xfSaved'] = true;
    row['xfReceiptPending'] = true;
    try {
      await persist();
    } catch (_) {
      row.remove('xfSaved');
      row.remove('xfReceiptPending');
      row.addAll(prior);
      rethrow;
    }
  }
  if (row['xfReceiptPending'] != true) return;
  await enqueue();
  row.remove('xfReceiptPending');
  try {
    await persist();
  } catch (_) {
    row['xfReceiptPending'] = true;
    rethrow;
  }
}
