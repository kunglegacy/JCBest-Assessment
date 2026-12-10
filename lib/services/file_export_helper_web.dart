import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';
import 'package:web/web.dart' as web;

String _mimeTypeForFilename(String filename) {
  final lower = filename.trim().toLowerCase();
  if (lower.endsWith('.xlsx')) {
    return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  }
  if (lower.endsWith('.csv')) return 'text/csv';
  if (lower.endsWith('.pdf')) return 'application/pdf';
  return 'application/octet-stream';
}

Future<String> saveOrDownloadFile(Uint8List bytes, String filename) async {
  final mimeType = _mimeTypeForFilename(filename);
  final jsBytes = bytes.toJS;
  final blob = web.Blob(
    <JSAny>[jsBytes].toJS,
    web.BlobPropertyBag(type: mimeType),
  );

  // 1. Always trigger direct browser/device download so a saved copy lands in Downloads.
  final url = web.URL.createObjectURL(blob);
  final anchor = web.document.createElement('a') as web.HTMLAnchorElement
    ..href = url
    ..download = filename
    ..style.display = 'none';
  web.document.body?.appendChild(anchor);
  anchor.click();
  anchor.remove();
  Future<void>.delayed(const Duration(seconds: 2), () {
    try {
      web.URL.revokeObjectURL(url);
    } catch (_) {}
  });

  // 2. Also trigger native OS Share Sheet when supported (Installed PWA / Mobile Safari / Android Chrome).
  var shared = false;
  try {
    final navObj = globalContext['navigator'] as JSObject?;
    final hasShare = navObj != null &&
        navObj['share'] != null &&
        !navObj['share'].isUndefinedOrNull;
    if (hasShare) {
      final file = web.File(
        <JSAny>[blob].toJS,
        filename,
        web.FilePropertyBag(type: mimeType),
      );
      final filesArr = <JSAny>[file].toJS;
      final shareData = JSObject();
      shareData['files'] = filesArr;
      shareData['title'] = filename.toJS;

      var canShareFile = true;
      final hasCanShare =
          navObj['canShare'] != null && !navObj['canShare'].isUndefinedOrNull;
      if (hasCanShare) {
        final check = navObj.callMethod<JSBoolean>('canShare'.toJS, shareData);
        canShareFile = check.toDart;
      }

      if (canShareFile) {
        await navObj
            .callMethod<JSPromise<JSAny?>>('share'.toJS, shareData)
            .toDart;
        shared = true;
      }
    }
  } catch (_) {
    // User dismissed share sheet or browser blocked Web Share; file is already downloaded.
  }

  return shared ? 'Saved & Shared: $filename' : 'Downloaded: $filename';
}

Future<String> writeOfflineBackupFile(Uint8List bytes, String filename) async {
  // On Web, offline Excel backups are persisted in SharedPreferences (base64)
  // and can be downloaded on demand via saveOrDownloadFile without auto-popping tabs.
  return 'Web offline cache: $filename (${bytes.length} bytes)';
}
