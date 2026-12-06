import 'dart:async';
import 'dart:ui';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../models/compliance_models.dart';
import '../services/media_compression_service.dart';
import '../theme/glass_theme.dart';
import '../widgets/glass_widgets.dart';

/// Apple iOS 26 / iOS 27 Native Camera App-inspired Liquid Glass Studio:
/// - Edge-to-edge rounded squircle viewfinder with Rule-of-Thirds Grid & tap-to-focus reticle
/// - Floating translucent Liquid Glass top telemetry & quick controls
/// - Floating Liquid Glass bottom control deck with Photo/Video capsule selector & morphing Shutter ring
/// - Works identically across iPhone Safari, Chrome PWA, Android, and Desktop
/// - Auto-compresses ~80%+ before returning [MediaEvidenceItem] without leaving the app
class InAppCameraDialog extends StatefulWidget {
  const InAppCameraDialog({
    super.key,
    this.initialVideoMode = false,
  });

  final bool initialVideoMode;

  static Future<MediaEvidenceItem?> open(
    BuildContext context, {
    bool initialVideoMode = false,
  }) {
    return showGeneralDialog<MediaEvidenceItem>(
      context: context,
      barrierDismissible: false,
      barrierLabel: 'Camera',
      barrierColor: Colors.black.withValues(alpha: 0.80),
      transitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (_, __, ___) =>
          InAppCameraDialog(initialVideoMode: initialVideoMode),
      transitionBuilder: (_, anim, __, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutBack);
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  @override
  State<InAppCameraDialog> createState() => _InAppCameraDialogState();
}

class _InAppCameraDialogState extends State<InAppCameraDialog> {
  List<CameraDescription> _cameras = const [];
  int _camIdx = 0;
  CameraController? _ctrl;
  bool _initializing = true;
  String? _initError;

  late bool _videoMode;
  bool _showGrid = true;
  bool _recording = false;
  bool _processing = false;
  int _recordSeconds = 0;
  Timer? _recTimer;

  Offset? _focusPoint;
  bool _focusVisible = false;
  Timer? _focusHideTimer;

  @override
  void initState() {
    super.initState();
    _videoMode = widget.initialVideoMode;
    _initCamera();
  }

  @override
  void dispose() {
    _recTimer?.cancel();
    _focusHideTimer?.cancel();
    _ctrl?.dispose();
    super.dispose();
  }

  Future<void> _initCamera() async {
    setState(() {
      _initializing = true;
      _initError = null;
    });
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        setState(() {
          _initializing = false;
          _initError = 'No camera detected on this device.';
        });
        return;
      }
      final backIdx = _cameras.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
      );
      if (backIdx != -1 && _camIdx == 0) {
        _camIdx = backIdx;
      }
      await _startController(_cameras[_camIdx % _cameras.length]);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _initError = 'Camera permission or hardware unavailable ($e).';
      });
    }
  }

  Future<void> _startController(CameraDescription cam) async {
    final prev = _ctrl;
    _ctrl = null;
    await prev?.dispose();

    final controller = CameraController(
      cam,
      ResolutionPreset.medium,
      enableAudio: true,
    );
    try {
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _ctrl = controller;
        _initializing = false;
        _initError = null;
      });
    } catch (e) {
      await controller.dispose();
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _initError = 'Could not open camera ($e).';
      });
    }
  }

  Future<void> _flipCamera() async {
    if (_cameras.length < 2 || _recording || _processing) return;
    _camIdx = (_camIdx + 1) % _cameras.length;
    await _startController(_cameras[_camIdx]);
  }

  void _handleTapFocus(TapDownDetails details, BoxConstraints box) {
    final c = _ctrl;
    if (c == null || !c.value.isInitialized) return;
    final pos = details.localPosition;
    setState(() {
      _focusPoint = pos;
      _focusVisible = true;
    });
    _focusHideTimer?.cancel();
    _focusHideTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) setState(() => _focusVisible = false);
    });
    try {
      final normX = (pos.dx / box.maxWidth).clamp(0.0, 1.0);
      final normY = (pos.dy / box.maxHeight).clamp(0.0, 1.0);
      c.setFocusPoint(Offset(normX, normY));
      c.setExposurePoint(Offset(normX, normY));
    } catch (_) {}
  }

  Future<void> _capturePhoto() async {
    final c = _ctrl;
    if (c == null || !c.value.isInitialized || _processing) return;
    setState(() => _processing = true);
    try {
      final shot = await c.takePicture();
      final bytes = await shot.readAsBytes();
      final compressed = await MediaCompressionService.compressImageBytes(
        bytes,
        fileName: shot.name,
      );
      if (mounted) Navigator.of(context).pop(compressed);
    } catch (e) {
      if (!mounted) return;
      setState(() => _processing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed: Photo capture error ($e)')),
      );
    }
  }

  Future<void> _toggleVideoRecording() async {
    final c = _ctrl;
    if (c == null || !c.value.isInitialized || _processing) return;

    if (!_recording) {
      try {
        await c.startVideoRecording();
        _recordSeconds = 0;
        _recTimer?.cancel();
        _recTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted) return;
          setState(() => _recordSeconds++);
          if (_recordSeconds >= 45) {
            _toggleVideoRecording();
          }
        });
        setState(() => _recording = true);
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed: Video start error ($e)')),
        );
      }
      return;
    }

    _recTimer?.cancel();
    setState(() {
      _recording = false;
      _processing = true;
    });
    try {
      final videoFile = await c.stopVideoRecording();
      final compressed =
          await MediaCompressionService.compressVideoXFile(videoFile);
      if (mounted) Navigator.of(context).pop(compressed);
    } catch (e) {
      if (!mounted) return;
      setState(() => _processing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed: Video save error ($e)')),
      );
    }
  }

  Future<void> _fallbackPickFromDevice() async {
    setState(() => _processing = true);
    try {
      final picker = ImagePicker();
      if (_videoMode) {
        final vid = await picker.pickVideo(
          source: ImageSource.camera,
          maxDuration: const Duration(seconds: 45),
        );
        if (vid != null) {
          final compressed = await MediaCompressionService.compressVideoXFile(
            XFile(vid.path, name: vid.name),
          );
          if (mounted) Navigator.of(context).pop(compressed);
          return;
        }
      } else {
        final imgFile = await picker.pickImage(
          source: ImageSource.gallery,
          imageQuality: 85,
          maxWidth: 1600,
        );
        if (imgFile != null) {
          final bytes = await imgFile.readAsBytes();
          final compressed = await MediaCompressionService.compressImageBytes(
            bytes,
            fileName: imgFile.name,
          );
          if (mounted) Navigator.of(context).pop(compressed);
          return;
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _processing = false);
  }

  Widget _appleCircleControl({
    required IconData icon,
    required String tooltip,
    VoidCallback? onTap,
    bool active = false,
    Color activeColor = const Color(0xFFFFD60A), // Apple Camera Amber
  }) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: ClipOval(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: active
                    ? activeColor.withValues(alpha: 0.25)
                    : Colors.black.withValues(alpha: 0.36),
                border: Border.all(
                  color: active
                      ? activeColor.withValues(alpha: 0.78)
                      : Colors.white.withValues(alpha: 0.32),
                  width: 1.1,
                ),
              ),
              child: Icon(
                icon,
                color: active ? activeColor : Colors.white,
                size: 20,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final recStr =
        '${(_recordSeconds ~/ 60).toString().padLeft(2, '0')}:${(_recordSeconds % 60).toString().padLeft(2, '0')}';

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500, maxHeight: 740),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(34),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(34),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.34),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.65),
                  blurRadius: 40,
                  offset: const Offset(0, 18),
                ),
              ],
            ),
            child: LayoutBuilder(
              builder: (context, box) => Stack(
                fit: StackFit.expand,
                children: [
                  // 1. Edge-to-Edge Live Viewfinder + Tap Focus
                  GestureDetector(
                    onTapDown: (d) => _handleTapFocus(d, box),
                    child: Container(
                      color: Colors.black,
                      child: _initializing
                          ? const Center(
                              child: CircularProgressIndicator(
                                color: Colors.white,
                              ),
                            )
                          : (_initError != null || _ctrl == null)
                              ? Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.videocam_off_rounded,
                                          color: Color(0xFFFFD60A),
                                          size: 42,
                                        ),
                                        const SizedBox(height: 10),
                                        Text(
                                          _initError ?? 'Camera unavailable',
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(
                                            color: GlassPalette.textSecondary,
                                            fontSize: 12.5,
                                          ),
                                        ),
                                        const SizedBox(height: 16),
                                        GlassPill(
                                          label: 'Pick From Device Instead',
                                          icon: Icons.upload_file_rounded,
                                          color: GlassPalette.cyan,
                                          selected: true,
                                          onTap: _processing
                                              ? null
                                              : _fallbackPickFromDevice,
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              : FittedBox(
                                  fit: BoxFit.cover,
                                  clipBehavior: Clip.hardEdge,
                                  child: SizedBox(
                                    width: 480,
                                    height: 480 /
                                        (_ctrl!.value.aspectRatio > 0
                                            ? _ctrl!.value.aspectRatio
                                            : 0.75),
                                    child: CameraPreview(_ctrl!),
                                  ),
                                ),
                    ),
                  ),

                  // 2. Apple Camera Rule-of-Thirds Grid Overlay
                  if (_showGrid && _ctrl != null)
                    IgnorePointer(
                      child: CustomPaint(painter: _AppleThirdsGridPainter()),
                    ),

                  // 3. Tap-to-Focus Liquid Reticle Square
                  if (_focusPoint != null)
                    Positioned(
                      left: _focusPoint!.dx - 32,
                      top: _focusPoint!.dy - 32,
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: _focusVisible ? 1.0 : 0.0,
                          duration: const Duration(milliseconds: 220),
                          child: AnimatedScale(
                            scale: _focusVisible ? 1.0 : 1.35,
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutBack,
                            child: Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: const Color(0xFFFFD60A),
                                  width: 1.8,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                  // 4. Top Floating iOS 26 Liquid Glass Telemetry & Utility Pill Bar
                  Positioned(
                    top: 14,
                    left: 14,
                    right: 14,
                    child: Row(
                      children: [
                        if (_recording)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: BackdropFilter(
                              filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  color: const Color(0xFFFF3B30)
                                      .withValues(alpha: 0.88),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.34),
                                    width: 1.0,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.fiber_manual_record_rounded,
                                      size: 13,
                                      color: Colors.white,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      'REC $recStr',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        const Spacer(),
                        _appleCircleControl(
                          icon: _showGrid
                              ? Icons.grid_on_rounded
                              : Icons.grid_off_rounded,
                          tooltip: 'Grid Overlay',
                          active: _showGrid,
                          onTap: () => setState(() => _showGrid = !_showGrid),
                        ),
                        const SizedBox(width: 8),
                        _appleCircleControl(
                          icon: Icons.close_rounded,
                          tooltip: 'Close Camera',
                          onTap: _recording || _processing
                              ? null
                              : () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ),

                  // 5. Bottom Floating Apple Camera iOS 26 Liquid Glass Control Deck
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 14,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(30),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(30),
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.white.withValues(alpha: 0.16),
                                Colors.black.withValues(alpha: 0.45),
                              ],
                            ),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.34),
                              width: 1.15,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Apple-Style PHOTO / VIDEO Liquid Capsule Switcher
                              Container(
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  color: Colors.black.withValues(alpha: 0.38),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.18),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _modeTab(
                                      label: 'PHOTO',
                                      selected: !_videoMode,
                                      onTap: _recording || _processing
                                          ? null
                                          : () => setState(
                                                () => _videoMode = false,
                                              ),
                                    ),
                                    const SizedBox(width: 4),
                                    _modeTab(
                                      label: 'VIDEO',
                                      selected: _videoMode,
                                      isVideo: true,
                                      onTap: _recording || _processing
                                          ? null
                                          : () => setState(
                                                () => _videoMode = true,
                                              ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 14),

                              // Gallery | Apple Morphing Shutter Ring | Flip Camera
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  _squircleButton(
                                    icon: Icons.photo_library_rounded,
                                    label: 'Library',
                                    onTap: _recording || _processing
                                        ? null
                                        : _fallbackPickFromDevice,
                                  ),
                                  GestureDetector(
                                    onTap: (_ctrl == null || _processing)
                                        ? null
                                        : (_videoMode
                                            ? _toggleVideoRecording
                                            : _capturePhoto),
                                    child: Container(
                                      width: 78,
                                      height: 78,
                                      padding: const EdgeInsets.all(5),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: Colors.white
                                            .withValues(alpha: 0.10),
                                        border: Border.all(
                                          color: Colors.white
                                              .withValues(alpha: 0.92),
                                          width: 3.5,
                                        ),
                                      ),
                                      child: Center(
                                        child: AnimatedContainer(
                                          duration:
                                              const Duration(milliseconds: 200),
                                          curve: Curves.easeOutBack,
                                          width: _recording ? 28 : 60,
                                          height: _recording ? 28 : 60,
                                          decoration: BoxDecoration(
                                            color: _videoMode || _recording
                                                ? const Color(0xFFFF3B30)
                                                : Colors.white,
                                            borderRadius: BorderRadius.circular(
                                              _recording ? 8 : 999,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  _squircleButton(
                                    icon: Icons.flip_camera_ios_rounded,
                                    label: 'Flip',
                                    onTap: (_cameras.length < 2 ||
                                            _recording ||
                                            _processing)
                                        ? null
                                        : _flipCamera,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                  // 6. Compressing Overlay
                  if (_processing)
                    Container(
                      color: Colors.black.withValues(alpha: 0.68),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                        child: const Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircularProgressIndicator(
                                color: Color(0xFFFFD60A),
                              ),
                              SizedBox(height: 14),
                              Text(
                                'Compressing Evidence (~80%+)...',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _modeTab({
    required String label,
    required bool selected,
    bool isVideo = false,
    VoidCallback? onTap,
  }) {
    final activeAccent =
        isVideo ? const Color(0xFFFF453A) : const Color(0xFFFFD60A);
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 190),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: selected
              ? Colors.white.withValues(alpha: 0.18)
              : Colors.transparent,
          border: selected
              ? Border.all(color: Colors.white.withValues(alpha: 0.35))
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.9,
            color: selected ? activeAccent : Colors.white60,
          ),
        ),
      ),
    );
  }

  Widget _squircleButton({
    required IconData icon,
    required String label,
    VoidCallback? onTap,
  }) {
    final enabled = onTap != null;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 160),
        opacity: enabled ? 1.0 : 0.42,
        child: Container(
          width: 54,
          height: 54,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: Colors.white.withValues(alpha: 0.12),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.28),
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: Colors.white, size: 22),
              const SizedBox(height: 2),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AppleThirdsGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.18)
      ..strokeWidth = 0.8;
    final thirdW = size.width / 3;
    final thirdH = size.height / 3;
    canvas.drawLine(Offset(thirdW, 0), Offset(thirdW, size.height), paint);
    canvas.drawLine(
      Offset(thirdW * 2, 0),
      Offset(thirdW * 2, size.height),
      paint,
    );
    canvas.drawLine(Offset(0, thirdH), Offset(size.width, thirdH), paint);
    canvas.drawLine(
      Offset(0, thirdH * 2),
      Offset(size.width, thirdH * 2),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
