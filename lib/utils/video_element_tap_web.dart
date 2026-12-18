import 'dart:js_interop';
import 'dart:js_interop_unsafe';

void registerVideoElementTapHandler(bool Function(String url) handler) {
  globalContext['__skneoOnVideoElementTap'] =
      ((JSString url) {
        return handler(url.toDart).toJS;
      }).toJS;
}
