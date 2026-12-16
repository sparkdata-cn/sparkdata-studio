/// 非 Web（VM / 单测 / 桌面原生测试）环境下的会话租约空实现：
/// 安全静默跳过 SSE 长连接与定时器，确保绝不阻塞 `flutter test`。
String readStudioSessionToken() => '';

class StudioSessionLease {
  void start(String baseUrl, String clientId, {void Function()? onWindowFocus}) {}

  void stop() {}

  void tryCloseWindow() {}
}

StudioSessionLease createSessionLease() => StudioSessionLease();
