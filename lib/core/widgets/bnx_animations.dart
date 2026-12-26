import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

// ---------------------------------------------------------------------------
// BNX Mail – Central Animation Utilities
// ---------------------------------------------------------------------------

/// Standard duration constants
class BNXDurations {
  BNXDurations._();
  static const Duration instant = Duration(milliseconds: 0);
  static const Duration micro = Duration(milliseconds: 100);
  static const Duration fast = Duration(milliseconds: 160);
  static const Duration normal = Duration(milliseconds: 220);
  static const Duration medium = Duration(milliseconds: 280);
  static const Duration slow = Duration(milliseconds: 350);
  static const Duration mobileWebSection = Duration(milliseconds: 500);
}

/// Standard curves
class BNXCurves {
  BNXCurves._();
  static const Curve standard = Curves.easeOutCubic;
  static const Curve enter = Curves.fastOutSlowIn;
  static const Curve exit = Curves.easeInCubic;
  static const Curve smooth = Curves.easeInOutCubic;
}

// ---------------------------------------------------------------------------
// PAGE TRANSITIONS
// ---------------------------------------------------------------------------

/// Smooth fade + subtle upward slide — used for most screen pushes.
class FadeSlidePageRoute<T> extends PageRouteBuilder<T> {
  FadeSlidePageRoute({
    required Widget child,
    super.settings,
    double slideOffset = 20.0,
  }) : super(
         transitionDuration: BNXDurations.normal,
         reverseTransitionDuration: BNXDurations.fast,
         pageBuilder: (ctx, a1, a2) => child,
         transitionsBuilder: (context, animation, secondaryAnim, child) {
           if (MediaQuery.of(context).disableAnimations) return child;
           final fade = CurvedAnimation(
             parent: animation,
             curve: BNXCurves.enter,
           );
           final slide =
               Tween<Offset>(
                 begin: Offset(0, slideOffset / 300),
                 end: Offset.zero,
               ).animate(
                 CurvedAnimation(parent: animation, curve: BNXCurves.enter),
               );
           return FadeTransition(
             opacity: fade,
             child: SlideTransition(position: slide, child: child),
           );
         },
       );
}

/// Horizontal slide — used for email open/close.
class HorizontalSlidePageRoute<T> extends PageRouteBuilder<T> {
  HorizontalSlidePageRoute({required Widget child, super.settings})
    : super(
        transitionDuration: BNXDurations.normal,
        reverseTransitionDuration: BNXDurations.fast,
        pageBuilder: (ctx, a1, a2) => child,
        transitionsBuilder: (context, animation, secondaryAnim, child) {
          if (MediaQuery.of(context).disableAnimations) return child;
          final slide = Tween<Offset>(
            begin: const Offset(0.06, 0),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: animation, curve: BNXCurves.enter));
          final fade = CurvedAnimation(
            parent: animation,
            curve: BNXCurves.enter,
          );
          return FadeTransition(
            opacity: fade,
            child: SlideTransition(position: slide, child: child),
          );
        },
      );
}

// ---------------------------------------------------------------------------
// SECTION SWITCHER
// ---------------------------------------------------------------------------

/// Slides the last painted viewport out while sliding the newly selected
/// mobile section in. The destination lays out immediately.
class BNXMobileSectionTransition extends StatefulWidget {
  const BNXMobileSectionTransition({
    super.key,
    required this.sectionIndex,
    required this.child,
  });

  final int? sectionIndex;
  final Widget child;

  @override
  State<BNXMobileSectionTransition> createState() =>
      _BNXMobileSectionTransitionState();
}

class _BNXMobileSectionTransitionState extends State<BNXMobileSectionTransition>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: BNXDurations.medium,
    value: 1,
  )..addStatusListener(_onSlideStatusChanged);
  late final _progress = CurvedAnimation(
    parent: _controller,
    curve: BNXCurves.smooth,
  );
  final _incomingSlide = Tween<Offset>(begin: Offset.zero, end: Offset.zero);
  final _outgoingSlide = Tween<Offset>(begin: Offset.zero, end: Offset.zero);
  late final _incomingPosition = _progress.drive(_incomingSlide);
  late final _outgoingPosition = _progress.drive(_outgoingSlide);
  ui.Image? _outgoingFrame;
  Size? _outgoingSize;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The bottom bar can change body padding when a section switches. Only
    // stop for changes to the screen size, pixel density or motion preference.
    MediaQuery.sizeOf(context);
    MediaQuery.devicePixelRatioOf(context);
    if (MediaQuery.disableAnimationsOf(context)) {
      _clearFrame();
      _controller.value = 1;
    } else {
      _clearFrame();
    }
  }

  @override
  void didUpdateWidget(covariant BNXMobileSectionTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.sectionIndex;
    final current = widget.sectionIndex;
    if (previous == current) return;
    if (previous == null ||
        current == null ||
        MediaQuery.disableAnimationsOf(context)) {
      _clearFrame();
      _controller.value = 1;
      return;
    }

    final direction = current > previous ? 1.0 : -1.0;

    // The boundary still contains the previous paint, including any slide in
    // progress. A second tap therefore slides from what is already on screen.
    final viewport = context.findRenderObject()! as _RenderSectionViewport;
    final captured = viewport.capture(MediaQuery.devicePixelRatioOf(context));
    _clearFrame();
    _incomingSlide.begin = Offset(direction, 0);
    _incomingSlide.end = Offset.zero;
    if (captured != null) {
      _outgoingFrame = captured;
      _outgoingSize = viewport.size;
      _outgoingSlide.begin = Offset.zero;
      _outgoingSlide.end = Offset(-direction, 0);
    }
    _controller.forward(from: 0);
  }

  void _clearFrame() {
    _controller.stop();
    _outgoingFrame?.dispose();
    _outgoingFrame = null;
    _outgoingSize = null;
    _incomingSlide.begin = Offset.zero;
    _outgoingSlide.end = Offset.zero;
  }

  void _onSlideStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed &&
        (_outgoingFrame != null || _incomingSlide.begin != Offset.zero)) {
      setState(_clearFrame);
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    _outgoingFrame?.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frame = _outgoingFrame;
    final size = _outgoingSize;
    final textDirection = Directionality.of(context);
    return _SectionViewport(
      child: ClipRect(
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            SlideTransition(
              position: _incomingPosition,
              textDirection: textDirection,
              child: RepaintBoundary(child: widget.child),
            ),
            if (frame != null && size != null)
              Positioned(
                top: 0,
                left: 0,
                width: size.width,
                height: size.height,
                child: IgnorePointer(
                  child: SlideTransition(
                    position: _outgoingPosition,
                    textDirection: textDirection,
                    child: RawImage(
                      image: frame,
                      opacity: const AlwaysStoppedAnimation(1.0),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SectionViewport extends RepaintBoundary {
  const _SectionViewport({required super.child});

  @override
  RenderRepaintBoundary createRenderObject(BuildContext context) =>
      _RenderSectionViewport();
}

class _RenderSectionViewport extends RenderRepaintBoundary {
  ui.Image? capture(double pixelRatio) {
    final paintedLayer = layer;
    if (!hasSize ||
        size.isEmpty ||
        paintedLayer is! OffsetLayer ||
        !paintedLayer.supportsRasterization()) {
      return null;
    }
    return paintedLayer.toImageSync(paintBounds, pixelRatio: pixelRatio);
  }
}

/// Animates section changes in the desktop and web layout.
class BNXSectionTransition extends StatefulWidget {
  const BNXSectionTransition({
    super.key,
    required this.sectionIndex,
    required this.child,
  });

  final int? sectionIndex;
  final Widget child;

  @override
  State<BNXSectionTransition> createState() => _BNXSectionTransitionState();
}

class _BNXSectionTransitionState extends State<BNXSectionTransition>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: BNXDurations.normal,
    value: 1,
  );
  final _fade = Tween<double>(begin: 1, end: 1);
  final _slide = Tween<Offset>(begin: Offset.zero, end: Offset.zero);
  late final _progress = CurvedAnimation(
    parent: _controller,
    curve: BNXCurves.standard,
  );
  late final _opacity = _progress.drive(_fade);
  late final _position = _progress.drive(_slide);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) _controller.value = 1;
  }

  @override
  void didUpdateWidget(covariant BNXSectionTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.sectionIndex;
    final current = widget.sectionIndex;
    if (previous == current) return;
    if (previous == null ||
        current == null ||
        MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
      return;
    }

    final direction = current > previous ? 1.0 : -1.0;
    final (offset, opacity, duration, curve) = switch ((
      kIsWeb,
      Theme.of(context).platform,
    )) {
      (true, TargetPlatform.iOS) => (
        Offset(1.0 * direction, 0),
        1.0,
        BNXDurations.medium,
        BNXCurves.smooth,
      ),
      (true, TargetPlatform.android) => (
        Offset(1.0 * direction, 0),
        0.95,
        BNXDurations.medium,
        BNXCurves.smooth,
      ),
      _ => (
        Offset(0.25 * direction, 0),
        0.35,
        BNXDurations.medium,
        BNXCurves.smooth,
      ),
    };
    _slide.begin = offset;
    _fade.begin = opacity;
    _progress.curve = curve;
    _controller.duration = duration;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _progress.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: FadeTransition(
      opacity: _opacity,
      child: SlideTransition(
        position: _position,
        textDirection: Directionality.of(context),
        child: widget.child,
      ),
    ),
  );
}

/// Fade + slight Y slide for folder/tab switching.
class BNXSectionSwitcher extends StatelessWidget {
  const BNXSectionSwitcher({
    super.key,
    required this.child,
    this.duration = BNXDurations.normal,
  });
  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) return child;
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: BNXCurves.enter,
      switchOutCurve: BNXCurves.exit,
      transitionBuilder: (child, animation) {
        final slide = Tween<Offset>(
          begin: const Offset(0, 0.03),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: animation, curve: BNXCurves.enter));
        return FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeIn),
          child: SlideTransition(position: slide, child: child),
        );
      },
      child: child,
    );
  }
}

// ---------------------------------------------------------------------------
// SKELETON / SHIMMER LOADING
// ---------------------------------------------------------------------------

class ShimmerBox extends StatefulWidget {
  const ShimmerBox({
    super.key,
    this.width,
    this.height = 14,
    this.borderRadius = 6,
    this.isDark = false,
  });
  final double? width;
  final double height;
  final double borderRadius;
  final bool isDark;

  @override
  State<ShimmerBox> createState() => _ShimmerBoxState();
}

class _ShimmerBoxState extends State<ShimmerBox>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
    _anim = CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _anim,
      builder: (ctx, child) {
        final base = widget.isDark
            ? const Color(0xFF1E293B)
            : const Color(0xFFF1F5F9);
        final highlight = widget.isDark
            ? const Color(0xFF334155)
            : Colors.white;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            gradient: LinearGradient(
              begin: Alignment(-1.5 + _anim.value * 3, 0),
              end: Alignment(-0.5 + _anim.value * 3, 0),
              colors: [base, highlight, base],
              stops: const [0.0, 0.5, 1.0],
            ),
          ),
        );
      },
    );
  }
}

class EmailSkeletonTile extends StatelessWidget {
  const EmailSkeletonTile({super.key, this.isDark = false});
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ShimmerBox(width: 36, height: 36, borderRadius: 18, isDark: isDark),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    ShimmerBox(width: 110, height: 11, isDark: isDark),
                    ShimmerBox(width: 42, height: 10, isDark: isDark),
                  ],
                ),
                const SizedBox(height: 6),
                ShimmerBox(width: double.infinity, height: 11, isDark: isDark),
                const SizedBox(height: 5),
                ShimmerBox(width: 180, height: 10, isDark: isDark),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// PRESS FEEDBACK
// ---------------------------------------------------------------------------

class PressScaleEffect extends StatefulWidget {
  const PressScaleEffect({
    super.key,
    required this.child,
    this.scaleFactor = 0.96,
    this.duration = BNXDurations.micro,
    this.onTap,
    this.onLongPress,
  });
  final Widget child;
  final double scaleFactor;
  final Duration duration;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  State<PressScaleEffect> createState() => _PressScaleEffectState();
}

class _PressScaleEffectState extends State<PressScaleEffect>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: 1.0,
    );
    _scale = Tween<double>(
      begin: 1.0,
      end: widget.scaleFactor,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) {
      return GestureDetector(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: widget.child,
      );
    }
    return GestureDetector(
      onTapDown: (_) => _ctrl.forward(),
      onTapUp: (_) => _ctrl.reverse(),
      onTapCancel: () => _ctrl.reverse(),
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: ScaleTransition(scale: _scale, child: widget.child),
    );
  }
}

// ---------------------------------------------------------------------------
// FADE-IN WIDGET
// ---------------------------------------------------------------------------

class FadeInWidget extends StatefulWidget {
  const FadeInWidget({
    super.key,
    required this.child,
    this.duration = BNXDurations.medium,
    this.delay = Duration.zero,
    this.slideOffset = 8.0,
  });
  final Widget child;
  final Duration duration;
  final Duration delay;
  final double slideOffset;

  @override
  State<FadeInWidget> createState() => _FadeInWidgetState();
}

class _FadeInWidgetState extends State<FadeInWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _fade;
  late Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: widget.duration);
    _fade = CurvedAnimation(parent: _ctrl, curve: BNXCurves.enter);
    _slide = Tween<Offset>(
      begin: Offset(0, widget.slideOffset / 300),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _ctrl, curve: BNXCurves.enter));
    if (widget.delay == Duration.zero) {
      _ctrl.forward();
    } else {
      Future.delayed(widget.delay, () {
        if (mounted) _ctrl.forward();
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) return widget.child;
    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(position: _slide, child: widget.child),
    );
  }
}

// ---------------------------------------------------------------------------
// ROTATING ICON (expand/collapse chevrons)
// ---------------------------------------------------------------------------

class RotatingIcon extends StatelessWidget {
  const RotatingIcon({
    super.key,
    required this.isExpanded,
    required this.icon,
    this.size,
    this.color,
    this.beginTurns = 0.0,
    this.endTurns = 0.25,
    this.duration = BNXDurations.fast,
  });
  final bool isExpanded;
  final IconData icon;
  final double? size;
  final Color? color;
  final double beginTurns;
  final double endTurns;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return AnimatedRotation(
      turns: isExpanded ? endTurns : beginTurns,
      duration: duration,
      curve: BNXCurves.standard,
      child: Icon(icon, size: size, color: color),
    );
  }
}

// ---------------------------------------------------------------------------
// ANIMATED STAR ICON
// ---------------------------------------------------------------------------

class AnimatedStarIcon extends StatefulWidget {
  const AnimatedStarIcon({
    super.key,
    required this.isStarred,
    this.size = 20.0,
  });
  final bool isStarred;
  final double size;

  @override
  State<AnimatedStarIcon> createState() => _AnimatedStarIconState();
}

class _AnimatedStarIconState extends State<AnimatedStarIcon>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _scale;
  bool _prev = false;

  @override
  void initState() {
    super.initState();
    _prev = widget.isStarred;
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    _scale = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.35), weight: 40),
      TweenSequenceItem(tween: Tween(begin: 1.35, end: 0.88), weight: 30),
      TweenSequenceItem(tween: Tween(begin: 0.88, end: 1.0), weight: 30),
    ]).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
  }

  @override
  void didUpdateWidget(AnimatedStarIcon old) {
    super.didUpdateWidget(old);
    if (widget.isStarred != _prev) {
      _prev = widget.isStarred;
      _ctrl.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScaleTransition(
      scale: _scale,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        transitionBuilder: (child, anim) =>
            FadeTransition(opacity: anim, child: child),
        child: Icon(
          widget.isStarred ? Icons.star_rounded : Icons.star_border_rounded,
          key: ValueKey(widget.isStarred),
          size: widget.size,
          color: widget.isStarred ? const Color(0xFFF59E0B) : null,
        ),
      ),
    );
  }
}
