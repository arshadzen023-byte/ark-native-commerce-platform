import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:lottie/lottie.dart';

/// Shared animation loader for the Designer preview and the live order page.
/// Downloaded bytes are reused across order confirmations, avoiding a second
/// network fetch when a customer opens the receipt again.
class OrderConfirmationAnimation extends StatelessWidget {
  const OrderConfirmationAnimation({
    super.key,
    required this.url,
    required this.type,
    required this.height,
    required this.repeat,
    required this.accentColor,
    this.fit = BoxFit.contain,
  });

  final String url;
  final String type;
  final double height;
  final bool repeat;
  final Color accentColor;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final normalizedUrl = url.trim();
    final safeHeight = height.clamp(60.0, 420.0).toDouble();
    if (normalizedUrl.isEmpty) {
      return SizedBox(
        height: safeHeight,
        child: Center(
          child: Icon(Icons.verified_rounded, color: accentColor, size: 76),
        ),
      );
    }
    return SizedBox(
      height: safeHeight,
      width: double.infinity,
      child: _OrderAnimationLoader(
        key: ValueKey<String>(normalizedUrl + '|' + type),
        url: normalizedUrl,
        type: type,
        repeat: repeat,
        accentColor: accentColor,
        fit: fit,
      ),
    );
  }
}

class _OrderAnimationBytes {
  static final Map<String, Future<Uint8List>> _cache = <String, Future<Uint8List>>{};

  static Future<Uint8List> load(String url) {
    final existing = _cache[url];
    if (existing != null) return existing;

    // Keep a small in-memory cache: animations are generally reused between
    // repeat orders, but a store may publish a new URL at any time.
    if (_cache.length >= 12) _cache.remove(_cache.keys.first);
    final future = _download(url);
    _cache[url] = future;
    future.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {
        _cache.remove(url);
      },
    );
    return future;
  }

  static Future<Uint8List> _download(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || (uri.scheme != 'https' && uri.scheme != 'http')) {
      throw const FormatException('The animation URL must be an absolute HTTP or HTTPS URL.');
    }
    final response = await http.get(
      uri,
      headers: const {'Accept': 'application/json,image/*,*/*'},
    ).timeout(const Duration(seconds: 25));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Animation download failed (HTTP ' + response.statusCode.toString() + ').');
    }
    if (response.bodyBytes.isEmpty || response.bodyBytes.length > 20 * 1024 * 1024) {
      throw const FormatException('The animation file is empty or larger than 20 MB.');
    }
    return Uint8List.fromList(response.bodyBytes);
  }
}

class _OrderAnimationLoader extends StatelessWidget {
  const _OrderAnimationLoader({
    super.key,
    required this.url,
    required this.type,
    required this.repeat,
    required this.accentColor,
    required this.fit,
  });

  final String url;
  final String type;
  final bool repeat;
  final Color accentColor;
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
        child: Icon(Icons.animation_outlined, color: accentColor, size: 54),
      );

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
        future: _OrderAnimationBytes.load(url),
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) return _placeholder();
          if (snapshot.hasError || !snapshot.hasData) return _fallback();

          final bytes = snapshot.data!;
          if (type == 'image') {
            return _AnimatedMediaImage(
              key: ValueKey<String>(url),
              bytes: bytes,
              repeat: repeat,
              fit: fit,
              accentColor: accentColor,
            );
          }
          return Lottie.memory(
            bytes,
            key: ValueKey<String>(url),
            fit: fit,
            repeat: repeat,
            frameRate: FrameRate.composition,
            errorBuilder: (_, __, ___) => _fallback(),
          );
        },
      );
}

/// Decodes image/GIF frames explicitly so the Repeat Animation switch controls
/// GIF playback too. Image.network always loops animated GIFs and therefore
/// cannot honor the store's repeat=false setting.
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
      final codec = await ui.instantiateImageCodec(
        widget.bytes,
        targetWidth: 1200,
      );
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
        child: Icon(Icons.broken_image_outlined, color: widget.accentColor, size: 54),
      );
    }
    return Center(
      child: RawImage(
        image: _frame,
        fit: widget.fit,
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}
