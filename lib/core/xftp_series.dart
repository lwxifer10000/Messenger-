part of 'messenger_core.dart';

/// Local vault only. The series' random X1 identifier and the highest
/// attempted ordinal are independent of the mutable chat history window.
/// No picker URI, plaintext byte, or file fingerprint goes to SimpleX.
class XftpCheckpoint {
  final String peer;
  final XftpPart first;
  final String digest;
  final int attempted;

  XftpCheckpoint._(this.peer, this.first, this.digest, this.attempted);

  static String key(XftpPart part) => 'xftp229/${part.at(0).id}';

  static XftpCheckpoint create(String peer, XftpPart part, Uint8List hashes) {
    if (hashes.length != part.count * 32) throw const SxException('xftpError');
    return XftpCheckpoint._(peer, part.at(0), c.sha256.convert(hashes).toString(), 0);
  }

  static XftpCheckpoint? read(Object? data, String peer, XftpPart part) {
    if (data is! Map || data['peer'] != peer || data['group'] != part.group ||
        data['name'] != part.name || data['total'] != part.total) {
      return null;
    }
    final attempted = data['attempted'], digest = data['digest'];
    if (attempted is! int || attempted < 1 || attempted > part.count ||
        digest is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(digest)) {
      return null;
    }
    return XftpCheckpoint._(peer, part.at(0), digest, attempted);
  }

  Map<String, Object?> record(int count) {
    if (count < attempted || count > first.count) {
      throw const SxException('xftpError');
    }
    return {
      'peer': peer, 'group': first.group, 'name': first.name,
      'total': first.total, 'digest': digest, 'attempted': count,
    };
  }

  bool matches(Uint8List hashes) => hashes.length == first.count * 32 &&
      c.sha256.convert(hashes).toString() == digest;

  /// A deleted or detached item cannot become permission to resend it.
  /// Only a contiguous prefix of confirmed SDK uploads may be skipped.
  int next(List<Map?> rows) {
    if (rows.length != first.count) throw const SxException('xftpIncomplete');
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      if (i >= attempted) {
        if (row != null) throw const SxException('xftpIncomplete');
        continue;
      }
      if (row == null || !first.at(i).matchesRow(row, peer, true) ||
          row['xfDetached'] == true || row['xfPlan229'] != true) {
        throw const SxException('xftpIncomplete');
      }
      if (!const {'delivered', 'xftpSent'}.contains(row['status']) ||
          row['xfIntent'] != null) {
        throw const SxException('xftpStillPending');
      }
    }
    return attempted;
  }
}

/// Data for one chat card. Never retain cryptographic keys or file paths
/// for rows outside the visible history page.
class XftpSeriesStatus {
  final XftpPart first;
  final bool outgoing;
  final Map<int, ({int percent, bool complete, bool delivered,
      bool broken, bool unknown, bool resumable})> _pieces = {};

  XftpSeriesStatus(XftpPart part, this.outgoing) : first = part.at(0);
  int get known => _pieces.length;
  int get complete => _pieces.values.where((s) => s.complete).length;
  bool get allDelivered => _pieces.values.where((s) => s.delivered).length == first.count;
  bool get broken => _pieces.values.any((s) => s.broken);
  bool get unknown => _pieces.values.any((s) => s.unknown);
  bool get resumable => outgoing && !broken && known < first.count &&
      _pieces.values.any((s) => s.resumable);
  int get percent {
    var bytes = 0;
    for (final entry in _pieces.entries) {
      bytes += first.at(entry.key).size * entry.value.percent;
    }
    return min(complete == first.count ? 100 : 99, bytes ~/ first.total);
  }

  XftpSeriesStatus copy() =>
      XftpSeriesStatus(first, outgoing).._pieces.addAll(_pieces);

  void add(Map row, String peer, {int percent = 0}) {
    final part = XftpPart.fromRow(row);
    if (part == null || part.group != first.group || part.total != first.total ||
        part.name != first.name || row['chatId'] != peer ||
        row['from'] != (outgoing ? 'me' : peer)) {
      return;
    }
    final complete = outgoing
        ? const {'xftpSent', 'delivered'}.contains(row['status'])
        : row['xfSaved'] == true;
    final broken = row['xfInvalid'] == true || row['attachmentMissing'] == true ||
        (row['xfDetached'] == true && row['xfSaved'] != true) ||
        row['status'] == 'xftpFailed';
    _pieces[part.index] = (
      complete: complete && !broken,
      percent: broken ? 0 : complete ? 100 : max(0, min(percent, 99)),
      delivered: row['status'] == 'delivered',
      broken: broken,
      unknown: row['status'] == 'xftpUnknown',
      resumable: row['xfPlan229'] == true,
    );
  }
}
