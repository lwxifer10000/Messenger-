part of 'chat.dart';

const xftpLimit = 999900000;
int xftpWireSize(int size) => size + ((size + 262143) ~/ 262144) * 16;
final xftpId = RegExp(r'^[a-f0-9]{32}$');

class SxFile {
  final int item, file, size;
  final int? transferred;
  final String name, status, caption;
  final bool outgoing;
  final String? path;
  const SxFile(
    this.item,
    this.file,
    this.size,
    this.name,
    this.status,
    this.caption,
    this.outgoing,
    this.path, [
    this.transferred,
  ]);

  static SxFile? parse(Object? raw) {
    if (raw is! Map || raw['meta']?['itemDeleted'] != null) return null;
    final f = raw['file'],
        content = raw['content'],
        item = raw['meta']?['itemId'];
    if (f is! Map ||
        content is! Map ||
        f['fileProtocol'] != 'xftp' ||
        content['msgContent']?['type'] != 'file' ||
        !const {'sndMsgContent', 'rcvMsgContent'}.contains(content['type'])) {
      return null;
    }
    final id = f['fileId'], name = f['fileName'], size = f['fileSize'];
    final status = f['fileStatus']?['type'],
        text = content['msgContent']['text'];
    final path = f['fileSource']?['filePath'];
    if (item is! int ||
        item <= 0 ||
        id is! int ||
        id <= 0 ||
        name is! String ||
        !RegExp(r'^[a-f0-9]{32}\.mxf$').hasMatch(name) ||
        size is! int ||
        size <= 16 ||
        size > xftpWireSize(xftpLimit) ||
        status is! String ||
        text is! String ||
        !text.startsWith('X1.') ||
        text.length > 12000 ||
        (path != null && path != name)) {
      return null;
    }
    // Only expose byte counts for transfers with a matching encrypted size.
    // Unknown SDK variants, chunks and incomplete metadata stay indeterminate.
    final sending = content['type'] == 'sndMsgContent';
    final prefix = sending ? 'snd' : 'rcv';
    final progress = f['fileStatus']['${prefix}Progress'];
    final total = f['fileStatus']['${prefix}Total'];
    return SxFile(
      item,
      id,
      size,
      name,
      status,
      text,
      sending,
      path as String?,
      status == '${prefix}Transfer' && total is int && total == size &&
              progress is int && progress >= 0 && progress <= size
          ? progress : null,
    );
  }
}

extension SimplexFiles on SimplexChat {
  Future<void> configureFiles() async {
    final path = filesFolder!;
    if (!path.startsWith('/') || path.contains(RegExp(r'[\x00-\x1f]'))) {
      throw const SxException('sxRequestFailed');
    }
    await Directory('$path/tmp').create(recursive: true);
    await _ask('/_temp_folder $path/tmp', {'cmdOk'});
    await _ask('/_files_folder $path', {'cmdOk'});
    filesReady = true;
  }

  Future<SxFile> sendFile(int lane, String name, String caption, {
    Future<void> Function()? beforeSubmit,
  }) async {
    if (!running ||
        !filesReady ||
        lane <= 0 ||
        !RegExp(r'^[a-f0-9]{32}\.mxf$').hasMatch(name) ||
        !caption.startsWith('X1.') ||
        !SimplexChat._fitsMessage(caption)) {
      throw const SxException('sxRequestFailed');
    }
    // Check the actual sealed file before submitting it to the native SDK.
    final path = '$filesFolder/$name';
    final stat = await FileStat.stat(path);
    if (!running ||
        stat.type != FileSystemEntityType.file ||
        stat.size <= 16 ||
        stat.size > xftpWireSize(xftpLimit)) {
      throw const SxException('xftpLimit');
    }
    final msg = jsonEncode([
      {
        'fileSource': {'filePath': name},
        'msgContent': {'type': 'file', 'text': caption},
      },
    ]);
    // The durable intent must be written after local validation and before
    // the first SDK command. A missing command reply is ambiguous.
    if (beforeSubmit != null) await beforeSubmit();
    final result = await _ask(
      '/_send @$lane live=off ttl=default sign=off json $msg',
      {'newChatItems'},
    );
    final f = SxFile.parse(result['chatItems'].single['chatItem']);
    if (f == null || !f.outgoing || f.name != name || f.caption != caption) {
      throw const SxException('sxRequestFailed');
    }
    return f;
  }

  // Recover a missing send reply from the same native contact only. Bound
  // each pass and never advance the incoming message cursor or resend.
  Future<SxFile?> findSentFile(
    int lane, String name, int size, {
    required bool Function(String) matchesCaption,
    required bool Function() current,
    int? before,
    void Function(int)? continueBefore,
  }) async {
    if (lane <= 0 || !running || !filesReady ||
        (before != null && before <= 0)) {
      return null;
    }
    for (var page = 0; page < 3; page++) {
      if (!current()) return null;
      final range = before == null ? '' : 'before=$before ';
      final result = await _ask('/_get chat @$lane ${range}count=100', {'apiChat'});
      if (!current()) return null;
      final items = result['chat']['chatItems'] as List;
      for (final item in items.reversed) {
        final f = SxFile.parse(item);
        if (f != null && f.outgoing && f.name == name &&
            f.size == size && matchesCaption(f.caption)) {
          return f;
        }
      }
      if (items.length != 100) break;
      final first = items.first['meta']?['itemId'];
      if (first is! int || first <= 0 || (before != null && first >= before)) break;
      before = first;
      if (page == 2 && current()) continueBefore?.call(first);
    }
    return null;
  }

  Future<SxFile?> fileInfo(int lane, int item) async {
    if (lane <= 0 || item <= 0) return null;
    final r = await _ask('/_get item info @$lane $item', {'chatItemInfo'});
    final f = SxFile.parse(r['chatItem']['chatItem']);
    return f?.item == item ? f : null;
  }

  Future<void> receiveFile(SxFile f) async {
    if (!running || !filesReady || f.outgoing || f.status != 'rcvInvitation') {
      throw const SxException('sxRequestFailed');
    }
    // Never auto-approve relays outside the user's configured operator set.
    // The local file already contains the Messenger encrypted envelope.
    await _ask(
      '/freceive ${f.file} approved_relays=off encrypt=off inline=off',
      {'rcvFileAccepted', 'rcvFileAcceptedSndCancelled'},
    );
  }

  Future<void> cancelFile(int file) async {
    if (file > 0 && running) await _transport.command('/fcancel $file');
  }
}
