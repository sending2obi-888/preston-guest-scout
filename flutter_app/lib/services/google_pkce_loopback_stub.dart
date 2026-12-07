Future<Map<String, dynamic>> signInWithBrowserLoopbackPkce({
  required String clientId,
  String clientSecret = '',
  required String driveScope,
  String? loginHint,
}) async {
  return <String, dynamic>{
    'signedIn': false,
    'error': 'Loopback PKCE is only used on native devices.',
  };
}

Future<Map<String, dynamic>> signInWithGoogleDeviceFlow({
  required String clientId,
  String clientSecret = '',
  required String driveScope,
  required void Function(String userCode, String verificationUrl) onCodeIssued,
  required bool Function() isCanceled,
}) async {
  return <String, dynamic>{
    'signedIn': false,
    'unsupportedClient': true,
    'error': 'Device flow is only used on native devices.',
  };
}

Future<Map<String, dynamic>> signInWithCustomSchemePkce({
  required String clientId,
  required String redirectUri,
  required String driveScope,
  required Stream<String> redirectStream,
  required Future<String?> Function() pollPendingRedirect,
  required bool Function() isCanceled,
  String? loginHint,
}) async {
  return <String, dynamic>{
    'signedIn': false,
    'launched': false,
    'error': 'Custom URI scheme PKCE is only used on native devices.',
  };
}

Future<Map<String, dynamic>> signInWithHostedWebBridge({
  required String webClientId,
  required String bridgeBaseUrl,
  required String driveScope,
  required Stream<String> redirectStream,
  required Future<String?> Function() pollPendingRedirect,
  required bool Function() isCanceled,
  String? loginHint,
  Future<bool> Function(Uri uri)? customLauncherForTest,
}) async {
  return <String, dynamic>{
    'signedIn': false,
    'launched': false,
    'error': 'Hosted web bridge is only used on native devices.',
  };
}
