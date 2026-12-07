import 'dart:convert';

/// Centralized, pre-configured Google OAuth defaults so end users never need to
/// manually input OAuth Client IDs on Web, Android, or Googlebook.
class OAuthDefaults {
  OAuthDefaults._();

  /// Built-in public Web Google OAuth Client ID (`...apps.googleusercontent.com`).
  /// Can be set directly here, via `--dart-define=GOOGLE_WEB_OAUTH_CLIENT_ID=...`,
  /// or dynamically via `config/web_oauth.json` (`oauth_config.json` at runtime).
  static const String kConfiguredGoogleWebClientId =
      '950017495663-me7m8thd9sf9mssvcaga1ceqbacf7r0o.apps.googleusercontent.com';

  /// Built-in Android / Googlebook Google OAuth 2.0 Client ID (`...apps.googleusercontent.com`).
  static const String kConfiguredGoogleAndroidClientId =
      '950017495663-lgkkbscu7c4fnvod8bh64ji68ksoqe2k.apps.googleusercontent.com';

  /// Permanent SHA-1 fingerprint of `flutter_app/android/app/preston-signing.keystore`.
  static const String kConfiguredAndroidSigningSha1 =
      'B8:7A:2C:C7:D7:FF:EF:D1:74:0E:A2:B5:36:2E:84:E3:3A:22:85:DC';

  static const String _envGoogleWebClientId = String.fromEnvironment(
    'GOOGLE_WEB_OAUTH_CLIENT_ID',
    defaultValue: '',
  );

  static const String _envGoogleAndroidClientId = String.fromEnvironment(
    'GOOGLE_ANDROID_OAUTH_CLIENT_ID',
    defaultValue: '',
  );

  static const String publicAuthorizedJsOrigin =
      'https://sending2obi-888.github.io';

  static String get builtInWebClientId {
    if (_envGoogleWebClientId.trim().isNotEmpty) {
      return extractGoogleOAuthCredentials(_envGoogleWebClientId).clientId;
    }
    return extractGoogleOAuthCredentials(kConfiguredGoogleWebClientId).clientId;
  }

  static String get builtInAndroidClientId {
    if (_envGoogleAndroidClientId.trim().isNotEmpty) {
      return extractGoogleOAuthCredentials(_envGoogleAndroidClientId).clientId;
    }
    return extractGoogleOAuthCredentials(kConfiguredGoogleAndroidClientId)
        .clientId;
  }

  /// Converts `<prefix>.apps.googleusercontent.com` to `com.googleusercontent.apps.<prefix>`.
  static String reverseDnsSchemeForClientId(String clientId) {
    final clean = extractGoogleOAuthCredentials(clientId).clientId.trim();
    const suffix = '.apps.googleusercontent.com';
    if (clean.endsWith(suffix) && clean.length > suffix.length) {
      final prefix = clean.substring(0, clean.length - suffix.length);
      return 'com.googleusercontent.apps.$prefix';
    }
    return 'com.prestonmotor.preston_guest_scout';
  }

  /// Standard Google reverse-DNS custom URI redirect for Android OAuth 2.0 PKCE.
  static String reverseDnsRedirectUriForClientId(String clientId) {
    return '${reverseDnsSchemeForClientId(clientId)}:/oauth2redirect';
  }

  /// Extracts `(clientId, clientSecret)` from either:
  /// - A plain `.apps.googleusercontent.com` Client ID string, OR
  /// - A full Google Cloud Console OAuth JSON (`{"web": {"client_id": "..."}}` /
  ///   `{"installed": {"client_id": "...", "client_secret": "..."}}` /
  ///   `{"webClientId": "..."}`).
  static ({String clientId, String clientSecret})
      extractGoogleOAuthCredentials(Object? raw) {
    if (raw == null) {
      return (clientId: '', clientSecret: '');
    }

    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) {
        return (clientId: '', clientSecret: '');
      }
      if (trimmed.startsWith('{')) {
        try {
          final decoded = jsonDecode(trimmed);
          if (decoded is Map) {
            return extractGoogleOAuthCredentials(decoded);
          }
        } catch (_) {
          // Fall through to regex extraction
        }
      }
      final match = RegExp(
        r'([0-9]+-[a-zA-Z0-9_-]+\.apps\.googleusercontent\.com)',
      ).firstMatch(trimmed);
      if (match != null) {
        return (clientId: match.group(1)!, clientSecret: '');
      }
      return (clientId: trimmed, clientSecret: '');
    }

    if (raw is Map) {
      String pickStr(Object? v) => v == null ? '' : v.toString().trim();

      final webMap = raw['web'] is Map ? raw['web'] as Map : null;
      final installedMap =
          raw['installed'] is Map ? raw['installed'] as Map : null;

      final candidates = <String>[
        pickStr(raw['webClientId']),
        pickStr(raw['googleWebClientId']),
        pickStr(raw['googleOAuthClientId']),
        pickStr(raw['clientId']),
        pickStr(raw['client_id']),
        if (webMap != null) pickStr(webMap['client_id']),
        if (installedMap != null) pickStr(installedMap['client_id']),
      ];

      String resolvedId = '';
      for (final c in candidates) {
        if (c.isNotEmpty) {
          resolvedId = extractGoogleOAuthCredentials(c).clientId;
          if (resolvedId.isNotEmpty) break;
        }
      }

      final secretCandidates = <String>[
        pickStr(raw['clientSecret']),
        pickStr(raw['client_secret']),
        pickStr(raw['googleOAuthClientSecret']),
        if (webMap != null) pickStr(webMap['client_secret']),
        if (installedMap != null) pickStr(installedMap['client_secret']),
      ];
      String resolvedSecret = '';
      for (final s in secretCandidates) {
        if (s.isNotEmpty) {
          resolvedSecret = s;
          break;
        }
      }

      return (clientId: resolvedId, clientSecret: resolvedSecret);
    }

    return (clientId: '', clientSecret: '');
  }
}
