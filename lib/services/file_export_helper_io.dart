import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const MethodChannel _androidExportChannel = MethodChannel(
  'jc_appraisal/file_export',
);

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
  final dir = await getApplicationDocumentsDirectory();
  final exportDir =
      Directory('${dir.path}${Platform.pathSeparator}jc_appraisal_exports');
  if (!await exportDir.exists()) {
    await exportDir.create(recursive: true);
  }
  final file = File('${exportDir.path}${Platform.pathSeparator}$filename');
  await file.writeAsBytes(bytes, flush: true);

  if (Platform.isAndroid) {
    try {
      final savedLocation = await _androidExportChannel.invokeMethod<String>(
        share ? 'saveAndShare' : 'saveOnly',
        <String, dynamic>{
          'filePath': file.path,
          'filename': filename,
          'mimeType': _mimeTypeForFilename(filename),
        },
      );
      if (savedLocation != null && savedLocation.trim().isNotEmpty) {
        return savedLocation;
      }
    } on MissingPluginException {
      // Fallback safely in headless unit tests
    } on PlatformException {
      // Keep local file saved even if share sheet cannot open
    }
  }

  return file.path;
}

Future<String> writeOfflineBackupFile(Uint8List bytes, String filename) async {
  final dir = await getApplicationDocumentsDirectory();
  final backupDir =
      Directory('${dir.path}${Platform.pathSeparator}jc_offline_backups');
  if (!await backupDir.exists()) {
    await backupDir.create(recursive: true);
  }
  final file = File('${backupDir.path}${Platform.pathSeparator}$filename');
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}

Future<String> shareTextToWhatsApp(
  String text, {
  String subject = 'JC-BEST Allocation Update',
}) async {
  if (Platform.isAndroid) {
    try {
      final res = await _androidExportChannel.invokeMethod<String>(
        'shareText',
        <String, dynamic>{
          'text': text,
          'subject': subject,
        },
      );
      return res ?? 'shared';
    } on MissingPluginException {
      return 'unavailable';
    } on PlatformException {
      return 'unavailable';
    }
  }
  return 'clipboard';
}
