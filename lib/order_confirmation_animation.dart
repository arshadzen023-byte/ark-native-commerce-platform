import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:lottie/lottie.dart';
import 'package:path_provider/path_provider.dart';

/// Cached animation widget shared by Designer preview and the order receipt.
/// A disk cache keeps uploaded media warm across app launches.
class OrderConfirmationAnimation extends StatelessWidget {
  const OrderConfirmationAnimation({
    super.key,
    required this.url,
    required this.type,
    required this.height,
    required this.repeat,
    required this.accentColor,
    this.cacheKey = '',
    this.fit = BoxFit.contain,
  });

  final String url;
  final String type;
  final double height;
  final bool repeat;
  final Color accentColor;
  final String cacheKey;
  final BoxFit fit;

  static Future<void> prefetch(String url, {String cacheKey = ''}) async {
    if (url.trim().isEmpty) return;
    try {
      await _OrderAnimationBytes.load(url, cacheKey: cacheKey);
    } catch (_) {
      // The widget displays a non-blocking media error state.
    }
  }

  static Future<void> invalidate(String url, {String cacheKey = ''}) =>
      _OrderAnimationBytes.invalidate(url, cacheKey: cacheKey);

  @override
  Widget build(BuildContext context) {
    final normalizedUrl = url.trim();
    final safeHeight = height.clamp(60.0, 420.0).toDouble();
    if (normalizedUrl.isEmpty) return const SizedBox.shrink();

    return SizedBox(
      height: safeHeight,
      width: double.infinity,
      child: _OrderAnimationLoader(
        key: ValueKey<String>(normalizedUrl + '|' + type + '|' + cacheKey),
        url: normalizedUrl,
        type: type,
        repeat: repeat,
        accentColor: accentColor,
        cacheKey: cacheKey,
        fit: fit,
      ),
    );
  }
}

class _OrderAnimationBytes {
  static final Map<String, Future<Uint8List>> _memory =
      <String, Future<Uint8List>>{};
  static const int _maxBytes = 20 * 1024 * 1024;
  static const int _maxDiskEntries = 12;

  static String _identity(String url, String cacheKey) =>
      url.trim() + '|' + cacheKey.trim();

  static String _filename(String identity) {
    // Stable FNV-1a key: cache filenames must remain the same after app restart.
    var hash = 0x811c9dc5;
    for (final unit in identity.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return 'order_animation_' + hash.toRadixString(16) + '.bin';
  }

  static Future<Directory> _directory() async {
    final root = await getTemporaryDirectory();
    final directory = Directory(root.path + Platform.pathSeparator + 'ark_order_animations');
    if (!await directory.exists()) await directory.create(recursive: true);
    return directory;
  }

  static Future<File> _fileFor(String identity) async {
    final directory = await _directory();
    return File(directory.path + Platform.pathSeparator + _filename(identity));
  }

  static Future<Uint8List> load(String url, {String cacheKey = ''}) {
    final identity = _identity(url, cacheKey);
    final existing = _memory[identity];
    if (existing != null) return existing;

    final future = _loadUncached(url.trim(), identity);
    _memory[identity] = future;
    future.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {
        _memory.remove(identity);
      },
    );
    return future;
  }

  static Future<void> invalidate(String url, {String cacheKey = ''}) async {
    final identity = _identity(url, cacheKey);
    _memory.remove(identity);
    try {
      final file = await _fileFor(identity);
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Cache invalidation must not block removing a published animation.
    }
  }

  static Future<Uint8List> _loadUncached(String url, String identity) async {
    final cachedFile = await _fileFor(identity);
    try {
      if (await cachedFile.exists()) {
        final size = await cachedFile.length();
        if (size > 0 && size <= _maxBytes) {
          final bytes = await cachedFile.readAsBytes();
          if (bytes.isNotEmpty) return bytes;
        } else {
          await cachedFile.delete();
        }
      }
    } catch (_) {
      // Fall through to a fresh download if the local cache is unavailable.
    }

    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme ||
        (uri.scheme != 'https' && uri.scheme != 'http') || uri.host.isEmpty) {
      throw const FormatException('Animation URL must be an absolute HTTP or HTTPS URL.');
    }

    final response = await http.get(
      uri,
      headers: const {'Accept': 'application/json,image/*,*/*'},
    ).timeout(const Duration(seconds: 18));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Animation download failed (HTTP ' +
          response.statusCode.toString() + ').');
    }
    final bytes = response.bodyBytes;
    if (bytes.isEmpty || bytes.length > _maxBytes) {
      throw const FormatException('Animation file is empty or larger than 20 MB.');
    }

    try {
      await cachedFile.writeAsBytes(bytes, flush: true);
      await _trimDiskCache(await _directory(), keep: cachedFile.path);
    } catch (_) {
      // The downloaded bytes still render even when disk writes are unavailable.
    }
    return Uint8List.fromList(bytes);
  }

  static Future<void> _trimDiskCache(Directory directory, {required String keep}) async {
    try {
      final files = <File>[];
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.bin')) files.add(entity);
      }
      if (files.length <= _maxDiskEntries) return;
      final dated = <MapEntry<File, DateTime>>[];
      for (final file in files) {
        if (file.path == keep) continue;
        dated.add(MapEntry(file, await file.lastModified()));
      }
      dated.sort((a, b) => a.value.compareTo(b.value));
      var remaining = files.length;
      for (final entry in dated) {
        if (remaining <= _maxDiskEntries) break;
        await entry.key.delete();
        remaining -= 1;
      }
    } catch (_) {
      // Cache cleanup is best-effort.
    }
  }
}

class _OrderAnimationLoader extends StatelessWidget {
  const _OrderAnimationLoader({
    super.key,
    required this.url,
    required this.type,
    required this.repeat,
    required this.accentColor,
    required this.cacheKey,
    required this.fit,
  });

  final String url;
  final String type;
  final bool repeat;
  final Color accentColor;
  final String cacheKey;
  final BoxFit fit;

  Widget _placeholder() => Center(
    child: SizedBox(
      width: 24,
      height: 24,
      child: CircularProgressIndicator(
        strokeWidth: 2.4,
        valueColor: AlwaysStoppedAnimation<Color>(accentColor),
      ),
    ),
  );

  Widget _fallback() => Center(
    child: Icon(Icons.broken_image_outlined, color: accentColor, size: 42),
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _OrderAnimationBytes.load(url, cacheKey: cacheKey),
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) return _placeholder();
      if (snapshot.hasError || !snapshot.hasData) return _fallback();

      final bytes = snapshot.data!;
      if (type == 'image') {
        return _AnimatedMediaImage(
          key: ValueKey<String>(url + '|' + cacheKey),
          bytes: bytes,
          repeat: repeat,
          fit: fit,
          accentColor: accentColor,
        );
      }
      return Lottie.memory(
        bytes,
        key: ValueKey<String>(url + '|' + cacheKey),
        fit: fit,
        repeat: repeat,
        frameRate: FrameRate.composition,
        errorBuilder: (_, __, ___) => _fallback(),
      );
    },
  );
}

/// Decodes GIF frames explicitly so Repeat Animation works for GIF as well.
class _AnimatedMediaImage extends StatefulWidget {
  const _AnimatedMediaImage({
    super.key,
    required this.bytes,
    required this.repeat,
    required this.fit,
    required this.accentColor,
  });

  final Uint8List bytes;
  final bool repeat;
  final BoxFit fit;
  final Color accentColor;

  @override
  State<_AnimatedMediaImage> createState() => _AnimatedMediaImageState();
}

class _AnimatedMediaImageState extends State<_AnimatedMediaImage> {
  ui.Codec? _codec;
  ui.Image? _frame;
  Timer? _timer;
  int _frameIndex = 0;
  bool _loading = true;
  bool _stopped = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(covariant _AnimatedMediaImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repeat != widget.repeat) {
      if (widget.repeat && _stopped && _codec != null) {
        _frameIndex = 0;
        _stopped = false;
        _timer?.cancel();
        _decodeNextFrame();
      }
    }
  }

  Future<void> _start() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.bytes, targetWidth: 1000);
      if (!mounted) {
        codec.dispose();
        return;
      }
      _codec = codec;
      _frameIndex = 0;
      await _decodeNextFrame();
    } catch (error) {
      if (mounted) setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  Future<void> _decodeNextFrame() async {
    final codec = _codec;
    if (codec == null || !mounted) return;
    try {
      final next = await codec.getNextFrame();
      if (!mounted) {
        next.image.dispose();
        return;
      }
      final previous = _frame;
      setState(() {
        _frame = next.image;
        _frameIndex += 1;
        _loading = false;
        _error = null;
      });
      previous?.dispose();

      if (codec.frameCount > 1 && (_frameIndex < codec.frameCount || widget.repeat)) {
        final milliseconds = next.duration.inMilliseconds;
        final delay = Duration(milliseconds: milliseconds < 16 ? 16 : milliseconds);
        _timer?.cancel();
        _timer = Timer(delay, _decodeNextFrame);
      } else {
        _stopped = true;
      }
    } catch (error) {
      if (mounted) setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _frame?.dispose();
    _codec?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(
            strokeWidth: 2.4,
            valueColor: AlwaysStoppedAnimation<Color>(widget.accentColor),
          ),
        ),
      );
    }
    if (_error != null || _frame == null) {
      return Center(
        child: Icon(Icons.broken_image_outlined, color: widget.accentColor, size: 42),
      );
    }
    return Center(
      child: RawImage(image: _frame, fit: widget.fit, filterQuality: FilterQuality.medium),
    );
  }
}
