// widgets/ai_thinking_indicator.dart
// "Thinking", the way a mature assistant does it.
//
// WHAT THIS REPLACED, AND WHY. The first version was a small black pill with an "AI"
// circle and three bouncing dots. It said "something is happening" but it looked like a
// debug overlay, and three dots is the visual language of a 2010 chat widget. What reads
// as a modern assistant (Gemini, and the reason people describe it that way) is:
//   * a soft gradient band travelling ACROSS THE LABEL, so the text itself feels alive
//     instead of a stationary word waiting for a spinner;
//   * a four-point sparkle with a glow, breathing slowly — the "intelligence" mark;
//   * skeleton lines underneath, which promise the SHAPE of the answer that is coming;
//   * motion that can be switched off. Reduced-motion users get the same elements,
//     static, because a shop till should respect the phone's accessibility setting.
// Still dependency-free: one AnimationController, a ShaderMask and a CustomPainter.
import 'dart:math' as math;

import 'package:flutter/material.dart';

class AiThinkingIndicator extends StatefulWidget {
  /// Localized label shown next to the animation (e.g. "AI is thinking…").
  final String label;

  /// Base colour; the shimmer brightens towards [color] itself.
  final Color color;

  /// Two thin placeholder lines under the label. On by default: it is what makes the
  /// wait feel like an answer being written rather than a spinner.
  final bool showSkeleton;

  const AiThinkingIndicator({
    super.key,
    required this.label,
    this.color = Colors.white,
    this.showSkeleton = true,
  });

  @override
  State<AiThinkingIndicator> createState() => _AiThinkingIndicatorState();
}

class _AiThinkingIndicatorState extends State<AiThinkingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  /// False when the platform asks for reduced motion: same layout, no looping.
  bool _animate = true;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1750),
    )..repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    _animate = !reduce;
    if (reduce) {
      // Park the band in the middle so the static label is evenly lit.
      _controller.stop();
      _controller.value = 0.5;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _GlowSparkle(
              controller: _controller,
              color: widget.color,
              animate: _animate,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _ShimmerText(
                text: widget.label,
                controller: _controller,
                color: widget.color,
                animate: _animate,
              ),
            ),
          ],
        ),
        if (widget.showSkeleton) ...[
          const SizedBox(height: 8),
          _ShimmerBar(
            widthFactor: 0.72,
            controller: _controller,
            color: widget.color,
            animate: _animate,
          ),
          const SizedBox(height: 6),
          _ShimmerBar(
            widthFactor: 0.44,
            controller: _controller,
            color: widget.color,
            animate: _animate,
          ),
        ],
      ],
    );
  }
}

/// The four-point sparkle — the mark that reads as "the model is working".
///
/// It breathes rather than spins: a rotation would be invisible on a four-fold
/// symmetric shape, and pointless motion is what makes an animation feel cheap.
class _GlowSparkle extends StatelessWidget {
  final AnimationController controller;
  final Color color;
  final bool animate;

  const _GlowSparkle({
    required this.controller,
    required this.color,
    this.animate = true,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final t = animate ? controller.value : 0.5;
        final pulse = 0.88 + 0.12 * math.sin(t * 2 * math.pi);
        return SizedBox(
          width: 20,
          height: 20,
          child: Transform.scale(
            scale: pulse,
            child: CustomPaint(painter: _SparklePainter(t: t, color: color)),
          ),
        );
      },
    );
  }
}

class _SparklePainter extends CustomPainter {
  final double t;
  final Color color;

  const _SparklePainter({required this.t, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final centre = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    // Four concave points: outer tips joined by curves that pass near the centre —
    // the "sparkle" silhouette rather than a plain star polygon.
    const waist = 0.16;
    final path = Path()
      ..moveTo(centre.dx, centre.dy - radius)
      ..quadraticBezierTo(centre.dx + radius * waist, centre.dy - radius * waist,
          centre.dx + radius, centre.dy)
      ..quadraticBezierTo(centre.dx + radius * waist, centre.dy + radius * waist,
          centre.dx, centre.dy + radius)
      ..quadraticBezierTo(centre.dx - radius * waist, centre.dy + radius * waist,
          centre.dx - radius, centre.dy)
      ..quadraticBezierTo(centre.dx - radius * waist, centre.dy - radius * waist,
          centre.dx, centre.dy - radius)
      ..close();

    final glow = Paint()
      ..color = color.withValues(alpha: 0.30)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);

    // The gradient shifts with the shimmer, so the sparkle and the words share one
    // light source instead of looking like two unrelated animations.
    final bright = Color.lerp(color, Colors.purpleAccent, 0.30 + 0.25 * t)!;
    final fill = Paint()
      ..shader = SweepGradient(colors: [color, bright, color])
          .createShader(Rect.fromCircle(center: centre, radius: radius));

    canvas.drawPath(path, glow);
    canvas.drawPath(path, fill);
  }

  @override
  bool shouldRepaint(covariant _SparklePainter old) =>
      old.t != t || old.color != color;
}

/// The label with a light band travelling across it — the single detail that makes a
/// wait read as a modern assistant rather than a progress bar.
class _ShimmerText extends StatelessWidget {
  final String text;
  final AnimationController controller;
  final Color color;
  final bool animate;

  const _ShimmerText({
    required this.text,
    required this.controller,
    required this.color,
    this.animate = true,
  });

  // White because the shader supplies the colour; the mask only keeps the glyph shape.
  static const TextStyle _style = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.15,
    color: Colors.white,
  );

  @override
  Widget build(BuildContext context) {
    if (!animate) {
      return Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: _style.copyWith(color: color.withValues(alpha: 0.92)),
      );
    }

    final dim = color.withValues(alpha: 0.52);
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) => ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (bounds) => LinearGradient(
          colors: [dim, color, dim],
          stops: const [0.30, 0.50, 0.70],
          transform: _SlideGradient((controller.value * 2 - 1) * bounds.width),
        ).createShader(bounds),
        child: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: _style,
        ),
      ),
    );
  }
}

/// Slides a linear gradient horizontally by [dx] pixels.
class _SlideGradient extends GradientTransform {
  final double dx;

  const _SlideGradient(this.dx);

  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(dx, 0, 0);
}

/// A thin placeholder line: the SHAPE of the answer, before the answer.
class _ShimmerBar extends StatelessWidget {
  final double widthFactor;
  final AnimationController controller;
  final Color color;
  final bool animate;

  const _ShimmerBar({
    required this.widthFactor,
    required this.controller,
    required this.color,
    this.animate = true,
  });

  @override
  Widget build(BuildContext context) {
    final bar = Container(
      height: 6,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(3),
      ),
    );

    if (!animate) {
      return FractionallySizedBox(
        widthFactor: widthFactor,
        alignment: Alignment.centerLeft,
        child: Opacity(opacity: 0.16, child: bar),
      );
    }

    final dim = color.withValues(alpha: 0.14);
    final bright = color.withValues(alpha: 0.42);
    return FractionallySizedBox(
      widthFactor: widthFactor,
      alignment: Alignment.centerLeft,
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, child) => ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) => LinearGradient(
            colors: [dim, bright, dim],
            stops: const [0.30, 0.50, 0.70],
            transform: _SlideGradient((controller.value * 2 - 1) * bounds.width),
          ).createShader(bounds),
          child: child,
        ),
        child: bar,
      ),
    );
  }
}

/// The listening counterpart of the thinking shimmer: a soft mic halo instead of a
/// spinner. A spinner beside "Listening…" reads as "waiting"; this reads as
/// "go on — I am hearing you".
class AiListeningPulse extends StatefulWidget {
  final Color color;

  const AiListeningPulse({super.key, this.color = Colors.white});

  @override
  State<AiListeningPulse> createState() => _AiListeningPulseState();
}

class _AiListeningPulseState extends State<AiListeningPulse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  )..repeat(reverse: true);

  bool _animate = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    _animate = !reduce;
    if (reduce) {
      _controller.stop();
      _controller.value = 0.5;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final v = _animate ? _controller.value : 0.5;
        return Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: widget.color.withValues(alpha: 0.14 + 0.16 * v),
            boxShadow: [
              BoxShadow(
                color: widget.color.withValues(alpha: 0.10 + 0.18 * v),
                blurRadius: 6 + 6 * v,
              ),
            ],
          ),
          child: Icon(Icons.mic, size: 14, color: widget.color),
        );
      },
    );
  }
}