import 'dart:js_interop';
import 'dart:js_interop_unsafe';

void syncWebThemeColor({required bool isLight}) {
  try {
    final hex = isLight ? '#E4EAF3' : '#050814';
    final fn = globalContext['jcSyncThemeColor'];
    if (fn != null && !fn.isUndefinedOrNull) {
      globalContext.callMethod<JSAny?>(
        'jcSyncThemeColor'.toJS,
        hex.toJS,
        isLight.toJS,
      );
    }
  } catch (_) {}
}
