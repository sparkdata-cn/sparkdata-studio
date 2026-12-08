import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

/// Web 端通过浏览器原生 Clipboard API 将高清 5:7 海报 PNG 写入系统剪贴板，便于切到微信 Ctrl+V 一键发送。
Future<bool> copyPngToClipboard(Uint8List pngBytes) async {
  try {
    final nav = globalContext.getProperty<JSObject?>('navigator'.toJS);
    final clipboard = nav?.getProperty<JSObject?>('clipboard'.toJS);
    if (clipboard == null || !clipboard.has('write')) return false;

    final blobCtor = globalContext.getProperty<JSFunction?>('Blob'.toJS);
    final itemCtor = globalContext.getProperty<JSFunction?>('ClipboardItem'.toJS);
    if (blobCtor == null || itemCtor == null) return false;

    final parts = <JSAny>[pngBytes.toJS].toJS;
    final blobOpts = JSObject()..setProperty('type'.toJS, 'image/png'.toJS);
    final blob = blobCtor.callAsConstructor<JSObject>(parts, blobOpts);

    final itemDict = JSObject()..setProperty('image/png'.toJS, blob);
    final clipItem = itemCtor.callAsConstructor<JSObject>(itemDict);
    final items = <JSAny>[clipItem].toJS;

    final promise = clipboard.callMethod<JSPromise<JSAny?>>('write'.toJS, items);
    await promise.toDart;
    return true;
  } catch (_) {
    return false;
  }
}
