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

Future<String> saveOrDownloadFile(
  Uint8List bytes,
  String filename, {
  bool share = true,
}) async {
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

  if (!share) {
    return 'Downloaded: $filename';
  }

  // 2. Trigger native OS Share Sheet when requested and supported (mobile Chrome/Safari/PWA).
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

  return shared
      ? 'Saved & Shared: $filename'
      : 'Downloaded $filename — attach it in WhatsApp to share.';
}

Future<String> writeOfflineBackupFile(Uint8List bytes, String filename) async {
  // On Web, offline Excel backups are persisted in SharedPreferences (base64)
  // and can be downloaded on demand via saveOrDownloadFile without auto-popping tabs.
  return 'Web offline cache: $filename (${bytes.length} bytes)';
}

Future<String> shareTextToWhatsApp(
  String text, {
  String subject = 'JC-BEST Allocation Update',
}) async {
  // 1. Prefer built-in Web Share API (mobile browsers & installed PWAs)
  try {
    final navObj = globalContext['navigator'] as JSObject?;
    final hasShare = navObj != null &&
        navObj['share'] != null &&
        !navObj['share'].isUndefinedOrNull;
    if (hasShare) {
      final shareData = JSObject();
      shareData['title'] = subject.toJS;
      shareData['text'] = text.toJS;

      var canShare = true;
      final hasCanShare =
          navObj['canShare'] != null && !navObj['canShare'].isUndefinedOrNull;
      if (hasCanShare) {
        final check = navObj.callMethod<JSBoolean>('canShare'.toJS, shareData);
        canShare = check.toDart;
      }

      if (canShare) {
        await navObj
            .callMethod<JSPromise<JSAny?>>('share'.toJS, shareData)
            .toDart;
        return 'shared';
      }
    }
  } catch (_) {
    // Fall through to WhatsApp link if Web Share dismissed or unavailable
  }

  // 2. Fallback: open WhatsApp Web/App compose URL directly
  try {
    final encoded = Uri.encodeComponent(text);
    final url = 'https://wa.me/?text=$encoded';
    web.window.open(url, '_blank');
    return 'whatsapp_opened';
  } catch (_) {
    return 'clipboard';
  }
}
