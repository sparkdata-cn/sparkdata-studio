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

/// 判断当前是否运行于桌面原生 WebView 宿主窗体（true 时绝不在 WebView 内嵌弹窗，统一拉起系统默认浏览器）。
bool isNativeDesktopWindow() {
  try {
    final val = globalContext.getProperty<JSBoolean?>('__STUDIO_NATIVE_WINDOW__'.toJS);
    return val?.toDart ?? false;
  } catch (_) {
    return false;
  }
}

bool _isAllowedOfficialUrl(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null || uri.scheme != 'https') return false;
  if (uri.userInfo.isNotEmpty) return false;
  final host = uri.host.toLowerCase();
  if (host != 'spark-data.cn' && host != 'www.spark-data.cn') return false;
  if (uri.hasPort && uri.port != 443) return false;
  return true;
}

const String _authLoadingHtml =
    '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">'
    '<title>正在前往 SparkData 授权…</title>'
    '<style>'
    'body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;'
    'background:#FAF7F2;color:#1D2433;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;}'
    '.box{text-align:center;padding:28px 32px;border-radius:16px;background:#FFF;border:1px solid #E5DFD3;'
    'box-shadow:0 12px 32px rgba(20,25,38,.08);max-width:340px;}'
    '.dot{width:28px;height:28px;margin:0 auto 14px;border-radius:50%;'
    'border:3px solid #D9E8F6;border-top-color:#0F6CBD;animation:spin .8s linear infinite;}'
    'h3{margin:0 0 8px;font-size:16px;font-weight:700;}'
    'p{margin:0;font-size:13px;color:#5A6475;line-height:1.5;}'
    '@keyframes spin{to{transform:rotate(360deg);}}'
    '</style></head><body><div class="box"><div class="dot"></div>'
    '<h3>正在打开 SparkData 官网授权页…</h3>'
    '<p>确认授权后，本小窗将自动关闭并返回 SparkData Studio 工作台。</p>'
    '</div></body></html>';

class StudioSessionLease {
  JSObject? _eventSource;
  JSFunction? _pageHideHandler;
  JSFunction? _focusHandler;
  JSFunction? _visibilityHandler;
  JSFunction? _fullscreenHandler;
  void Function()? _onWindowFocus;
  void Function(bool isFullscreen)? _onFullscreenChange;
  Timer? _reconnectTimer;
  JSObject? _authPopup;
  Timer? _authPopupWatcher;
  JSObject? _plansPopup;
  Timer? _plansPopupWatcher;
  String _baseUrl = '';
  String _clientId = '';
  bool _started = false;
  bool _stopped = false;

  void start(
    String baseUrl,
    String clientId, {
    void Function()? onWindowFocus,
    void Function(bool isFullscreen)? onFullscreenChange,
  }) {
    if (_stopped) return;
    _baseUrl = baseUrl;
    _clientId = clientId;
    if (onWindowFocus != null) {
      _onWindowFocus = onWindowFocus;
    }
    if (onFullscreenChange != null) {
      _onFullscreenChange = onFullscreenChange;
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

        final fsFn = ((JSAny? _) {
          if (_stopped) return;
          _onFullscreenChange?.call(isBrowserFullscreen());
        }).toJS;
        _fullscreenHandler = fsFn;
        doc.callMethod<JSAny?>('addEventListener'.toJS, 'fullscreenchange'.toJS, fsFn);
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
    closeAuthPopup(focusSelf: false);
    closePlansPopup(focusSelf: false);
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
    final fsFn = _fullscreenHandler;
    _fullscreenHandler = null;
    if (fsFn != null) {
      try {
        final doc = globalContext.getProperty<JSObject?>('document'.toJS);
        doc?.callMethod<JSAny?>('removeEventListener'.toJS, 'fullscreenchange'.toJS, fsFn);
      } catch (_) {}
    }
  }

  void tryCloseWindow() {
    try {
      globalContext.callMethod<JSAny?>('close'.toJS);
    } catch (_) {}
  }

  String _centeredPopupFeatures(int width, int height) {
    int left = 120;
    int top = 80;
    try {
      final sx = (globalContext.getProperty<JSNumber?>('screenX'.toJS) ??
                  globalContext.getProperty<JSNumber?>('screenLeft'.toJS))
              ?.toDartDouble ??
          100.0;
      final sy = (globalContext.getProperty<JSNumber?>('screenY'.toJS) ??
                  globalContext.getProperty<JSNumber?>('screenTop'.toJS))
              ?.toDartDouble ??
          80.0;
      final ow = globalContext.getProperty<JSNumber?>('outerWidth'.toJS)?.toDartDouble ?? 1280.0;
      final oh = globalContext.getProperty<JSNumber?>('outerHeight'.toJS)?.toDartDouble ?? 840.0;
      left = (sx + (ow - width) / 2).round().clamp(0, 10000);
      top = (sy + (oh - height) / 2).round().clamp(0, 10000);
    } catch (_) {}
    return 'width=$width,height=$height,left=$left,top=$top,resizable=yes,scrollbars=yes';
  }

  bool _isPopupClosed(JSObject popup) {
    try {
      return popup.getProperty<JSBoolean?>('closed'.toJS)?.toDart ?? true;
    } catch (_) {
      return true;
    }
  }

  JSObject? _openNamedPopup(String url, String name, int width, int height) {
    try {
      final features = _centeredPopupFeatures(width, height);
      final raw = globalContext.callMethod<JSAny?>(
        'open'.toJS,
        url.toJS,
        name.toJS,
        features.toJS,
      );
      if (raw == null || raw.isUndefinedOrNull) return null;
      return raw as JSObject;
    } catch (_) {
      return null;
    }
  }

  void _watchAuthPopup(JSObject popup, void Function()? onPopupClosed) {
    _authPopupWatcher?.cancel();
    _authPopupWatcher = Timer.periodic(const Duration(milliseconds: 500), (t) {
      if (_stopped || _authPopup == null || _isPopupClosed(popup)) {
        t.cancel();
        if (identical(_authPopupWatcher, t)) {
          _authPopupWatcher = null;
        }
        if (identical(_authPopup, popup)) {
          _authPopup = null;
        }
        if (!_stopped) {
          onPopupClosed?.call();
        }
      }
    });
  }

  void _watchPlansPopup(JSObject popup, void Function()? onPopupClosed) {
    _plansPopupWatcher?.cancel();
    _plansPopupWatcher = Timer.periodic(const Duration(milliseconds: 500), (t) {
      if (_stopped || _plansPopup == null || _isPopupClosed(popup)) {
        t.cancel();
        if (identical(_plansPopupWatcher, t)) {
          _plansPopupWatcher = null;
        }
        if (identical(_plansPopup, popup)) {
          _plansPopup = null;
        }
        if (!_stopped) {
          onPopupClosed?.call();
        }
      }
    });
  }

  /// 在浏览器点击手势内同步预开居中 OAuth 授权小窗（规避弹窗拦截）；原生桌面 WebView 直接返回 false。
  bool prepareAuthPopup({void Function()? onPopupClosed}) {
    if (_stopped || isNativeDesktopWindow()) return false;
    final popup = _openNamedPopup('about:blank', 'sparkdata_oauth', 560, 740);
    if (popup == null) return false;
    _authPopup = popup;
    try {
      final docAny = popup.getProperty<JSAny?>('document'.toJS);
      if (docAny != null && !docAny.isUndefinedOrNull) {
        final doc = docAny as JSObject;
        doc.callMethod<JSAny?>('open'.toJS);
        doc.callMethod<JSAny?>('write'.toJS, _authLoadingHtml.toJS);
        doc.callMethod<JSAny?>('close'.toJS);
      }
    } catch (_) {
      // 若复用的是已跳转跨域的同名小窗，跳过加载页写入，后续 navigateAuthPopup 直接导航
    }
    try {
      popup.callMethod<JSAny?>('focus'.toJS);
    } catch (_) {}
    _watchAuthPopup(popup, onPopupClosed);
    return true;
  }

  /// 将已预开的授权小窗安全导航至经严格同源校验的官方授权链接。
  bool navigateAuthPopup(String url) {
    if (_stopped || isNativeDesktopWindow() || !_isAllowedOfficialUrl(url)) {
      closeAuthPopup(focusSelf: false);
      return false;
    }
    final popup = _authPopup;
    if (popup != null && !_isPopupClosed(popup)) {
      try {
        final locAny = popup.getProperty<JSAny?>('location'.toJS);
        if (locAny != null && !locAny.isUndefinedOrNull) {
          final loc = locAny as JSObject;
          try {
            loc.callMethod<JSAny?>('replace'.toJS, url.toJS);
          } catch (_) {
            loc.setProperty('href'.toJS, url.toJS);
          }
          try {
            popup.callMethod<JSAny?>('focus'.toJS);
          } catch (_) {}
          return true;
        }
      } catch (_) {}
    }
    return openAuthPopupUrl(url);
  }

  /// 在点击手势中直接弹出或重新聚焦官方 OAuth 授权小窗。
  bool openAuthPopupUrl(String url, {void Function()? onPopupClosed}) {
    if (_stopped || isNativeDesktopWindow() || !_isAllowedOfficialUrl(url)) return false;
    final popup = _openNamedPopup(url, 'sparkdata_oauth', 560, 740);
    if (popup == null) return false;
    _authPopup = popup;
    try {
      popup.callMethod<JSAny?>('focus'.toJS);
    } catch (_) {}
    _watchAuthPopup(popup, onPopupClosed);
    return true;
  }

  /// 自动关闭由本页拉起的 OAuth 授权小窗并尝试将焦点拉回工作台。
  void closeAuthPopup({bool focusSelf = true}) {
    _authPopupWatcher?.cancel();
    _authPopupWatcher = null;
    final popup = _authPopup;
    _authPopup = null;
    if (popup != null) {
      try {
        if (!_isPopupClosed(popup)) {
          popup.callMethod<JSAny?>('close'.toJS);
        }
      } catch (_) {}
    }
    if (focusSelf && !_stopped) {
      try {
        globalContext.callMethod<JSAny?>('focus'.toJS);
      } catch (_) {}
    }
  }

  /// 在浏览器点击手势内居中弹出官方订阅升级窗口（严格校验 https://spark-data.cn/）。
  bool openPlansPopup(String url, {void Function()? onPopupClosed}) {
    if (_stopped || isNativeDesktopWindow() || !_isAllowedOfficialUrl(url)) return false;
    final popup = _openNamedPopup(url, 'sparkdata_plans', 1080, 800);
    if (popup == null) return false;
    _plansPopup = popup;
    try {
      popup.callMethod<JSAny?>('focus'.toJS);
    } catch (_) {}
    _watchPlansPopup(popup, onPopupClosed);
    return true;
  }

  /// 订阅生效后自动关闭由本页拉起的订阅窗口并把焦点拉回工作台。
  void closePlansPopup({bool focusSelf = true}) {
    _plansPopupWatcher?.cancel();
    _plansPopupWatcher = null;
    final popup = _plansPopup;
    _plansPopup = null;
    if (popup != null) {
      try {
        if (!_isPopupClosed(popup)) {
          popup.callMethod<JSAny?>('close'.toJS);
        }
      } catch (_) {}
    }
    if (focusSelf && !_stopped) {
      try {
        globalContext.callMethod<JSAny?>('focus'.toJS);
      } catch (_) {}
    }
  }

  /// 查询当前浏览器文档是否处于全屏状态。
  bool isBrowserFullscreen() {
    try {
      final doc = globalContext.getProperty<JSObject?>('document'.toJS);
      if (doc == null) return false;
      final el = doc.getProperty<JSAny?>('fullscreenElement'.toJS);
      return el != null && !el.isUndefinedOrNull;
    } catch (_) {
      return false;
    }
  }

  /// 在用户手势中尝试进入浏览器原生全屏（被策略拦截或不支持时静默跳过）。
  void requestBrowserFullscreen() {
    if (_stopped || isNativeDesktopWindow()) return;
    try {
      final doc = globalContext.getProperty<JSObject?>('document'.toJS);
      final root = doc?.getProperty<JSObject?>('documentElement'.toJS);
      if (root == null) return;
      final promise = root.callMethod<JSObject?>('requestFullscreen'.toJS);
      if (promise != null && promise.hasProperty('catch'.toJS).toDart) {
        promise.callMethod<JSAny?>('catch'.toJS, ((JSAny? _) {}).toJS);
      }
    } catch (_) {}
  }

  /// 退出浏览器原生全屏（未处于全屏时静默跳过）。
  void exitBrowserFullscreen() {
    if (_stopped || isNativeDesktopWindow()) return;
    try {
      if (!isBrowserFullscreen()) return;
      final doc = globalContext.getProperty<JSObject?>('document'.toJS);
      if (doc == null) return;
      final promise = doc.callMethod<JSObject?>('exitFullscreen'.toJS);
      if (promise != null && promise.hasProperty('catch'.toJS).toDart) {
        promise.callMethod<JSAny?>('catch'.toJS, ((JSAny? _) {}).toJS);
      }
    } catch (_) {}
  }
}

StudioSessionLease createSessionLease() => StudioSessionLease();
