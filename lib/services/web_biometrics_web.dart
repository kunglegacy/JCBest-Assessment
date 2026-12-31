import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

/// WebAuthn platform-authenticator helper for installed iOS Safari PWA,
/// Android Chrome PWA, and desktop web browsers (Face ID / Touch ID / Fingerprint).
class WebBiometrics {
  const WebBiometrics._();

  static String _storageKey(String userId) => 'jc_webauthn_cred_$userId';

  static JSObject get _window => globalContext;

  static Future<bool> isAvailable() async {
    try {
      final pkc = _window['PublicKeyCredential'];
      if (pkc == null || pkc.isUndefinedOrNull) return false;
      final pkcObj = pkc as JSObject;
      final hasFn = pkcObj
          .hasProperty('isUserVerifyingPlatformAuthenticatorAvailable'.toJS)
          .toDart;
      if (!hasFn) return false;
      final promise = pkcObj.callMethod<JSPromise<JSBoolean>>(
        'isUserVerifyingPlatformAuthenticatorAvailable'.toJS,
      );
      final res = await promise.toDart;
      return res.toDart;
    } catch (_) {
      return false;
    }
  }

  static Uint8List _randomBytes(int length) {
    final buf = Uint8List(length);
    try {
      final crypto = _window['crypto'] as JSObject?;
      if (crypto != null) {
        final jsArr = buf.toJS;
        crypto.callMethod<JSAny?>('getRandomValues'.toJS, jsArr);
        return jsArr.toDart;
      }
    } catch (_) {}
    final now = DateTime.now().microsecondsSinceEpoch;
    for (var i = 0; i < length; i++) {
      buf[i] = ((now >> ((i % 4) * 8)) + i * 31) & 0xFF;
    }
    return buf;
  }

  static String? _validRpId() {
    try {
      final loc = _window['location'] as JSObject?;
      final host = (loc?['hostname'] as JSString?)?.toDart ?? '';
      if (host.isEmpty) return null;
      final isIp = RegExp(r'^(\d{1,3}\.){3}\d{1,3}$').hasMatch(host) ||
          host.contains(':');
      return isIp ? null : host;
    } catch (_) {
      return null;
    }
  }

  static bool _isIpOrigin() {
    try {
      final loc = _window['location'] as JSObject?;
      final host = (loc?['hostname'] as JSString?)?.toDart ?? '';
      return RegExp(r'^(\d{1,3}\.){3}\d{1,3}$').hasMatch(host) ||
          host == '[::1]';
    } catch (_) {
      return false;
    }
  }

  static Future<bool> registerAndVerify({
    required String userId,
    required String userName,
  }) async {
    try {
      if (_isIpOrigin()) return false;
      final nav = _window['navigator'] as JSObject?;
      final creds = nav?['credentials'] as JSObject?;
      if (creds == null) return false;

      final challenge = _randomBytes(32);
      final encodedId = utf8.encode(userId);
      final userIdBytes = Uint8List.fromList(
        encodedId.length > 64 ? encodedId.sublist(0, 64) : encodedId,
      );
      final cleanName = userName.trim().isEmpty ? 'officer' : userName.trim();
      final rpId = _validRpId();
      final rp = <String, Object?>{'name': 'JC-BEST Appraisal'};
      if (rpId != null) rp['id'] = rpId;

      final publicKey = <String, Object?>{
        'challenge': challenge,
        'rp': rp,
        'user': <String, Object?>{
          'id': userIdBytes,
          'name': cleanName,
          'displayName': cleanName,
        },
        'pubKeyCredParams': <Map<String, Object?>>[
          {'type': 'public-key', 'alg': -7},
          {'type': 'public-key', 'alg': -257},
        ],
        'authenticatorSelection': <String, Object?>{
          'authenticatorAttachment': 'platform',
          'userVerification': 'required',
          'residentKey': 'discouraged',
          'requireResidentKey': false,
        },
        'timeout': 60000,
      }.jsify();

      final options = <String, Object?>{'publicKey': publicKey}.jsify();
      final promise =
          creds.callMethod<JSPromise<JSAny?>>('create'.toJS, options);
      final created = await promise.toDart;
      if (created == null || created.isUndefinedOrNull) return false;

      final credObj = created as JSObject;
      final rawIdAny = credObj['rawId'];
      if (rawIdAny != null && !rawIdAny.isUndefinedOrNull) {
        final rawBuf = (rawIdAny as JSArrayBuffer).toDart.asUint8List();
        final b64 = base64UrlEncode(rawBuf);
        final storage = _window['localStorage'] as JSObject?;
        storage?.callMethod<JSAny?>(
          'setItem'.toJS,
          _storageKey(userId).toJS,
          b64.toJS,
        );
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> authenticate({required String userId}) async {
    try {
      if (_isIpOrigin()) return false;
      final storage = _window['localStorage'] as JSObject?;
      final storedJs = storage?.callMethod<JSString?>(
        'getItem'.toJS,
        _storageKey(userId).toJS,
      );
      final storedB64 = storedJs?.toDart;
      if (storedB64 == null || storedB64.isEmpty) {
        return await registerAndVerify(userId: userId, userName: userId);
      }

      final nav = _window['navigator'] as JSObject?;
      final creds = nav?['credentials'] as JSObject?;
      if (creds == null) return false;

      final credId = base64Url.decode(base64Url.normalize(storedB64));
      final challenge = _randomBytes(32);
      final rpId = _validRpId();

      final publicKeyMap = <String, Object?>{
        'challenge': challenge,
        'allowCredentials': <Map<String, Object?>>[
          {
            'type': 'public-key',
            'id': credId,
          },
        ],
        'userVerification': 'required',
        'timeout': 60000,
      };
      if (rpId != null) publicKeyMap['rpId'] = rpId;

      final options = <String, Object?>{'publicKey': publicKeyMap}.jsify();
      final promise = creds.callMethod<JSPromise<JSAny?>>('get'.toJS, options);
      final assertion = await promise.toDart;
      return assertion != null && !assertion.isUndefinedOrNull;
    } catch (_) {
      return false;
    }
  }
}
