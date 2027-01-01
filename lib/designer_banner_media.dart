import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

/// Returns the first usable media URL in the native Designer child contract.
/// Video uploads store an empty image_url, so source_url must not be hidden by
/// the null-coalescing operator when video_url is present.
String designerChildMediaUrl(dynamic value) {
  if (value is! Map) return '';
  final type = (value['type'] ?? 'image').toString().toLowerCase();
  final keys = type == 'video'
      ? const ['video_url', 'source_url', 'url', 'image_url']
      : const ['image_url', 'source_url', 'url', 'video_url'];
  for (final key in keys) {
    final url = (value[key] ?? '').toString().trim();
    if (url.isNotEmpty) return url;
  }
  return '';
}

/// Detects WordPress video children using both MIME metadata and file URLs.
bool designerChildIsVideo(dynamic value) {
  if (value is! Map) return false;
  final type = (value['type'] ?? '').toString().toLowerCase();
  final mime = (value['mime_type'] ?? '').toString().toLowerCase();
  final url = designerChildMediaUrl(value);
  return type == 'video' ||
      mime.startsWith('video/') ||
      RegExp(r'\.(mp4|m4v|mov|webm|m3u8)(?:[?#].*)?$', caseSensitive: false)
          .hasMatch(url);
}

/// One size-aware media surface for Banner Grid/List/Scroll/Slider previews and
/// the published renderer. The parent owns the card slot; this widget only
/// paints its image/video within the width and height supplied to it.
class DesignerBannerMedia extends StatefulWidget {
  const DesignerBannerMedia({
    super.key,
    required this.url,
    required this.isVideo,
    this.width = double.infinity,
    required this.height,
    this.fit = BoxFit.cover,
    this.autoplay = true,
    this.loop = true,
    this.muted = true,
    this.cacheWidth,
    this.backgroundColor = const Color(0xFFECE8F3),
  });

  final String url;
  final bool isVideo;
  final double width;
  final double height;
  final BoxFit fit;
  final bool autoplay;
  final bool loop;
  final bool muted;
  final int? cacheWidth;
  final Color backgroundColor;

  @override
  State<DesignerBannerMedia> createState() => _DesignerBannerMediaState();
}

class _DesignerBannerMediaState extends State<DesignerBannerMedia> {
  VideoPlayerController? _controller;
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (widget.isVideo && widget.url.isNotEmpty) _initializeVideo();
  }

  @override
  void didUpdateWidget(covariant DesignerBannerMedia oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.isVideo != widget.isVideo) {
      final previous = _controller;
      _controller = null;
      _loading = false;
      _failed = false;
      previous?.dispose();
      if (widget.isVideo && widget.url.isNotEmpty) _initializeVideo();
    }
  }

  Future<void> _initializeVideo() async {
    if (_loading) return;
    _loading = true;
    final controller = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    _controller = controller;
    try {
      await controller.initialize();
      await controller.setLooping(widget.loop);
      if (widget.muted) await controller.setVolume(0);
      if (widget.autoplay) await controller.play();
    } catch (_) {
      _failed = true;
    } finally {
      _loading = false;
    }
    if (mounted && identical(_controller, controller)) setState(() {});
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Widget _frame(Widget child) => SizedBox(
        width: widget.width,
        height: widget.height,
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    if (widget.url.isEmpty) {
      return _frame(
        ColoredBox(
          color: widget.backgroundColor,
          child: const Center(child: Icon(Icons.image_outlined)),
        ),
      );
    }
    if (!widget.isVideo) {
      return _frame(
        Image.network(
          widget.url,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
          cacheWidth: widget.cacheWidth,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => ColoredBox(
            color: widget.backgroundColor,
            child: const Center(child: Icon(Icons.broken_image_outlined)),
          ),
        ),
      );
    }
    final controller = _controller;
    if (_failed) {
      return _frame(
        ColoredBox(
          color: widget.backgroundColor,
          child: const Center(
            child: Icon(Icons.videocam_off_outlined),
          ),
        ),
      );
    }
    if (controller == null || !controller.value.isInitialized) {
      return _frame(
        ColoredBox(
          color: widget.backgroundColor,
          child: const Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      );
    }
    final videoSize = controller.value.size;
    final sourceWidth = videoSize.width > 0 ? videoSize.width : 16.0;
    final sourceHeight = videoSize.height > 0 ? videoSize.height : 9.0;
    return _frame(
      ClipRect(
        child: FittedBox(
          fit: widget.fit,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(
            width: sourceWidth,
            height: sourceHeight,
            child: VideoPlayer(controller),
          ),
        ),
      ),
    );
  }
}
