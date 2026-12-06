import 'dart:io';
import 'dart:typed_data';
import 'package:video_compress/video_compress.dart';

/// Compresses local mobile video cleanly at medium H.264 quality (~80-90% size reduction
/// while keeping classroom details sharp and readable).
Future<({Uint8List bytes, String contentType, String extension})?>
    compressVideoNativeFile(String path) async {
  try {
    final info = await VideoCompress.compressVideo(
      path,
      quality: VideoQuality.MediumQuality,
      deleteOrigin: false,
      includeAudio: true,
    );
    final compressedFile = info?.file;
    if (compressedFile != null && await compressedFile.exists()) {
      final bytes = await compressedFile.readAsBytes();
      return (bytes: bytes, contentType: 'video/mp4', extension: 'mp4');
    }
  } catch (_) {}
  try {
    final raw = await File(path).readAsBytes();
    return (bytes: raw, contentType: 'video/mp4', extension: 'mp4');
  } catch (_) {
    return null;
  }
}
