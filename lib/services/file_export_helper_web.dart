import 'dart:js_interop';
import 'dart:typed_data';
import 'package:web/web.dart' as web;

Future<String> saveOrDownloadFile(Uint8List bytes, String filename) async {
  final jsBytes = bytes.toJS;
  final blob = web.Blob(
    <JSAny>[jsBytes].toJS,
    web.BlobPropertyBag(
      type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    ),
  );
  final url = web.URL.createObjectURL(blob);
  final anchor = web.document.createElement('a') as web.HTMLAnchorElement
    ..href = url
    ..download = filename
    ..style.display = 'none';
  web.document.body?.appendChild(anchor);
  anchor.click();
  anchor.remove();
  web.URL.revokeObjectURL(url);
  return 'Downloaded: $filename';
}

Future<String> writeOfflineBackupFile(Uint8List bytes, String filename) async {
  // On Web, offline Excel backups are persisted in SharedPreferences (base64)
  // and can be downloaded on demand via saveOrDownloadFile without auto-popping tabs.
  return 'Web offline cache: $filename (${bytes.length} bytes)';
}
