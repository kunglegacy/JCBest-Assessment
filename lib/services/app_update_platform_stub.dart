import 'dart:async';

/// Non-web stub for platform update inspection and reload.
class AppUpdatePlatform {
  const AppUpdatePlatform._();

  static void attachListeners({required VoidCallback onSignal}) {}

  static Future<String?> fetchVersionManifest() async => null;

  static Future<bool> checkServiceWorkerWaiting() async => false;

  static Future<void> applyUpdateAndReload() async {}
}

typedef VoidCallback = void Function();
