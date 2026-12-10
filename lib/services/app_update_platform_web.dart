import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'web_frontend_cache.dart';

typedef VoidCallback = void Function();

/// Web implementation for cache-busted `version.json` checks, Service Worker
/// waiting/update detection, old file cleanup, and clean page reload.
class AppUpdatePlatform {
  const AppUpdatePlatform._();

  static bool _listenersAttached = false;
  static VoidCallback? _onSignal;

  static void attachListeners({required VoidCallback onSignal}) {
    _onSignal = onSignal;
    if (_listenersAttached) return;
    _listenersAttached = true;

    try {
      // Check whenever the tab/PWA returns to foreground, gains focus, or reconnects
      web.document.addEventListener(
        'visibilitychange',
        ((web.Event _) {
          if (web.document.visibilityState == 'visible') {
            _onSignal?.call();
          }
        }).toJS,
      );
      web.window.addEventListener(
        'focus',
        ((web.Event _) {
          _onSignal?.call();
        }).toJS,
      );
      web.window.addEventListener(
        'online',
        ((web.Event _) {
          _onSignal?.call();
        }).toJS,
      );
      web.window.addEventListener(
        'jc-sw-update-ready',
        ((web.Event _) {
          _onSignal?.call();
        }).toJS,
      );

      // Listen for Service Worker controller/registration updates
      final swContainer = web.window.navigator.serviceWorker;
      swContainer.ready.toDart.then((reg) {
        _bindRegistrationEvents(reg);
      }).catchError((_) {});
    } catch (_) {}
  }

  static void _bindRegistrationEvents(web.ServiceWorkerRegistration reg) {
    try {
      if (reg.waiting != null) {
        _onSignal?.call();
      }
      reg.addEventListener(
        'updatefound',
        ((web.Event _) {
          final installing = reg.installing;
          if (installing == null) return;
          installing.addEventListener(
            'statechange',
            ((web.Event _) {
              if (installing.state == 'installed' &&
                  web.window.navigator.serviceWorker.controller != null) {
                _onSignal?.call();
              }
            }).toJS,
          );
        }).toJS,
      );
    } catch (_) {}
  }

  static Future<String?> fetchVersionManifest() async {
    try {
      final ts = DateTime.now().millisecondsSinceEpoch;
      final opts = <String, Object?>{'cache': 'no-store'}.jsify();
      final res = await globalContext
          .callMethod<JSPromise<web.Response>>(
            'fetch'.toJS,
            './version.json?t=$ts'.toJS,
            opts,
          )
          .toDart;
      if (!res.ok) return null;
      final body = await res.text().toDart;
      return body.toDart;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> checkServiceWorkerWaiting() async {
    try {
      final navObj = globalContext['navigator'] as JSObject?;
      final swObj = navObj?['serviceWorker'] as JSObject?;
      if (swObj == null || swObj.isUndefinedOrNull) return false;

      final sw = web.window.navigator.serviceWorker;
      final regs = await sw.getRegistrations().toDart;
      final list = regs.toDart;
      for (final reg in list) {
        _bindRegistrationEvents(reg);
        if (reg.waiting != null) return true;
        try {
          await reg.update().toDart;
        } catch (_) {}
        if (reg.waiting != null) return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Unregisters old service workers and deletes all browser CacheStorage entries
  /// while preserving localStorage login sessions (`sb-*`), then performs a clean reload.
  static Future<void> applyUpdateAndReload() async {
    try {
      final navObj = globalContext['navigator'] as JSObject?;
      final swObj = navObj?['serviceWorker'] as JSObject?;
      if (swObj != null && !swObj.isUndefinedOrNull) {
        final sw = web.window.navigator.serviceWorker;
        final regs = await sw.getRegistrations().toDart;
        for (final reg in regs.toDart) {
          try {
            reg.waiting?.postMessage(<String, String>{'type': 'SKIP_WAITING'}.jsify());
          } catch (_) {}
          try {
            await reg.unregister().toDart;
          } catch (_) {}
        }
      }
    } catch (_) {}

    try {
      final cachesObj = globalContext['caches'] as JSObject?;
      if (cachesObj != null && !cachesObj.isUndefinedOrNull) {
        final keysAny = await cachesObj.callMethod<JSPromise<JSArray<JSString>>>('keys'.toJS).toDart;
        for (final key in keysAny.toDart) {
          try {
            await cachesObj.callMethod<JSPromise<JSBoolean>>('delete'.toJS, key).toDart;
          } catch (_) {}
        }
      }
    } catch (_) {}

    // Clear only stale frontend asset flags; NEVER clear Supabase auth tokens in localStorage.
    WebFrontendCache.clearCacheFlags();

    try {
      final ts = DateTime.now().millisecondsSinceEpoch;
      final loc = web.window.location;
      final base = '${loc.pathname}${loc.hash}';
      final sep = loc.pathname.contains('?') ? '&' : '?';
      // Navigate to a cache-busted URL; index.html immediately strips `_u` via replaceState.
      loc.replace('${loc.pathname}${sep}_u=$ts${loc.hash}');
      // Fallback reload if replace does not immediately unload
      Future<void>.delayed(const Duration(milliseconds: 250), () {
        try {
          if (base.isNotEmpty) loc.reload();
        } catch (_) {}
      });
    } catch (_) {
      try {
        web.window.location.reload();
      } catch (_) {}
    }
  }
}
