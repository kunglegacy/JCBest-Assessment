import 'dart:typed_data';

Future<String> saveOrDownloadFile(Uint8List bytes, String filename) async {
  return 'Prepared: $filename (${bytes.length} bytes)';
}

Future<String> writeOfflineBackupFile(Uint8List bytes, String filename) async {
  return 'Cached: $filename (${bytes.length} bytes)';
}
