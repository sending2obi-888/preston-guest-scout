import 'dart:convert';
import 'dart:js_interop';

@JS('prestonGoogleWebSignIn')
external JSPromise<JSString> _prestonGoogleWebSignIn(
  JSString clientId,
  JSString driveScope,
);

@JS('prestonReadSavedWebSession')
external JSString _prestonReadSavedWebSession();

@JS('prestonClearSavedWebSession')
external void _prestonClearSavedWebSession();

@JS('prestonSaveExpiredWebSession')
external void _prestonSaveExpiredWebSession(
  JSString email,
  JSString displayName,
  JSString photoUrl,
);

@JS('prestonRegisterVisibilityListener')
external void _prestonRegisterVisibilityListener(JSFunction callback);

Future<Map<String, dynamic>> signInWithGoogleWebGis({
  required String clientId,
  required String driveScope,
}) async {
  try {
    final jsRes = await _prestonGoogleWebSignIn(
      clientId.toJS,
      driveScope.toJS,
    ).toDart;
    final raw = jsRes.toDart;
    if (raw.isEmpty) {
      return <String, dynamic>{'signedIn': false};
    }
    return Map<String, dynamic>.from(jsonDecode(raw) as Map);
  } catch (e) {
    return <String, dynamic>{
      'signedIn': false,
      'error': e.toString(),
    };
  }
}

Map<String, dynamic>? readSavedGoogleWebSession() {
  try {
    final raw = _prestonReadSavedWebSession().toDart;
    if (raw.trim().isEmpty) return null;
    final decoded = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    if (decoded['sessionExpired'] == true) {
      return decoded;
    }
    final exp = (decoded['expiresAtMs'] as num?)?.toInt() ?? 0;
    if (decoded['signedIn'] == true &&
        exp > 0 &&
        DateTime.now().millisecondsSinceEpoch >= exp) {
      final email = decoded['email']?.toString() ?? '';
      final displayName = decoded['displayName']?.toString() ?? '';
      final photoUrl = decoded['photoUrl']?.toString() ?? '';
      saveExpiredGoogleWebSession(
        email: email,
        displayName: displayName,
        photoUrl: photoUrl,
      );
      return <String, dynamic>{
        'signedIn': false,
        'sessionExpired': true,
        'email': email,
        'displayName': displayName,
        'photoUrl': photoUrl,
        'authMethod': decoded['authMethod']?.toString() ?? 'web_gis_sso',
      };
    }
    return decoded;
  } catch (_) {
    return null;
  }
}

void clearSavedGoogleWebSession() {
  try {
    _prestonClearSavedWebSession();
  } catch (_) {}
}

void saveExpiredGoogleWebSession({
  String email = '',
  String displayName = '',
  String photoUrl = '',
}) {
  try {
    _prestonSaveExpiredWebSession(
      email.toJS,
      displayName.toJS,
      photoUrl.toJS,
    );
  } catch (_) {}
}

void registerWebAppReopenListener(void Function() onReopen) {
  try {
    _prestonRegisterVisibilityListener(onReopen.toJS);
  } catch (_) {}
}
