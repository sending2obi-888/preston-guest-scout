import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../config/oauth_defaults.dart';
import 'api_service.dart';
import 'biometric_auth_service.dart';
import 'calendar_service.dart';
import 'google_pkce_loopback.dart';
import 'google_web_auth.dart';
import 'local_engine.dart';

/// Manages Google Single Sign-On (SSO) and automatic multi-device Google Drive sync
/// (`preston_guest_scout_cloud_sync.json`) across Android, Googlebook, and Web.
class GoogleDriveSyncService extends ChangeNotifier {
  GoogleDriveSyncService._();
  static final GoogleDriveSyncService instance = GoogleDriveSyncService._();

  static const MethodChannel _authChannel =
      MethodChannel('com.prestonmotor.scout/google_auth');

  static const String driveSyncFileName = 'preston_guest_scout_cloud_sync.json';
  static const String defaultDriveScope =
      'https://www.googleapis.com/auth/drive.file';

  bool _initialized = false;
  bool _isSigningIn = false;
  bool _isSyncing = false;
  bool _deviceFlowCanceled = false;

  bool _isSignedIn = false;
  bool _keepSignedInPermanently = false;
  bool _isSessionExpired = false;
  bool _sessionExpiredBannerDismissed = false;
  String _userEmail = '';
  String _userDisplayName = '';
  String _userPhotoUrl = '';
  String _expiredAccountEmail = '';
  String _expiredAccountName = '';
  String _accessToken = '';
  String _refreshToken = '';
  int _expiresAtMs = 0;
  String _authMethod =
      ''; // native_google_sso | biometric_sso | oauth_pkce | web_gis_sso | connected_drive | server_drive_relay

  bool _connectedDriveAvailable = false;
  String _driveFileId = '';
  String _globalWebOAuthClientId = OAuthDefaults.builtInWebClientId;
  final String _globalAndroidOAuthClientId = OAuthDefaults.builtInAndroidClientId;
  String _customOAuthClientId = '';
  String _customOAuthClientSecret = '';
  String _syncServerUrl = '';
  String _pendingSelectedEmail = '';
  bool _needsOAuthSetup = false;
  String _deviceUserCode = '';
  String _deviceVerificationUrl = '';

  String _signingPackageName = 'com.prestonmotor.preston_guest_scout';
  String _signingSha1 = OAuthDefaults.kConfiguredAndroidSigningSha1;

  DateTime? _lastQueriedAt;
  DateTime? _lastSavedAt;
  String? _lastError;

  Timer? _autoSaveDebounce;
  Future<bool>? _syncInFlight;
  Future<bool>? _webTokenRefreshInFlight;
  Future<Map<String, dynamic>?> Function({
    required String refreshToken,
    required String clientId,
  })? _mockTokenRefreshHandlerForTest;
  final Set<VoidCallback> _onCloudMergedCallbacks = <VoidCallback>{};
  final StreamController<String> _oauthRedirectController =
      StreamController<String>.broadcast();

  bool get isSigningIn => _isSigningIn;
  bool get isSyncing => _isSyncing;
  bool get isSignedIn => _isSignedIn;
  bool get keepSignedInPermanently => _keepSignedInPermanently;
  bool get isSessionExpired => _isSessionExpired;
  bool get shouldShowExpiredLoginBanner =>
      _isSessionExpired && !_isSignedIn && !_sessionExpiredBannerDismissed;
  String get expiredAccountEmail => _expiredAccountEmail;
  String get expiredAccountName => _expiredAccountName;
  String get expiredAccountLabel => _expiredAccountEmail.trim().isNotEmpty
      ? _expiredAccountEmail.trim()
      : _expiredAccountName.trim();
  String get userEmail => _userEmail;
  String get userDisplayName => _userDisplayName;
  String get userPhotoUrl => _userPhotoUrl;
  String get accessToken => _accessToken;
  String get authMethod => _authMethod;
  bool get connectedDriveAvailable => _connectedDriveAvailable;
  String get driveFileId => _driveFileId;
  String get globalWebOAuthClientId => _globalWebOAuthClientId;
  String get globalAndroidOAuthClientId => _globalAndroidOAuthClientId;
  bool get hasGlobalWebOAuthClientId =>
      _globalWebOAuthClientId.trim().isNotEmpty;
  bool get hasGlobalAndroidOAuthClientId =>
      _globalAndroidOAuthClientId.trim().isNotEmpty;
  String get customOAuthClientId => _customOAuthClientId;
  String get customOAuthClientSecret => _customOAuthClientSecret;
  String get effectiveOAuthClientId => _customOAuthClientId.trim().isNotEmpty
      ? _customOAuthClientId.trim()
      : _globalWebOAuthClientId.trim();
  String get effectiveNativeOAuthClientId =>
      _customOAuthClientId.trim().isNotEmpty
          ? _customOAuthClientId.trim()
          : _globalAndroidOAuthClientId.trim();
  String get syncServerUrl => _syncServerUrl;
  String get pendingSelectedEmail => _pendingSelectedEmail;
  bool get needsOAuthSetup => _needsOAuthSetup;
  String get deviceUserCode => _deviceUserCode;
  String get deviceVerificationUrl => _deviceVerificationUrl;
  String get signingPackageName => _signingPackageName;
  String get signingSha1 => _signingSha1;
  DateTime? get lastQueriedAt => _lastQueriedAt;
  DateTime? get lastSavedAt => _lastSavedAt;
  String? get lastError => _lastError;

  @visibleForTesting
  void setMockTokenRefreshHandlerForTest(
    Future<Map<String, dynamic>?> Function({
      required String refreshToken,
      required String clientId,
    })? handler,
  ) {
    _mockTokenRefreshHandlerForTest = handler;
  }

  @visibleForTesting
  void resetForTest() {
    _autoSaveDebounce?.cancel();
    _autoSaveDebounce = null;
    _syncInFlight = null;
    _webTokenRefreshInFlight = null;
    _mockTokenRefreshHandlerForTest = null;
    _initialized = false;
    _isSigningIn = false;
    _isSyncing = false;
    _deviceFlowCanceled = false;
    _isSignedIn = false;
    _keepSignedInPermanently = false;
    _isSessionExpired = false;
    _sessionExpiredBannerDismissed = false;
    _userEmail = '';
    _userDisplayName = '';
    _userPhotoUrl = '';
    _expiredAccountEmail = '';
    _expiredAccountName = '';
    _accessToken = '';
    _refreshToken = '';
    _expiresAtMs = 0;
    _authMethod = '';
    _connectedDriveAvailable = false;
    _driveFileId = '';
    _globalWebOAuthClientId = OAuthDefaults.builtInWebClientId;
    _customOAuthClientId = '';
    _customOAuthClientSecret = '';
    _syncServerUrl = '';
    _pendingSelectedEmail = '';
    _needsOAuthSetup = false;
    _deviceUserCode = '';
    _deviceVerificationUrl = '';
    _lastQueriedAt = null;
    _lastSavedAt = null;
    _lastError = null;
    ApiService.setAuthBearerToken('');
    BiometricAuthService.instance.resetState();
    notifyListeners();
  }

  void dismissExpiredSessionBanner() {
    if (!_sessionExpiredBannerDismissed) {
      _sessionExpiredBannerDismissed = true;
      notifyListeners();
    }
  }

  /// Marks the user's Google login session as expired so the app surfaces the
  /// re-login banner prompting the user to sign back in.
  Future<void> markSessionExpired({
    String? reason,
    bool persist = true,
  }) async {
    if (_userEmail.trim().isNotEmpty) {
      _expiredAccountEmail = _userEmail.trim();
    }
    if (_userDisplayName.trim().isNotEmpty &&
        _userDisplayName.trim() != 'Google Account') {
      _expiredAccountName = _userDisplayName.trim();
    }
    _isSignedIn = false;
    _keepSignedInPermanently = false;
    _isSessionExpired = true;
    _sessionExpiredBannerDismissed = false;
    _accessToken = '';
    _expiresAtMs = 0;
    _lastError = reason ??
        'Your Google login has expired. Please log in again to resume Google Drive sync.';
    ApiService.setAuthBearerToken('');

    if (persist) {
      if (kIsWeb) {
        saveExpiredGoogleWebSession(
          email: _expiredAccountEmail,
          displayName: _expiredAccountName,
          photoUrl: _userPhotoUrl,
        );
      } else {
        await LocalScoutEngine.saveLocalAuthConfig(
          driveSyncFileId: _driveFileId,
          syncServerUrl: _syncServerUrl,
          session: <String, dynamic>{
            'signedIn': false,
            'keepSignedInPermanently': false,
            'sessionExpired': true,
            'email': _expiredAccountEmail,
            'displayName': _expiredAccountName,
            'photoUrl': _userPhotoUrl,
            'authMethod': _authMethod,
          },
        );
      }
    }
    notifyListeners();
  }

  /// Checks whether the current access token is approaching or past `expiresAtMs` and
  /// silently renews it in the background while keeping permanent sessions signed in.
  Future<bool> checkSessionExpiry() async {
    await initialize();
    if (!_isSignedIn) return _isSessionExpired;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final isPastExpiry = _expiresAtMs > 0 && nowMs >= _expiresAtMs;
    final isNearExpiry =
        _expiresAtMs > 0 && nowMs >= (_expiresAtMs - 5 * 60 * 1000);
    if (_accessToken.isEmpty || isNearExpiry) {
      if (kIsWeb) {
        if (_authMethod != 'connected_drive') {
          await _ensureValidWebAccessToken(forceRefresh: isPastExpiry);
          return _isSessionExpired;
        }
      } else {
        final refreshed = await _restoreOrRefreshNativeSession(
          invalidateToken:
              (isPastExpiry && _accessToken.isNotEmpty) ? _accessToken : null,
        );
        return !refreshed && _isSessionExpired;
      }
    }
    return _isSessionExpired;
  }

  void setGlobalWebOAuthClientIdForTest(String value) {
    _globalWebOAuthClientId =
        OAuthDefaults.extractGoogleOAuthCredentials(value).clientId;
    if (_globalWebOAuthClientId.isNotEmpty) {
      _needsOAuthSetup = false;
    }
    notifyListeners();
  }

  void addCloudMergeListener(VoidCallback cb) =>
      _onCloudMergedCallbacks.add(cb);

  void removeCloudMergeListener(VoidCallback cb) =>
      _onCloudMergedCallbacks.remove(cb);

  void _notifyCloudMerged() {
    for (final cb in [..._onCloudMergedCallbacks]) {
      try {
        cb();
      } catch (_) {}
    }
  }

  void cancelActiveSignIn() {
    _deviceFlowCanceled = true;
    _deviceUserCode = '';
    _deviceVerificationUrl = '';
    notifyListeners();
  }

  Future<void> _loadRemoteWebOAuthConfig() async {
    if (!kIsWeb) return;
    final candidates = <Uri>[
      Uri.base.resolve('oauth_config.json'),
      Uri.parse(
        'https://sending2obi-888.github.io/preston-guest-scout/oauth_config.json',
      ),
    ];
    for (final uri in candidates) {
      try {
        final res =
            await http.get(uri).timeout(const Duration(milliseconds: 2500));
        if (res.statusCode == 200 && res.body.trim().isNotEmpty) {
          final extracted =
              OAuthDefaults.extractGoogleOAuthCredentials(res.body);
          if (extracted.clientId.isNotEmpty) {
            _globalWebOAuthClientId = extracted.clientId;
            _needsOAuthSetup = false;
            notifyListeners();
            return;
          }
        }
      } catch (_) {}
    }
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    LocalScoutEngine.onDataMutatedForCloudSave = scheduleAutoSave;

    if (kIsWeb) {
      await ApiService.ensureWebBackendChecked();
      await _loadRemoteWebOAuthConfig();
      final savedWeb = readSavedGoogleWebSession();
      if (savedWeb != null) {
        if (savedWeb['signedIn'] == true) {
          _applySessionMap(savedWeb);
        } else if (savedWeb['sessionExpired'] == true) {
          _isSignedIn = false;
          _isSessionExpired = true;
          _sessionExpiredBannerDismissed = false;
          _expiredAccountEmail = savedWeb['email']?.toString() ?? '';
          _expiredAccountName = savedWeb['displayName']?.toString() ?? '';
          _userPhotoUrl = savedWeb['photoUrl']?.toString() ?? '';
          _authMethod = savedWeb['authMethod']?.toString() ?? 'web_gis_sso';
          _lastError =
              'Your Google login has expired. Please log in again to resume Google Drive sync.';
          notifyListeners();
        }
      }
      if (ApiService.isUsingLocalEngine) {
        final localCfg = await LocalScoutEngine.getLocalAuthConfig();
        _customOAuthClientId = OAuthDefaults.extractGoogleOAuthCredentials(
          localCfg['googleOAuthClientId'],
        ).clientId;
        final savedFid = localCfg['driveSyncFileId']?.toString() ?? '';
        if (savedFid.isNotEmpty) _driveFileId = savedFid;
      } else {
        await _refreshWebBackendDriveStatus();
      }
      registerWebAppReopenListener(() {
        queryDriveOnAppOpen();
      });
      return;
    }

    // Native Android / Googlebook initialization
    _authChannel.setMethodCallHandler((call) async {
      if (call.method == 'onOAuthRedirect') {
        final uriStr = call.arguments?.toString() ?? '';
        if (uriStr.trim().isNotEmpty) {
          _oauthRedirectController.add(uriStr.trim());
        }
      }
      return null;
    });

    try {
      final info = await _authChannel
          .invokeMapMethod<String, dynamic>('getSigningInfo');
      if (info != null) {
        final pkg = info['packageName']?.toString() ?? '';
        final sha = info['sha1']?.toString() ?? '';
        final savedEmail = info['savedEmail']?.toString() ?? '';
        final pendingRedir = info['pendingOAuthRedirect']?.toString() ?? '';
        if (pkg.isNotEmpty) _signingPackageName = pkg;
        if (sha.isNotEmpty) _signingSha1 = sha;
        if (savedEmail.isNotEmpty) _pendingSelectedEmail = savedEmail;
        if (pendingRedir.isNotEmpty) {
          _oauthRedirectController.add(pendingRedir);
        }
      }
    } catch (_) {}

    final localCfg = await LocalScoutEngine.getLocalAuthConfig();
    _customOAuthClientId = OAuthDefaults.extractGoogleOAuthCredentials(
      localCfg['googleOAuthClientId'],
    ).clientId;
    _customOAuthClientSecret =
        localCfg['googleOAuthClientSecret']?.toString() ?? '';
    _syncServerUrl = localCfg['syncServerUrl']?.toString() ?? '';
    _driveFileId = localCfg['driveSyncFileId']?.toString() ?? '';

    final savedSession = localCfg['session'];
    if (savedSession is Map) {
      if (savedSession['signedIn'] == true) {
        _applySessionMap(Map<String, dynamic>.from(savedSession));
      } else if (savedSession['sessionExpired'] == true) {
        _isSignedIn = false;
        _isSessionExpired = true;
        _sessionExpiredBannerDismissed = false;
        _expiredAccountEmail = savedSession['email']?.toString() ?? '';
        _expiredAccountName = savedSession['displayName']?.toString() ?? '';
        _userPhotoUrl = savedSession['photoUrl']?.toString() ?? '';
        _authMethod = savedSession['authMethod']?.toString() ?? '';
        _lastError =
            'Your Google login has expired. Please log in again to resume Google Drive sync.';
        notifyListeners();
      }
    }

    // Attempt silent session refresh on startup (or mark expired if token has elapsed and silent renewal fails)
    await _restoreOrRefreshNativeSession(invalidateToken: null);
  }

  Future<void> _refreshWebBackendDriveStatus() async {
    try {
      final res = await http
          .get(Uri.parse('${ApiService.baseUrl}/api/drive-sync/status'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        _connectedDriveAvailable = data['connectedDriveAvailable'] == true;
        final fid = data['fileId']?.toString() ?? '';
        if (fid.isNotEmpty) _driveFileId = fid;
        final cid = OAuthDefaults.extractGoogleOAuthCredentials(
          data['googleWebClientId'],
        ).clientId;
        if (cid.isNotEmpty && _globalWebOAuthClientId.isEmpty) {
          _globalWebOAuthClientId = cid;
        }
        final ls = data['lastSyncedAt']?.toString() ?? '';
        if (ls.isNotEmpty) _lastQueriedAt = DateTime.tryParse(ls);
        final lp = data['lastPushedAt']?.toString() ?? '';
        if (lp.isNotEmpty) _lastSavedAt = DateTime.tryParse(lp);

        // If connected workspace Google Drive is authenticated and no manual GIS override is active
        if (_connectedDriveAvailable && !_isSignedIn && !_isSessionExpired) {
          _isSignedIn = true;
          _keepSignedInPermanently = true;
          _authMethod = 'connected_drive';
          _userEmail = data['connectedAccountEmail']?.toString() ??
              'Connected Google Account';
          _userDisplayName = data['connectedAccountName']?.toString() ??
              'Google Drive Synced';
          _userPhotoUrl = data['connectedAccountPhotoUrl']?.toString() ?? '';
          unawaited(CalendarService.instance.activateFromPermanentLogin());
        }
        notifyListeners();
      }
    } catch (_) {}
  }

  void _applySessionMap(Map<String, dynamic> map) {
    final mapSignedIn = map['signedIn'] == true;
    final mapExp = (map['expiresAtMs'] as num?)?.toInt() ?? 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final isAlreadyExpired = mapExp > 0 && nowMs >= mapExp;

    _isSignedIn = mapSignedIn;
    if (mapSignedIn) {
      if (map['keepSignedInPermanently'] == true) {
        _keepSignedInPermanently = true;
      } else if (map['keepSignedInPermanently'] == false) {
        _keepSignedInPermanently = false;
      } else if (!isAlreadyExpired) {
        _keepSignedInPermanently = true;
      }
    } else {
      _keepSignedInPermanently = false;
    }

    _userEmail = map['email']?.toString() ?? '';
    _userDisplayName = map['displayName']?.toString() ??
        (_userEmail.isNotEmpty ? _userEmail : 'Google Account');
    _userPhotoUrl = map['photoUrl']?.toString() ?? '';
    _accessToken = map['accessToken']?.toString() ?? '';
    if (mapSignedIn && isAlreadyExpired && _keepSignedInPermanently) {
      // Clear stale 1-hour access token so background silent refresh mints a fresh one
      // while keeping the user's permanent account session active.
      _accessToken = '';
    }
    if ((map['refreshToken']?.toString() ?? '').isNotEmpty) {
      _refreshToken = map['refreshToken'].toString();
    }
    _expiresAtMs = mapExp;
    _authMethod = map['authMethod']?.toString() ?? 'native_google_sso';
    if (_isSignedIn) {
      _isSessionExpired = false;
      _sessionExpiredBannerDismissed = false;
      _expiredAccountEmail = '';
      _expiredAccountName = '';
      _needsOAuthSetup = false;
      _lastError = null;
      if (kIsWeb &&
          _keepSignedInPermanently &&
          _authMethod != 'connected_drive') {
        savePermanentGoogleWebSession(<String, dynamic>{
          'signedIn': true,
          'keepSignedInPermanently': true,
          'sessionExpired': false,
          'email': _userEmail,
          'displayName': _userDisplayName,
          'photoUrl': _userPhotoUrl,
          'accessToken': _accessToken,
          'expiresAtMs': _expiresAtMs,
          'authMethod': _authMethod,
        });
      }
      BiometricAuthService.instance.clearAppLockAfterAlternateLogin();
      unawaited(
        BiometricAuthService.instance.syncAccountMetadataIfEnabled(
          email: _userEmail,
          displayName: _userDisplayName,
          photoUrl: _userPhotoUrl,
          refreshToken: _refreshToken,
          authMethod: _authMethod,
        ),
      );
      unawaited(CalendarService.instance.activateFromPermanentLogin());
    }
    ApiService.setAuthBearerToken(_accessToken);
    notifyListeners();
  }

  Future<void> saveOAuthClientConfig({
    required String clientId,
    String clientSecret = '',
    String? syncServerUrl,
  }) async {
    final parsed = OAuthDefaults.extractGoogleOAuthCredentials(clientId);
    _customOAuthClientId = parsed.clientId;
    _customOAuthClientSecret = clientSecret.trim().isNotEmpty
        ? clientSecret.trim()
        : parsed.clientSecret;
    if (syncServerUrl != null) {
      _syncServerUrl = _normalizeServerUrl(syncServerUrl);
    }
    if (kIsWeb) {
      await ApiService.updateSettings(
        googleOAuthClientId: _customOAuthClientId,
      );
    } else {
      await LocalScoutEngine.saveLocalAuthConfig(
        googleOAuthClientId: _customOAuthClientId,
        googleOAuthClientSecret: _customOAuthClientSecret,
        syncServerUrl: _syncServerUrl,
      );
    }
    notifyListeners();
  }

  String _normalizeServerUrl(String raw) {
    var trimmed = raw.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  Future<bool> _trySignInViaSyncServer(String serverBaseUrl, String emailHint) async {
    final cleanBase = _normalizeServerUrl(serverBaseUrl);
    if (cleanBase.isEmpty) return false;
    try {
      final res = await http
          .get(Uri.parse('$cleanBase/api/drive-sync/status'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        if (data['connectedDriveAvailable'] == true) {
          final email = emailHint.isNotEmpty
              ? emailHint
              : (data['connectedAccountEmail']?.toString() ?? 'Google Account');
          final name = data['connectedAccountName']?.toString() ?? email;
          final fid = data['fileId']?.toString() ?? '';
          if (fid.isNotEmpty) _driveFileId = fid;
          _syncServerUrl = cleanBase;
          _applySessionMap({
            'signedIn': true,
            'keepSignedInPermanently': true,
            'email': email,
            'displayName': name,
            'photoUrl': data['connectedAccountPhotoUrl']?.toString() ?? '',
            'accessToken': '',
            'authMethod': 'server_drive_relay',
          });
          await LocalScoutEngine.saveLocalAuthConfig(syncServerUrl: _syncServerUrl);
          await _persistNativeSession();
          await queryAndSyncDrive(pushAfterMerge: true);
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  /// Launches interactive Google Single Sign-On:
  /// - Android / Googlebook: Opens native OS Google Account Picker (`AccountManager`),
  ///   mints Google Drive token via `GoogleAuthUtil`, and if `(packageName, SHA-1)` is
  ///   not yet registered in Google Cloud Console, automatically chains into Googlebook-safe
  ///   OAuth 2.0 Device Flow / Loopback PKCE (or Sync Server relay) without falsely reporting cancellation.
  /// - Web: Uses the pre-configured global Web OAuth Client ID (or custom override) via Google Identity Services popup.
  Future<bool> signInWithGoogle({
    bool preferBrowserPkce = false,
    bool preferDeviceFlow = false,
    bool useConnectedWebDrive = false,
  }) async {
    await initialize();
    if (_isSigningIn) return false;

    _isSigningIn = true;
    _deviceFlowCanceled = false;
    _deviceUserCode = '';
    _deviceVerificationUrl = '';
    _lastError = null;
    notifyListeners();

    try {
      if (kIsWeb) {
        if (effectiveOAuthClientId.isEmpty) {
          await _loadRemoteWebOAuthConfig();
        }
        final webClientId = effectiveOAuthClientId;
        if (!useConnectedWebDrive && webClientId.isNotEmpty) {
          final webRes = await signInWithGoogleWebGis(
            clientId: webClientId,
            driveScope: defaultDriveScope,
          );
          if (webRes['signedIn'] == true) {
            _applySessionMap(<String, dynamic>{
              ...webRes,
              'keepSignedInPermanently': true,
            });
            await queryAndSyncDrive(pushAfterMerge: true);
            return true;
          }
          _lastError = webRes['error']?.toString() ??
              'Google Sign-In popup closed before completing.';
          return false;
        }

        if (!ApiService.isUsingLocalEngine) {
          await _refreshWebBackendDriveStatus();
          if (_connectedDriveAvailable) {
            _isSignedIn = true;
            _keepSignedInPermanently = true;
            _authMethod = 'connected_drive';
            _needsOAuthSetup = false;
            await queryAndSyncDrive(pushAfterMerge: true);
            return true;
          }
        }

        _needsOAuthSetup = true;
        _lastError =
            'App-wide Web Google OAuth Client ID has not been configured yet.';
        return false;
      }

      // 1. Native Android / Googlebook OS Account Picker + GoogleAuthUtil
      if (!preferBrowserPkce && !preferDeviceFlow) {
        try {
          final nativeRes = await _authChannel
              .invokeMapMethod<String, dynamic>('signInWithGoogle', {
            'driveScope': defaultDriveScope,
          });

          if (nativeRes != null) {
            if (nativeRes['signedIn'] == true) {
              _applySessionMap(<String, dynamic>{
                ...nativeRes,
                'keepSignedInPermanently': true,
              });
              await _persistNativeSession();
              await queryAndSyncDrive(pushAfterMerge: true);
              return true;
            }

            final pkg = nativeRes['packageName']?.toString() ?? '';
            final sha = nativeRes['sha1']?.toString() ?? '';
            final selEmail = nativeRes['selectedEmail']?.toString() ?? '';
            if (pkg.isNotEmpty) _signingPackageName = pkg;
            if (sha.isNotEmpty) _signingSha1 = sha;
            if (selEmail.isNotEmpty) _pendingSelectedEmail = selEmail;

            if (nativeRes['needsOAuthClientSetup'] == true) {
              // Automatically try Sync Server Relay if configured
              if (_syncServerUrl.trim().isNotEmpty) {
                final relayed = await _trySignInViaSyncServer(
                  _syncServerUrl,
                  _pendingSelectedEmail,
                );
                if (relayed) return true;
              }

              // Automatically bridge through the app's pre-authorized first-party Web OAuth origin
              // (https://sending2obi-888.github.io/preston-guest-scout/mobile_sso.html) so Google Sign-In
              // works immediately out-of-the-box even if the Android SHA-1 hasn't been updated yet!
              if (_customOAuthClientId.trim().isEmpty &&
                  hasGlobalWebOAuthClientId) {
                final bridgeRes = await signInWithHostedWebBridge(
                  webClientId: _globalWebOAuthClientId,
                  bridgeBaseUrl:
                      'https://sending2obi-888.github.io/preston-guest-scout/',
                  driveScope: defaultDriveScope,
                  redirectStream: _oauthRedirectController.stream,
                  pollPendingRedirect: _pollPendingNativeRedirect,
                  isCanceled: () => _deviceFlowCanceled,
                  loginHint: _pendingSelectedEmail,
                );
                if (bridgeRes['signedIn'] == true) {
                  _needsOAuthSetup = false;
                  _applySessionMap(bridgeRes);
                  await _persistNativeSession();
                  await queryAndSyncDrive(pushAfterMerge: true);
                  return true;
                }
                if (bridgeRes['launched'] == true) {
                  _lastError = bridgeRes['error']?.toString() ??
                      'Google Sign-In did not complete.';
                  return false;
                }
              }

              // If user has NOT entered a custom OAuth Client ID yet, expand the 1-time setup guide
              // instead of showing a misleading "Google Sign-In was canceled" error!
              if (_customOAuthClientId.trim().isEmpty) {
                _needsOAuthSetup = true;
                final acctText = _pendingSelectedEmail.isNotEmpty
                    ? 'Google account $_pendingSelectedEmail selected! '
                    : '';
                _lastError =
                    '${acctText}Verify APK Signing SHA-1 ($_signingSha1) is saved on Android OAuth Client $_globalAndroidOAuthClientId (or enable Custom URI scheme in Google Cloud Console).';
                return false;
              }
              // Otherwise fall straight through to OAuth Device Flow / PKCE below!
            }
          }
        } on PlatformException catch (pe) {
          if (pe.code == 'SIGN_IN_CANCELED') {
            _lastError =
                pe.message ?? 'Account selection was closed before choosing an account.';
            return false;
          }
          if (_customOAuthClientId.trim().isEmpty) {
            _needsOAuthSetup = true;
            _lastError = pe.message ?? 'Google Sign-In failed (${pe.code}).';
            return false;
          }
        }
      }

      // 2. If Sync Server URL is set and no OAuth Client ID is entered, connect via Sync Server
      if (_customOAuthClientId.trim().isEmpty &&
          _syncServerUrl.trim().isNotEmpty) {
        final relayed = await _trySignInViaSyncServer(
          _syncServerUrl,
          _pendingSelectedEmail,
        );
        if (relayed) return true;
      }

      // 3. Built-in Web OAuth Bridge / Android Custom-Scheme PKCE when preferBrowserPkce is requested
      if (_customOAuthClientId.trim().isEmpty && preferBrowserPkce) {
        if (hasGlobalWebOAuthClientId) {
          final bridgeRes = await signInWithHostedWebBridge(
            webClientId: _globalWebOAuthClientId,
            bridgeBaseUrl:
                'https://sending2obi-888.github.io/preston-guest-scout/',
            driveScope: defaultDriveScope,
            redirectStream: _oauthRedirectController.stream,
            pollPendingRedirect: _pollPendingNativeRedirect,
            isCanceled: () => _deviceFlowCanceled,
            loginHint: _pendingSelectedEmail,
          );
          if (bridgeRes['signedIn'] == true) {
            _needsOAuthSetup = false;
            _applySessionMap(bridgeRes);
            await _persistNativeSession();
            await queryAndSyncDrive(pushAfterMerge: true);
            return true;
          }
          if (bridgeRes['launched'] == true) {
            _lastError = bridgeRes['error']?.toString() ??
                'Google Sign-In did not complete.';
            return false;
          }
        }
        if (hasGlobalAndroidOAuthClientId) {
          final customSchemeRes = await signInWithCustomSchemePkce(
            clientId: _globalAndroidOAuthClientId,
            redirectUri: OAuthDefaults.reverseDnsRedirectUriForClientId(
              _globalAndroidOAuthClientId,
            ),
            driveScope: defaultDriveScope,
            redirectStream: _oauthRedirectController.stream,
            pollPendingRedirect: _pollPendingNativeRedirect,
            isCanceled: () => _deviceFlowCanceled,
            loginHint: _pendingSelectedEmail,
          );
          if (customSchemeRes['signedIn'] == true) {
            _needsOAuthSetup = false;
            _applySessionMap(customSchemeRes);
            await _persistNativeSession();
            await queryAndSyncDrive(pushAfterMerge: true);
            return true;
          }
          if (customSchemeRes['launched'] == true) {
            _lastError = customSchemeRes['error']?.toString() ??
                'Google Sign-In did not complete.';
            return false;
          }
        }
      }

      // 4. Custom OAuth 2.0 Client ID Flow (Googlebook-safe Device Code Flow -> Loopback PKCE fallback)
      if (_customOAuthClientId.trim().isEmpty) {
        _needsOAuthSetup = true;
        _lastError =
            'Paste a TV/Device or Desktop Google OAuth Client ID (.apps.googleusercontent.com) below, or register the Android Package Name & SHA-1 ($_signingSha1) on $_globalAndroidOAuthClientId.';
        return false;
      }

      if (!preferBrowserPkce) {
        final deviceRes = await signInWithGoogleDeviceFlow(
          clientId: _customOAuthClientId.trim(),
          clientSecret: _customOAuthClientSecret.trim(),
          driveScope: defaultDriveScope,
          onCodeIssued: (code, url) {
            _deviceUserCode = code;
            _deviceVerificationUrl = url;
            notifyListeners();
          },
          isCanceled: () => _deviceFlowCanceled,
        );

        _deviceUserCode = '';
        _deviceVerificationUrl = '';
        notifyListeners();

        if (deviceRes['signedIn'] == true) {
          _applySessionMap(deviceRes);
          await _persistNativeSession();
          await queryAndSyncDrive(pushAfterMerge: true);
          return true;
        }

        // If clientId is a Desktop client (unsupportedClient == true), fall through automatically to Loopback PKCE!
        if (deviceRes['unsupportedClient'] != true || preferDeviceFlow) {
          _lastError =
              deviceRes['error']?.toString() ?? 'Google Device Sign-In failed.';
          return false;
        }
      }

      final pkceRes = await signInWithBrowserLoopbackPkce(
        clientId: _customOAuthClientId.trim(),
        clientSecret: _customOAuthClientSecret.trim(),
        driveScope: defaultDriveScope,
        loginHint: _pendingSelectedEmail,
      );
      if (pkceRes['signedIn'] == true) {
        _applySessionMap(pkceRes);
        await _persistNativeSession();
        await queryAndSyncDrive(pushAfterMerge: true);
        return true;
      }

      _lastError = pkceRes['error']?.toString() ?? 'Google Sign-In failed.';
      return false;
    } finally {
      _isSigningIn = false;
      _deviceUserCode = '';
      _deviceVerificationUrl = '';
      notifyListeners();
    }
  }

  /// Authenticates using OS Biometrics (Fingerprint or Face Authentication) and
  /// signs in or restores/refreshes the user's Google account session.
  /// - If an account is already bound to Biometric Login (or a prior/expired session exists),
  ///   restores/refreshes the Google OAuth session immediately after biometric verification.
  /// - On first-time biometric login without a linked account, chains into Google SSO
  ///   after verifying Fingerprint/Face and automatically enrolls Biometric Login for future 1-tap logins.
  Future<bool> signInWithBiometrics() async {
    await initialize();
    await BiometricAuthService.instance.initialize();
    if (_isSigningIn) return false;

    final bio = BiometricAuthService.instance;
    if (!kIsWeb && bio.needsDeviceEnrollment) {
      await bio.openDeviceBiometricSettings();
      _lastError =
          'No fingerprint or face is enrolled on this device yet. Add one in Device Settings, then tap Sign in with Biometrics.';
      notifyListeners();
      return false;
    }
    if (!bio.isHardwareAvailable) {
      _lastError =
          'Fingerprint or Face authentication hardware is not available on this device.';
      notifyListeners();
      return false;
    }

    _isSigningIn = true;
    _lastError = null;
    notifyListeners();

    bool delegatedToInteractiveSso = false;
    try {
      final hintEmail = bio.enrolledEmail.trim().isNotEmpty
          ? bio.enrolledEmail.trim()
          : (_expiredAccountEmail.trim().isNotEmpty
              ? _expiredAccountEmail.trim()
              : _pendingSelectedEmail.trim());
      final hintName = bio.enrolledDisplayName.trim().isNotEmpty
          ? bio.enrolledDisplayName.trim()
          : _expiredAccountName.trim();
      final hintPhoto = bio.enrolledPhotoUrl.trim().isNotEmpty
          ? bio.enrolledPhotoUrl.trim()
          : _userPhotoUrl.trim();

      final outcome = await bio.authenticate(
        title: 'Sign in with Biometrics',
        subtitle: hintEmail.isNotEmpty
            ? 'Verify fingerprint or face for $hintEmail'
            : 'Verify your fingerprint or face to sign in',
        emailHint: hintEmail,
        displayNameHint: hintName,
      );

      if (!outcome.authenticated) {
        _lastError = outcome.canceled
            ? 'Biometric sign-in was canceled.'
            : (outcome.error ??
                'Fingerprint or face authentication did not complete.');
        return false;
      }

      bio.clearAppLockAfterAlternateLogin();

      if (kIsWeb) {
        if (effectiveOAuthClientId.isEmpty) {
          await _loadRemoteWebOAuthConfig();
        }
        final webClientId = effectiveOAuthClientId;
        if (webClientId.isNotEmpty) {
          var webRes = await signInWithGoogleWebGis(
            clientId: webClientId,
            driveScope: defaultDriveScope,
            loginHint: hintEmail,
            silentPrompt: hintEmail.isNotEmpty,
          );
          if (webRes['signedIn'] != true && hintEmail.isNotEmpty) {
            webRes = await signInWithGoogleWebGis(
              clientId: webClientId,
              driveScope: defaultDriveScope,
              loginHint: hintEmail,
              silentPrompt: false,
            );
          }
          if (webRes['signedIn'] == true) {
            final sessionMap = Map<String, dynamic>.from(webRes)
              ..['authMethod'] = 'biometric_sso'
              ..['keepSignedInPermanently'] = true;
            _applySessionMap(sessionMap);
            await bio.enableBiometricLoginForAccount(
              email: _userEmail,
              displayName: _userDisplayName,
              photoUrl: _userPhotoUrl,
              authMethod: 'biometric_sso',
              skipPromptIfAlreadyVerified: true,
            );
            await queryAndSyncDrive(pushAfterMerge: true);
            return true;
          }
          _lastError = webRes['error']?.toString() ??
              'Biometric verification succeeded, but Google authorization did not complete.';
          return false;
        }

        if (!ApiService.isUsingLocalEngine) {
          await _refreshWebBackendDriveStatus();
          if (_connectedDriveAvailable) {
            _isSignedIn = true;
            _keepSignedInPermanently = true;
            _authMethod = 'biometric_sso';
            _needsOAuthSetup = false;
            await bio.enableBiometricLoginForAccount(
              email: _userEmail,
              displayName: _userDisplayName,
              photoUrl: _userPhotoUrl,
              authMethod: 'biometric_sso',
              skipPromptIfAlreadyVerified: true,
            );
            await queryAndSyncDrive(pushAfterMerge: true);
            return true;
          }
        }

        _lastError =
            'App-wide Web Google OAuth Client ID has not been configured yet.';
        return false;
      }

      // 1. Native OAuth Refresh Token path (when previously enrolled via PKCE / Device Flow)
      final savedRefresh = bio.storedRefreshToken.trim().isNotEmpty
          ? bio.storedRefreshToken.trim()
          : _refreshToken.trim();
      if (savedRefresh.isNotEmpty && effectiveNativeOAuthClientId.isNotEmpty) {
        final refreshedData =
            await _exchangeRefreshTokenForAccessToken(savedRefresh);
        if (refreshedData != null) {
          final newToken = refreshedData['access_token']?.toString() ?? '';
          if (newToken.isNotEmpty) {
            final exp = (refreshedData['expires_in'] as num?)?.toInt() ?? 3500;
            final rotatedRefresh =
                (refreshedData['refresh_token']?.toString() ?? '')
                        .trim()
                        .isNotEmpty
                    ? refreshedData['refresh_token'].toString().trim()
                    : savedRefresh;
            _applySessionMap(<String, dynamic>{
              'signedIn': true,
              'keepSignedInPermanently': true,
              'email': hintEmail,
              'displayName': hintName.isNotEmpty ? hintName : hintEmail,
              'photoUrl': hintPhoto,
              'accessToken': newToken,
              'refreshToken': rotatedRefresh,
              'expiresAtMs':
                  DateTime.now().millisecondsSinceEpoch + exp * 1000,
              'authMethod': 'biometric_sso',
            });
            await _persistNativeSession();
            await bio.enableBiometricLoginForAccount(
              email: _userEmail,
              displayName: _userDisplayName,
              photoUrl: _userPhotoUrl,
              refreshToken: rotatedRefresh,
              authMethod: 'biometric_sso',
              skipPromptIfAlreadyVerified: true,
            );
            await queryAndSyncDrive(pushAfterMerge: true);
            return true;
          }
        }
      }

      // 2. Native OS silent token mint for enrolled / expired Google account email
      if (hintEmail.isNotEmpty) {
        try {
          final silentRes = await _authChannel
              .invokeMapMethod<String, dynamic>('silentSignIn', {
            'driveScope': defaultDriveScope,
            'emailHint': hintEmail,
            'displayNameHint': hintName,
            'photoUrlHint': hintPhoto,
            'invalidateToken': _accessToken.isNotEmpty ? _accessToken : null,
            'allowInteractiveConsent': true,
          });
          if (silentRes != null && silentRes['signedIn'] == true) {
            final sessionMap = Map<String, dynamic>.from(silentRes)
              ..['authMethod'] = 'biometric_sso'
              ..['keepSignedInPermanently'] = true;
            _applySessionMap(sessionMap);
            await _persistNativeSession();
            await bio.enableBiometricLoginForAccount(
              email: _userEmail,
              displayName: _userDisplayName,
              photoUrl: _userPhotoUrl,
              authMethod: 'biometric_sso',
              skipPromptIfAlreadyVerified: true,
            );
            await queryAndSyncDrive(pushAfterMerge: true);
            return true;
          }
        } catch (_) {}
      }

      // 3. Sync Server Relay if configured
      if (_syncServerUrl.trim().isNotEmpty) {
        final relayed = await _trySignInViaSyncServer(
          _syncServerUrl,
          hintEmail,
        );
        if (relayed) {
          _authMethod = 'biometric_sso';
          _keepSignedInPermanently = true;
          await _persistNativeSession();
          await bio.enableBiometricLoginForAccount(
            email: _userEmail,
            displayName: _userDisplayName,
            photoUrl: _userPhotoUrl,
            authMethod: 'biometric_sso',
            skipPromptIfAlreadyVerified: true,
          );
          notifyListeners();
          return true;
        }
      }

      // 4. First-time biometric sign-in: chain straight into Google SSO & auto-enroll Biometric Login
      _isSigningIn = false;
      delegatedToInteractiveSso = true;
      final googleOk = await signInWithGoogle();
      if (googleOk && _isSignedIn) {
        _authMethod = 'biometric_sso';
        _keepSignedInPermanently = true;
        await _persistNativeSession();
        await bio.enableBiometricLoginForAccount(
          email: _userEmail,
          displayName: _userDisplayName,
          photoUrl: _userPhotoUrl,
          refreshToken: _refreshToken,
          authMethod: 'biometric_sso',
          skipPromptIfAlreadyVerified: true,
        );
        notifyListeners();
        return true;
      }
      return false;
    } finally {
      if (!delegatedToInteractiveSso) {
        _isSigningIn = false;
        notifyListeners();
      }
    }
  }

  Future<String?> _pollPendingNativeRedirect() async {
    if (kIsWeb) return null;
    try {
      final info = await _authChannel
          .invokeMapMethod<String, dynamic>('getSigningInfo');
      final redir = info?['pendingOAuthRedirect']?.toString() ?? '';
      return redir.trim().isNotEmpty ? redir.trim() : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> signOut() async {
    _autoSaveDebounce?.cancel();
    _deviceFlowCanceled = true;
    if (kIsWeb) {
      clearSavedGoogleWebSession();
    } else {
      try {
        await _authChannel.invokeMethod('signOut');
      } catch (_) {}
      await LocalScoutEngine.saveLocalAuthConfig(session: <String, dynamic>{});
    }

    _isSignedIn = false;
    _keepSignedInPermanently = false;
    _isSessionExpired = false;
    _sessionExpiredBannerDismissed = false;
    _userEmail = '';
    _userDisplayName = '';
    _userPhotoUrl = '';
    _expiredAccountEmail = '';
    _expiredAccountName = '';
    _accessToken = '';
    _refreshToken = '';
    _expiresAtMs = 0;
    _authMethod = '';
    _deviceUserCode = '';
    _deviceVerificationUrl = '';
    _lastError = null;
    ApiService.setAuthBearerToken('');
    notifyListeners();
  }

  Future<void> _persistNativeSession() async {
    if (kIsWeb) return;
    await LocalScoutEngine.saveLocalAuthConfig(
      driveSyncFileId: _driveFileId,
      syncServerUrl: _syncServerUrl,
      session: <String, dynamic>{
        'signedIn': _isSignedIn,
        'keepSignedInPermanently': _keepSignedInPermanently,
        'email': _userEmail,
        'displayName': _userDisplayName,
        'photoUrl': _userPhotoUrl,
        'accessToken': _accessToken,
        'refreshToken': _refreshToken,
        'expiresAtMs': _expiresAtMs,
        'authMethod': _authMethod,
      },
    );
  }

  Future<Map<String, dynamic>?> _exchangeRefreshTokenForAccessToken(
    String refreshTok,
  ) async {
    final cleanRefresh = refreshTok.trim();
    final refreshClientId = effectiveNativeOAuthClientId;
    if (cleanRefresh.isEmpty || refreshClientId.isEmpty) return null;

    if (_mockTokenRefreshHandlerForTest != null) {
      try {
        return await _mockTokenRefreshHandlerForTest!(
          refreshToken: cleanRefresh,
          clientId: refreshClientId,
        );
      } catch (_) {
        return null;
      }
    }

    try {
      final body = <String, String>{
        'client_id': refreshClientId,
        'refresh_token': cleanRefresh,
        'grant_type': 'refresh_token',
      };
      if (_customOAuthClientId.trim().isNotEmpty &&
          _customOAuthClientSecret.trim().isNotEmpty) {
        body['client_secret'] = _customOAuthClientSecret.trim();
      }
      final res = await http
          .post(
            Uri.parse('https://oauth2.googleapis.com/token'),
            headers: {'Content-Type': 'application/x-www-form-urlencoded'},
            body: body,
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      }
    } catch (_) {}
    return null;
  }

  /// Silently renews the Web GIS access token (`prompt: ''` with `loginHint`) when the
  /// 1-hour token window approaches or passes expiry, while keeping permanent sessions
  /// signed in even if the browser is temporarily offline or blocks background popups.
  Future<bool> _ensureValidWebAccessToken({bool forceRefresh = false}) async {
    if (!kIsWeb) return _isSignedIn;
    if (!_isSignedIn) return false;
    if (_authMethod == 'connected_drive') return true;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final isPastExpiry = _expiresAtMs > 0 && nowMs >= _expiresAtMs;
    final isNearExpiry =
        _expiresAtMs > 0 && nowMs >= (_expiresAtMs - 5 * 60 * 1000);
    if (!forceRefresh && _accessToken.isNotEmpty && !isNearExpiry) {
      return true;
    }

    if (_webTokenRefreshInFlight != null) {
      return _webTokenRefreshInFlight!;
    }

    final completer = Completer<bool>();
    _webTokenRefreshInFlight = completer.future;

    try {
      if (effectiveOAuthClientId.isEmpty) {
        await _loadRemoteWebOAuthConfig();
      }
      final webClientId = effectiveOAuthClientId;
      if (webClientId.isNotEmpty && _userEmail.trim().isNotEmpty) {
        final preservedMethod = _authMethod;
        final webRes = await signInWithGoogleWebGis(
          clientId: webClientId,
          driveScope: defaultDriveScope,
          loginHint: _userEmail.trim(),
          silentPrompt: true,
        );
        final freshToken = webRes['accessToken']?.toString() ?? '';
        if (webRes['signedIn'] == true && freshToken.isNotEmpty) {
          _applySessionMap(<String, dynamic>{
            ...webRes,
            'keepSignedInPermanently': true,
            if (preservedMethod == 'biometric_sso')
              'authMethod': 'biometric_sso',
          });
          completer.complete(true);
          return true;
        }
      }

      if (_keepSignedInPermanently) {
        if (isPastExpiry || forceRefresh) {
          _accessToken = '';
          _expiresAtMs = 0;
          ApiService.setAuthBearerToken('');
          savePermanentGoogleWebSession(<String, dynamic>{
            'signedIn': true,
            'keepSignedInPermanently': true,
            'sessionExpired': false,
            'email': _userEmail,
            'displayName': _userDisplayName,
            'photoUrl': _userPhotoUrl,
            'accessToken': '',
            'expiresAtMs': 0,
            'authMethod': _authMethod,
          });
          notifyListeners();
        }
        completer.complete(_accessToken.isNotEmpty && !isPastExpiry);
        return _accessToken.isNotEmpty && !isPastExpiry;
      }

      if (isPastExpiry || forceRefresh) {
        await markSessionExpired();
      }
      completer.complete(false);
      return false;
    } finally {
      _webTokenRefreshInFlight = null;
    }
  }

  Future<bool> _restoreOrRefreshNativeSession({String? invalidateToken}) async {
    if (kIsWeb) return _isSignedIn;

    if (_authMethod == 'server_drive_relay' && _syncServerUrl.isNotEmpty) {
      return _isSignedIn;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final hadActiveLogin = _isSignedIn;
    final isPastExpiry = _expiresAtMs > 0 && nowMs >= _expiresAtMs;
    final isNearExpiry =
        _expiresAtMs > 0 && nowMs >= (_expiresAtMs - 5 * 60 * 1000);
    final needsFreshToken =
        invalidateToken != null || _accessToken.isEmpty || isNearExpiry;

    // 1. OAuth 2.0 Refresh Token renewal (works for oauth_pkce, biometric_sso, and any flow with a refresh_token)
    final effectiveRefresh = _refreshToken.trim().isNotEmpty
        ? _refreshToken.trim()
        : BiometricAuthService.instance.storedRefreshToken.trim();
    if (effectiveRefresh.isNotEmpty) {
      if (!needsFreshToken) {
        return true;
      }
      final data = await _exchangeRefreshTokenForAccessToken(effectiveRefresh);
      if (data != null) {
        final newToken = data['access_token']?.toString() ?? '';
        if (newToken.isNotEmpty) {
          _accessToken = newToken;
          final rotatedRefresh =
              (data['refresh_token']?.toString() ?? '').trim();
          _refreshToken =
              rotatedRefresh.isNotEmpty ? rotatedRefresh : effectiveRefresh;
          final exp = (data['expires_in'] as num?)?.toInt() ?? 3500;
          _expiresAtMs = DateTime.now().millisecondsSinceEpoch + exp * 1000;
          _isSignedIn = true;
          _keepSignedInPermanently = true;
          _isSessionExpired = false;
          _sessionExpiredBannerDismissed = false;
          _lastError = null;
          ApiService.setAuthBearerToken(_accessToken);
          await _persistNativeSession();
          unawaited(
            BiometricAuthService.instance.syncAccountMetadataIfEnabled(
              email: _userEmail,
              displayName: _userDisplayName,
              photoUrl: _userPhotoUrl,
              refreshToken: _refreshToken,
              authMethod: _authMethod,
            ),
          );
          notifyListeners();
          return true;
        }
      }
    }

    if (_isSignedIn &&
        invalidateToken == null &&
        _accessToken.isNotEmpty &&
        _expiresAtMs > nowMs + 5 * 60 * 1000) {
      return true;
    }

    // 2. Native OS Google Sign-In silent restore / token refresh (passes emailHint so any prior login method can renew via OS account)
    try {
      final emailHint = _userEmail.trim().isNotEmpty
          ? _userEmail.trim()
          : _pendingSelectedEmail.trim();
      final preservedAuthMethod = _authMethod;
      final wasPermanent = _keepSignedInPermanently;
      final silentRes =
          await _authChannel.invokeMapMethod<String, dynamic>('silentSignIn', {
        'driveScope': defaultDriveScope,
        'invalidateToken': invalidateToken,
        if (emailHint.isNotEmpty) 'emailHint': emailHint,
        if (_userDisplayName.trim().isNotEmpty)
          'displayNameHint': _userDisplayName.trim(),
        if (_userPhotoUrl.trim().isNotEmpty)
          'photoUrlHint': _userPhotoUrl.trim(),
      });
      if (silentRes != null && silentRes['signedIn'] == true) {
        _applySessionMap(<String, dynamic>{
          ...silentRes,
          'keepSignedInPermanently':
              wasPermanent || silentRes['keepSignedInPermanently'] == true || hadActiveLogin,
          if (preservedAuthMethod == 'biometric_sso')
            'authMethod': 'biometric_sso',
        });
        await _persistNativeSession();
        return true;
      }
    } catch (_) {}

    // 3. Permanent Session Guarantee: if the user already signed in once (_keepSignedInPermanently == true),
    //    never kick them out on 1-hour access-token expiry or transient offline periods!
    if (hadActiveLogin &&
        (isPastExpiry || invalidateToken != null || _accessToken.isEmpty)) {
      if (_keepSignedInPermanently) {
        if (isPastExpiry || invalidateToken != null) {
          _accessToken = '';
          _expiresAtMs = 0;
          ApiService.setAuthBearerToken('');
          await _persistNativeSession();
          notifyListeners();
        }
        return false;
      }
      await markSessionExpired();
      return false;
    }

    return _isSignedIn && _accessToken.isNotEmpty && !isPastExpiry;
  }

  /// Automatically saves the latest guest & vehicle search info to Google Drive
  /// whenever data changes on this device.
  void scheduleAutoSave() {
    _autoSaveDebounce?.cancel();
    _autoSaveDebounce = Timer(const Duration(milliseconds: 700), () {
      queryAndSyncDrive(pushAfterMerge: true);
    });
  }

  /// Queries Google Drive every time the app is opened or foregrounded so all devices
  /// stay continuously up to date.
  Future<bool> queryDriveOnAppOpen() async {
    await initialize();
    if (_isSessionExpired && !_isSignedIn && _sessionExpiredBannerDismissed) {
      _sessionExpiredBannerDismissed = false;
      notifyListeners();
    }
    await checkSessionExpiry();
    return queryAndSyncDrive(pushAfterMerge: true);
  }

  /// Pulls `preston_guest_scout_cloud_sync.json` from Google Drive, merges remote
  /// guests, deletions, and vehicle matches conflict-free, and saves the merged state back.
  Future<bool> queryAndSyncDrive({bool pushAfterMerge = true}) async {
    await initialize();
    if (_syncInFlight != null) return _syncInFlight!;

    final completer = Completer<bool>();
    _syncInFlight = completer.future;

    try {
      if (kIsWeb) {
        await ApiService.ensureWebBackendChecked();
        if (_isSignedIn && _authMethod != 'connected_drive') {
          await _ensureValidWebAccessToken();
        }
        if (ApiService.isUsingLocalEngine) {
          if (!_isSignedIn || _accessToken.isEmpty) {
            completer.complete(false);
            return false;
          }
          final ok = await _syncDirectWithDriveRestApi(
            pushAfterMerge: pushAfterMerge,
            allowTokenRetry: true,
          );
          completer.complete(ok);
          return ok;
        }
        final ok = await _syncViaWebBackend(
          pushAfterMerge: pushAfterMerge,
          allowTokenRetry: true,
        );
        completer.complete(ok);
        return ok;
      }

      if (_isSignedIn &&
          _authMethod == 'server_drive_relay' &&
          _syncServerUrl.trim().isNotEmpty) {
        final ok = await _syncNativeViaRelayServer(
          pushAfterMerge: pushAfterMerge,
        );
        completer.complete(ok);
        return ok;
      }

      if (!_isSignedIn ||
          _accessToken.isEmpty ||
          (_expiresAtMs > 0 &&
              DateTime.now().millisecondsSinceEpoch >=
                  (_expiresAtMs - 5 * 60 * 1000))) {
        if (_isSessionExpired && !_keepSignedInPermanently) {
          completer.complete(false);
          return false;
        }
        final restored = await _restoreOrRefreshNativeSession();
        if (!restored || _accessToken.isEmpty) {
          completer.complete(false);
          return false;
        }
      }

      final ok = await _syncDirectWithDriveRestApi(
        pushAfterMerge: pushAfterMerge,
        allowTokenRetry: true,
      );
      completer.complete(ok);
      return ok;
    } catch (e) {
      _lastError = e.toString();
      notifyListeners();
      completer.complete(false);
      return false;
    } finally {
      _syncInFlight = null;
    }
  }

  Future<bool> _syncNativeViaRelayServer({required bool pushAfterMerge}) async {
    _isSyncing = true;
    _lastError = null;
    notifyListeners();

    try {
      final localSnap = await LocalScoutEngine.exportCloudSnapshot(
        deviceLabel: 'Preston Guest Scout Android/Googlebook',
      );
      final res = await http
          .post(
            Uri.parse('${_normalizeServerUrl(_syncServerUrl)}/api/drive-sync/sync'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'clientSnapshot': localSnap,
              'includeSnapshot': true,
              'pushAfterMerge': pushAfterMerge,
              'deviceLabel': 'Preston Guest Scout Android/Googlebook',
            }),
          )
          .timeout(const Duration(seconds: 30));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        if (data['ok'] == true) {
          if (data['snapshot'] is Map) {
            await LocalScoutEngine.mergeCloudSnapshot(
              Map<String, dynamic>.from(data['snapshot'] as Map),
            );
          }
          _lastQueriedAt = DateTime.now();
          if (pushAfterMerge) _lastSavedAt = _lastQueriedAt;
          final fid = data['fileId']?.toString() ?? '';
          if (fid.isNotEmpty) _driveFileId = fid;
          _notifyCloudMerged();
          return true;
        } else if (data['error'] != null) {
          _lastError = data['error'].toString();
        }
      } else if (res.statusCode == 401) {
        if (!_keepSignedInPermanently) {
          await markSessionExpired();
        }
      } else {
        _lastError = 'Sync server returned HTTP ${res.statusCode}.';
      }
      return false;
    } catch (e) {
      _lastError = 'Could not reach Sync Server ($_syncServerUrl): $e';
      return false;
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  Future<bool> _syncViaWebBackend({
    required bool pushAfterMerge,
    bool allowTokenRetry = false,
  }) async {
    _isSyncing = true;
    _lastError = null;
    notifyListeners();

    try {
      final headers = <String, String>{'Content-Type': 'application/json'};
      if (_accessToken.isNotEmpty) {
        headers['Authorization'] = 'Bearer $_accessToken';
      }
      final res = await http
          .post(
            Uri.parse('${ApiService.baseUrl}/api/drive-sync/sync'),
            headers: headers,
            body: jsonEncode({
              'accessToken': _accessToken,
              'pushAfterMerge': pushAfterMerge,
              'deviceLabel': 'Preston Guest Scout Web',
            }),
          )
          .timeout(const Duration(seconds: 30));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        if (data['ok'] == true) {
          _lastQueriedAt = DateTime.now();
          if (pushAfterMerge) _lastSavedAt = _lastQueriedAt;
          final fid = data['fileId']?.toString() ?? '';
          if (fid.isNotEmpty) _driveFileId = fid;
          if (!_isSignedIn && data['mode'] == 'connected-google-drive') {
            await _refreshWebBackendDriveStatus();
          }
          _notifyCloudMerged();
          return true;
        } else if (data['error'] != null) {
          _lastError = data['error'].toString();
        }
      } else if (res.statusCode == 401 && _accessToken.isNotEmpty) {
        if (allowTokenRetry) {
          final refreshed = await _ensureValidWebAccessToken(forceRefresh: true);
          if (refreshed && _accessToken.isNotEmpty) {
            _isSyncing = false;
            return await _syncViaWebBackend(
              pushAfterMerge: pushAfterMerge,
              allowTokenRetry: false,
            );
          }
        }
        if (!_keepSignedInPermanently) {
          await markSessionExpired();
        }
      }
      return false;
    } catch (e) {
      _lastError = e.toString();
      return false;
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  Future<bool> _syncDirectWithDriveRestApi({
    required bool pushAfterMerge,
    required bool allowTokenRetry,
  }) async {
    _isSyncing = true;
    _lastError = null;
    notifyListeners();

    try {
      if (_expiresAtMs > 0 &&
          DateTime.now().millisecondsSinceEpoch >= _expiresAtMs) {
        throw const _DriveUnauthorizedException();
      }
      final remoteMeta = await _findCloudFileInDrive(_accessToken);
      if (remoteMeta != null && (remoteMeta['id']?.toString() ?? '').isNotEmpty) {
        _driveFileId = remoteMeta['id'].toString();
        final remoteSnapshot =
            await _downloadCloudFileFromDrive(_accessToken, _driveFileId);
        if (remoteSnapshot != null) {
          await LocalScoutEngine.mergeCloudSnapshot(remoteSnapshot);
        }
        _lastQueriedAt = DateTime.now();

        if (pushAfterMerge) {
          final mergedLocal = await LocalScoutEngine.exportCloudSnapshot(
            deviceLabel: kIsWeb
                ? 'Preston Guest Scout Web'
                : 'Preston Guest Scout Android/Googlebook',
          );
          await _uploadCloudFileToDrive(
            accessToken: _accessToken,
            existingFileId: _driveFileId,
            snapshot: mergedLocal,
          );
          _lastSavedAt = DateTime.now();
        }
      } else {
        // First time syncing on this Google account — create preston_guest_scout_cloud_sync.json
        _lastQueriedAt = DateTime.now();
        final initialLocal = await LocalScoutEngine.exportCloudSnapshot(
          deviceLabel: kIsWeb
              ? 'Preston Guest Scout Web'
              : 'Preston Guest Scout Android/Googlebook',
        );
        final createdId = await _uploadCloudFileToDrive(
          accessToken: _accessToken,
          existingFileId: null,
          snapshot: initialLocal,
        );
        if (createdId.isNotEmpty) {
          _driveFileId = createdId;
        }
        _lastSavedAt = DateTime.now();
      }

      await LocalScoutEngine.saveLocalAuthConfig(driveSyncFileId: _driveFileId);
      _notifyCloudMerged();
      return true;
    } on _DriveUnauthorizedException {
      if (allowTokenRetry) {
        final refreshed = kIsWeb
            ? await _ensureValidWebAccessToken(forceRefresh: true)
            : await _restoreOrRefreshNativeSession(
                invalidateToken: _accessToken,
              );
        if (refreshed && _accessToken.isNotEmpty) {
          _isSyncing = false;
          return _syncDirectWithDriveRestApi(
            pushAfterMerge: pushAfterMerge,
            allowTokenRetry: false,
          );
        }
      }
      if (!_keepSignedInPermanently) {
        await markSessionExpired();
      } else {
        _accessToken = '';
        _expiresAtMs = 0;
        ApiService.setAuthBearerToken('');
      }
      return false;
    } catch (e) {
      _lastError = e.toString();
      return false;
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>?> _findCloudFileInDrive(String token) async {
    final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
      'q': "name = '$driveSyncFileName' and trashed = false",
      'spaces': 'drive',
      'fields': 'files(id,name,modifiedTime)',
      'orderBy': 'modifiedTime desc',
      'pageSize': '5',
    });
    final res = await http
        .get(uri, headers: {'Authorization': 'Bearer $token'})
        .timeout(const Duration(seconds: 15));
    if (res.statusCode == 401) throw const _DriveUnauthorizedException();
    if (res.statusCode != 200) {
      throw Exception('Google Drive query HTTP ${res.statusCode}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final files = data['files'] as List<dynamic>? ?? [];
    if (files.isEmpty) return null;
    return Map<String, dynamic>.from(files.first as Map);
  }

  Future<Map<String, dynamic>?> _downloadCloudFileFromDrive(
    String token,
    String fileId,
  ) async {
    final uri = Uri.https(
      'www.googleapis.com',
      '/drive/v3/files/$fileId',
      {'alt': 'media'},
    );
    final res = await http
        .get(uri, headers: {'Authorization': 'Bearer $token'})
        .timeout(const Duration(seconds: 20));
    if (res.statusCode == 401) throw const _DriveUnauthorizedException();
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200) {
      throw Exception('Google Drive download HTTP ${res.statusCode}');
    }
    if (res.body.trim().isEmpty) return null;
    return Map<String, dynamic>.from(jsonDecode(res.body) as Map);
  }

  Future<String> _uploadCloudFileToDrive({
    required String accessToken,
    required String? existingFileId,
    required Map<String, dynamic> snapshot,
  }) async {
    final jsonPayload = jsonEncode(snapshot);

    if (existingFileId != null && existingFileId.isNotEmpty) {
      final uri = Uri.https(
        'www.googleapis.com',
        '/upload/drive/v3/files/$existingFileId',
        {'uploadType': 'media', 'fields': 'id,name,modifiedTime'},
      );
      final res = await http
          .patch(
            uri,
            headers: {
              'Authorization': 'Bearer $accessToken',
              'Content-Type': 'application/json; charset=utf-8',
            },
            body: jsonPayload,
          )
          .timeout(const Duration(seconds: 25));
      if (res.statusCode == 401) throw const _DriveUnauthorizedException();
      if (res.statusCode == 404) {
        return _uploadCloudFileToDrive(
          accessToken: accessToken,
          existingFileId: null,
          snapshot: snapshot,
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('Google Drive save HTTP ${res.statusCode}');
      }
      final parsed = jsonDecode(res.body) as Map<String, dynamic>;
      return parsed['id']?.toString() ?? existingFileId;
    }

    final boundary = 'preston_drive_${DateTime.now().millisecondsSinceEpoch}';
    final metadata = jsonEncode({
      'name': driveSyncFileName,
      'mimeType': 'application/json',
      'description':
          'Preston Motor Guest Scout multi-device search & vehicle match sync file',
    });
    final multipartBody =
        '--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$metadata\r\n'
        '--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$jsonPayload\r\n'
        '--$boundary--';

    final uri = Uri.https(
      'www.googleapis.com',
      '/upload/drive/v3/files',
      {'uploadType': 'multipart', 'fields': 'id,name,modifiedTime'},
    );
    final res = await http
        .post(
          uri,
          headers: {
            'Authorization': 'Bearer $accessToken',
            'Content-Type': 'multipart/related; boundary=$boundary',
          },
          body: multipartBody,
        )
        .timeout(const Duration(seconds: 25));
    if (res.statusCode == 401) throw const _DriveUnauthorizedException();
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Google Drive create HTTP ${res.statusCode}');
    }
    final parsed = jsonDecode(res.body) as Map<String, dynamic>;
    return parsed['id']?.toString() ?? '';
  }
}

class _DriveUnauthorizedException implements Exception {
  const _DriveUnauthorizedException();
}
