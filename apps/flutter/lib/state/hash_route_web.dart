import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Web 浏览器与原生 WebView 环境下的 Hash URL 双向同步路由器：
/// 支持刷新保留当前页及浏览器前进/后退导航。
class StudioHashRouter {
  JSFunction? _hashHandler;
  bool _updating = false;

  String readInitialHash() {
    try {
      final loc = globalContext.getProperty<JSObject?>('location'.toJS);
      if (loc == null) return '';
      final raw = loc.getProperty<JSString?>('hash'.toJS);
      return raw?.toDart.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  void startListening(void Function(String hash) onHashChanged) {
    stopListening();
    try {
      final handler = ((JSAny? _) {
        if (_updating) return;
        onHashChanged(readInitialHash());
      }).toJS;
      _hashHandler = handler;
      globalContext.callMethod<JSAny?>('addEventListener'.toJS, 'hashchange'.toJS, handler);
    } catch (_) {}
  }

  void syncHash(String hash, {bool replace = false}) {
    if (hash.isEmpty) return;
    try {
      final cur = readInitialHash();
      if (cur == hash) return;
      _updating = true;
      if (replace) {
        final hist = globalContext.getProperty<JSObject?>('history'.toJS);
        if (hist != null && hist.has('replaceState')) {
          hist.callMethod<JSAny?>('replaceState'.toJS, null, ''.toJS, hash.toJS);
          _updating = false;
          return;
        }
      }
      final loc = globalContext.getProperty<JSObject?>('location'.toJS);
      loc?.setProperty('hash'.toJS, hash.toJS);
    } catch (_) {
    } finally {
      _updating = false;
    }
  }

  void stopListening() {
    final h = _hashHandler;
    _hashHandler = null;
    if (h != null) {
      try {
        globalContext.callMethod<JSAny?>('removeEventListener'.toJS, 'hashchange'.toJS, h);
      } catch (_) {}
    }
  }
}

StudioHashRouter createHashRouter() => StudioHashRouter();
