Future<Map<String, dynamic>> signInWithGoogleWebGis({
  required String clientId,
  required String driveScope,
  String loginHint = '',
  bool silentPrompt = false,
}) async {
  return <String, dynamic>{
    'signedIn': false,
    'error': 'Web GIS SSO is only used on Flutter Web.',
  };
}

Future<Map<String, dynamic>> getWebBiometricStatus() async =>
    <String, dynamic>{'available': false};

Future<Map<String, dynamic>> enrollWebBiometric({
  String email = '',
  String displayName = '',
}) async =>
    <String, dynamic>{'authenticated': false};

Future<Map<String, dynamic>> authenticateWebBiometric({
  String emailHint = '',
  String displayNameHint = '',
}) async =>
    <String, dynamic>{'authenticated': false};

void updateWebBiometricAccount({
  required String email,
  required String displayName,
}) {}

void clearWebBiometric() {}

Map<String, dynamic>? readSavedGoogleWebSession() => null;

void savePermanentGoogleWebSession(Map<String, dynamic> session) {}

void clearSavedGoogleWebSession() {}

void saveExpiredGoogleWebSession({
  String email = '',
  String displayName = '',
  String photoUrl = '',
}) {}

void registerWebAppReopenListener(void Function() onReopen) {}
