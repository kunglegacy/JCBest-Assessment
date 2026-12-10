import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';

/// Downloads & saves all web frontend files into the browser's CacheStorage
/// (`jc-appraisal-pwa-v8`) so subsequent launches open immediately without
/// re-downloading bundles from the network. Web-only (not PWA install).
class WebFrontendCache {
  const WebFrontendCache._();

  static const String _cacheName = 'jc-appraisal-pwa-v9';
  static const String _flagKey = 'jc_frontend_cached_v9';

  static void clearCacheFlags() {
    try {
      final storage = _window['localStorage'] as JSObject?;
      if (storage == null) return;
      storage.callMethod<JSAny?>('removeItem'.toJS, 'jc_frontend_cached_v8'.toJS);
      storage.callMethod<JSAny?>('removeItem'.toJS, _flagKey.toJS);
    } catch (_) {}
  }

  static final ValueNotifier<bool> cachedNotifier = ValueNotifier<bool>(
    isCached(),
  );

  static JSObject get _window => globalContext;

  static bool isCached() {
    try {
      final storage = _window['localStorage'] as JSObject?;
      final val = storage?.callMethod<JSString?>(
        'getItem'.toJS,
        _flagKey.toJS,
      );
      return val?.toDart == '1';
    } catch (_) {
      return false;
    }
  }

  static Future<bool> downloadAll({
    void Function(int completed, int total)? onProgress,
  }) async {
    try {
      // 1. Ensure service worker is registered to intercept subsequent visits
      final nav = _window['navigator'] as JSObject?;
      final sw = nav?['serviceWorker'] as JSObject?;
      if (sw != null && !sw.isUndefinedOrNull) {
        try {
          final opts = <String, Object?>{'updateViaCache': 'none'}.jsify();
          final regPromise = sw.callMethod<JSPromise<JSAny?>>(
            'register'.toJS,
            'sw.js'.toJS,
            opts,
          );
          await regPromise.toDart;
        } catch (_) {}
      }

      // 2. Open CacheStorage directly from the page
      final cachesObj = _window['caches'] as JSObject?;
      if (cachesObj == null || cachesObj.isUndefinedOrNull) {
        return false;
      }
      final cachePromise = cachesObj.callMethod<JSPromise<JSObject>>(
        'open'.toJS,
        _cacheName.toJS,
      );
      final cache = await cachePromise.toDart;

      // Determine browser engine to fetch the exact CanvasKit variant needed
      final ua = (nav?['userAgent'] as JSString?)?.toDart ?? '';
      final isChromium = ua.contains('Chrome') || ua.contains('Edg/');

      final urls = <String>[
        './',
        './index.html',
        './manifest.json',
        './flutter_bootstrap.js',
        './flutter.js',
        './main.dart.js',
        './AssetManifest.json',
        './AssetManifest.bin',
        './AssetManifest.bin.json',
        './FontManifest.json',
        './icons/favicon.ico',
        './icons/logo.webp',
        './assets/web/icons/logo.webp',
        if (isChromium) ...[
          './canvaskit/chromium/canvaskit.js',
          './canvaskit/chromium/canvaskit.wasm',
        ] else ...[
          './canvaskit/canvaskit.js',
          './canvaskit/canvaskit.wasm',
        ],
      ];

      var done = 0;
      var savedCount = 0;
      onProgress?.call(0, urls.length);

      for (final url in urls) {
        try {
          final fetchPromise = _window.callMethod<JSPromise<JSObject>>(
            'fetch'.toJS,
            url.toJS,
          );
          final res = await fetchPromise.toDart;
          final ok = (res['ok'] as JSBoolean?)?.toDart ?? false;
          if (ok) {
            final putPromise = cache.callMethod<JSPromise<JSAny?>>(
              'put'.toJS,
              url.toJS,
              res,
            );
            await putPromise.toDart;
            savedCount++;
          }
        } catch (_) {
          // Continue caching remaining frontend assets
        }
        done++;
        onProgress?.call(done, urls.length);
      }

      if (savedCount > 0) {
        final storage = _window['localStorage'] as JSObject?;
        storage?.callMethod<JSAny?>(
          'setItem'.toJS,
          _flagKey.toJS,
          '1'.toJS,
        );
        cachedNotifier.value = true;
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }
}
