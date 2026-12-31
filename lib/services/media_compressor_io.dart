import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';
import 'package:video_compress/video_compress.dart';

/// Compresses local mobile video cleanly with adaptive H.264 presets
/// (~65-90% size reduction while keeping classroom evidence crisp and legible).
Future<({Uint8List bytes, String contentType, String extension})?>
    compressVideoPlatform({
  String? path,
  required Uint8List rawBytes,
  required String mimeType,
}) async {
  final origSize = rawBytes.lengthInBytes;
  if (origSize < 350 * 1024) return null;

  File? tempSource;
  try {
    // Ensure any previous interrupted compression job is cleared first.
    try {
      await VideoCompress.cancelCompression();
    } catch (_) {}

    String sourcePath = (path ?? '').trim();
    final needsCopy = sourcePath.isEmpty ||
        !await File(sourcePath).exists() ||
        (!sourcePath.toLowerCase().endsWith('.mp4') &&
            !sourcePath.toLowerCase().endsWith('.mov') &&
            !sourcePath.toLowerCase().endsWith('.m4v'));

    if (needsCopy) {
      final tempDir = await getTemporaryDirectory();
      tempSource = File(
        '${tempDir.path}${Platform.pathSeparator}jc_vid_src_${DateTime.now().millisecondsSinceEpoch}.mp4',
      );
      await tempSource.writeAsBytes(rawBytes, flush: true);
      sourcePath = tempSource.path;
    }

    // Try crisp 640x480 / 24fps first, then LowQuality, then MediumQuality.
    final qualities = <VideoQuality>[
      VideoQuality.Res640x480Quality,
      VideoQuality.LowQuality,
      VideoQuality.MediumQuality,
    ];

    Uint8List? bestBytes;
    for (final q in qualities) {
      try {
        final info = await VideoCompress.compressVideo(
          sourcePath,
          quality: q,
          deleteOrigin: false,
          includeAudio: true,
          frameRate: 24,
        );
        final compressedFile = info?.file;
        if (compressedFile != null && await compressedFile.exists()) {
          final bytes = await compressedFile.readAsBytes();
          if (bytes.isNotEmpty && bytes.lengthInBytes < origSize) {
            bestBytes = bytes;
            break;
          }
        }
      } catch (_) {
        // Try next quality preset
      }
    }

    try {
      await VideoCompress.deleteAllCache();
    } catch (_) {}

    if (bestBytes != null) {
      return (bytes: bestBytes, contentType: 'video/mp4', extension: 'mp4');
    }
  } catch (_) {
    // Fall through to caller keeping original bytes safely
  } finally {
    if (tempSource != null) {
      try {
        if (await tempSource.exists()) await tempSource.delete();
      } catch (_) {}
    }
  }
  return null;
}
