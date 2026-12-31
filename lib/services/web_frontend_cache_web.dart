import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';

/// Downloads & saves ALL web frontend files into the browser's CacheStorage
/// (`jc-appraisal-pwa-v10`), including Flutter's `FontManifest.json` fonts
/// (`MaterialIcons-Regular.otf`), `AssetManifest.json` assets, icons, CanvasKit,
/// and optional role-scoped user data / avatar URLs so the app works cleanly
/// offline with zero missing icons or broken images.
class WebFrontendCache {
  const WebFrontendCache._();

  static const String _cacheName = 'jc-appraisal-pwa-v12';
  static const String _flagKey = 'jc_frontend_cached_v12';

  static void clearCacheFlags() {
    try {
      final storage = _window['localStorage'] as JSObject?;
      if (storage == null) return;
      storage.callMethod<JSAny?>('removeItem'.toJS, 'jc_frontend_cached_v8'.toJS);
      storage.callMethod<JSAny?>('removeItem'.toJS, 'jc_frontend_cached_v9'.toJS);
      storage.callMethod<JSAny?>('removeItem'.toJS, 'jc_frontend_cached_v10'.toJS);
      storage.callMethod<JSAny?>('removeItem'.toJS, 'jc_frontend_cached_v11'.toJS);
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

  static Future<String?> _fetchTextAndCache(JSObject cache, String url) async {
    try {
      final fetchPromise = _window.callMethod<JSPromise<JSObject>>(
        'fetch'.toJS,
        url.toJS,
      );
      final res = await fetchPromise.toDart;
      final ok = (res['ok'] as JSBoolean?)?.toDart ?? false;
      if (!ok) return null;
      final clone = res.callMethod<JSObject>('clone'.toJS);
      await cache.callMethod<JSPromise<JSAny?>>('put'.toJS, url.toJS, clone).toDart;
      final text = await res.callMethod<JSPromise<JSString>>('text'.toJS).toDart;
      return text.toDart;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> downloadAll({
    void Function(int completed, int total)? onProgress,
    Future<void> Function()? onCacheUserData,
    List<String> extraUrls = const [],
  }) async {
    try {
      // 1. Ensure service worker is registered to intercept subsequent offline visits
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
      final cache = await cachesObj
          .callMethod<JSPromise<JSObject>>('open'.toJS, _cacheName.toJS)
          .toDart;

      // Determine browser engine to fetch the exact CanvasKit variant needed
      final ua = (nav?['userAgent'] as JSString?)?.toDart ?? '';
      final isChromium = ua.contains('Chrome') || ua.contains('Edg/');

      final urlSet = <String>{
        './',
        './index.html',
        './manifest.json',
        './flutter_bootstrap.js',
        './flutter.js',
        './main.dart.js',
        './version.json',
        './assets/FontManifest.json',
        './assets/AssetManifest.json',
        './assets/AssetManifest.bin',
        './assets/AssetManifest.bin.json',
        './assets/fonts/MaterialIcons-Regular.otf',
        './assets/packages/cupertino_icons/assets/CupertinoIcons.ttf',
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
        ...extraUrls.where((u) => u.trim().isNotEmpty),
      };

      // 3. Dynamically parse FontManifest.json & AssetManifest.json so EVERY
      //    font (MaterialIcons, custom fonts) & bundled image/asset is cached.
      final fontManifestTxt =
          await _fetchTextAndCache(cache, './assets/FontManifest.json');
      if (fontManifestTxt != null && fontManifestTxt.isNotEmpty) {
        try {
          final parsed = jsonDecode(fontManifestTxt);
          if (parsed is List) {
            for (final family in parsed) {
              if (family is Map && family['fonts'] is List) {
                for (final f in (family['fonts'] as List)) {
                  if (f is Map && f['asset'] != null) {
                    final asset = f['asset'].toString().trim();
                    if (asset.isNotEmpty) {
                      urlSet.add('./assets/$asset');
                    }
                  }
                }
              }
            }
          }
        } catch (_) {}
      }

      final assetManifestTxt =
          await _fetchTextAndCache(cache, './assets/AssetManifest.json');
      if (assetManifestTxt != null && assetManifestTxt.isNotEmpty) {
        try {
          final parsed = jsonDecode(assetManifestTxt);
          if (parsed is Map) {
            for (final entry in parsed.values) {
              if (entry is List) {
                for (final item in entry) {
                  final asset = item.toString().trim();
                  if (asset.isNotEmpty && !asset.contains('..')) {
                    urlSet.add('./assets/$asset');
                  }
                }
              }
            }
          }
        } catch (_) {}
      }

      final urls = urlSet.toList();
      final totalSteps = urls.length + (onCacheUserData != null ? 1 : 0);
      var done = 0;
      var savedCount = 0;
      onProgress?.call(0, totalSteps);

      for (final url in urls) {
        try {
          final fetchPromise = _window.callMethod<JSPromise<JSObject>>(
            'fetch'.toJS,
            url.toJS,
          );
          final res = await fetchPromise.toDart;
          final ok = (res['ok'] as JSBoolean?)?.toDart ?? false;
          if (ok) {
            await cache
                .callMethod<JSPromise<JSAny?>>('put'.toJS, url.toJS, res)
                .toDart;
            savedCount++;
          }
        } catch (_) {
          // Continue caching remaining frontend assets
        }
        done++;
        onProgress?.call(done, totalSteps);
      }

      if (onCacheUserData != null) {
        try {
          await onCacheUserData();
        } catch (_) {}
        done++;
        onProgress?.call(done, totalSteps);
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
