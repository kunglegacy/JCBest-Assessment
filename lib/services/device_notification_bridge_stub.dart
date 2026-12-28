void registerWebNotificationTapCallback(void Function(String route) onTap) {}

Future<String?> consumeInitialWebNotificationRoute() async => null;

Future<bool> isWebNotificationPermissionGranted() async => false;

Future<String> getWebNotificationPermissionState() async => 'unsupported';

Future<bool> requestWebNotificationPermission() async => false;

Future<bool> showWebDeviceNotification({
  required String title,
  required String body,
  required String route,
  required String tag,
}) async =>
    false;
