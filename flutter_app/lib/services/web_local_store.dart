import 'web_local_store_stub.dart'
    if (dart.library.js_interop) 'web_local_store_web.dart' as impl;

String? readBrowserLocalStore(String key) => impl.readBrowserLocalStoreImpl(key);

void writeBrowserLocalStore(String key, String value) =>
    impl.writeBrowserLocalStoreImpl(key, value);
