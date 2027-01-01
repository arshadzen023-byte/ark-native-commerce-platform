import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

/// Canonical child-media normalizer used by the Designer preview, published
/// Home renderer and child serializer. Empty image_url never masks a populated
/// video_url/source_url, and video MIME types are recognized independently of
/// the file extension.
Map<String, dynamic> normalizeDesignerBannerMedia(Map<dynamic, dynamic> source) {
  final item = Map<String, dynamic>.from(source);
  final mediaUrl = <dynamic>[
    item['media_url'],
    item['video_url'],
    item['image_url'],
    item['source_url'],
    item['url'],
    item['src'],
  ].map((value) => (value ?? '').toString().trim())
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');
  final kind = (item['type'] ?? item['media_type'] ?? item['mime_type'] ?? '')
      .toString()
      .toLowerCase();
  final isVideo = kind == 'video' ||
      kind.startsWith('video/') ||
      RegExp(r'\\.(mp4|m4v|mov|webm)(?:[?#].*)?
/// Grid tiles. Image and video children receive the same width/height contract.
class DesignerBannerMedia extends StatefulWidget {
  const DesignerBannerMedia({
    super.key,
    required this.url,
    this.mediaType = 'image',
    this.fit = 'contain',
    this.autoplay = false,
    this.loop = true,
    this.backgroundColor = Colors.black,
  });

  final String url;
  final String mediaType;
  final String fit;
  final bool autoplay;
  final bool loop;
  final Color backgroundColor;

  @override
  State<DesignerBannerMedia> createState() => _DesignerBannerMediaState();
}

class _DesignerBannerMediaState extends State<DesignerBannerMedia> {
  VideoPlayerController? _controller;
  bool _loading = false;
  String? _error;
  int _generation = 0;

  bool get _isVideo => widget.mediaType.toLowerCase() == 'video';

  BoxFit get _boxFit => switch (widget.fit.toLowerCase()) {
        'cover' => BoxFit.cover,
        'fill' => BoxFit.fill,
        'fit_width' => BoxFit.fitWidth,
        'fit_height' => BoxFit.fitHeight,
        _ => BoxFit.contain,
      };

  @override
  void initState() {
    super.initState();
    // Do not initialize every video in a long Home grid. The controller is
    // created only after the user taps Play, unless autoplay was explicitly set.
    if (_isVideo && widget.autoplay) {
      _initializeVideo(playAfterInit: true);
    }
  }

  @override
  void didUpdateWidget(covariant DesignerBannerMedia oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.mediaType != widget.mediaType ||
        oldWidget.autoplay != widget.autoplay ||
        oldWidget.loop != widget.loop) {
      if (_isVideo && widget.autoplay) {
        _initializeVideo(playAfterInit: true);
      } else {
        if (mounted) setState(() => _loading = false);
      }
    }
  }

  Future<void> _initializeVideo({bool playAfterInit = false}) async {
    final generation = ++_generation;
    final old = _controller;
    _controller = null;
    _error = null;
    if (old != null) {
      unawaited(old.dispose());
    }
    if (!_isVideo || widget.url.trim().isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final uri = Uri.tryParse(widget.url.trim());
    if (uri == null ||
        !const ['http', 'https'].contains(uri.scheme.toLowerCase()) ||
        uri.host.isEmpty) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Invalid video URL';
        });
      }
      return;
    }
    if (mounted) setState(() => _loading = true);
    final controller = VideoPlayerController.networkUrl(
      uri,
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    _controller = controller;
    try {
      await controller.initialize();
      await controller.setLooping(widget.loop);
      if (generation != _generation || !mounted) {
        await controller.dispose();
        return;
      }
      if (playAfterInit || widget.autoplay) {
        await controller.play();
      }
      setState(() => _loading = false);
    } catch (error) {
      await controller.dispose();
      if (generation != _generation || !mounted) return;
      setState(() {
        _controller = null;
        _loading = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _togglePlayback() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      await _initializeVideo(playAfterInit: true);
      return;
    }
    try {
      if (controller.value.isPlaying) {
        await controller.pause();
      } else {
        await controller.play();
      }
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) setState(() => _error = 'Video playback failed');
    }
  }

  Widget _image() => Image.network(
        widget.url,
        width: double.infinity,
        height: double.infinity,
        fit: _boxFit,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, __, ___) => const Center(
          child: Icon(Icons.broken_image_outlined, color: Colors.white70),
        ),
      );

  Widget _video() {
    final controller = _controller;
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (_error != null) {
      return const Center(
        child: Icon(Icons.videocam_off_outlined, color: Colors.white70),
      );
    }
    if (controller == null || !controller.value.isInitialized) {
      return Center(
        child: IconButton.filled(
          tooltip: 'Load and play video',
          style: IconButton.styleFrom(
            backgroundColor: Colors.black.withValues(alpha: .55),
            foregroundColor: Colors.white,
          ),
          onPressed: _togglePlayback,
          icon: const Icon(Icons.play_arrow_rounded, size: 30),
        ),
      );
    }
    final size = controller.value.size;
    final video = size.width > 0 && size.height > 0
        ? FittedBox(
            fit: _boxFit,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: VideoPlayer(controller),
            ),
          )
        : VideoPlayer(controller);
    return Stack(
      fit: StackFit.expand,
      alignment: Alignment.center,
      children: [
        video,
        Positioned(
          right: 8,
          bottom: 8,
          child: IconButton.filled(
            tooltip: controller.value.isPlaying ? 'Pause video' : 'Play video',
            style: IconButton.styleFrom(
              backgroundColor: Colors.black.withValues(alpha: .55),
              foregroundColor: Colors.white,
            ),
            onPressed: _togglePlayback,
            icon: Icon(
              controller.value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.url.trim().isEmpty) {
      return ColoredBox(
        color: widget.backgroundColor,
        child: const Center(child: Icon(Icons.image_outlined)),
      );
    }
    return ColoredBox(
      color: widget.backgroundColor,
      child: _isVideo ? _video() : _image(),
    );
  }

  @override
  void dispose() {
    _generation++;
    final controller = _controller;
    if (controller != null) unawaited(controller.dispose());
    super.dispose();
  }
}
, caseSensitive: false)
          .hasMatch(mediaUrl);
  item['media_type'] = isVideo ? 'video' : 'image';
  item['media_url'] = mediaUrl;
  item['source_url'] = mediaUrl;
  item['image_url'] = isVideo ? '' : mediaUrl;
  item['video_url'] = isVideo ? mediaUrl : '';
  return item;
}

/// One bounded native media surface for Designer preview and published Banner
/// Grid tiles. Image and video children receive the same width/height contract.
class DesignerBannerMedia extends StatefulWidget {
  const DesignerBannerMedia({
    super.key,
    required this.url,
    this.mediaType = 'image',
    this.fit = 'contain',
    this.autoplay = false,
    this.loop = true,
    this.backgroundColor = Colors.black,
  });

  final String url;
  final String mediaType;
  final String fit;
  final bool autoplay;
  final bool loop;
  final Color backgroundColor;

  @override
  State<DesignerBannerMedia> createState() => _DesignerBannerMediaState();
}

class _DesignerBannerMediaState extends State<DesignerBannerMedia> {
  VideoPlayerController? _controller;
  bool _loading = false;
  String? _error;
  int _generation = 0;

  bool get _isVideo => widget.mediaType.toLowerCase() == 'video';

  BoxFit get _boxFit => switch (widget.fit.toLowerCase()) {
        'cover' => BoxFit.cover,
        'fill' => BoxFit.fill,
        'fit_width' => BoxFit.fitWidth,
        'fit_height' => BoxFit.fitHeight,
        _ => BoxFit.contain,
      };

  @override
  void initState() {
    super.initState();
    // Do not initialize every video in a long Home grid. The controller is
    // created only after the user taps Play, unless autoplay was explicitly set.
    if (_isVideo && widget.autoplay) {
      _initializeVideo(playAfterInit: true);
    }
  }

  @override
  void didUpdateWidget(covariant DesignerBannerMedia oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.mediaType != widget.mediaType ||
        oldWidget.autoplay != widget.autoplay ||
        oldWidget.loop != widget.loop) {
      if (_isVideo && widget.autoplay) {
        _initializeVideo(playAfterInit: true);
      } else {
        if (mounted) setState(() => _loading = false);
      }
    }
  }

  Future<void> _initializeVideo({bool playAfterInit = false}) async {
    final generation = ++_generation;
    final old = _controller;
    _controller = null;
    _error = null;
    if (old != null) {
      unawaited(old.dispose());
    }
    if (!_isVideo || widget.url.trim().isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final uri = Uri.tryParse(widget.url.trim());
    if (uri == null ||
        !const ['http', 'https'].contains(uri.scheme.toLowerCase()) ||
        uri.host.isEmpty) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Invalid video URL';
        });
      }
      return;
    }
    if (mounted) setState(() => _loading = true);
    final controller = VideoPlayerController.networkUrl(
      uri,
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    _controller = controller;
    try {
      await controller.initialize();
      await controller.setLooping(widget.loop);
      if (generation != _generation || !mounted) {
        await controller.dispose();
        return;
      }
      if (playAfterInit || widget.autoplay) {
        await controller.play();
      }
      setState(() => _loading = false);
    } catch (error) {
      await controller.dispose();
      if (generation != _generation || !mounted) return;
      setState(() {
        _controller = null;
        _loading = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _togglePlayback() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      await _initializeVideo(playAfterInit: true);
      return;
    }
    try {
      if (controller.value.isPlaying) {
        await controller.pause();
      } else {
        await controller.play();
      }
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) setState(() => _error = 'Video playback failed');
    }
  }

  Widget _image() => Image.network(
        widget.url,
        width: double.infinity,
        height: double.infinity,
        fit: _boxFit,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, __, ___) => const Center(
          child: Icon(Icons.broken_image_outlined, color: Colors.white70),
        ),
      );

  Widget _video() {
    final controller = _controller;
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (_error != null) {
      return const Center(
        child: Icon(Icons.videocam_off_outlined, color: Colors.white70),
      );
    }
    if (controller == null || !controller.value.isInitialized) {
      return Center(
        child: IconButton.filled(
          tooltip: 'Load and play video',
          style: IconButton.styleFrom(
            backgroundColor: Colors.black.withValues(alpha: .55),
            foregroundColor: Colors.white,
          ),
          onPressed: _togglePlayback,
          icon: const Icon(Icons.play_arrow_rounded, size: 30),
        ),
      );
    }
    final size = controller.value.size;
    final video = size.width > 0 && size.height > 0
        ? FittedBox(
            fit: _boxFit,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: VideoPlayer(controller),
            ),
          )
        : VideoPlayer(controller);
    return Stack(
      fit: StackFit.expand,
      alignment: Alignment.center,
      children: [
        video,
        Positioned(
          right: 8,
          bottom: 8,
          child: IconButton.filled(
            tooltip: controller.value.isPlaying ? 'Pause video' : 'Play video',
            style: IconButton.styleFrom(
              backgroundColor: Colors.black.withValues(alpha: .55),
              foregroundColor: Colors.white,
            ),
            onPressed: _togglePlayback,
            icon: Icon(
              controller.value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.url.trim().isEmpty) {
      return ColoredBox(
        color: widget.backgroundColor,
        child: const Center(child: Icon(Icons.image_outlined)),
      );
    }
    return ColoredBox(
      color: widget.backgroundColor,
      child: _isVideo ? _video() : _image(),
    );
  }

  @override
  void dispose() {
    _generation++;
    final controller = _controller;
    if (controller != null) unawaited(controller.dispose());
    super.dispose();
  }
}
