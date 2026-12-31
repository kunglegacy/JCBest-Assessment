import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../services/android_auto_update_service.dart';
import '../theme/glass_theme.dart';

Future<void> showAndroidUpdateDialog(
  BuildContext context,
  RemoteAppUpdateConfig config,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: !config.forceUpdate,
    builder: (ctx) => _AndroidUpdateDialog(config: config),
  );
}

class _AndroidUpdateDialog extends StatefulWidget {
  const _AndroidUpdateDialog({required this.config});

  final RemoteAppUpdateConfig config;

  @override
  State<_AndroidUpdateDialog> createState() => _AndroidUpdateDialogState();
}

class _AndroidUpdateDialogState extends State<_AndroidUpdateDialog> {
  bool _downloading = false;
  bool _installing = false;
  bool _needsPermission = false;
  int _progressPercent = 0;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  String? _downloadedPath;
  String? _errorMessage;
  CancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  String _formatMb(int bytes) {
    if (bytes <= 0) return '0.0 MB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _startUpdate() async {
    if (_downloading || _installing) return;
    setState(() {
      _downloading = true;
      _installing = false;
      _needsPermission = false;
      _errorMessage = null;
      _progressPercent = 0;
      _receivedBytes = 0;
      _totalBytes = 0;
    });

    final token = CancelToken();
    _cancelToken = token;

    try {
      final filePath = await AndroidAutoUpdateService.instance.downloadApk(
        apkUrl: widget.config.apkUrl,
        versionTag: widget.config.latestVersion,
        cancelToken: token,
        onProgress: (pct, received, total) {
          if (!mounted) return;
          setState(() {
            _progressPercent = pct;
            _receivedBytes = received;
            _totalBytes = total;
          });
        },
      );

      if (!mounted) return;
      setState(() {
        _downloading = false;
        _installing = true;
        _downloadedPath = filePath;
        _progressPercent = 100;
      });

      final launched =
          await AndroidAutoUpdateService.instance.installApk(filePath);
      if (!mounted) return;
      if (!launched) {
        setState(() {
          _installing = false;
          _needsPermission = true;
        });
      } else {
        setState(() {
          _installing = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _installing = false;
        _errorMessage = e is DioException && CancelToken.isCancel(e)
            ? 'Download cancelled.'
            : 'Update download failed. Check your connection and try again.';
      });
    }
  }

  Future<void> _retryInstall() async {
    final path = _downloadedPath;
    if (path == null) {
      await _startUpdate();
      return;
    }
    setState(() {
      _installing = true;
      _errorMessage = null;
    });
    final launched = await AndroidAutoUpdateService.instance.installApk(path);
    if (!mounted) return;
    setState(() {
      _installing = false;
      _needsPermission = !launched;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF111623) : Colors.white;
    final borderColor =
        isDark ? Colors.white.withValues(alpha: 0.14) : const Color(0xFFE2E8F0);
    final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final bodyColor = isDark ? Colors.white70 : const Color(0xFF475569);
    final badgeBg =
        isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);
    final notesLines = widget.config.releaseNotes
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    return PopScope(
      canPop: !widget.config.forceUpdate && !_downloading,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: borderColor, width: 1.2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.55 : 0.14),
                blurRadius: 32,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: GlassPalette.cyan.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.system_update_rounded,
                      color: GlassPalette.cyan,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.config.forceUpdate
                              ? 'Required Update Available'
                              : 'Update Available',
                          style: TextStyle(
                            color: titleColor,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'JC-BEST Appraisal',
                          style: TextStyle(
                            color: bodyColor,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              // Current vs New Version Badge
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: borderColor),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      'v${widget.config.currentVersion} (${widget.config.currentVersionCode})',
                      style: TextStyle(
                        color: bodyColor,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 10),
                      child: Icon(
                        Icons.arrow_forward_rounded,
                        size: 16,
                        color: GlassPalette.cyan,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: GlassPalette.cyan.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        'v${widget.config.latestVersion} (${widget.config.versionCode})',
                        style: const TextStyle(
                          color: GlassPalette.cyan,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (notesLines.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  "What's New",
                  style: TextStyle(
                    color: titleColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                  ),
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 160),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: notesLines
                          .map(
                            (line) => Padding(
                              padding: const EdgeInsets.only(bottom: 5),
                              child: Text(
                                line.startsWith('-') || line.startsWith('•')
                                    ? line
                                    : '• $line',
                                style: TextStyle(
                                  color: bodyColor,
                                  fontSize: 13,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                ),
              ],
              if (_downloading || _installing) ...[
                const SizedBox(height: 18),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    minHeight: 9,
                    value: _downloading && _totalBytes > 0
                        ? (_progressPercent / 100.0).clamp(0.0, 1.0)
                        : (_installing ? 1.0 : null),
                    backgroundColor: badgeBg,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      GlassPalette.cyan,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _installing
                          ? 'Launching installer...'
                          : _totalBytes > 0
                              ? '${_formatMb(_receivedBytes)} / ${_formatMb(_totalBytes)}'
                              : 'Downloading ${_formatMb(_receivedBytes)}...',
                      style: TextStyle(
                        color: bodyColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '$_progressPercent%',
                      style: const TextStyle(
                        color: GlassPalette.cyan,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ],
              if (_needsPermission) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: GlassPalette.amber.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: GlassPalette.amber.withValues(alpha: 0.4),
                    ),
                  ),
                  child: const Text(
                    'Please allow "Install unknown apps" for JC-BEST Appraisal in Settings, then return here to complete the update.',
                    style: TextStyle(
                      color: GlassPalette.amber,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: 12),
                Text(
                  _errorMessage!,
                  style: const TextStyle(
                    color: GlassPalette.rose,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 20),
              if (!_downloading && !_installing)
                Row(
                  children: [
                    if (!widget.config.forceUpdate) ...[
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            side: BorderSide(color: borderColor),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () {
                            AndroidAutoUpdateService.instance
                                .dismissVersion(widget.config.versionCode);
                            Navigator.of(context).pop();
                          },
                          child: Text(
                            'Later',
                            style: TextStyle(
                              color: bodyColor,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      flex: 2,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: GlassPalette.cyan,
                          foregroundColor: const Color(0xFF04101C),
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed:
                            _needsPermission ? _retryInstall : _startUpdate,
                        child: Text(
                          _needsPermission ? 'Install Update' : 'Update Now',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
