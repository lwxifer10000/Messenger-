part of 'private_vault_view.dart';

class VaultPreview extends StatefulWidget {
  const VaultPreview({
    super.key,
    required this.file,
    required this.read,
    required this.back,
  });
  final VaultFile file;
  final Future<Uint8List> Function() read;
  final VoidCallback back;
  @override
  State<VaultPreview> createState() => _PreviewState();
}

class _PreviewState extends State<VaultPreview> {
  final channel = ChatDocuments.channel;
  String get ext => widget.file.name.split('.').last.toLowerCase();
  graphics.Image? image;
  String? content;
  bool loading = true,
      failed = false,
      playing = false,
      video = false,
      polling = false;
  int page = 0, total = 1, texture = 0, duration = 0, position = 0;
  double ratio = 1;
  Timer? timer;
  @override
  void initState() {
    super.initState();
    unawaited(_load(0));
  }

  Future<void> _decode(Uint8List bytes) async {
    final buffer = await graphics.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await graphics.ImageDescriptor.encoded(buffer);
      try {
        final width = descriptor.width, height = descriptor.height;
        if (width * height > 100000000 || width <= 0 || height <= 0) {
          throw const FormatException();
        }
        final codec = await descriptor.instantiateCodec(
          targetWidth: width >= height ? width.clamp(1, 2048) : null,
          targetHeight: height > width ? height.clamp(1, 2048) : null,
        );
        try {
          final frame = await codec.getNextFrame();
          if (!mounted) {
            frame.image.dispose();
            return;
          }
          image?.dispose();
          image = frame.image;
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  Future<void> _load(int index) async {
    setState(() {
      loading = true;
      failed = false;
    });
    try {
      final bytes = await widget.read();
      try {
        if (!mounted) return;
        if ({'mp4', '3gp', 'm4v', 'mov', 'webm', 'mkv'}.contains(ext)) {
          video = true;
          final info = (await channel
              .invokeMapMethod<String, dynamic>('vaultMovie', {
                'action': 'open',
                'bytes': bytes,
              })
              .timeout(const Duration(seconds: 15)))!;
          if (!mounted) return;
          texture = info['texture'];
          duration = info['duration'];
          ratio = info['width'] / info['height'];
          timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
            if (!polling && playing) unawaited(_command('status'));
          });
        } else if (ext == 'pdf') {
          final result = (await channel.invokeMapMethod<String, dynamic>(
            'vaultPage',
            {'page': index, 'bytes': bytes},
          ))!;
          if (!mounted) return;
          total = result['pages'];
          page = index;
          await _decode(result['data']);
        } else if ({'docx', 'xlsx', 'epub'}.contains(ext)) {
          content = await channel.invokeMethod<String>('vaultText', {
            'page': 0,
            'bytes': bytes,
            'kind': ext,
          });
        } else if ({'txt', 'md', 'csv', 'log', 'json'}.contains(ext)) {
          if (bytes.length > 1000000) throw const FormatException();
          content = convert.utf8.decode(bytes);
        } else if ({
          'jpg',
          'jpeg',
          'png',
          'gif',
          'bmp',
          'webp',
          'heic',
          'heif',
          'avif',
        }.contains(ext)) {
          await _decode(bytes);
        } else {
          throw const FormatException();
        }
      } finally {
        bytes.fillRange(0, bytes.length, 0);
      }
    } catch (_) {
      failed = true;
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> _command(String action, [int? ms]) async {
    if (polling) return;
    polling = true;
    try {
      final state = (await channel.invokeMapMethod<String, dynamic>(
        'vaultMovie',
        {'action': action, 'ms': ms},
      ))!;
      if (mounted) {
        setState(() {
          playing = state['playing'];
          position = (state['position'] as int).clamp(0, duration);
        });
      }
    } catch (_) {
      timer?.cancel();
      if (mounted) setState(() => failed = true);
    } finally {
      polling = false;
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    image?.dispose();
    if (video) {
      unawaited(
        channel
            .invokeMethod<void>('vaultMovie', {'action': 'close'})
            .catchError((Object e) {
              diagLog('vault player close ${e.runtimeType}');
            }),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.rc.bg,
    child: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                RBtn(text: _l('Back', 'Înapoi'), sm: true, onTap: widget.back),
              ],
            ),
            if (content != null && {'docx', 'xlsx', 'epub'}.contains(ext))
              RHint(
                _l(
                  'Text preview · layout may differ',
                  'Previzualizare text · aspectul poate diferi',
                ),
              ),
            Expanded(
              child: loading
                  ? const Center(child: CircularProgressIndicator())
                  : failed
                  ? Center(
                      child: Text(
                        _l(
                          'Preview unavailable for this file.',
                          'Previzualizare indisponibilă pentru acest fișier.',
                        ),
                      ),
                    )
                  : video
                  ? Center(
                      child: AspectRatio(
                        aspectRatio: ratio,
                        child: Texture(textureId: texture),
                      ),
                    )
                  : content != null
                  ? SingleChildScrollView(child: Text(content!))
                  : InteractiveViewer(
                      key: ValueKey(page),
                      maxScale: 6,
                      child: Center(
                        child: RawImage(image: image, fit: BoxFit.contain),
                      ),
                    ),
            ),
            if (!loading && !failed && video)
              Row(
                children: [
                  RBtn(
                    sm: true,
                    text: playing ? _l('Pause', 'Pauză') : _l('Play', 'Redă'),
                    onTap: () => _command(playing ? 'pause' : 'play'),
                  ),
                  Expanded(
                    child: Slider(
                      value: position.toDouble(),
                      max: duration.toDouble(),
                      onChanged: (v) => setState(() => position = v.round()),
                      onChangeEnd: (v) => _command('seek', v.round()),
                    ),
                  ),
                ],
              ),
            if (total > 1 && !loading)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  RBtn(
                    sm: true,
                    text: '‹',
                    onTap: page > 0 ? () => _load(page - 1) : null,
                  ),
                  Text('${page + 1} / $total'),
                  RBtn(
                    sm: true,
                    text: '›',
                    onTap: page + 1 < total ? () => _load(page + 1) : null,
                  ),
                ],
              ),
          ],
        ),
      ),
    ),
  );
}

// Avoid placing decrypted video frames in the process-wide Flutter image cache.
class _PrivateFrame extends StatefulWidget {
  const _PrivateFrame(this.frame);
  final Uint8List frame;
  @override
  State<_PrivateFrame> createState() => _PrivateFrameState();
}

class _PrivateFrameState extends State<_PrivateFrame> {
  graphics.Image? image;
  int rotation = 0;
  bool decoding = false;
  @override
  void initState() {
    super.initState();
    unawaited(_decode());
  }

  @override
  void didUpdateWidget(_PrivateFrame old) {
    super.didUpdateWidget(old);
    if (old.frame != widget.frame && !decoding) unawaited(_decode());
  }

  Future<void> _decode() async {
    decoding = true;
    final frame = widget.frame;
    try {
      final buf = await graphics.ImmutableBuffer.fromUint8List(
        Uint8List.sublistView(frame, 1),
      );
      try {
        final desc = await graphics.ImageDescriptor.encoded(buf);
        try {
          if (desc.width > 2048 || desc.height > 2048) return;
          final codec = await desc.instantiateCodec();
          try {
            final next = (await codec.getNextFrame()).image;
            if (!mounted) {
              next.dispose();
              return;
            }
            image?.dispose();
            setState(() {
              image = next;
              rotation = frame.first;
            });
          } finally {
            codec.dispose();
          }
        } finally {
          desc.dispose();
        }
      } finally {
        buf.dispose();
      }
    } catch (error) {
      diagLog('secondary frame rejected ${error.runtimeType}');
    } finally {
      decoding = false;
    }
  }

  @override
  void dispose() {
    image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 220,
    child: RotatedBox(
      quarterTurns: rotation,
      child: RawImage(image: image, fit: BoxFit.contain),
    ),
  );
}
