import 'dart:js_interop';
import 'dart:js_interop_unsafe';

bool isStandalonePwa() {
  try {
    final win = globalContext;
    final nav = win['navigator'] as JSObject?;
    if (nav != null && nav.hasProperty('standalone'.toJS).toDart) {
      final sa = nav['standalone'];
      if (sa != null && !sa.isUndefinedOrNull && (sa as JSBoolean).toDart) {
        return true;
      }
    }
    if (win.hasProperty('matchMedia'.toJS).toDart) {
      final mql = win.callMethod<JSObject?>(
        'matchMedia'.toJS,
        '(display-mode: standalone)'.toJS,
      );
      if (mql != null) {
        final matches = mql['matches'];
        if (matches != null &&
            !matches.isUndefinedOrNull &&
            (matches as JSBoolean).toDart) {
          return true;
        }
      }
    }
  } catch (_) {}
  return false;
}

bool isIosBrowser() {
  try {
    final nav = globalContext['navigator'] as JSObject?;
    if (nav == null) return false;
    final ua = (nav['userAgent'] as JSString?)?.toDart ?? '';
    if (RegExp(r'iPhone|iPad|iPod', caseSensitive: false).hasMatch(ua)) {
      return true;
    }
    final platform = (nav['platform'] as JSString?)?.toDart ?? '';
    final touchPoints = (nav['maxTouchPoints'] as JSNumber?)?.toDartInt ?? 0;
    return platform == 'MacIntel' && touchPoints > 1;
  } catch (_) {
    return false;
  }
}
