import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Web 浏览器与原生 WebView 环境下的活跃会话租约管理器：
/// 1. 建立 `/api/v2/system/session-stream?client_id=...` SSE 长连接维持活跃租约，断线后温和自动重连；
/// 2. 注册 `pagehide` 离场信标，通过 `navigator.sendBeacon` 通知后端窗口关闭；
/// 3. 用户点击左下角「完全关闭系统」时，先主动调用 `stop()` 关闭 SSE 再触发后端立即停机与 `window.close()`。
/// 读取由后端随 `index.html` 注入当前页面的进程级会话令牌（零落盘）。
String readStudioSessionToken() {
  try {
    final val = globalContext.getProperty<JSString?>('__STUDIO_SESSION_TOKEN__'.toJS);
    return val?.toDart.trim() ?? '';
  } catch (_) {
    return '';
  }
}

class StudioSessionLease {
  JSObject? _eventSource;
  JSFunction? _pageHideHandler;
  JSFunction? _focusHandler;
  JSFunction? _visibilityHandler;
  void Function()? _onWindowFocus;
  Timer? _reconnectTimer;
  String _baseUrl = '';
  String _clientId = '';
  bool _started = false;
  bool _stopped = false;

  void start(String baseUrl, String clientId, {void Function()? onWindowFocus}) {
    if (_stopped) return;
    _baseUrl = baseUrl;
    _clientId = clientId;
    if (onWindowFocus != null) {
      _onWindowFocus = onWindowFocus;
    }
    if (!_started) {
      _started = true;
      _registerPageHideBeacon();
      _registerWindowFocusListeners();
    }
    _connectEventSource();
  }

  void _connectEventSource() {
    if (_stopped || _clientId.isEmpty) return;
    _closeCurrentEventSource();
    try {
      final esCtor = globalContext.getProperty<JSFunction?>('EventSource'.toJS);
      if (esCtor == null) return;
      final tok = readStudioSessionToken();
      final tokParam = tok.isEmpty ? '' : '&token=${Uri.encodeQueryComponent(tok)}';
      final streamUrl =
          '$_baseUrl/api/v2/system/session-stream?client_id=${Uri.encodeQueryComponent(_clientId)}$tokParam';
      final es = esCtor.callAsConstructor<JSObject>(streamUrl.toJS);
      es.setProperty(
        'onerror'.toJS,
        ((JSAny? _) {
          _scheduleGentleReconnect();
        }).toJS,
      );
      _eventSource = es;
    } catch (_) {
      // 测试或受限沙箱环境无 EventSource 时静默跳过
    }
  }

  void _scheduleGentleReconnect() {
    if (_stopped) return;
    _closeCurrentEventSource();
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 3), () {
      if (!_stopped) {
        _connectEventSource();
      }
    });
  }

  void _registerPageHideBeacon() {
    try {
      final handler = ((JSAny? _) {
        if (_stopped || _clientId.isEmpty) return;
        try {
          final nav = globalContext.getProperty<JSObject?>('navigator'.toJS);
          if (nav != null && nav.has('sendBeacon')) {
            final tok = readStudioSessionToken();
            final tokParam = tok.isEmpty ? '' : '&token=${Uri.encodeQueryComponent(tok)}';
            final leaveUrl =
                '$_baseUrl/api/v2/system/client-leave?client_id=${Uri.encodeQueryComponent(_clientId)}$tokParam';
            nav.callMethod<JSAny?>('sendBeacon'.toJS, leaveUrl.toJS, ''.toJS);
          }
        } catch (_) {}
      }).toJS;
      _pageHideHandler = handler;
      globalContext.callMethod<JSAny?>('addEventListener'.toJS, 'pagehide'.toJS, handler);
    } catch (_) {}
  }

  void _registerWindowFocusListeners() {
    try {
      final focusFn = ((JSAny? _) {
        if (!_stopped) {
          _onWindowFocus?.call();
        }
      }).toJS;
      _focusHandler = focusFn;
      globalContext.callMethod<JSAny?>('addEventListener'.toJS, 'focus'.toJS, focusFn);

      final doc = globalContext.getProperty<JSObject?>('document'.toJS);
      if (doc != null) {
        final visFn = ((JSAny? _) {
          if (_stopped) return;
          try {
            final state = doc.getProperty<JSString?>('visibilityState'.toJS)?.toDart;
            if (state == 'visible') {
              _onWindowFocus?.call();
            }
          } catch (_) {}
        }).toJS;
        _visibilityHandler = visFn;
        doc.callMethod<JSAny?>('addEventListener'.toJS, 'visibilitychange'.toJS, visFn);
      }
    } catch (_) {}
  }

  void _closeCurrentEventSource() {
    final es = _eventSource;
    _eventSource = null;
    if (es != null) {
      try {
        es.callMethod<JSAny?>('close'.toJS);
      } catch (_) {}
    }
  }

  void stop() {
    _stopped = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _closeCurrentEventSource();
    final handler = _pageHideHandler;
    _pageHideHandler = null;
    if (handler != null) {
      try {
        globalContext.callMethod<JSAny?>('removeEventListener'.toJS, 'pagehide'.toJS, handler);
      } catch (_) {}
    }
    final focusFn = _focusHandler;
    _focusHandler = null;
    if (focusFn != null) {
      try {
        globalContext.callMethod<JSAny?>('removeEventListener'.toJS, 'focus'.toJS, focusFn);
      } catch (_) {}
    }
    final visFn = _visibilityHandler;
    _visibilityHandler = null;
    if (visFn != null) {
      try {
        final doc = globalContext.getProperty<JSObject?>('document'.toJS);
        doc?.callMethod<JSAny?>('removeEventListener'.toJS, 'visibilitychange'.toJS, visFn);
      } catch (_) {}
    }
  }

  void tryCloseWindow() {
    try {
      globalContext.callMethod<JSAny?>('close'.toJS);
    } catch (_) {}
  }
}

StudioSessionLease createSessionLease() => StudioSessionLease();
