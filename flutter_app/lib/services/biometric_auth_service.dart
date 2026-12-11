import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'google_web_auth.dart';
import 'local_engine.dart';

class BiometricAuthOutcome {
  final bool authenticated;
  final bool canceled;
  final String status;
  final String? error;

  const BiometricAuthOutcome({
    required this.authenticated,
    this.canceled = false,
    this.status = '',
    this.error,
  });
}

/// Manages Biometric Authentication (Fingerprint & Face Authentication)
/// across Android / Googlebook (`android.hardware.biometrics.BiometricPrompt`)
/// and Web (`WebAuthn` platform authenticator / Touch ID / Face ID / Windows Hello).
class BiometricAuthService extends ChangeNotifier {
  BiometricAuthService._();
  static final BiometricAuthService instance = BiometricAuthService._();

  static const MethodChannel _biometricChannel =
      MethodChannel('com.prestonmotor.scout/biometric_auth');

  bool _initialized = false;
  bool _isAuthenticating = false;

  bool _hardwareAvailable = false;
  bool _deviceEnrolled = false;
  bool _hasFingerprint = false;
  bool _hasFace = false;
  String _statusCode = 'unknown';

  bool _enabled = false;
  bool _requireOnAppOpen = false;
  bool _isAppLocked = false;
  String _enrolledEmail = '';
  String _enrolledDisplayName = '';
  String _enrolledPhotoUrl = '';
  String _storedRefreshToken = '';
  String _storedAuthMethod = '';
  String? _lastError;

  Map<String, dynamic>? _mockStatusOverride;
  Future<BiometricAuthOutcome> Function({
    required String title,
    required String subtitle,
  })? _mockAuthHandler;

  bool get isAuthenticating => _isAuthenticating;
  bool get isHardwareAvailable => _hardwareAvailable;
  bool get isDeviceEnrolled => _deviceEnrolled;
  bool get canAuthenticateNow => _hardwareAvailable && _deviceEnrolled;
  bool get needsDeviceEnrollment => _hardwareAvailable && !_deviceEnrolled;
  bool get hasFingerprint => _hasFingerprint;
  bool get hasFace => _hasFace;
  String get statusCode => _statusCode;

  bool get isBiometricLoginEnabled => _enabled;
  bool get requireBiometricOnAppOpen => _requireOnAppOpen;
  bool get isAppLocked => _isAppLocked;
  String get enrolledEmail => _enrolledEmail;
  String get enrolledDisplayName => _enrolledDisplayName;
  String get enrolledPhotoUrl => _enrolledPhotoUrl;
  String get storedRefreshToken => _storedRefreshToken;
  String get storedAuthMethod => _storedAuthMethod;
  String? get lastError => _lastError;

  String get enrolledAccountLabel => _enrolledEmail.trim().isNotEmpty
      ? _enrolledEmail.trim()
      : _enrolledDisplayName.trim();

  String get biometricTypeLabel {
    if (_hasFingerprint && _hasFace) return 'Fingerprint or Face';
    if (_hasFace && !_hasFingerprint) return 'Face Authentication';
    if (_hasFingerprint && !_hasFace) return 'Fingerprint';
    return 'Fingerprint or Face';
  }

  void resetState() {
    _initialized = false;
    _isAuthenticating = false;
    _hardwareAvailable = false;
    _deviceEnrolled = false;
    _hasFingerprint = false;
    _hasFace = false;
    _statusCode = 'unknown';
    _enabled = false;
    _requireOnAppOpen = false;
    _isAppLocked = false;
    _enrolledEmail = '';
    _enrolledDisplayName = '';
    _enrolledPhotoUrl = '';
    _storedRefreshToken = '';
    _storedAuthMethod = '';
    _lastError = null;
    _mockStatusOverride = null;
    _mockAuthHandler = null;
    notifyListeners();
  }

  @visibleForTesting
  void resetForTest() => resetState();

  @visibleForTesting
  void configureMockBiometricsForTest({
    bool available = true,
    bool enrolled = true,
    bool hasFingerprint = true,
    bool hasFace = true,
    String status = 'ready',
    Future<BiometricAuthOutcome> Function({
      required String title,
      required String subtitle,
    })? authHandler,
  }) {
    _mockStatusOverride = <String, dynamic>{
      'available': available,
      'enrolled': enrolled,
      'hasFingerprint': hasFingerprint,
      'hasFace': hasFace,
      'status': status,
    };
    _mockAuthHandler = authHandler;
    _hardwareAvailable = available;
    _deviceEnrolled = enrolled;
    _hasFingerprint = hasFingerprint;
    _hasFace = hasFace;
    _statusCode = status;
    notifyListeners();
  }

  Future<void> initialize() async {
    if (_initialized) {
      await refreshDeviceSupport();
      return;
    }
    _initialized = true;

    try {
      final localCfg = await LocalScoutEngine.getLocalAuthConfig();
      final bioMap = localCfg['biometricAuth'];
      if (bioMap is Map && bioMap.isNotEmpty) {
        _enabled = bioMap['enabled'] == true;
        _requireOnAppOpen = bioMap['requireOnAppOpen'] == true;
        _enrolledEmail = bioMap['email']?.toString() ?? '';
        _enrolledDisplayName = bioMap['displayName']?.toString() ?? '';
        _enrolledPhotoUrl = bioMap['photoUrl']?.toString() ?? '';
        _storedRefreshToken = bioMap['refreshToken']?.toString() ?? '';
        _storedAuthMethod = bioMap['authMethod']?.toString() ?? '';
      }
    } catch (_) {}

    await refreshDeviceSupport();

    if (_enabled && _requireOnAppOpen && canAuthenticateNow) {
      _isAppLocked = true;
    }
    notifyListeners();
  }

  Future<void> refreshDeviceSupport() async {
    if (_mockStatusOverride != null) {
      final m = _mockStatusOverride!;
      _hardwareAvailable = m['available'] == true;
      _deviceEnrolled = m['enrolled'] == true;
      _hasFingerprint = m['hasFingerprint'] == true;
      _hasFace = m['hasFace'] == true;
      _statusCode = m['status']?.toString() ?? 'ready';
      notifyListeners();
      return;
    }

    if (kIsWeb) {
      final webStatus = await getWebBiometricStatus();
      _hardwareAvailable = webStatus['available'] == true;
      _deviceEnrolled = webStatus['enrolled'] == true ||
          webStatus['platformAvailable'] == true ||
          _hardwareAvailable;
      _hasFingerprint = _hardwareAvailable;
      _hasFace = _hardwareAvailable;
      _statusCode = _hardwareAvailable ? 'ready' : 'no_hardware';
      final webEmail = webStatus['enrolledEmail']?.toString() ?? '';
      final webName = webStatus['enrolledDisplayName']?.toString() ?? '';
      if (webStatus['hasCredential'] == true && !_enabled) {
        _enabled = true;
        if (_enrolledEmail.isEmpty && webEmail.isNotEmpty) {
          _enrolledEmail = webEmail;
        }
        if (_enrolledDisplayName.isEmpty && webName.isNotEmpty) {
          _enrolledDisplayName = webName;
        }
      }
      notifyListeners();
      return;
    }

    try {
      final res = await _biometricChannel
          .invokeMapMethod<String, dynamic>('getBiometricStatus');
      if (res != null) {
        _hardwareAvailable = res['available'] == true;
        _deviceEnrolled = res['enrolled'] == true;
        _hasFingerprint = res['hasFingerprint'] == true;
        _hasFace = res['hasFace'] == true;
        _statusCode = res['status']?.toString() ?? 'unknown';
      }
    } catch (_) {
      // Unmocked desktop/test environment without biometric channel
    }
    notifyListeners();
  }

  Future<bool> openDeviceBiometricSettings() async {
    if (kIsWeb) return false;
    try {
      final opened = await _biometricChannel
          .invokeMethod<bool>('openBiometricEnrollSettings');
      return opened == true;
    } catch (_) {
      return false;
    }
  }

  Future<BiometricAuthOutcome> authenticate({
    String title = 'Biometric Sign-In',
    String subtitle = 'Verify your fingerprint or face to sign in',
    String description = '',
    String negativeButtonText = 'Cancel',
    bool enrollOnWeb = false,
    String emailHint = '',
    String displayNameHint = '',
  }) async {
    await refreshDeviceSupport();
    if (_isAuthenticating) {
      return const BiometricAuthOutcome(
        authenticated: false,
        canceled: true,
        status: 'busy',
      );
    }

    _isAuthenticating = true;
    _lastError = null;
    notifyListeners();

    try {
      if (_mockAuthHandler != null) {
        final mockRes = await _mockAuthHandler!(
          title: title,
          subtitle: subtitle,
        );
        if (!mockRes.authenticated && mockRes.error != null) {
          _lastError = mockRes.error;
        }
        return mockRes;
      }

      if (kIsWeb) {
        final webRes = enrollOnWeb
            ? await enrollWebBiometric(
                email: emailHint,
                displayName: displayNameHint,
              )
            : await authenticateWebBiometric(
                emailHint: emailHint,
                displayNameHint: displayNameHint,
              );
        final ok = webRes['authenticated'] == true;
        final err = webRes['error']?.toString();
        if (!ok && err != null && err.isNotEmpty) {
          _lastError = err;
        }
        return BiometricAuthOutcome(
          authenticated: ok,
          canceled: webRes['canceled'] == true,
          status: ok ? 'authenticated' : 'failed',
          error: err,
        );
      }

      final res = await _biometricChannel
          .invokeMapMethod<String, dynamic>('authenticateBiometric', {
        'title': title,
        'subtitle': subtitle,
        'description': description,
        'negativeButtonText': negativeButtonText,
      });

      if (res == null) {
        const msg =
            'Fingerprint or Face authentication is not available on this device.';
        _lastError = msg;
        return const BiometricAuthOutcome(
          authenticated: false,
          status: 'unavailable',
          error: msg,
        );
      }

      final ok = res['authenticated'] == true;
      final canceled = res['canceled'] == true;
      final status = res['status']?.toString() ?? '';
      final err = res['error']?.toString();
      if (!ok && !canceled && err != null && err.isNotEmpty) {
        _lastError = err;
      }
      return BiometricAuthOutcome(
        authenticated: ok,
        canceled: canceled,
        status: status,
        error: err,
      );
    } on PlatformException catch (pe) {
      _lastError = pe.message ?? 'Biometric authentication failed.';
      return BiometricAuthOutcome(
        authenticated: false,
        status: pe.code,
        error: _lastError,
      );
    } catch (e) {
      _lastError = e.toString();
      return BiometricAuthOutcome(
        authenticated: false,
        status: 'exception',
        error: _lastError,
      );
    } finally {
      _isAuthenticating = false;
      notifyListeners();
    }
  }

  Future<bool> enableBiometricLoginForAccount({
    required String email,
    required String displayName,
    String photoUrl = '',
    String refreshToken = '',
    String authMethod = '',
    bool skipPromptIfAlreadyVerified = false,
  }) async {
    await initialize();
    if (!skipPromptIfAlreadyVerified) {
      if (!kIsWeb && needsDeviceEnrollment) {
        await openDeviceBiometricSettings();
        _lastError =
            'No fingerprint or face is enrolled on this device yet. Add one in Device Settings, then enable Biometric Login.';
        notifyListeners();
        return false;
      }
      final outcome = await authenticate(
        title: 'Enable Biometric Login',
        subtitle: email.trim().isNotEmpty
            ? 'Verify fingerprint or face for ${email.trim()}'
            : 'Verify fingerprint or face for quick sign-in',
        enrollOnWeb: true,
        emailHint: email,
        displayNameHint: displayName,
      );
      if (!outcome.authenticated) {
        return false;
      }
    } else if (kIsWeb) {
      updateWebBiometricAccount(email: email, displayName: displayName);
    }

    _enabled = true;
    if (email.trim().isNotEmpty) _enrolledEmail = email.trim();
    if (displayName.trim().isNotEmpty) {
      _enrolledDisplayName = displayName.trim();
    }
    if (photoUrl.trim().isNotEmpty) _enrolledPhotoUrl = photoUrl.trim();
    if (refreshToken.trim().isNotEmpty) {
      _storedRefreshToken = refreshToken.trim();
    }
    if (authMethod.trim().isNotEmpty) _storedAuthMethod = authMethod.trim();
    _lastError = null;

    await _persistBiometricConfig();
    notifyListeners();
    return true;
  }

  Future<void> syncAccountMetadataIfEnabled({
    required String email,
    required String displayName,
    String photoUrl = '',
    String refreshToken = '',
    String authMethod = '',
  }) async {
    if (!_enabled) return;
    if (email.trim().isNotEmpty) _enrolledEmail = email.trim();
    if (displayName.trim().isNotEmpty) {
      _enrolledDisplayName = displayName.trim();
    }
    if (photoUrl.trim().isNotEmpty) _enrolledPhotoUrl = photoUrl.trim();
    if (refreshToken.trim().isNotEmpty) {
      _storedRefreshToken = refreshToken.trim();
    }
    if (authMethod.trim().isNotEmpty) _storedAuthMethod = authMethod.trim();
    if (kIsWeb) {
      updateWebBiometricAccount(
        email: _enrolledEmail,
        displayName: _enrolledDisplayName,
      );
    }
    await _persistBiometricConfig();
    notifyListeners();
  }

  Future<void> disableBiometricLogin() async {
    _enabled = false;
    _requireOnAppOpen = false;
    _isAppLocked = false;
    _enrolledEmail = '';
    _enrolledDisplayName = '';
    _enrolledPhotoUrl = '';
    _storedRefreshToken = '';
    _storedAuthMethod = '';
    _lastError = null;
    if (kIsWeb) {
      clearWebBiometric();
    }
    await LocalScoutEngine.saveLocalAuthConfig(
      biometricAuth: <String, dynamic>{},
    );
    notifyListeners();
  }

  Future<bool> setRequireBiometricOnAppOpen(bool value) async {
    await initialize();
    if (value) {
      if (!_enabled) return false;
      final outcome = await authenticate(
        title: 'Enable Biometric App Lock',
        subtitle:
            'Verify fingerprint or face to require biometric unlock on app open',
      );
      if (!outcome.authenticated) return false;
    }
    _requireOnAppOpen = value;
    _isAppLocked = false;
    await _persistBiometricConfig();
    notifyListeners();
    return true;
  }

  Future<bool> unlockAppWithBiometrics() async {
    final outcome = await authenticate(
      title: 'Unlock Preston Guest Scout',
      subtitle: 'Verify your fingerprint or face to continue',
    );
    if (outcome.authenticated) {
      _isAppLocked = false;
      _lastError = null;
      notifyListeners();
      return true;
    }
    return false;
  }

  void clearAppLockAfterAlternateLogin() {
    if (_isAppLocked) {
      _isAppLocked = false;
      notifyListeners();
    }
  }

  Future<void> _persistBiometricConfig() async {
    await LocalScoutEngine.saveLocalAuthConfig(
      biometricAuth: <String, dynamic>{
        'enabled': _enabled,
        'requireOnAppOpen': _requireOnAppOpen,
        'email': _enrolledEmail,
        'displayName': _enrolledDisplayName,
        'photoUrl': _enrolledPhotoUrl,
        'refreshToken': _storedRefreshToken,
        'authMethod': _storedAuthMethod,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      },
    );
  }
}
