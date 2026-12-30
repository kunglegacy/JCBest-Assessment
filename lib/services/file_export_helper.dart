import 'dart:typed_data';

import 'file_export_helper_stub.dart'
    if (dart.library.js_interop) 'file_export_helper_web.dart'
    if (dart.library.io) 'file_export_helper_io.dart' as impl;

/// Saves or triggers browser download for an `.xlsx` (or other binary) export.
/// When [share] is `true`, opens the built-in device share sheet (Android/Web Share).
/// When [share] is `false`, downloads/saves the file directly without popping a share sheet.
Future<String> saveOrDownloadFile(
  Uint8List bytes,
  String filename, {
  bool share = true,
}) {
  return impl.saveOrDownloadFile(bytes, filename, share: share);
}

/// Persists a per-user offline `.xlsx` backup on the device filesystem (IO)
/// or records its availability on Web.
Future<String> writeOfflineBackupFile(Uint8List bytes, String filename) {
  return impl.writeOfflineBackupFile(bytes, filename);
}

/// Opens the built-in device share sheet (Android) or Web Share / WhatsApp
/// link (`https://wa.me/?text=...`) on Web with the formatted allocation notice.
Future<String> shareTextToWhatsApp(
  String text, {
  String subject = 'JC-BEST Allocation Update',
}) {
  return impl.shareTextToWhatsApp(text, subject: subject);
}
