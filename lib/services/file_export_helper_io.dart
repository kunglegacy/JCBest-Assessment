import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';

Future<String> saveOrDownloadFile(Uint8List bytes, String filename) async {
  final dir = await getApplicationDocumentsDirectory();
  final exportDir = Directory('${dir.path}${Platform.pathSeparator}jc_appraisal_exports');
  if (!await exportDir.exists()) {
    await exportDir.create(recursive: true);
  }
  final file = File('${exportDir.path}${Platform.pathSeparator}$filename');
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}

Future<String> writeOfflineBackupFile(Uint8List bytes, String filename) async {
  final dir = await getApplicationDocumentsDirectory();
  final backupDir = Directory('${dir.path}${Platform.pathSeparator}jc_offline_backups');
  if (!await backupDir.exists()) {
    await backupDir.create(recursive: true);
  }
  final file = File('${backupDir.path}${Platform.pathSeparator}$filename');
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}
