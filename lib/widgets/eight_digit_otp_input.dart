import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/glass_theme.dart';

/// Sleek, responsive 8-digit segmented OTP input box (`[0][1][2][3] · [4][5][6][7]`).
/// Uses a single underlying numeric [TextField] for flawless paste, backspace,
/// and mobile autofill support on both Flutter Web and Android.
class EightDigitOtpInput extends StatefulWidget {
  const EightDigitOtpInput({
    super.key,
    required this.controller,
    this.length = 8,
    this.accentColor,
    this.onChanged,
    this.onCompleted,
    this.enabled = true,
  });

  final TextEditingController controller;
  final int length;
  final Color? accentColor;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onCompleted;
  final bool enabled;

  @override
  State<EightDigitOtpInput> createState() => _EightDigitOtpInputState();
}

class _EightDigitOtpInputState extends State<EightDigitOtpInput> {
  final FocusNode _focusNode = FocusNode();
  String _lastNotified = '';

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_handleControllerChange);
    _focusNode.addListener(_handleFocusChange);
  }

  @override
  void didUpdateWidget(covariant EightDigitOtpInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleControllerChange);
      widget.controller.addListener(_handleControllerChange);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleControllerChange);
    _focusNode.removeListener(_handleFocusChange);
    _focusNode.dispose();
    super.dispose();
  }

  void _handleFocusChange() {
    if (mounted) setState(() {});
  }

  void _handleControllerChange() {
    final digits = widget.controller.text.replaceAll(RegExp(r'\D'), '');
    if (digits != _lastNotified) {
      _lastNotified = digits;
      widget.onChanged?.call(digits);
      if (digits.length == widget.length) {
        widget.onCompleted?.call(digits);
      }
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final isLight = GlassPalette.isLight(context);
    final accent = widget.accentColor ?? GlassPalette.cyan;
    final digits = widget.controller.text.replaceAll(RegExp(r'\D'), '');
    final focused = _focusNode.hasFocus;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 360.0;
        const gap = 5.0;
        const midSepW = 14.0;
        const totalSpacing = gap * 6 + midSepW;
        final rawCellW = (maxW - totalSpacing) / widget.length;
        final cellW = rawCellW.clamp(28.0, 44.0);
        final cellH = (cellW * 1.24).clamp(42.0, 52.0);
        final fontSize = (cellW * 0.50).clamp(16.0, 21.0);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.enabled
              ? () {
                  _focusNode.requestFocus();
                  widget.controller.selection = TextSelection.collapsed(
                    offset: widget.controller.text.length,
                  );
                }
              : null,
          child: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 1,
                height: 1,
                child: Opacity(
                  opacity: 0.0,
                  child: TextField(
                    controller: widget.controller,
                    focusNode: _focusNode,
                    enabled: widget.enabled,
                    keyboardType: TextInputType.number,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    enableSuggestions: false,
                    autocorrect: false,
                    maxLength: widget.length,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(widget.length),
                    ],
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      counterText: '',
                    ),
                  ),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < widget.length; i++) ...[
                    if (i == 4)
                      SizedBox(
                        width: midSepW,
                        child: Center(
                          child: Container(
                            width: 5,
                            height: 2.2,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(99),
                              color: GlassPalette.inkMuted(context)
                                  .withValues(alpha: 0.55),
                            ),
                          ),
                        ),
                      )
                    else if (i > 0)
                      const SizedBox(width: gap),
                    _OtpDigitBox(
                      width: cellW,
                      height: cellH,
                      fontSize: fontSize,
                      char: i < digits.length ? digits[i] : '',
                      isActive: focused &&
                          (i == digits.length ||
                              (digits.length == widget.length &&
                                  i == widget.length - 1)),
                      isFilled: i < digits.length,
                      accent: accent,
                      isLight: isLight,
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _OtpDigitBox extends StatelessWidget {
  const _OtpDigitBox({
    required this.width,
    required this.height,
    required this.fontSize,
    required this.char,
    required this.isActive,
    required this.isFilled,
    required this.accent,
    required this.isLight,
  });

  final double width;
  final double height;
  final double fontSize;
  final String char;
  final bool isActive;
  final bool isFilled;
  final Color accent;
  final bool isLight;

  @override
  Widget build(BuildContext context) {
    final bgColor = isFilled
        ? accent.withValues(alpha: isLight ? 0.10 : 0.16)
        : (isLight
            ? const Color(0xFFF8FAFC)
            : Colors.white.withValues(alpha: 0.055));
    final borderColor = isActive
        ? accent
        : (isFilled
            ? accent.withValues(alpha: 0.58)
            : GlassPalette.subtleTileBorder(context));

    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: width,
      height: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: bgColor,
        border: Border.all(
          color: borderColor,
          width: isActive ? 1.8 : 1.15,
        ),
        boxShadow: isActive
            ? [
                BoxShadow(
                  color: accent.withValues(alpha: 0.24),
                  blurRadius: 10,
                  spreadRadius: 0.5,
                ),
              ]
            : null,
      ),
      child: char.isNotEmpty
          ? Text(
              char,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.w900,
                color: GlassPalette.inkPrimary(context),
                height: 1.0,
              ),
            )
          : (isActive
              ? Container(
                  width: 2,
                  height: fontSize * 0.95,
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(99),
                  ),
                )
              : Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: GlassPalette.inkMuted(context)
                        .withValues(alpha: 0.28),
                  ),
                )),
    );
  }
}
