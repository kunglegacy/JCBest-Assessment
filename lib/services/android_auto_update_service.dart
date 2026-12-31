import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class RemoteAppUpdateConfig {
  const RemoteAppUpdateConfig({
    required this.latestVersion,
    required this.versionCode,
    required this.allowDownload,
    required this.forceUpdate,
    required this.apkUrl,
    required this.releaseNotes,
    required this.currentVersion,
    required this.currentVersionCode,
  });

  final String latestVersion;
  final int versionCode;
  final bool allowDownload;
  final bool forceUpdate;
  final String apkUrl;
  final String releaseNotes;
  final String currentVersion;
  final int currentVersionCode;

  bool get shouldPrompt =>
      allowDownload &&
      apkUrl.trim().isNotEmpty &&
      versionCode > currentVersionCode;
}

class AndroidAutoUpdateService {
  AndroidAutoUpdateService._();

  static final AndroidAutoUpdateService instance = AndroidAutoUpdateService._();

  static const MethodChannel _channel =
      MethodChannel('jc_appraisal/app_updater');

  static const String configRowId = 'appraisal_android';

  String? _pendingApkPath;
  bool _isChecking = false;
  int? _dismissedVersionCode;
  bool _awaitingUnknownAppsPermission = false;

  bool get isSupportedAndroid => !kIsWeb && Platform.isAndroid;

  bool get hasPendingPermissionInstall =>
      _awaitingUnknownAppsPermission &&
      _pendingApkPath != null &&
      File(_pendingApkPath!).existsSync();

  Future<RemoteAppUpdateConfig?> checkForUpdate({
    bool ignoreDismissed = false,
  }) async {
    if (!isSupportedAndroid || _isChecking) return null;
    _isChecking = true;
    try {
      final info = await PackageInfo.fromPlatform();
      final localCode = int.tryParse(info.buildNumber.trim()) ?? 0;
      final localVersion = info.version.trim();

      final row = await Supabase.instance.client
          .from('app_config')
          .select(
            'latest_version, version_code, allow_download, force_update, apk_url, release_notes',
          )
          .eq('id', configRowId)
          .maybeSingle();

      if (row == null) return null;

      final allowDownload = row['allow_download'] == true;
      final remoteCode = (row['version_code'] is num)
          ? (row['version_code'] as num).toInt()
          : int.tryParse((row['version_code'] ?? '').toString()) ?? 0;
      final forceUpdate = row['force_update'] == true;
      final apkUrl = (row['apk_url'] ?? '').toString().trim();
      final latestVersion = (row['latest_version'] ?? '').toString().trim();
      final releaseNotes = (row['release_notes'] ?? '').toString().trim();

      final cfg = RemoteAppUpdateConfig(
        latestVersion: latestVersion.isEmpty ? 'v$remoteCode' : latestVersion,
        versionCode: remoteCode,
        allowDownload: allowDownload,
        forceUpdate: forceUpdate,
        apkUrl: apkUrl,
        releaseNotes: releaseNotes,
        currentVersion: localVersion.isEmpty ? '1.0.0' : localVersion,
        currentVersionCode: localCode,
      );

      if (!cfg.shouldPrompt) return null;
      if (!ignoreDismissed &&
          !cfg.forceUpdate &&
          _dismissedVersionCode == cfg.versionCode) {
        return null;
      }
      return cfg;
    } catch (_) {
      return null;
    } finally {
      _isChecking = false;
    }
  }

  void dismissVersion(int versionCode) {
    _dismissedVersionCode = versionCode;
  }

  Future<bool> canRequestPackageInstalls() async {
    if (!isSupportedAndroid) return false;
    try {
      final res = await _channel.invokeMethod<bool>('canRequestPackageInstalls');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> openInstallUnknownAppsSettings() async {
    if (!isSupportedAndroid) return;
    _awaitingUnknownAppsPermission = true;
    try {
      await _channel.invokeMethod<void>('openInstallUnknownAppsSettings');
    } catch (_) {
      // Fallback safely without crashing
    }
  }

  Future<String> downloadApk({
    required String apkUrl,
    required String versionTag,
    required void Function(int percent, int receivedBytes, int totalBytes)
        onProgress,
    CancelToken? cancelToken,
  }) async {
    final baseDir = await getExternalCacheDirectories()
            .then((dirs) => (dirs != null && dirs.isNotEmpty) ? dirs.first : null)
            .catchError((_) => null) ??
        await getTemporaryDirectory();

    final updatesDir = Directory('${baseDir.path}/app_updates');
    if (!updatesDir.existsSync()) {
      updatesDir.createSync(recursive: true);
    }

    // Remove older cached APKs to keep storage clean
    for (final entity in updatesDir.listSync()) {
      if (entity is File && entity.path.endsWith('.apk')) {
        try {
          entity.deleteSync();
        } catch (_) {}
      }
    }

    final safeTag = versionTag.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final destPath = '${updatesDir.path}/jc_appraisal_$safeTag.apk';

    final dio = Dio(
      BaseOptions(
        followRedirects: true,
        maxRedirects: 8,
        connectTimeout: const Duration(seconds: 25),
        receiveTimeout: const Duration(minutes: 10),
      ),
    );

    await dio.download(
      apkUrl.trim(),
      destPath,
      cancelToken: cancelToken,
      onReceiveProgress: (received, total) {
        final pct = total > 0
            ? ((received / total) * 100).clamp(0, 100).round()
            : 0;
        onProgress(pct, received, total);
      },
    );

    _pendingApkPath = destPath;
    return destPath;
  }

  /// Checks `canRequestPackageInstalls` before triggering installation.
  /// Returns `true` if the installer was launched, or `false` if permission
  /// settings were opened and installation should resume on app return.
  Future<bool> installApk(String filePath) async {
    if (!isSupportedAndroid) return false;
    _pendingApkPath = filePath;

    final allowed = await canRequestPackageInstalls();
    if (!allowed) {
      await openInstallUnknownAppsSettings();
      return false;
    }

    _awaitingUnknownAppsPermission = false;
    try {
      final launched = await _channel.invokeMethod<bool>(
        'installApk',
        {'filePath': filePath},
      );
      if (launched == true) return true;
    } catch (_) {
      // Fallback to open_filex below
    }

    final openRes = await OpenFilex.open(
      filePath,
      type: 'application/vnd.android.package-archive',
    );
    return openRes.type == ResultType.done;
  }

  /// Called when the app resumes from Android's "Install unknown apps" screen.
  Future<bool> resumePendingInstallIfPermitted() async {
    if (!hasPendingPermissionInstall) return false;
    final allowed = await canRequestPackageInstalls();
    if (!allowed) return false;
    final path = _pendingApkPath;
    if (path == null) return false;
    return installApk(path);
  }
}
