import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import '../theme/glass_theme.dart';

/// Full-screen cosmic gradient canvas with softly drifting ambient orbs
/// that give BackdropFilter cards genuine frosted-glass depth on desktop & mobile.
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
      duration: const Duration(seconds: 16),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _orbCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                GlassPalette.bgDeep,
                GlassPalette.bgMid,
                GlassPalette.bgIndigo,
                Color(0xFF0A192F),
              ],
            ),
          ),
        ),
        AnimatedBuilder(
          animation: _orbCtrl,
          builder: (context, _) {
            final t = _orbCtrl.value * 2 * math.pi;
            final dx = math.sin(t) * 18;
            final dy = math.cos(t) * 14;
            return Stack(
              children: [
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
  });

  final double size;
  final Color color;
  final double alpha;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 48, sigmaY: 48),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                color.withValues(alpha: alpha),
                color.withValues(alpha: 0.0),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Core Apple iOS 26-inspired Liquid Glass container:
/// - High-saturation refractive frosted backdrop blur
/// - Directional diagonal specular rim highlight bevel (`_LiquidSpecularBorderPainter`)
/// - Subtle top-edge inner lens reflection sheen
/// - Dynamic spring scale feedback when interactive ([onTap] != null)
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

class _GlassCardState extends State<GlassCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final tint = widget.tintColor ?? Colors.white;
    final radius = BorderRadius.circular(widget.borderRadius);

    Widget content = ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: widget.blurSigma,
          sigmaY: widget.blurSigma,
        ),
        child: CustomPaint(
          foregroundPainter: _LiquidSpecularBorderPainter(
            borderRadius: widget.borderRadius,
            accentColor: widget.borderColor ?? tint,
            pressed: _pressed,
          ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            padding: widget.padding,
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                stops: const [0.0, 0.42, 1.0],
                colors: [
                  Colors.white.withValues(alpha: _pressed ? 0.16 : 0.12),
                  tint.withValues(alpha: widget.tintAlpha + (_pressed ? 0.06 : 0.02)),
                  tint.withValues(alpha: widget.tintAlpha * 0.72),
                ],
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.32),
                  blurRadius: 24,
                  offset: const Offset(0, 12),
                ),
                if (widget.tintColor != null)
                  BoxShadow(
                    color: tint.withValues(alpha: _pressed ? 0.16 : 0.07),
                    blurRadius: 18,
                    spreadRadius: -4,
                  ),
              ],
            ),
            child: widget.child,
          ),
        ),
      ),
    );

    if (widget.onTap != null) {
      content = AnimatedScale(
        scale: _pressed ? 0.982 : 1.0,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutBack,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            onHighlightChanged: (v) {
              if (mounted) setState(() => _pressed = v);
            },
            borderRadius: radius,
            splashColor: Colors.white.withValues(alpha: 0.14),
            highlightColor: Colors.white.withValues(alpha: 0.06),
            child: content,
          ),
        ),
      );
    }

    if (widget.margin != null) {
      return Padding(padding: widget.margin!, child: content);
    }
    return content;
  }
}

class _LiquidSpecularBorderPainter extends CustomPainter {
  const _LiquidSpecularBorderPainter({
    required this.borderRadius,
    required this.accentColor,
    required this.pressed,
  });

  final double borderRadius;
  final Color accentColor;
  final bool pressed;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(0.6),
      Radius.circular(borderRadius),
    );
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = pressed ? 1.45 : 1.15
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.32, 0.70, 1.0],
        colors: [
          Colors.white.withValues(alpha: pressed ? 0.62 : 0.46),
          accentColor.withValues(alpha: pressed ? 0.45 : 0.28),
          Colors.white.withValues(alpha: 0.08),
          Colors.white.withValues(alpha: 0.24),
        ],
      ).createShader(rect);
    canvas.drawRRect(rrect, rimPaint);
  }

  @override
  bool shouldRepaint(covariant _LiquidSpecularBorderPainter oldDelegate) {
    return oldDelegate.borderRadius != borderRadius ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.pressed != pressed;
  }
}

/// Interactive iOS 26 Liquid Glass capsule pill badge with specular top sheen
/// and tactile spring scale on tap.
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

  @override
  Widget build(BuildContext context) {
    final topAlpha = widget.selected ? 0.34 : 0.14;
    final botAlpha = widget.selected ? 0.20 : 0.06;
    final baseColor = widget.selected ? widget.color : Colors.white;

    final pill = AnimatedContainer(
      duration: const Duration(milliseconds: 190),
      curve: Curves.easeOutCubic,
      padding: widget.padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            baseColor.withValues(alpha: topAlpha),
            baseColor.withValues(alpha: botAlpha),
          ],
        ),
        border: Border.all(
          color: widget.selected
              ? widget.color.withValues(alpha: 0.78)
              : Colors.white.withValues(alpha: 0.28),
          width: widget.selected ? 1.2 : 1.0,
        ),
        boxShadow: widget.selected
            ? [
                BoxShadow(
                  color: widget.color.withValues(alpha: 0.24),
                  blurRadius: 12,
                  spreadRadius: -2,
                ),
              ]
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.icon != null) ...[
            Icon(
              widget.icon,
              size: widget.fontSize + 2,
              color: widget.selected ? Colors.white : widget.color,
            ),
            const SizedBox(width: 6),
          ],
          Text(
            widget.label,
            style: TextStyle(
              fontSize: widget.fontSize,
              fontWeight: widget.selected ? FontWeight.w700 : FontWeight.w500,
              color: widget.selected ? Colors.white : GlassPalette.textSecondary,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );

    if (widget.onTap == null) return pill;
    return GestureDetector(
      onTap: widget.onTap,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.94 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutBack,
        child: pill,
      ),
    );
  }
}

/// Custom radial progress ring for teacher appraisal scores.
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
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ScoreRingPainter(
          progress: progress.clamp(0.0, 1.0),
          color: color,
          strokeWidth: strokeWidth,
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                centerText,
                style: TextStyle(
                  fontSize: size * 0.24,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  height: 1.05,
                ),
              ),
              if (subText.isNotEmpty)
                Text(
                  subText,
                  style: TextStyle(
                    fontSize: size * 0.14,
                    fontWeight: FontWeight.w600,
                    color: GlassPalette.textMuted,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScoreRingPainter extends CustomPainter {
  _ScoreRingPainter({
    required this.progress,
    required this.color,
    required this.strokeWidth,
  });

  final double progress;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;

    final trackPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.12)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0) return;

    final sweepAngle = 2 * math.pi * progress;
    final activePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      sweepAngle,
      false,
      activePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _ScoreRingPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}

class GlassTextField extends StatelessWidget {
  const GlassTextField({
    super.key,
    required this.controller,
    required this.hint,
    this.prefixIcon,
    this.onChanged,
    this.keyboardType,
    this.maxLines = 1,
  });

  final TextEditingController controller;
  final String hint;
  final IconData? prefixIcon;
  final ValueChanged<String>? onChanged;
  final TextInputType? keyboardType;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: Colors.white.withValues(alpha: 0.08),
        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
      ),
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        keyboardType: keyboardType,
        maxLines: maxLines,
        style: const TextStyle(color: Colors.white, fontSize: 14),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(color: GlassPalette.textMuted, fontSize: 13.5),
          prefixIcon: prefixIcon != null
              ? Icon(prefixIcon, color: GlassPalette.textMuted, size: 19)
              : null,
          border: InputBorder.none,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        ),
      ),
    );
  }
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
    barrierColor: Colors.black.withValues(alpha: 0.62),
    transitionDuration: const Duration(milliseconds: 220),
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
                      Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: confirmColor.withValues(alpha: 0.18),
                        ),
                        child: Icon(icon, color: confirmColor, size: 22),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          title,
                          style: const TextStyle(
                            color: Colors.white,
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
                    style: const TextStyle(
                      color: GlassPalette.textSecondary,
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
