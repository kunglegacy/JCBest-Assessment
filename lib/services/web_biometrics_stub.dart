/// Non-web stub; mobile/desktop use `local_auth`.
class WebBiometrics {
  const WebBiometrics._();

  static Future<bool> isAvailable() async => false;

  static Future<bool> registerAndVerify({
    required String userId,
    required String userName,
  }) async =>
      false;

  static Future<bool> authenticate({required String userId}) async => false;
}
