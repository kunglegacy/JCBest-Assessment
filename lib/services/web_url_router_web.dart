import 'package:web/web.dart' as web;

String getCurrentWebPath() {
  try {
    final p = web.window.location.pathname;
    return p.isEmpty ? '/' : p;
  } catch (_) {
    return '/';
  }
}

void syncWebPath(String path) {
  try {
    final target = path.startsWith('/') ? path : '/$path';
    if (web.window.location.pathname == target) return;
    web.window.history.replaceState(null, '', target);
  } catch (_) {}
}
