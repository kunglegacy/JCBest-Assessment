import 'dart:async';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'device_notification_bridge_stub.dart'
    if (dart.library.js_interop) 'device_notification_bridge_web.dart'
    as web_impl;

/// Native device OS notification bridge across Android (`NotificationManager` +
/// `AlarmManager`) and Web / Installed PWA (`Notification` API + Service Worker).
///
/// Never displays an in-app bell icon — notifications appear directly in the
/// user's OS notification shade and deep-link to exact screens when tapped.
class DeviceNotificationBridge {
  const DeviceNotificationBridge._();

  static const MethodChannel _channel =
      MethodChannel('jc_appraisal/notifications');
  static final StreamController<String> _tapController =
      StreamController<String>.broadcast();
  static final Map<int, Timer> _sessionTimers = {};
  static bool _initialized = false;

  static Stream<String> get onNotificationTap => _tapController.stream;

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<String?> initialize() async {
    if (_initialized) return null;
    _initialized = true;

    if (kIsWeb) {
      web_impl.registerWebNotificationTapCallback((route) {
        if (route.isNotEmpty) _tapController.add(route);
      });
      return web_impl.consumeInitialWebNotificationRoute();
    }

    if (_isAndroid) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onNotificationTap') {
          final route = call.arguments?.toString().trim() ?? '';
          if (route.isNotEmpty) {
            _tapController.add(route);
          }
        }
      });
      try {
        final route = await _channel.invokeMethod<String>('initialize');
        return (route != null && route.trim().isNotEmpty) ? route.trim() : null;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static Future<bool> isPermissionGranted() async {
    if (kIsWeb) {
      return web_impl.isWebNotificationPermissionGranted();
    }
    if (_isAndroid) {
      try {
        return await _channel.invokeMethod<bool>('isPermissionGranted') ??
            false;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  static Future<String> getWebPermissionState() async {
    if (!kIsWeb) {
      return (await isPermissionGranted()) ? 'granted' : 'default';
    }
    return web_impl.getWebNotificationPermissionState();
  }

  static Future<bool> requestPermission() async {
    if (kIsWeb) {
      return web_impl.requestWebNotificationPermission();
    }
    if (_isAndroid) {
      try {
        return await _channel.invokeMethod<bool>('requestPermission') ?? false;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  static Future<void> showNotification({
    required int id,
    required String title,
    required String body,
    required String route,
    String tag = '',
  }) async {
    if (kIsWeb) {
      await web_impl.showWebDeviceNotification(
        title: title,
        body: body,
        route: route,
        tag: tag,
      );
      return;
    }
    if (_isAndroid) {
      try {
        await _channel.invokeMethod<void>('showNotification', {
          'id': id,
          'title': title,
          'body': body,
          'route': route,
        });
      } catch (_) {}
    }
  }

  static Future<void> scheduleNotification({
    required int id,
    required String title,
    required String body,
    required String route,
    required DateTime triggerAt,
    String tag = '',
  }) async {
    final now = DateTime.now();
    if (!triggerAt.isAfter(now)) return;

    if (_isAndroid) {
      try {
        await _channel.invokeMethod<void>('scheduleNotification', {
          'id': id,
          'title': title,
          'body': body,
          'route': route,
          'triggerAtMillis': triggerAt.millisecondsSinceEpoch,
        });
      } catch (_) {}
      return;
    }

    if (kIsWeb) {
      _sessionTimers[id]?.cancel();
      final delay = triggerAt.difference(now);
      if (delay.inHours <= 24) {
        _sessionTimers[id] = Timer(delay, () {
          showNotification(
            id: id,
            title: title,
            body: body,
            route: route,
            tag: tag,
          );
        });
      }
    }
  }

  static Future<void> cancelScheduledNotification(int id) async {
    _sessionTimers.remove(id)?.cancel();
    if (_isAndroid) {
      try {
        await _channel.invokeMethod<void>('cancelNotification', {'id': id});
      } catch (_) {}
    }
  }
}
