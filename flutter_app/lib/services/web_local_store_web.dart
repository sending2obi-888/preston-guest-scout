import 'dart:js_interop';

@JS('window.localStorage')
external _JsStorage? get _localStorage;

extension type _JsStorage._(JSObject _) implements JSObject {
  external String? getItem(String key);
  external void setItem(String key, String value);
}

String? readBrowserLocalStoreImpl(String key) {
  try {
    return _localStorage?.getItem(key);
  } catch (_) {
    return null;
  }
}

void writeBrowserLocalStoreImpl(String key, String value) {
  try {
    _localStorage?.setItem(key, value);
  } catch (_) {}
}
