import 'url_open_helper_stub.dart'
    if (dart.library.js_interop) 'url_open_helper_web.dart' as impl;

/// Opens an external download URL (e.g. GitHub Release APK link) in the browser.
Future<bool> openExternalUrl(String url) => impl.openExternalUrl(url);
