import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../services/web_frontend_cache.dart';
import '../theme/glass_theme.dart';
import 'glass_widgets.dart';

/// Web-only download bar allowing users on new browsers to cache all frontend
/// assets to their device so future visits load immediately.
/// Never rendered on Android/iOS native apps.
class WebFrontendDownloadBanner extends StatefulWidget {
  const WebFrontendDownloadBanner({
    super.key,
    this.margin = const EdgeInsets.only(bottom: 12),
  });

  final EdgeInsetsGeometry margin;

  @override
  State<WebFrontendDownloadBanner> createState() =>
      _WebFrontendDownloadBannerState();
}

class _WebFrontendDownloadBannerState extends State<WebFrontendDownloadBanner> {
  bool _downloading = false;
  int _done = 0;
  int _total = 0;

  Future<void> _startDownload() async {
    if (_downloading) return;
    setState(() {
      _downloading = true;
      _done = 0;
      _total = 0;
    });

    final ok = await WebFrontendCache.downloadAll(
      onProgress: (done, total) {
        if (mounted) {
          setState(() {
            _done = done;
            _total = total;
          });
        }
      },
    );

    if (!mounted) return;
    setState(() => _downloading = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Successful: Frontend files downloaded. Next visit will load fast.'
              : 'Failed: Could not cache files. Check connection and try again.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) return const SizedBox.shrink();

    return ValueListenableBuilder<bool>(
      valueListenable: WebFrontendCache.cachedNotifier,
      builder: (context, isCached, _) {
        if (isCached && !_downloading) return const SizedBox.shrink();

        final progress =
            (_total > 0) ? (_done / _total).clamp(0.0, 1.0) : null;

        return Padding(
          padding: widget.margin,
          child: GlassCard(
            tintColor: GlassPalette.cyan,
            tintAlpha: 0.12,
            borderColor: GlassPalette.cyan.withValues(alpha: 0.42),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.download_for_offline_rounded,
                      color: GlassPalette.cyan,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _downloading
                            ? 'Downloading frontend ($_done/$_total)...'
                            : 'Download app files for instant loading',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: GlassPalette.cyan,
                        foregroundColor: GlassPalette.bgDeep,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _downloading ? null : _startDownload,
                      icon: _downloading
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: GlassPalette.bgDeep,
                              ),
                            )
                          : const Icon(Icons.download_rounded, size: 17),
                      label: Text(
                        _downloading ? 'Saving...' : 'Download',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                if (_downloading) ...[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 4,
                      backgroundColor: Colors.white.withValues(alpha: 0.12),
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        GlassPalette.cyan,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
