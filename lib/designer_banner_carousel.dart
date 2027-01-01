import 'dart:async';
import 'package:flutter/material.dart';

/// Native carousel used by the published ARK Designer banner section.
class ArkDesignerBannerCarousel extends StatefulWidget {
  const ArkDesignerBannerCarousel({
    super.key,
    required this.slides,
    required this.height,
    this.radius = 16,
    this.autoplay = true,
    this.interval = const Duration(seconds: 4),
    this.pauseOnInteraction = true,
    this.showDots = true,
    this.showArrows = true,
    this.fade = false,
    this.viewFraction = 1,
    this.elevation = 0,
    this.mediaHeight,
    this.mediaWidthFactor = 1,
    this.cardBackground = Colors.transparent,
    this.titleAlignment = TextAlign.left,
    this.titleFontSize = 16,
    this.titleFontWeight = FontWeight.w700,
    this.titleColor = Colors.white,
    this.onTap,
    this.onSlideTap,
  });

  final List<Map<String, dynamic>> slides;
  final double height;
  final double radius;
  final bool autoplay;
  final Duration interval;
  final bool pauseOnInteraction;
  final bool showDots;
  final bool showArrows;
  final bool fade;
  final double viewFraction;
  final double elevation;
  final double? mediaHeight;
  final double mediaWidthFactor;
  final Color cardBackground;
  final TextAlign titleAlignment;
  final double titleFontSize;
  final FontWeight titleFontWeight;
  final Color titleColor;
  final VoidCallback? onTap;
  final ValueChanged<Map<String, dynamic>>? onSlideTap;

  @override
  State<ArkDesignerBannerCarousel> createState() => _ArkDesignerBannerCarouselState();
}

class _ArkDesignerBannerCarouselState extends State<ArkDesignerBannerCarousel> {
  late PageController _controller;
  Timer? _timer;
  int _index = 0;
  bool _interactionPaused = false;
  Offset? _pointerStart;
  int? _activePointer;

  @override
  void initState() {
    super.initState();
    _controller = PageController(viewportFraction: widget.viewFraction.clamp(.4, 1));
    _startTimer();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _precacheVisibleSlides();
  }

  void _precacheVisibleSlides() {
    final width = (MediaQuery.of(context).size.width *
        MediaQuery.of(context).devicePixelRatio).round().clamp(320, 2048);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Preload the first visible slides only. The rest are loaded lazily as
      // the user reaches them, keeping initial Home startup light.
      for (final slide in widget.slides.take(3)) {
        final url = (slide['image_url'] ?? slide['source_url'] ?? slide['url'] ?? '').toString().trim();
        if (url.isNotEmpty) {
          precacheImage(ResizeImage(NetworkImage(url), width: width), context);
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant ArkDesignerBannerCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.autoplay != widget.autoplay ||
        oldWidget.interval != widget.interval ||
        oldWidget.slides.length != widget.slides.length ||
        oldWidget.pauseOnInteraction != widget.pauseOnInteraction) {
      _startTimer();
    }
    final oldImageSet = oldWidget.slides
        .map((slide) => (slide['image_url'] ?? slide['source_url'] ?? slide['url'] ?? '').toString())
        .join('|');
    final newImageSet = widget.slides
        .map((slide) => (slide['image_url'] ?? slide['source_url'] ?? slide['url'] ?? '').toString())
        .join('|');
    if (oldImageSet != newImageSet) _precacheVisibleSlides();
    if (oldWidget.viewFraction != widget.viewFraction) {
      final next = PageController(
        initialPage: _index,
        viewportFraction: widget.viewFraction.clamp(.4, 1),
      );
      final previous = _controller;
      _controller = next;
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
    if (_index >= widget.slides.length) {
      _index = widget.slides.isEmpty ? 0 : widget.slides.length - 1;
    }
  }

  void _startTimer() {
    _timer?.cancel();
    if (!widget.autoplay || widget.slides.length < 2) return;
    _timer = Timer.periodic(widget.interval, (_) {
      if (!mounted || (widget.pauseOnInteraction && _interactionPaused)) return;
      final next = (_index + 1) % widget.slides.length;
      _goTo(next);
    });
  }

  void _goTo(int index) {
    if (!mounted || widget.slides.isEmpty) return;
    setState(() => _index = index);
    if (widget.fade) {
      _controller.animateToPage(index, duration: const Duration(milliseconds: 280), curve: Curves.easeInOut);
    } else {
      _controller.animateToPage(index, duration: const Duration(milliseconds: 360), curve: Curves.easeOutCubic);
    }
  }

  void _touchPause(bool paused) {
    if (!widget.pauseOnInteraction) return;
    setState(() => _interactionPaused = paused);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.slides.isEmpty) return SizedBox(height: widget.height);
    final viewport = PageView.builder(
      key: const ValueKey('ark-designer-banner-preview-page-view'),
      controller: _controller,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: widget.slides.length,
      onPageChanged: (value) {
        setState(() => _index = value);
        final slide = widget.slides[value];
        final url = (slide['image_url'] ?? slide['source_url'] ?? slide['url'] ?? '').toString().trim();
        if (url.isNotEmpty) {
          final width = (MediaQuery.of(context).size.width * MediaQuery.of(context).devicePixelRatio)
              .round().clamp(320, 2048);
          precacheImage(ResizeImage(NetworkImage(url), width: width), context);
        }
      },
      itemBuilder: (context, index) {
        final slide = widget.slides[index];
        final image = (slide['image_url'] ?? slide['source_url'] ?? slide['url'] ?? '').toString();
        final title = (slide['title'] ?? '').toString();
        final radius = BorderRadius.circular(widget.radius);
        final mediaHeight = (widget.mediaHeight ?? widget.height)
            .clamp(40.0, widget.height).toDouble();
        final media = SizedBox(
          width: double.infinity,
          height: mediaHeight,
          child: ClipRRect(
            borderRadius: radius,
            child: Stack(fit: StackFit.expand, children: [
              image.isEmpty
                  ? const ColoredBox(color: Color(0xFFECE8F3))
                  : Image.network(
                      image,
                      fit: BoxFit.cover,
                      cacheWidth: (MediaQuery.of(context).size.width *
                          MediaQuery.of(context).devicePixelRatio).round().clamp(320, 2048),
                      gaplessPlayback: true,
                      errorBuilder: (_, __, ___) => const ColoredBox(
                        color: Color(0xFFECE8F3),
                        child: Center(child: Icon(Icons.broken_image_outlined)),
                      )),
              if (title.isNotEmpty)
                Align(
                  alignment: Alignment.bottomLeft,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    color: Colors.black.withValues(alpha: .38),
                    child: Text(title, textAlign: widget.titleAlignment, style: TextStyle(color: widget.titleColor, fontSize: widget.titleFontSize, fontWeight: widget.titleFontWeight)),
                  ),
                ),
            ]),
          ),
        );
        final card = Material(
          elevation: widget.elevation.clamp(0.0, 40.0).toDouble(),
          color: widget.cardBackground,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: SizedBox.expand(
            child: Center(
              child: FractionallySizedBox(
                widthFactor: widget.mediaWidthFactor.clamp(.05, 1.0).toDouble(),
                child: media,
              ),
            ),
          ),
        );
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: widget.viewFraction < 1 ? 5 : 8),
          child: widget.fade
              ? AnimatedOpacity(opacity: index == _index ? 1 : .55, duration: const Duration(milliseconds: 240), child: card)
              : card,
        );
      },
    );
    // Pointer listeners do not enter Flutter's gesture arena. The previous
    // GestureDetector consumed tap gestures before the parent Designer card's
    // InkWell could open the component property editor.
    final listener = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        _activePointer = event.pointer;
        _pointerStart = event.localPosition;
        _touchPause(true);
      },
      onPointerUp: (event) {
        final start = _pointerStart;
        if (_activePointer == event.pointer && start != null) {
          final delta = event.localPosition - start;
          if (delta.dx.abs() > 32 && delta.dx.abs() > delta.dy.abs() && widget.slides.length > 1) {
            final step = delta.dx < 0 ? 1 : -1;
            _goTo((_index + step + widget.slides.length) % widget.slides.length);
          } else if (delta.distance < 12) {
            final renderObject = context.findRenderObject();
            final width = renderObject is RenderBox
                ? renderObject.size.width
                : MediaQuery.of(context).size.width;
            final arrowControlTap = widget.showArrows &&
                (start.dx < 56 || start.dx > width - 56);
            final dotControlTap = widget.showDots && start.dy > widget.height - 36;
            if (!arrowControlTap && !dotControlTap && widget.onSlideTap == null) {
              widget.onTap?.call();
            }
          }
        }
        _activePointer = null;
        _pointerStart = null;
        _touchPause(false);
      },
      onPointerCancel: (event) {
        if (_activePointer == event.pointer) {
          _activePointer = null;
          _pointerStart = null;
        }
        _touchPause(false);
      },
      child: SizedBox(
        height: widget.height,
        child: Stack(children: [
          Positioned.fill(child: viewport),
          if (widget.showArrows && widget.slides.length > 1)
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton.filledTonal(
                onPressed: () => _goTo((_index - 1 + widget.slides.length) % widget.slides.length),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
            ),
          if (widget.showArrows && widget.slides.length > 1)
            Align(
              alignment: Alignment.centerRight,
              child: IconButton.filledTonal(
                onPressed: () => _goTo((_index + 1) % widget.slides.length),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ),
          if (widget.showDots && widget.slides.length > 1)
            Positioned(
              bottom: 8,
              left: 0,
              right: 0,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(widget.slides.length, (index) => GestureDetector(
                  onTap: () => _goTo(index),
                  child: Container(
                    width: 7,
                    height: 7,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(
                      color: index == _index ? Colors.white : Colors.white.withValues(alpha: .45),
                      shape: BoxShape.circle,
                    ),
                  ),
                )),
              ),
            ),
          ]),
        ),
    );
    if (widget.onSlideTap == null) return listener;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_index >= 0 && _index < widget.slides.length) {
          widget.onSlideTap!(widget.slides[_index]);
        }
      },
      child: listener,
    );
  }
}
