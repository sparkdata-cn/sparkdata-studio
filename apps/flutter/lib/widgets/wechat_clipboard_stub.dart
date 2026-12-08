import 'dart:typed_data';

/// 非 Web 平台占位回退（返回 false 以自动走本机保存 PNG 文件流程）。
Future<bool> copyPngToClipboard(Uint8List pngBytes) async => false;
