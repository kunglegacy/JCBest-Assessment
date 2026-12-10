import 'web_theme_color_stub.dart'
    if (dart.library.js_interop) 'web_theme_color_web.dart' as impl;

/// Synchronizes browser/iOS Safari notch & Dynamic Island `<meta name="theme-color">`
/// and root document background color to match the active Light or Dark theme.
void syncWebThemeColor({required bool isLight}) {
  impl.syncWebThemeColor(isLight: isLight);
}
