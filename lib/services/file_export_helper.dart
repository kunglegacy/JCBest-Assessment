import 'dart:typed_data';

import 'file_export_helper_stub.dart'
    if (dart.library.js_interop) 'file_export_helper_web.dart'
    if (dart.library.io) 'file_export_helper_io.dart' as impl;

/// Saves or triggers browser download for an `.xlsx` (or other binary) export.
/// Returns the saved local file path on mobile/desktop, or `'Downloaded: <filename>'` on web.
Future<String> saveOrDownloadFile(Uint8List bytes, String filename) {
  return impl.saveOrDownloadFile(bytes, filename);
}

/// Persists a per-user offline `.xlsx` backup on the device filesystem (IO)
/// or records its availability on Web.
Future<String> writeOfflineBackupFile(Uint8List bytes, String filename) {
  return impl.writeOfflineBackupFile(bytes, filename);
}
