import 'pwa_display_helper_stub.dart'
    if (dart.library.js_interop) 'pwa_display_helper_web.dart' as impl;

/// Returns `true` when running inside an installed Home Screen / standalone PWA
/// (iOS Safari standalone, Android Chrome TWA/PWA, or desktop installed PWA).
bool isStandalonePwa() => impl.isStandalonePwa();

/// Returns `true` on iOS/iPadOS browsers (iPhone, iPad, iPod) where Android
/// `.apk` installers cannot run.
bool isIosBrowser() => impl.isIosBrowser();
