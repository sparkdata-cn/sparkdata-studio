/// 非 Web（VM / 单测 / 桌面原生测试）环境下的会话租约空实现：
/// 安全静默跳过 SSE 长连接、浮窗控制与定时器，确保绝不阻塞 `flutter test`。
String readStudioSessionToken() => '';

bool isNativeDesktopWindow() => false;

class StudioSessionLease {
  void start(
    String baseUrl,
    String clientId, {
    void Function()? onWindowFocus,
    void Function(bool isFullscreen)? onFullscreenChange,
  }) {}

  void stop() {}

  void tryCloseWindow() {}

  bool prepareAuthPopup({void Function()? onPopupClosed}) => false;

  bool navigateAuthPopup(String url) => false;

  bool openAuthPopupUrl(String url, {void Function()? onPopupClosed}) => false;

  void closeAuthPopup({bool focusSelf = true}) {}

  bool openPlansPopup(String url, {void Function()? onPopupClosed}) => false;

  void closePlansPopup({bool focusSelf = true}) {}

  bool isBrowserFullscreen() => false;

  void requestBrowserFullscreen() {}

  void exitBrowserFullscreen() {}
}

StudioSessionLease createSessionLease() => StudioSessionLease();
