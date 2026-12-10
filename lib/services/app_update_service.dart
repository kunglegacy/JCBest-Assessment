import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'app_update_platform.dart';

class AppUpdateState {
  const AppUpdateState({
    this.updateAvailable = false,
    this.isUpdating = false,
    this.dismissed = false,
    this.remoteVersion = '',
  });

  final bool updateAvailable;
  final bool isUpdating;
  final bool dismissed;
  final String remoteVersion;

  bool get shouldShowBanner => updateAvailable && !dismissed;

  AppUpdateState copyWith({
    bool? updateAvailable,
    bool? isUpdating,
    bool? dismissed,
    String? remoteVersion,
  }) {
    return AppUpdateState(
      updateAvailable: updateAvailable ?? this.updateAvailable,
      isUpdating: isUpdating ?? this.isUpdating,
      dismissed: dismissed ?? this.dismissed,
      remoteVersion: remoteVersion ?? this.remoteVersion,
    );
  }
}

/// Detects newly deployed web app updates via cache-busted `/version.json`
/// polling + Service Worker update events and applies updates cleanly by
/// removing stale caches & service workers without logging users out.
class AppUpdateService {
  AppUpdateService._();

  static final AppUpdateService instance = AppUpdateService._();

  /// Compiled version embedded into this app build (`version+build_number` or
  /// `--dart-define=APP_BUILD_ID=...`).
  static const String compiledBuildId = String.fromEnvironment(
    'APP_BUILD_ID',
    defaultValue: '2.0.0+4',
  );

  final ValueNotifier<AppUpdateState> stateNotifier =
      ValueNotifier<AppUpdateState>(const AppUpdateState());

  Timer? _pollTimer;
  bool _checking = false;
  bool _monitoring = false;
  String? _dismissedVersion;

  /// Runtime override toggled by widget tests (via `resetForTest` cleanup)
  /// so banners can render cleanly under `flutter test`.
  bool allowBannerInTests = false;

  @visibleForTesting
  Future<String?> Function()? testFetchManifest;

  @visibleForTesting
  Future<bool> Function()? testCheckServiceWorker;

  @visibleForTesting
  Future<void> Function()? testApplyUpdate;

  @visibleForTesting
  void resetForTest() {
    stopMonitoring();
    _checking = false;
    _dismissedVersion = null;
    allowBannerInTests = false;
    testFetchManifest = null;
    testCheckServiceWorker = null;
    testApplyUpdate = null;
    stateNotifier.value = const AppUpdateState();
  }

  /// Extracts a normalized version token from `version.json` text.
  /// Returns `null` for invalid JSON or offline sentinel responses.
  static String? extractVersionToken(String? rawJson) {
    if (rawJson == null || rawJson.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['offline'] == true) return null;
      final buildId = (decoded['build_id'] ?? '').toString().trim();
      if (buildId.isNotEmpty) return buildId;
      final version = (decoded['version'] ?? '').toString().trim();
      final buildNumber = (decoded['build_number'] ?? '').toString().trim();
      if (version.isEmpty) return null;
      return buildNumber.isEmpty ? version : '$version+$buildNumber';
    } catch (_) {
      return null;
    }
  }

  static bool isRemoteVersionNewer(
    String? remoteToken, {
    String? currentToken,
  }) {
    final remote = (remoteToken ?? '').trim();
    if (remote.isEmpty) return false;
    final current = (currentToken ?? compiledBuildId).trim();
    return remote != current;
  }

  void startMonitoring({
    Duration pollInterval = const Duration(minutes: 10),
  }) {
    if (!kIsWeb && testFetchManifest == null && testCheckServiceWorker == null) {
      return;
    }
    if (_monitoring) return;
    _monitoring = true;

    AppUpdatePlatform.attachListeners(
      onSignal: () => unawaited(checkForUpdate()),
    );
    unawaited(checkForUpdate());
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(pollInterval, (_) {
      unawaited(checkForUpdate());
    });
  }

  void stopMonitoring() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _monitoring = false;
  }

  Future<bool> checkForUpdate({String? currentBuildOverride}) async {
    if (!kIsWeb &&
        testFetchManifest == null &&
        testCheckServiceWorker == null) {
      return false;
    }
    if (_checking) return stateNotifier.value.updateAvailable;
    _checking = true;
    try {
      final rawManifest = testFetchManifest != null
          ? await testFetchManifest!()
          : await AppUpdatePlatform.fetchVersionManifest();
      final remoteToken = extractVersionToken(rawManifest);
      final manifestChanged = isRemoteVersionNewer(
        remoteToken,
        currentToken: currentBuildOverride,
      );

      final swWaiting = testCheckServiceWorker != null
          ? await testCheckServiceWorker!()
          : await AppUpdatePlatform.checkServiceWorkerWaiting();

      final detected = manifestChanged || swWaiting;
      if (detected) {
        final effectiveRemote =
            (remoteToken != null && remoteToken.isNotEmpty)
                ? remoteToken
                : 'sw-update';
        final stillDismissed =
            _dismissedVersion != null && _dismissedVersion == effectiveRemote;
        stateNotifier.value = stateNotifier.value.copyWith(
          updateAvailable: true,
          remoteVersion: effectiveRemote,
          dismissed: stillDismissed,
        );
      }
      return detected;
    } catch (_) {
      return stateNotifier.value.updateAvailable;
    } finally {
      _checking = false;
    }
  }

  void dismissForNow() {
    final cur = stateNotifier.value;
    _dismissedVersion = cur.remoteVersion;
    stateNotifier.value = cur.copyWith(dismissed: true);
  }

  Future<void> applyUpdate() async {
    final cur = stateNotifier.value;
    if (cur.isUpdating) return;
    stateNotifier.value = cur.copyWith(isUpdating: true);
    try {
      if (testApplyUpdate != null) {
        await testApplyUpdate!();
      } else {
        await AppUpdatePlatform.applyUpdateAndReload();
      }
    } finally {
      if (testApplyUpdate != null) {
        stateNotifier.value = const AppUpdateState();
      } else {
        stateNotifier.value = stateNotifier.value.copyWith(isUpdating: false);
      }
    }
  }
}
