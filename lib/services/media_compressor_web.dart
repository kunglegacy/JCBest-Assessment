import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

@JS('__jcCompressVideoBytes')
external JSPromise<JSAny?>? _jcCompressVideoBytes(
  JSUint8Array rawBytes,
  JSString mimeType,
);

/// Compresses video in Web browsers via `window.__jcCompressVideoBytes`
/// (Canvas + MediaRecorder + silent AudioContext transcoder).
Future<({Uint8List bytes, String contentType, String extension})?>
    compressVideoPlatform({
  String? path,
  required Uint8List rawBytes,
  required String mimeType,
}) async {
  if (rawBytes.lengthInBytes < 350 * 1024) return null;
  try {
    if (!globalContext.has('__jcCompressVideoBytes')) return null;
    final promise = _jcCompressVideoBytes(rawBytes.toJS, mimeType.toJS);
    if (promise == null) return null;
    final result = await promise.toDart;
    if (result == null || !result.isA<JSObject>()) return null;

    final obj = result as JSObject;
    final jsBytes = obj.getProperty<JSAny?>('bytes'.toJS);
    if (jsBytes == null || !jsBytes.isA<JSUint8Array>()) return null;

    final outBytes = (jsBytes as JSUint8Array).toDart;
    if (outBytes.isEmpty || outBytes.lengthInBytes >= rawBytes.lengthInBytes) {
      return null;
    }

    final ctVal = obj.getProperty<JSAny?>('contentType'.toJS);
    final extVal = obj.getProperty<JSAny?>('extension'.toJS);
    final contentType =
        (ctVal != null && ctVal.isA<JSString>()) ? (ctVal as JSString).toDart : 'video/webm';
    final extension =
        (extVal != null && extVal.isA<JSString>()) ? (extVal as JSString).toDart : 'webm';

    return (
      bytes: outBytes,
      contentType: contentType,
      extension: extension,
    );
  } catch (_) {
    return null;
  }
}
