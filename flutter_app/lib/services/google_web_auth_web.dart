import 'dart:convert';
import 'dart:js_interop';

@JS('prestonGoogleWebSignIn')
external JSPromise<JSString> _prestonGoogleWebSignIn(
  JSString clientId,
  JSString driveScope,
  JSString loginHint,
  JSBoolean silentPrompt,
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

@JS('prestonGetWebBiometricStatus')
external JSPromise<JSString> _prestonGetWebBiometricStatus();

@JS('prestonEnrollWebBiometric')
external JSPromise<JSString> _prestonEnrollWebBiometric(
  JSString email,
  JSString displayName,
);

@JS('prestonAuthenticateWebBiometric')
external JSPromise<JSString> _prestonAuthenticateWebBiometric(
  JSString emailHint,
  JSString displayNameHint,
);

@JS('prestonUpdateWebBiometricAccount')
external void _prestonUpdateWebBiometricAccount(
  JSString email,
  JSString displayName,
);

@JS('prestonClearWebBiometric')
external void _prestonClearWebBiometric();

Future<Map<String, dynamic>> signInWithGoogleWebGis({
  required String clientId,
  required String driveScope,
  String loginHint = '',
  bool silentPrompt = false,
}) async {
  try {
    final jsRes = await _prestonGoogleWebSignIn(
      clientId.toJS,
      driveScope.toJS,
      loginHint.toJS,
      silentPrompt.toJS,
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

Future<Map<String, dynamic>> getWebBiometricStatus() async {
  try {
    final jsRes = await _prestonGetWebBiometricStatus().toDart;
    final raw = jsRes.toDart;
    if (raw.isEmpty) return <String, dynamic>{'available': false};
    return Map<String, dynamic>.from(jsonDecode(raw) as Map);
  } catch (_) {
    return <String, dynamic>{'available': false};
  }
}

Future<Map<String, dynamic>> enrollWebBiometric({
  String email = '',
  String displayName = '',
}) async {
  try {
    final jsRes = await _prestonEnrollWebBiometric(
      email.toJS,
      displayName.toJS,
    ).toDart;
    final raw = jsRes.toDart;
    if (raw.isEmpty) return <String, dynamic>{'authenticated': false};
    return Map<String, dynamic>.from(jsonDecode(raw) as Map);
  } catch (e) {
    return <String, dynamic>{
      'authenticated': false,
      'error': e.toString(),
    };
  }
}

Future<Map<String, dynamic>> authenticateWebBiometric({
  String emailHint = '',
  String displayNameHint = '',
}) async {
  try {
    final jsRes = await _prestonAuthenticateWebBiometric(
      emailHint.toJS,
      displayNameHint.toJS,
    ).toDart;
    final raw = jsRes.toDart;
    if (raw.isEmpty) return <String, dynamic>{'authenticated': false};
    return Map<String, dynamic>.from(jsonDecode(raw) as Map);
  } catch (e) {
    return <String, dynamic>{
      'authenticated': false,
      'error': e.toString(),
    };
  }
}

void updateWebBiometricAccount({
  required String email,
  required String displayName,
}) {
  try {
    _prestonUpdateWebBiometricAccount(email.toJS, displayName.toJS);
  } catch (_) {}
}

void clearWebBiometric() {
  try {
    _prestonClearWebBiometric();
  } catch (_) {}
}

@JS('prestonSavePermanentWebSession')
external void _prestonSavePermanentWebSession(JSString sessionJson);

Map<String, dynamic>? readSavedGoogleWebSession() {
  try {
    final raw = _prestonReadSavedWebSession().toDart;
    if (raw.trim().isEmpty) return null;
    final decoded = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    if (decoded['sessionExpired'] == true) {
      return decoded;
    }
    final exp = (decoded['expiresAtMs'] as num?)?.toInt() ?? 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final isExpired = exp > 0 && nowMs >= exp;
    final isPermanent = decoded['keepSignedInPermanently'] == true ||
        (decoded['signedIn'] == true &&
            !isExpired &&
            decoded['keepSignedInPermanently'] != false);

    if (decoded['signedIn'] == true && isPermanent) {
      final updated = <String, dynamic>{
        ...decoded,
        'signedIn': true,
        'keepSignedInPermanently': true,
        'sessionExpired': false,
        if (isExpired) 'accessToken': '',
        'needsSilentTokenRefresh':
            isExpired || (exp > 0 && nowMs >= exp - 5 * 60 * 1000),
      };
      if (decoded['keepSignedInPermanently'] != true) {
        savePermanentGoogleWebSession(updated);
      }
      return updated;
    }

    if (decoded['signedIn'] == true && isExpired) {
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

void savePermanentGoogleWebSession(Map<String, dynamic> session) {
  try {
    _prestonSavePermanentWebSession(jsonEncode(session).toJS);
  } catch (_) {}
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
