import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The ClassLink mark: a beacon dot with signal arcs either side, ((•)).
/// With [animate], the arcs pulse outward, which doubles as the loader.
class ClassLinkMark extends StatefulWidget {
  final double size;
  final Color? color;
  final bool animate;
  const ClassLinkMark({
    super.key,
    this.size = 24,
    this.color,
    this.animate = false,
  });

  @override
  State<ClassLinkMark> createState() => _ClassLinkMarkState();
}

class _ClassLinkMarkState extends State<ClassLinkMark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) _c.repeat();
  }

  @override
  void didUpdateWidget(ClassLinkMark old) {
    super.didUpdateWidget(old);
    if (widget.animate && !_c.isAnimating) _c.repeat();
    if (!widget.animate && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.onSurface;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => CustomPaint(
          size: Size.square(widget.size),
          painter: _MarkPainter(
            color: color,
            t: widget.animate ? _c.value : null,
          ),
        ),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  final Color color;

  /// Animation phase 0..1, or null for the still mark.
  final double? t;
  _MarkPainter({required this.color, required this.t});

  /// Opacity of ring [i] (0 = dot, 1 = inner arc, 2 = outer arc).
  double _alpha(int i) {
    final t = this.t;
    if (t == null) return 1;
    // A wave travels outward; each ring lights as it passes.
    final d = (t * 3 - i) % 3;
    final wave = d < 1 ? math.sin(d * math.pi) : 0.0;
    return 0.22 + 0.78 * wave;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final c = Offset(size.width / 2, size.height / 2);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = s * 0.075;
    canvas.drawCircle(
      c,
      s * 0.095,
      Paint()..color = color.withValues(alpha: _alpha(0)),
    );
    const sweep = math.pi * 0.42;
    for (final (i, r) in [(1, 0.235), (2, 0.395)]) {
      stroke.color = color.withValues(alpha: _alpha(i));
      final rect = Rect.fromCircle(center: c, radius: s * r);
      canvas.drawArc(rect, -sweep / 2, sweep, false, stroke);
      canvas.drawArc(rect, math.pi - sweep / 2, sweep, false, stroke);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.t != t || old.color != color;
}

/// The mark on a solid tile, as on the app icon.
class ClassLinkTile extends StatelessWidget {
  final double size;
  final bool animate;
  const ClassLinkTile({super.key, this.size = 28, this.animate = false});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.onSurface,
        borderRadius: BorderRadius.circular(size * 0.27),
      ),
      alignment: Alignment.center,
      child: ClassLinkMark(
        size: size * 0.78,
        color: scheme.surface,
        animate: animate,
      ),
    );
  }
}

/// Loading indicator: the pulsing mark with an optional caption.
class Loader extends StatelessWidget {
  final double size;
  final String? caption;
  const Loader({super.key, this.size = 40, this.caption});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: caption ?? 'Loading',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClassLinkMark(size: size, animate: true),
          if (caption != null) ...[
            const SizedBox(height: 14),
            Text(
              caption!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Fades and lifts its child in once, after [delay]. Used for staggered
/// entrances of titles and figures.
class FadeIn extends StatefulWidget {
  final Widget child;
  final Duration delay;
  final double offset;
  const FadeIn({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.offset = 12,
  });

  @override
  State<FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<FadeIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  late final Animation<double> _a = CurvedAnimation(
    parent: _c,
    curve: Curves.easeOutCubic,
  );

  @override
  void initState() {
    super.initState();
    if (widget.delay == Duration.zero) {
      _c.forward();
    } else {
      Future.delayed(widget.delay, () {
        if (mounted) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) return widget.child;
    return AnimatedBuilder(
      animation: _a,
      child: widget.child,
      builder: (context, child) => Opacity(
        opacity: _a.value,
        child: Transform.translate(
          offset: Offset(0, widget.offset * (1 - _a.value)),
          child: child,
        ),
      ),
    );
  }
}

/// Text that types itself in, character by character, once.
class TypeIn extends StatefulWidget {
  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final Duration perChar;
  const TypeIn(
    this.text, {
    super.key,
    this.style,
    this.textAlign,
    this.perChar = const Duration(milliseconds: 28),
  });

  @override
  State<TypeIn> createState() => _TypeInState();
}

class _TypeInState extends State<TypeIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: widget.perChar * widget.text.length,
  )..forward();

  @override
  void didUpdateWidget(TypeIn old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) {
      _c
        ..duration = widget.perChar * widget.text.length
        ..forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) {
      return Text(
        widget.text,
        style: widget.style,
        textAlign: widget.textAlign,
      );
    }
    return Semantics(
      label: widget.text,
      excludeSemantics: true,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final n = (widget.text.length * _c.value).round();
          // Lay out the full text invisibly so the size never jumps.
          return Text.rich(
            TextSpan(
              children: [
                TextSpan(text: widget.text.substring(0, n)),
                TextSpan(
                  text: widget.text.substring(n),
                  style: const TextStyle(color: Colors.transparent),
                ),
              ],
            ),
            style: widget.style,
            textAlign: widget.textAlign,
          );
        },
      ),
    );
  }
}

/// A percentage or count that counts up to its value when first shown.
/// [format] turns the animated number into text.
class CountUp extends StatelessWidget {
  final double value;
  final String Function(double) format;
  final TextStyle? style;
  const CountUp({
    super.key,
    required this.value,
    required this.format,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) {
      return Text(format(value), style: style);
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => Text(format(v), style: style),
    );
  }
}
