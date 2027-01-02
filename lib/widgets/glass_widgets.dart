import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import '../theme/glass_theme.dart';

/// Shared fluid page-switch transition for desktop & mobile portals.
Widget buildGlassPageTransition(Widget child, Animation<double> animation) {
  final curved = CurvedAnimation(
    parent: animation,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  return FadeTransition(
    opacity: curved,
    child: SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0, 0.018),
        end: Offset.zero,
      ).animate(curved),
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.99, end: 1.0).animate(curved),
        child: child,
      ),
    ),
  );
}

/// Smooth deterministic entrance animation for cards & hero tiles (completes
/// cleanly in <= 480ms so interactive states & automated tests never hang).
class StaggeredEntrance extends StatelessWidget {
  const StaggeredEntrance({
    super.key,
    required this.child,
    this.index = 0,
    this.offsetY = 12,
  });

  final Widget child;
  final int index;
  final double offsetY;

  @override
  Widget build(BuildContext context) {
    final delayFactor = (index.clamp(0, 8) * 0.055).clamp(0.0, 0.44);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: 300 + (index.clamp(0, 8) * 32)),
      curve: Interval(delayFactor, 1.0, curve: Curves.easeOutCubic),
      builder: (context, t, inner) {
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, (1.0 - t) * offsetY),
            child: Transform.scale(
              scale: 0.975 + (0.025 * t),
              child: inner,
            ),
          ),
        );
      },
      child: child,
    );
  }
}

/// Full-screen living atmospheric backdrop:
/// - Dark Mode: Cosmic glass navy canvas with softly drifting aurora orbs
/// - Light Mode: Soft porcelain-alabaster canvas with living prismatic daylight
///   aurora mists and a gentle breathing studio sheen that refracts through
///   every frosted `GlassCard`.
class GlassBackdrop extends StatefulWidget {
  const GlassBackdrop({super.key, required this.child});

  final Widget child;

  @override
  State<GlassBackdrop> createState() => _GlassBackdropState();
}

class _GlassBackdropState extends State<GlassBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _orbCtrl;

  @override
  void initState() {
    super.initState();
    _orbCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 18),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _orbCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isLight = GlassPalette.isLight(context);
    return Stack(
      children: [
        // 1. Base studio gradient canvas
        AnimatedContainer(
          duration: const Duration(milliseconds: 380),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              stops: const [0.0, 0.36, 0.72, 1.0],
              colors: isLight
                  ? const [
                      GlassPalette.lightBgTop,
                      GlassPalette.lightBgMid,
                      Color(0xFFDCE4F0),
                      GlassPalette.lightBgBottom,
                    ]
                  : const [
                      GlassPalette.bgDeep,
                      GlassPalette.bgMid,
                      GlassPalette.bgIndigo,
                      Color(0xFF0A192F),
                    ],
            ),
          ),
        ),

        // 2. Living drifting atmospheric aurora orbs (active in BOTH themes!)
        AnimatedBuilder(
          animation: _orbCtrl,
          builder: (context, _) {
            final t = _orbCtrl.value * 2 * math.pi;
            final dx = math.sin(t) * 26;
            final dy = math.cos(t) * 20;
            final dx2 = math.cos(t * 0.75) * 22;
            final dy2 = math.sin(t * 0.85) * 18;
            final sheenAlign = -0.65 + (_orbCtrl.value * 1.3);

            return Stack(
              children: [
                if (isLight) ...[
                  Positioned(
                    top: -110 + dy,
                    left: -80 + dx,
                    child: const _GlowOrb(
                      size: 360,
                      color: GlassPalette.cyan,
                      alpha: 0.19,
                      blurSigma: 68,
                    ),
                  ),
                  Positioned(
                    top: 120 - dy2,
                    right: -110 - dx2,
                    child: const _GlowOrb(
                      size: 340,
                      color: GlassPalette.violet,
                      alpha: 0.15,
                      blurSigma: 72,
                    ),
                  ),
                  Positioned(
                    bottom: 80 + dy * 0.8,
                    left: -75 - dx2 * 0.7,
                    child: const _GlowOrb(
                      size: 300,
                      color: GlassPalette.emerald,
                      alpha: 0.14,
                      blurSigma: 64,
                    ),
                  ),
                  Positioned(
                    bottom: -95 - dy2 * 0.7,
                    right: 25 + dx * 0.8,
                    child: const _GlowOrb(
                      size: 290,
                      color: GlassPalette.amber,
                      alpha: 0.12,
                      blurSigma: 64,
                    ),
                  ),
                  // Breathing translucent studio daylight ribbon
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment(sheenAlign - 0.8, -1.0),
                            end: Alignment(sheenAlign + 0.8, 1.0),
                            stops: const [0.0, 0.45, 0.52, 1.0],
                            colors: [
                              Colors.white.withValues(alpha: 0.0),
                              Colors.white.withValues(alpha: 0.14),
                              Colors.white.withValues(alpha: 0.24),
                              Colors.white.withValues(alpha: 0.0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ] else ...[
                  Positioned(
                    top: -90 + dy,
                    left: -70 + dx,
                    child: const _GlowOrb(
                      size: 280,
                      color: GlassPalette.violet,
                      alpha: 0.28,
                    ),
                  ),
                  Positioned(
                    top: 160 - dy,
                    right: -95 - dx,
                    child: const _GlowOrb(
                      size: 260,
                      color: GlassPalette.cyan,
                      alpha: 0.22,
                    ),
                  ),
                  Positioned(
                    bottom: 90 + dy * 0.8,
                    left: -60 - dx * 0.6,
                    child: const _GlowOrb(
                      size: 240,
                      color: GlassPalette.emerald,
                      alpha: 0.16,
                    ),
                  ),
                  Positioned(
                    bottom: -80 - dy * 0.7,
                    right: 20 + dx * 0.7,
                    child: const _GlowOrb(
                      size: 220,
                      color: GlassPalette.indigo,
                      alpha: 0.25,
                    ),
                  ),
                ],
              ],
            );
          },
        ),

        widget.child,
      ],
    );
  }
}

class _GlowOrb extends StatelessWidget {
  const _GlowOrb({
    required this.size,
    required this.color,
    required this.alpha,
    this.blurSigma = 48,
  });

  final double size;
  final Color color;
  final double alpha;
  final double blurSigma;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                color.withValues(alpha: alpha),
                color.withValues(alpha: alpha * 0.35),
                color.withValues(alpha: 0.0),
              ],
              stops: const [0.0, 0.52, 1.0],
            ),
          ),
        ),
      ),
    );
  }
}

/// Sculpted floating icon medallion directly inspired by tactile neumorphic
/// hardware buttons (raised dual-shadow porcelain disc + luminous accent ring
/// in Light Mode; radiant frosted halo orb in Dark Mode).
class SculptedIconBadge extends StatelessWidget {
  const SculptedIconBadge({
    super.key,
    required this.icon,
    required this.color,
    this.size = 42,
    this.iconSize = 20,
    this.borderRadius,
  });

  final IconData icon;
  final Color color;
  final double size;
  final double iconSize;
  final double? borderRadius;

  @override
  Widget build(BuildContext context) {
    final isLight = GlassPalette.isLight(context);
    final accentInk = GlassPalette.accentInk(context, color);
    final shape = borderRadius == null ? BoxShape.circle : BoxShape.rectangle;
    final radius =
        borderRadius == null ? null : BorderRadius.circular(borderRadius!);

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: shape,
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isLight
              ? [
                  Color.alphaBlend(
                    color.withValues(alpha: 0.08),
                    GlassPalette.lightCardTop,
                  ),
                  Color.alphaBlend(
                    color.withValues(alpha: 0.14),
                    GlassPalette.lightCardBottom,
                  ),
                ]
              : [
                  color.withValues(alpha: 0.28),
                  color.withValues(alpha: 0.12),
                ],
        ),
        border: Border.all(
          color: isLight
              ? Colors.white.withValues(alpha: 0.92)
              : color.withValues(alpha: 0.42),
          width: isLight ? 1.4 : 1.0,
        ),
        boxShadow: isLight
            ? [
                const BoxShadow(
                  color: GlassPalette.lightShadowLight,
                  blurRadius: 8,
                  offset: Offset(-3, -3),
                ),
                BoxShadow(
                  color: GlassPalette.lightShadowDark.withValues(alpha: 0.72),
                  blurRadius: 10,
                  offset: const Offset(3.5, 4.5),
                ),
                BoxShadow(
                  color: color.withValues(alpha: 0.18),
                  blurRadius: 10,
                  spreadRadius: -2,
                  offset: const Offset(0, 3),
                ),
              ]
            : [
                BoxShadow(
                  color: color.withValues(alpha: 0.22),
                  blurRadius: 12,
                  spreadRadius: -2,
                ),
              ],
      ),
      child: Center(
        child: Icon(icon, color: accentInk, size: iconSize),
      ),
    );
  }
}

/// Core Liquid Glass & Sculpted Porcelain-Alabaster container:
/// - Unclipped multi-layer sculptural neumorphic outer shadows in Light Mode
///   (top-left specular sunlight + mid cool-slate cast + contact + jewel aura)
/// - Frosted BackdropFilter refracting the living animated aurora backdrop
/// - Multi-layer machined double-bevel rim + subtle studio glass sheen
/// - Hover elevation float, diagonal crystal shimmer sweep, and spring press!
class GlassCard extends StatefulWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.margin,
    this.borderRadius = 24,
    this.tintColor,
    this.tintAlpha = 0.09,
    this.borderColor,
    this.blurSigma = 24,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double borderRadius;
  final Color? tintColor;
  final double tintAlpha;
  final Color? borderColor;
  final double blurSigma;
  final VoidCallback? onTap;

  @override
  State<GlassCard> createState() => _GlassCardState();
}

class _GlassCardState extends State<GlassCard>
    with SingleTickerProviderStateMixin {
  bool _pressed = false;
  bool _hovered = false;
  late final AnimationController _shimmerCtrl;

  @override
  void initState() {
    super.initState();
    _shimmerCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 680),
    );
  }

  @override
  void dispose() {
    _shimmerCtrl.dispose();
    super.dispose();
  }

  void _triggerShimmer() {
    if (!mounted) return;
    _shimmerCtrl.forward(from: 0.0);
  }

  @override
  Widget build(BuildContext context) {
    final isLight = GlassPalette.isLight(context);
    final hasCustomTint = widget.tintColor != null;
    final tint = widget.tintColor ??
        (isLight ? GlassPalette.lightCyan : Colors.white);
    final accentGlow = hasCustomTint ? widget.tintColor : null;
    final radius = BorderRadius.circular(widget.borderRadius);
    final isInteractive = widget.onTap != null;

    // Slight translucency in Light Mode so BackdropFilter refracts the living
    // aurora orbs while keeping sculpted alabaster contrast razor-sharp.
    final isSheetSurface = isLight && widget.tintAlpha >= 0.80;
    final topColor = isLight
        ? (isSheetSurface
            ? GlassPalette.lightCardTop
            : Color.alphaBlend(
                (hasCustomTint ? tint : GlassPalette.lightCyan).withValues(
                  alpha: hasCustomTint
                      ? (_pressed
                          ? 0.13
                          : (_hovered ? 0.095 : 0.065))
                      : (_hovered ? 0.035 : 0.015),
                ),
                GlassPalette.lightCardTop,
              ).withValues(alpha: 0.90))
        : Colors.white.withValues(
            alpha: _pressed ? 0.17 : (_hovered ? 0.15 : 0.12),
          );

    final midColor = isLight
        ? (isSheetSurface
            ? GlassPalette.lightSurface
            : Color.alphaBlend(
                (hasCustomTint ? tint : GlassPalette.lightCyan).withValues(
                  alpha: hasCustomTint
                      ? ((widget.tintAlpha * 0.55).clamp(0.03, 0.12))
                      : 0.015,
                ),
                GlassPalette.lightSurface,
              ).withValues(alpha: 0.86))
        : tint.withValues(
            alpha: widget.tintAlpha +
                (_pressed ? 0.06 : (_hovered ? 0.04 : 0.02)),
          );

    final bottomColor = isLight
        ? (isSheetSurface
            ? GlassPalette.lightCardBottom
            : Color.alphaBlend(
                (hasCustomTint ? tint : GlassPalette.lightBorder).withValues(
                  alpha: hasCustomTint ? 0.08 : 0.05,
                ),
                GlassPalette.lightCardBottom,
              ).withValues(alpha: 0.92))
        : tint.withValues(alpha: widget.tintAlpha * 0.72);

    Widget innerSurface = ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: isLight ? 18 : widget.blurSigma,
          sigmaY: isLight ? 18 : widget.blurSigma,
        ),
        child: AnimatedBuilder(
          animation: _shimmerCtrl,
          builder: (context, child) {
            return CustomPaint(
              foregroundPainter: _LiquidSpecularBorderPainter(
                borderRadius: widget.borderRadius,
                accentColor: widget.borderColor ??
                    (isLight
                        ? (hasCustomTint ? tint : GlassPalette.lightBorder)
                        : tint),
                pressed: _pressed,
                hovered: _hovered,
                isLight: isLight,
                shimmerProgress: _shimmerCtrl.isAnimating
                    ? Curves.easeInOutCubic.transform(_shimmerCtrl.value)
                    : -1.0,
              ),
              child: child,
            );
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 210),
            curve: Curves.easeOutCubic,
            padding: widget.padding,
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                stops: const [0.0, 0.46, 1.0],
                colors: [topColor, midColor, bottomColor],
              ),
            ),
            child: DefaultTextStyle.merge(
              style: TextStyle(color: GlassPalette.inkPrimary(context)),
              child: widget.child,
            ),
          ),
        ),
      ),
    );

    if (isInteractive) {
      innerSurface = Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          onHighlightChanged: (v) {
            if (mounted) {
              setState(() => _pressed = v);
              if (v) _triggerShimmer();
            }
          },
          borderRadius: radius,
          splashColor: isLight
              ? tint.withValues(alpha: 0.14)
              : Colors.white.withValues(alpha: 0.14),
          highlightColor: isLight
              ? tint.withValues(alpha: 0.06)
              : Colors.white.withValues(alpha: 0.06),
          child: innerSurface,
        ),
      );
    }

    // Outer UNCLIPPED shadow & hover-lift housing so sculptural Light Mode
    // shadows radiate naturally across the porcelain canvas!
    Widget card = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      transform: Matrix4.translationValues(
        0,
        _hovered && !_pressed ? (isInteractive ? -2.5 : -1.0) : 0,
        0,
      ),
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: isLight
            ? GlassPalette.lightRaisedShadows(
                hovered: _hovered,
                pressed: _pressed,
                accentGlow: accentGlow,
              )
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: _hovered ? 0.38 : 0.32),
                  blurRadius: _hovered ? 28 : 24,
                  offset: Offset(0, _hovered ? 14 : 12),
                ),
                if (hasCustomTint)
                  BoxShadow(
                    color: tint.withValues(
                      alpha: _pressed ? 0.20 : (_hovered ? 0.14 : 0.08),
                    ),
                    blurRadius: _hovered ? 22 : 18,
                    spreadRadius: -4,
                  ),
              ],
      ),
      child: innerSurface,
    );

    if (isInteractive) {
      card = AnimatedScale(
        scale: _pressed ? 0.984 : 1.0,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutBack,
        child: card,
      );
    }

    card = MouseRegion(
      cursor: isInteractive ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) {
        if (!mounted) return;
        setState(() => _hovered = true);
        _triggerShimmer();
      },
      onExit: (_) {
        if (!mounted) return;
        setState(() => _hovered = false);
      },
      child: card,
    );

    if (widget.margin != null) {
      return Padding(padding: widget.margin!, child: card);
    }
    return card;
  }
}

class _LiquidSpecularBorderPainter extends CustomPainter {
  const _LiquidSpecularBorderPainter({
    required this.borderRadius,
    required this.accentColor,
    required this.pressed,
    required this.hovered,
    this.isLight = false,
    this.shimmerProgress = -1.0,
  });

  final double borderRadius;
  final Color accentColor;
  final bool pressed;
  final bool hovered;
  final bool isLight;
  final double shimmerProgress;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final outerRRect = RRect.fromRectAndRadius(
      rect.deflate(0.7),
      Radius.circular(borderRadius),
    );

    // 1. Subtle studio top-left glass reflection sheen (porcelain/crystal gloss)
    if (isLight && size.height > 20) {
      canvas.save();
      canvas.clipRRect(outerRRect);
      final glossRect = Rect.fromLTWH(0, 0, size.width, size.height * 0.50);
      final glossPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0.0, 0.42, 1.0],
          colors: [
            Colors.white.withValues(alpha: hovered ? 0.56 : 0.42),
            Colors.white.withValues(alpha: 0.10),
            Colors.white.withValues(alpha: 0.0),
          ],
        ).createShader(glossRect);
      canvas.drawRect(glossRect, glossPaint);

      // 2. Dynamic hover/tap diagonal crystal shimmer sweep
      if (shimmerProgress >= 0.0 && shimmerProgress <= 1.0) {
        final sweepX = -size.width * 0.45 + (size.width * 1.9 * shimmerProgress);
        final beamRect = Rect.fromLTWH(
          sweepX - size.width * 0.22,
          -size.height * 0.2,
          size.width * 0.44,
          size.height * 1.4,
        );
        final beamPaint = Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withValues(alpha: 0.0),
              Colors.white.withValues(alpha: 0.48),
              accentColor.withValues(alpha: 0.14),
              Colors.white.withValues(alpha: 0.0),
            ],
          ).createShader(beamRect);
        canvas.drawRect(rect, beamPaint);
      }
      canvas.restore();
    } else if (!isLight && shimmerProgress >= 0.0 && shimmerProgress <= 1.0) {
      canvas.save();
      canvas.clipRRect(outerRRect);
      final sweepX = -size.width * 0.45 + (size.width * 1.9 * shimmerProgress);
      final beamRect = Rect.fromLTWH(
        sweepX - size.width * 0.22,
        -size.height * 0.2,
        size.width * 0.44,
        size.height * 1.4,
      );
      final beamPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.0),
            Colors.white.withValues(alpha: 0.16),
            accentColor.withValues(alpha: 0.10),
            Colors.white.withValues(alpha: 0.0),
          ],
        ).createShader(beamRect);
      canvas.drawRect(rect, beamPaint);
      canvas.restore();
    }

    // 3. Precision machined outer specular bevel rim
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = pressed ? 1.55 : (hovered ? 1.45 : 1.25)
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.30, 0.68, 1.0],
        colors: isLight
            ? [
                Colors.white.withValues(alpha: 0.98),
                accentColor.withValues(
                  alpha: pressed ? 0.65 : (hovered ? 0.56 : 0.38),
                ),
                GlassPalette.lightShadowDark.withValues(alpha: 0.68),
                Colors.white.withValues(alpha: 0.72),
              ]
            : [
                Colors.white.withValues(
                  alpha: pressed ? 0.65 : (hovered ? 0.58 : 0.46),
                ),
                accentColor.withValues(
                  alpha: pressed ? 0.50 : (hovered ? 0.42 : 0.28),
                ),
                Colors.white.withValues(alpha: 0.08),
                Colors.white.withValues(alpha: 0.24),
              ],
      ).createShader(rect);
    canvas.drawRRect(outerRRect, rimPaint);

    // 4. Micro inner specular hairline bevel (adds authentic machined thickness)
    if (isLight && size.width > 24 && size.height > 24) {
      final innerRRect = RRect.fromRectAndRadius(
        rect.deflate(2.0),
        Radius.circular((borderRadius - 1.5).clamp(2.0, borderRadius)),
      );
      final innerPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0.0, 0.45, 1.0],
          colors: [
            Colors.white.withValues(alpha: 0.72),
            Colors.white.withValues(alpha: 0.14),
            Colors.transparent,
          ],
        ).createShader(rect);
      canvas.drawRRect(innerRRect, innerPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _LiquidSpecularBorderPainter oldDelegate) {
    return oldDelegate.borderRadius != borderRadius ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.pressed != pressed ||
        oldDelegate.hovered != hovered ||
        oldDelegate.isLight != isLight ||
        oldDelegate.shimmerProgress != shimmerProgress;
  }
}

/// Interactive Liquid Glass & Sculpted Porcelain capsule pill badge with
/// hover lift, jewel-tint active halo, and spring scale feedback on tap.
class GlassPill extends StatefulWidget {
  const GlassPill({
    super.key,
    required this.label,
    this.icon,
    this.color = GlassPalette.cyan,
    this.selected = false,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    this.fontSize = 12,
  });

  final String label;
  final IconData? icon;
  final Color color;
  final bool selected;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final double fontSize;

  @override
  State<GlassPill> createState() => _GlassPillState();
}

class _GlassPillState extends State<GlassPill> {
  bool _pressed = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isLight = GlassPalette.isLight(context);
    final accent = GlassPalette.accentInk(context, widget.color);
    final isInteractive = widget.onTap != null;

    final List<Color> gradientColors;
    if (isLight) {
      if (widget.selected) {
        gradientColors = [
          Color.alphaBlend(
            widget.color.withValues(alpha: _hovered ? 0.25 : 0.20),
            GlassPalette.lightCardTop,
          ),
          Color.alphaBlend(
            widget.color.withValues(alpha: _hovered ? 0.15 : 0.11),
            GlassPalette.lightCardBottom,
          ),
        ];
      } else {
        gradientColors = [
          _hovered
              ? Colors.white
              : GlassPalette.lightCardTop,
          Color.alphaBlend(
            widget.color.withValues(alpha: _hovered ? 0.07 : 0.0),
            GlassPalette.lightCardBottom,
          ),
        ];
      }
    } else {
      final baseColor = widget.selected ? accent : Colors.white;
      gradientColors = [
        baseColor.withValues(
          alpha: widget.selected ? (_hovered ? 0.40 : 0.34) : (_hovered ? 0.19 : 0.14),
        ),
        baseColor.withValues(
          alpha: widget.selected ? 0.20 : 0.06,
        ),
      ];
    }

    final labelColor = widget.selected
        ? (isLight ? accent : Colors.white)
        : (isLight
            ? (_hovered
                ? GlassPalette.lightTextPrimary
                : GlassPalette.lightTextSecondary)
            : GlassPalette.textSecondary);

    final pill = AnimatedContainer(
      duration: const Duration(milliseconds: 190),
      curve: Curves.easeOutCubic,
      transform: Matrix4.translationValues(
        0,
        _hovered && isInteractive && !_pressed ? -1.4 : 0,
        0,
      ),
      padding: widget.padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gradientColors,
        ),
        border: Border.all(
          color: widget.selected
              ? accent.withValues(alpha: isLight ? 0.65 : 0.80)
              : (isLight
                  ? (_hovered
                      ? accent.withValues(alpha: 0.42)
                      : Colors.white.withValues(alpha: 0.90))
                  : Colors.white.withValues(alpha: _hovered ? 0.42 : 0.28)),
          width: widget.selected ? 1.35 : 1.1,
        ),
        boxShadow: isLight
            ? (_pressed
                ? [
                    BoxShadow(
                      color: GlassPalette.lightShadowDark.withValues(alpha: 0.45),
                      blurRadius: 4,
                      offset: const Offset(1, 1.5),
                    ),
                  ]
                : [
                    BoxShadow(
                      color: GlassPalette.lightShadowLight
                          .withValues(alpha: _hovered ? 1.0 : 0.94),
                      blurRadius: _hovered ? 10 : 7,
                      offset: const Offset(-2.5, -2.5),
                    ),
                    BoxShadow(
                      color: GlassPalette.lightShadowDark
                          .withValues(alpha: _hovered ? 0.72 : 0.58),
                      blurRadius: _hovered ? 12 : 8,
                      offset: Offset(2.5, _hovered ? 4.5 : 3.5),
                    ),
                    if (widget.selected || _hovered)
                      BoxShadow(
                        color: widget.color.withValues(
                          alpha: widget.selected ? 0.24 : 0.14,
                        ),
                        blurRadius: 12,
                        spreadRadius: -2,
                        offset: const Offset(0, 3),
                      ),
                  ])
            : (widget.selected || _hovered
                ? [
                    BoxShadow(
                      color: widget.color.withValues(
                        alpha: widget.selected ? 0.26 : 0.14,
                      ),
                      blurRadius: 12,
                      spreadRadius: -2,
                    ),
                  ]
                : null),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.icon != null) ...[
            Icon(
              widget.icon,
              size: widget.fontSize + 2,
              color: widget.selected && !isLight ? Colors.white : accent,
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: widget.fontSize,
                fontWeight: widget.selected ? FontWeight.w800 : FontWeight.w600,
                color: labelColor,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ],
      ),
    );

    if (!isInteractive) return pill;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (mounted) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (mounted) setState(() => _hovered = false);
      },
      child: GestureDetector(
        onTap: widget.onTap,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: _pressed ? 0.93 : 1.0,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutBack,
          child: pill,
        ),
      ),
    );
  }
}

/// Custom animated radial progress gauge for teacher appraisal scores.
/// In Light Mode, sculpted directly from the Image 5 reference gauge:
/// raised porcelain housing + recessed circular track + luminous sweep gradient
/// + active specular dot + sculpted center medallion.
class ScoreRing extends StatelessWidget {
  const ScoreRing({
    super.key,
    required this.progress,
    required this.centerText,
    required this.subText,
    required this.color,
    this.size = 64,
    this.strokeWidth = 6,
  });

  final double progress;
  final String centerText;
  final String subText;
  final Color color;
  final double size;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    final isLight = GlassPalette.isLight(context);
    final accentInk = GlassPalette.accentInk(context, color);

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: progress.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 760),
      curve: Curves.easeOutCubic,
      builder: (context, animProgress, _) {
        return Container(
          width: size,
          height: size,
          decoration: isLight
              ? BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      GlassPalette.lightCardTop,
                      GlassPalette.lightCardBottom,
                    ],
                  ),
                  boxShadow: [
                    const BoxShadow(
                      color: GlassPalette.lightShadowLight,
                      blurRadius: 8,
                      offset: Offset(-3, -3),
                    ),
                    BoxShadow(
                      color: GlassPalette.lightShadowDark.withValues(alpha: 0.72),
                      blurRadius: 10,
                      offset: const Offset(3.5, 4.5),
                    ),
                  ],
                )
              : null,
          child: CustomPaint(
            painter: _ScoreRingPainter(
              progress: animProgress,
              color: accentInk,
              glowColor: color,
              strokeWidth: strokeWidth,
              isLight: isLight,
              trackColor: isLight
                  ? GlassPalette.lightInsetBg
                  : Colors.white.withValues(alpha: 0.12),
            ),
            child: Center(
              child: Container(
                width: (size - strokeWidth * 2.7).clamp(18.0, size),
                height: (size - strokeWidth * 2.7).clamp(18.0, size),
                decoration: isLight
                    ? BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color(0xFFFFFFFF),
                            GlassPalette.lightSurface,
                          ],
                        ),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.9),
                          width: 1.0,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: GlassPalette.lightShadowDark
                                .withValues(alpha: 0.42),
                            blurRadius: 5,
                            offset: const Offset(1.5, 2),
                          ),
                        ],
                      )
                    : null,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      centerText,
                      style: TextStyle(
                        fontSize: size * 0.23,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.inkPrimary(context),
                        height: 1.05,
                      ),
                    ),
                    if (subText.isNotEmpty)
                      Text(
                        subText,
                        style: TextStyle(
                          fontSize: size * 0.13,
                          fontWeight: FontWeight.w700,
                          color: GlassPalette.inkMuted(context),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ScoreRingPainter extends CustomPainter {
  _ScoreRingPainter({
    required this.progress,
    required this.color,
    required this.glowColor,
    required this.strokeWidth,
    required this.trackColor,
    required this.isLight,
  });

  final double progress;
  final Color color;
  final Color glowColor;
  final double strokeWidth;
  final Color trackColor;
  final bool isLight;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final pad = isLight ? strokeWidth * 0.85 : strokeWidth * 0.5;
    final radius = (math.min(size.width, size.height) / 2) - pad;
    if (radius <= 2) return;

    // 1. Recessed track groove
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    if (isLight) {
      // Subtle inset top-left groove shadow inside channel
      final grooveShadow = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            GlassPalette.lightShadowDark.withValues(alpha: 0.60),
            Colors.white.withValues(alpha: 0.85),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius + strokeWidth * 0.42, grooveShadow);
    }

    if (progress <= 0.001) return;

    final sweepAngle = 2 * math.pi * progress;
    final arcRect = Rect.fromCircle(center: center, radius: radius);

    // 2. Soft ambient glow halo under progress arc
    final glowPaint = Paint()
      ..color = glowColor.withValues(alpha: isLight ? 0.28 : 0.36)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth + 3
      ..strokeCap = StrokeCap.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    canvas.drawArc(arcRect, -math.pi / 2, sweepAngle, false, glowPaint);

    // 3. Rich luminous SweepGradient progress arc
    final leadTint = Color.lerp(glowColor, Colors.white, isLight ? 0.28 : 0.35)!;
    final activePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: math.pi * 2,
        colors: [leadTint, glowColor, color, leadTint],
        transform: const GradientRotation(-math.pi / 2),
      ).createShader(arcRect);

    canvas.drawArc(arcRect, -math.pi / 2, sweepAngle, false, activePaint);

    // 4. Specular catchlight bead on the leading tip of the arc
    final endAngle = -math.pi / 2 + sweepAngle;
    final tipOffset = Offset(
      center.dx + radius * math.cos(endAngle),
      center.dy + radius * math.sin(endAngle),
    );
    canvas.drawCircle(
      tipOffset,
      strokeWidth * 0.28,
      Paint()..color = Colors.white.withValues(alpha: 0.90),
    );
  }

  @override
  bool shouldRepaint(covariant _ScoreRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.glowColor != glowColor ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.isLight != isLight;
  }
}

/// Sculpted inset/recessed neumorphic input well in Light Mode that lifts smoothly
/// with a luminous cyan halo when focused; frosted glass input in Dark Mode.
class GlassTextField extends StatefulWidget {
  const GlassTextField({
    super.key,
    required this.controller,
    required this.hint,
    this.prefixIcon,
    this.suffixIcon,
    this.onChanged,
    this.keyboardType,
    this.maxLines = 1,
    this.readOnly = false,
    this.obscureText = false,
  });

  final TextEditingController controller;
  final String hint;
  final IconData? prefixIcon;
  final Widget? suffixIcon;
  final ValueChanged<String>? onChanged;
  final TextInputType? keyboardType;
  final int maxLines;
  final bool readOnly;
  final bool obscureText;

  @override
  State<GlassTextField> createState() => _GlassTextFieldState();
}

class _GlassTextFieldState extends State<GlassTextField> {
  final FocusNode _focusNode = FocusNode();
  bool _focused = false;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (mounted && _focused != _focusNode.hasFocus) {
      setState(() => _focused = _focusNode.hasFocus);
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isLight = GlassPalette.isLight(context);
    final cyanInk = GlassPalette.accentInk(context, GlassPalette.cyan);

    return MouseRegion(
      onEnter: (_) {
        if (mounted) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (mounted) setState(() => _hovered = false);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: isLight
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: _focused
                      ? const [
                          Color(0xFFFFFFFF),
                          GlassPalette.lightCardTop,
                        ]
                      : [
                          GlassPalette.lightInsetBg,
                          _hovered
                              ? const Color(0xFFEAEEF6)
                              : const Color(0xFFE7EDF6),
                        ],
                )
              : null,
          color: isLight
              ? null
              : Colors.white.withValues(
                  alpha: _focused ? 0.13 : (_hovered ? 0.10 : 0.08),
                ),
          border: Border.all(
            color: _focused
                ? cyanInk.withValues(alpha: isLight ? 0.78 : 0.85)
                : (isLight
                    ? (_hovered
                        ? GlassPalette.lightBorder
                        : Colors.white.withValues(alpha: 0.75))
                    : Colors.white.withValues(alpha: _hovered ? 0.28 : 0.18)),
            width: _focused ? 1.55 : 1.0,
          ),
          boxShadow: isLight
              ? (_focused
                  ? [
                      BoxShadow(
                        color: GlassPalette.cyan.withValues(alpha: 0.28),
                        blurRadius: 14,
                        spreadRadius: -1,
                        offset: const Offset(0, 3),
                      ),
                      const BoxShadow(
                        color: GlassPalette.lightShadowLight,
                        blurRadius: 8,
                        offset: Offset(-2, -2),
                      ),
                    ]
                  : const [
                      BoxShadow(
                        color: GlassPalette.lightShadowLight,
                        blurRadius: 4,
                        offset: Offset(1.5, 1.5),
                      ),
                    ])
              : (_focused
                  ? [
                      BoxShadow(
                        color: GlassPalette.cyan.withValues(alpha: 0.20),
                        blurRadius: 12,
                      ),
                    ]
                  : null),
        ),
        child: CustomPaint(
          foregroundPainter: isLight && !_focused
              ? const _NeumorphicInsetPainter(borderRadius: 16)
              : null,
          child: TextField(
            focusNode: _focusNode,
            controller: widget.controller,
            onChanged: widget.onChanged,
            keyboardType: widget.keyboardType,
            maxLines: widget.obscureText ? 1 : widget.maxLines,
            readOnly: widget.readOnly,
            obscureText: widget.obscureText,
            style: TextStyle(
              color: GlassPalette.inkPrimary(context),
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
            decoration: InputDecoration(
              hintText: widget.hint,
              hintStyle: TextStyle(
                color: GlassPalette.inkMuted(context),
                fontSize: 13.5,
              ),
              suffixIcon: widget.suffixIcon,
              prefixIcon: widget.prefixIcon != null
                  ? Icon(
                      widget.prefixIcon,
                      color: _focused ? cyanInk : GlassPalette.inkMuted(context),
                      size: 19,
                    )
                  : null,
              border: InputBorder.none,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints an authentic carved-in neumorphic inner shadow inside Light Mode
/// input wells (top-left cast dark edge + bottom-right crisp white catchlight).
class _NeumorphicInsetPainter extends CustomPainter {
  const _NeumorphicInsetPainter({required this.borderRadius});

  final double borderRadius;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(borderRadius));
    canvas.save();
    canvas.clipRRect(rrect);

    // Top-left inner recessed shadow
    final darkPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..color = GlassPalette.lightShadowDark.withValues(alpha: 0.72)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.0);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.shift(const Offset(1.5, 2.0)),
        Radius.circular(borderRadius),
      ),
      darkPaint,
    );

    // Bottom-right inner white specular highlight
    final lightPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..color = Colors.white.withValues(alpha: 0.90)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.shift(const Offset(-1.5, -1.5)),
        Radius.circular(borderRadius),
      ),
      lightPaint,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _NeumorphicInsetPainter oldDelegate) =>
      oldDelegate.borderRadius != borderRadius;
}

/// Reusable frosted-glass confirmation popup card for all Admin mutations.
Future<bool> showGlassConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  String cancelLabel = 'Cancel',
  Color confirmColor = GlassPalette.cyan,
  IconData icon = Icons.verified_user_rounded,
}) async {
  final res = await showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Confirm',
    barrierColor: Colors.black.withValues(alpha: 0.45),
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (ctx, _, __) => Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Material(
            color: Colors.transparent,
            child: GlassCard(
              tintColor: confirmColor,
              tintAlpha: 0.14,
              borderColor: confirmColor.withValues(alpha: 0.48),
              borderRadius: 24,
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SculptedIconBadge(
                        icon: icon,
                        color: confirmColor,
                        size: 40,
                        iconSize: 21,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            color: GlassPalette.inkPrimary(ctx),
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    message,
                    style: TextStyle(
                      color: GlassPalette.inkSecondary(ctx),
                      fontSize: 13,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(false),
                        child: Text(cancelLabel),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: confirmColor,
                          foregroundColor: confirmColor == GlassPalette.cyan ||
                                  confirmColor == GlassPalette.amber
                              ? GlassPalette.bgDeep
                              : Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: () => Navigator.of(ctx).pop(true),
                        icon: const Icon(Icons.check_rounded, size: 18),
                        label: Text(
                          confirmLabel,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (_, anim, __, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutBack);
      return FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.90, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
  return res == true;
}
