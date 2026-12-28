import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'package:web/web.dart' as web;

bool _listenerAttached = false;

void registerWebNotificationTapCallback(void Function(String route) onTap) {
  if (_listenerAttached) return;
  _listenerAttached = true;
  try {
    web.window.addEventListener(
      'jc-notif-route',
      ((web.CustomEvent event) {
        final detail = event.detail.dartify()?.toString() ?? '';
        if (detail.isNotEmpty) {
          onTap(detail);
        }
      }).toJS,
    );
  } catch (_) {}
}

Future<String?> consumeInitialWebNotificationRoute() async {
  try {
    final fn = globalContext['jcConsumeInitialNotifRoute'];
    if (fn == null || fn.isUndefinedOrNull) return null;
    final res = globalContext.callMethod<JSString?>(
      'jcConsumeInitialNotifRoute'.toJS,
    );
    final route = res?.toDart.trim() ?? '';
    return route.isEmpty ? null : route;
  } catch (_) {
    return null;
  }
}

Future<String> getWebNotificationPermissionState() async {
  try {
    final fn = globalContext['jcGetNotifPermission'];
    if (fn == null || fn.isUndefinedOrNull) return 'unsupported';
    final res = globalContext.callMethod<JSString?>(
      'jcGetNotifPermission'.toJS,
    );
    return res?.toDart ?? 'unsupported';
  } catch (_) {
    return 'unsupported';
  }
}

Future<bool> isWebNotificationPermissionGranted() async {
  return (await getWebNotificationPermissionState()) == 'granted';
}

Future<bool> requestWebNotificationPermission() async {
  try {
    final fn = globalContext['jcRequestNotifPermission'];
    if (fn == null || fn.isUndefinedOrNull) return false;
    final promise = globalContext.callMethod<JSPromise<JSString?>>(
      'jcRequestNotifPermission'.toJS,
    );
    final res = await promise.toDart;
    return res?.toDart == 'granted';
  } catch (_) {
    return false;
  }
}

Future<bool> showWebDeviceNotification({
  required String title,
  required String body,
  required String route,
  required String tag,
}) async {
  try {
    final fn = globalContext['jcShowDeviceNotification'];
    if (fn == null || fn.isUndefinedOrNull) return false;
    final promise = globalContext.callMethod<JSPromise<JSBoolean?>>(
      'jcShowDeviceNotification'.toJS,
      title.toJS,
      body.toJS,
      route.toJS,
      tag.toJS,
    );
    final ok = await promise.toDart;
    return ok?.toDart ?? false;
  } catch (_) {
    return false;
  }
}
