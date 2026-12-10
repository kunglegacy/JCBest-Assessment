import 'package:flutter/foundation.dart';

/// Non-web stub: Android/iOS/Desktop native apps bundle all frontend assets locally.
class WebFrontendCache {
  const WebFrontendCache._();

  static final ValueNotifier<bool> cachedNotifier = ValueNotifier<bool>(true);

  static bool isCached() => true;

  static void clearCacheFlags() {}

  static Future<bool> downloadAll({
    void Function(int completed, int total)? onProgress,
  }) async =>
      true;
}
