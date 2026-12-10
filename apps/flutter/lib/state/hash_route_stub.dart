/// 非 Web（VM / 单元测试）环境下的 Hash URL 路由器空实现。
class StudioHashRouter {
  String readInitialHash() => '';

  void startListening(void Function(String hash) onHashChanged) {}

  void syncHash(String hash, {bool replace = false}) {}

  void stopListening() {}
}

StudioHashRouter createHashRouter() => StudioHashRouter();
