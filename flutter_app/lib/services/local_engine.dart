import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../models/models.dart';
import 'autocheck_service.dart';
import 'calendar_service.dart';
import 'document_equivalent_service.dart';
import 'document_picker_service.dart';
import 'match_notification_service.dart';
import 'natural_language_parser.dart';
import 'nhtsa_recall_service.dart';
import 'payment_calculator_service.dart';
import 'read_only_share_service.dart';
import 'third_party_dealer_service.dart';
import 'web_local_store.dart';
import 'widget_sync_service.dart';
import 'window_sticker_service.dart';

/// Self-contained on-device & public-web engine for the Android/Googlebook APK and Web App.
/// Persists unlimited guests & matches locally, queries ALL pages of live prestonmotor.com
/// inventory, invokes the Google Gemini API directly, and enforces twice-daily (7:30 AM & 2:00 PM) scans.
class LocalScoutEngine {
  static const MethodChannel _channel =
      MethodChannel('com.prestonmotor.scout/launcher_widget');
  static const String _prestonHost = 'www.prestonmotor.com';
  static const String _prestonBase = 'https://www.prestonmotor.com';
  static const String _webStoreKey = 'preston_scout_web_store_v1';
  static const String _publicWebFeedBase =
      'https://sending2obi-888.github.io/preston-guest-scout/data';

  static bool _initialized = false;
  static Future<void>? _initFuture;
  static bool _isRunningBatch = false;
  static Timer? _scheduleTimer;

  /// Invoked automatically whenever local guests, matches, or settings mutate
  /// so GoogleDriveSyncService saves the latest search state to Google Drive.
  static void Function()? onDataMutatedForCloudSave;

  static const int maxBackups = 5;

  static List<Map<String, dynamic>> _guests = [];
  static List<Map<String, dynamic>> _matches = [];
  static List<Map<String, dynamic>> _notifications = [];
  static List<Map<String, dynamic>> _calendarEvents = [];
  static List<Map<String, dynamic>> _backups = [];
  static List<Map<String, dynamic>> _recallChecks = [];
  static List<Map<String, dynamic>> _recentWindowStickers = [];
  static List<Map<String, dynamic>> _recentAutoCheckReports = [];
  static Map<String, String> _recallStatusOverrides = {};
  static Map<String, Map<String, dynamic>> _recallResultsByVin = {};
  static Map<String, String> _deletedGuestIds = {};
  static Map<String, String> _delistedWebsiteVins = {};
  static final Map<String, ({List<String> labels, DateTime cachedAt})>
      _lincolnVdpCache = {};
  static DateTime? _lastGlobalWebsiteReconcileAt;
  static Future<Map<String, Map<String, dynamic>>?> Function(
    List<String> vins,
  )? _mockWebsiteVinsVerifier;
  static Future<InventoryLookupResult> Function({
    String query,
    String naturalLanguageQuery,
    String? dealerWebsiteUrl,
  })? _mockInventoryLookupHandler;
  static List<Map<String, dynamic>>? _mockPrestonCatalogForTest;
  static Map<String, dynamic> _settings = {
    'geminiApiKey': '',
    'geminiModel': 'gemini-2.5-flash',
    'timezone': 'America/New_York',
    'googleOAuthClientId': '',
    'googleOAuthClientSecret': '',
    'driveSyncFileId': '',
    'calendarPermissionGranted': false,
    'keepCalendarPermissionPermanently': false,
    'calendarPromptDismissed': false,
    'completedSlots': <String>[],
  };

  @visibleForTesting
  static void setMockWebsiteVinsVerifierForTest(
    Future<Map<String, Map<String, dynamic>>?> Function(List<String> vins)?
        handler,
  ) {
    _mockWebsiteVinsVerifier = handler;
  }

  @visibleForTesting
  static void setMockInventoryLookupHandlerForTest(
    Future<InventoryLookupResult> Function({
      String query,
      String naturalLanguageQuery,
      String? dealerWebsiteUrl,
    })? handler,
  ) {
    _mockInventoryLookupHandler = handler;
  }

  @visibleForTesting
  static void setMockPrestonCatalogForTest(
    List<Map<String, dynamic>>? catalog,
  ) {
    _mockPrestonCatalogForTest = catalog;
  }

  static void _capDelistedWebsiteVinsSync() {
    if (_delistedWebsiteVins.length <= 2000) return;
    final sorted = _delistedWebsiteVins.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    _delistedWebsiteVins = Map<String, String>.fromEntries(sorted.take(2000));
  }

  static Future<void> ensureInitialized() {
    if (_initialized) return Future<void>.value();
    return _initFuture ??= _doEnsureInitialized();
  }

  static Future<void> _doEnsureInitialized() async {
    try {
      final raw = kIsWeb
          ? readBrowserLocalStore(_webStoreKey)
          : await _channel.invokeMethod<String>('readLocalStore');
      _initialized = true;
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final hadSchedKey = (decoded['guests'] as List<dynamic>? ?? []).any(
          (g) => g is Map && g.containsKey('scheduledCallVins'),
        );
        _guests = (decoded['guests'] as List<dynamic>? ?? [])
            .map((e) => _normalizeGuestMap(Map<String, dynamic>.from(e as Map)))
            .toList();
        _matches = (decoded['matches'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        if (!hadSchedKey && _matches.isNotEmpty) {
          for (var i = 0; i < _guests.length; i++) {
            final gid = _guests[i]['id']?.toString() ?? '';
            final vins = _matches
                .where((m) => m['guestId']?.toString() == gid)
                .map((m) => m['vin']?.toString() ?? '')
                .where((v) => v.isNotEmpty)
                .toSet()
                .toList();
            if (vins.isNotEmpty) {
              _guests[i] = <String, dynamic>{
                ..._guests[i],
                'scheduledCallVins': vins,
              };
            }
          }
        }
        _notifications = (decoded['notifications'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _calendarEvents = (decoded['calendarEvents'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _backups = (decoded['backups'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .take(maxBackups)
            .toList();
        _recallChecks = (decoded['recallChecks'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .take(15)
            .toList();
        _recentWindowStickers =
            (decoded['recentWindowStickers'] as List<dynamic>? ?? [])
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .take(15)
                .toList();
        _recentAutoCheckReports =
            (decoded['recentAutoCheckReports'] as List<dynamic>? ?? [])
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .take(15)
                .toList();
        if (decoded['recallStatusOverrides'] is Map) {
          _recallStatusOverrides =
              (decoded['recallStatusOverrides'] as Map).map(
            (k, v) => MapEntry(k.toString(), v.toString()),
          );
        }
        if (decoded['recallResultsByVin'] is Map) {
          final rawMap = decoded['recallResultsByVin'] as Map;
          _recallResultsByVin = <String, Map<String, dynamic>>{};
          for (final entry in rawMap.entries) {
            if (entry.value is Map) {
              _recallResultsByVin[entry.key.toString()] =
                  Map<String, dynamic>.from(entry.value as Map);
            }
          }
        }
        if (decoded['deletedGuestIds'] is Map) {
          _deletedGuestIds = (decoded['deletedGuestIds'] as Map).map(
            (k, v) => MapEntry(k.toString(), v.toString()),
          );
        }
        if (decoded['delistedWebsiteVins'] is Map) {
          _delistedWebsiteVins = (decoded['delistedWebsiteVins'] as Map).map(
            (k, v) => MapEntry(k.toString().trim().toUpperCase(), v.toString()),
          );
          _capDelistedWebsiteVinsSync();
        }
        if (decoded['settings'] is Map) {
          _settings = {
            ..._settings,
            ...Map<String, dynamic>.from(decoded['settings'] as Map),
          };
        }
        if (_guests.isNotEmpty && _backups.isEmpty) {
          _recordBackupSnapshotSync(
            label: 'Initial Data Backup',
            force: true,
          );
        }
        MatchNotificationService.instance.hydratePersistedNotifications(
          _notifications.map(MatchAlertNotification.fromJson).toList(),
        );
        final rawAuthSession = _settings['googleAuthSession'];
        final hasPermanentGoogleLogin = rawAuthSession is Map &&
            (rawAuthSession['signedIn'] == true ||
                rawAuthSession['keepSignedInPermanently'] == true);
        final calPerm = _settings['calendarPermissionGranted'] == true ||
            _settings['keepCalendarPermissionPermanently'] == true ||
            hasPermanentGoogleLogin;
        if (calPerm) {
          _settings['calendarPermissionGranted'] = true;
          _settings['keepCalendarPermissionPermanently'] = true;
          _settings['calendarPromptDismissed'] = true;
        }
        CalendarService.instance.hydratePersistedState(
          events: _calendarEvents.map(CalendarCallEvent.fromJson).toList(),
          permissionGranted: calPerm,
          promptDismissed:
              _settings['calendarPromptDismissed'] == true || calPerm,
          keepActivePermanently: calPerm,
        );
        PaymentCalculatorService.hydrateCustomStateTaxRates(
          _settings['stateTaxRateOverrides'],
        );
      } else {
        await _seedInitialGuests();
      }
    } catch (_) {
      _initialized = true;
      if (_guests.isEmpty) {
        await _seedInitialGuests();
      }
    }

    _startOnDeviceScheduler();
    await _syncWidget();
    unawaited(_repairZeroScannedGuestsIfNeeded());
  }

  static int _dealerId = 19398;
  static int _newPageId = 1446609;
  static int _usedPageId = 1446611;
  static DateTime? _configFetchedAt;

  static double? _asDouble(Object? raw) {
    if (raw == null) return null;
    if (raw is num) return raw.toDouble();
    final cleaned = raw.toString().replaceAll(RegExp(r'[^0-9.\-]'), '').trim();
    if (cleaned.isEmpty) return null;
    return double.tryParse(cleaned);
  }

  static int? _asInt(Object? raw) {
    if (raw == null) return null;
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    final cleaned = raw.toString().replaceAll(RegExp(r'[^0-9\-]'), '').trim();
    if (cleaned.isEmpty) return null;
    return int.tryParse(cleaned) ?? _asDouble(raw)?.round();
  }

  static bool _isRepairingZeroScannedGuests = false;

  /// Automatically re-runs initial search for any active guest whose previous scan
  /// recorded "Scanned 0 live prestonmotor.com vehicles" due to string-typed Length fields.
  static Future<void> _repairZeroScannedGuestsIfNeeded() async {
    if (_isRunningBatch || _isRepairingZeroScannedGuests) return;
    final affectedIds = _guests
        .where((g) {
          if (g['active'] == false) return false;
          final summary = g['lastSearchSummary']?.toString() ?? '';
          if (summary.startsWith('Scanned 0 live prestonmotor.com vehicles')) {
            return true;
          }
          if (kIsWeb &&
              _matches.isEmpty &&
              (g['lastSearchedAt'] == null ||
                  g['lastSearchedAt'].toString().trim().isEmpty)) {
            return true;
          }
          return false;
        })
        .map((g) => g['id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toList();
    if (affectedIds.isEmpty) return;

    _isRepairingZeroScannedGuests = true;
    try {
      for (final gid in affectedIds) {
        if (!_initialized) return;
        try {
          await runSearchForSingleGuest(
            gid,
            slotLabel: 'Inventory Sync Repair',
            isInitialSearch: true,
          );
        } catch (_) {}
      }
    } finally {
      _isRepairingZeroScannedGuests = false;
    }
  }

  /// Reloads the persisted on-device store when the Android app resumes from background
  /// so matches and notifications discovered by NativeBackgroundMatchScanner appear immediately.
  static Future<void> reloadFromDiskOnResume() async {
    if (kIsWeb || !_initialized || _isRunningBatch) return;
    try {
      final raw = await _channel.invokeMethod<String>('readLocalStore');
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      _guests = (decoded['guests'] as List<dynamic>? ?? [])
          .map((e) => _normalizeGuestMap(Map<String, dynamic>.from(e as Map)))
          .toList();
      _matches = (decoded['matches'] as List<dynamic>? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      _notifications = (decoded['notifications'] as List<dynamic>? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      _calendarEvents = (decoded['calendarEvents'] as List<dynamic>? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (decoded['backups'] is List) {
        _backups = (decoded['backups'] as List<dynamic>)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .take(maxBackups)
            .toList();
      }
      if (decoded['recallChecks'] is List) {
        _recallChecks = (decoded['recallChecks'] as List<dynamic>)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .take(15)
            .toList();
      }
      if (decoded['recallStatusOverrides'] is Map) {
        _recallStatusOverrides =
            (decoded['recallStatusOverrides'] as Map).map(
          (k, v) => MapEntry(k.toString(), v.toString()),
        );
      }
      if (decoded['recallResultsByVin'] is Map) {
        final rawMap = decoded['recallResultsByVin'] as Map;
        _recallResultsByVin = <String, Map<String, dynamic>>{};
        for (final entry in rawMap.entries) {
          if (entry.value is Map) {
            _recallResultsByVin[entry.key.toString()] =
                Map<String, dynamic>.from(entry.value as Map);
          }
        }
      }
      if (decoded['delistedWebsiteVins'] is Map) {
        _delistedWebsiteVins = (decoded['delistedWebsiteVins'] as Map).map(
          (k, v) => MapEntry(k.toString().trim().toUpperCase(), v.toString()),
        );
        _capDelistedWebsiteVinsSync();
      }
      if (decoded['settings'] is Map) {
        final diskSettings = Map<String, dynamic>.from(decoded['settings'] as Map);
        final stickyGranted = _settings['calendarPermissionGranted'] == true ||
            _settings['keepCalendarPermissionPermanently'] == true ||
            diskSettings['calendarPermissionGranted'] == true ||
            diskSettings['keepCalendarPermissionPermanently'] == true;
        final stickyDismissed = _settings['calendarPromptDismissed'] == true ||
            diskSettings['calendarPromptDismissed'] == true ||
            stickyGranted;
        _settings = <String, dynamic>{
          ..._settings,
          ...diskSettings,
          'calendarPermissionGranted': stickyGranted,
          'keepCalendarPermissionPermanently': stickyGranted,
          'calendarPromptDismissed': stickyDismissed,
        };
      }
      MatchNotificationService.instance.hydratePersistedNotifications(
        _notifications.map(MatchAlertNotification.fromJson).toList(),
      );
      CalendarService.instance.hydratePersistedState(
        events: _calendarEvents.map(CalendarCallEvent.fromJson).toList(),
        permissionGranted: _settings['calendarPermissionGranted'] == true ||
            _settings['keepCalendarPermissionPermanently'] == true,
        promptDismissed: _settings['calendarPromptDismissed'] == true,
        keepActivePermanently:
            _settings['keepCalendarPermissionPermanently'] == true ||
                _settings['calendarPermissionGranted'] == true,
      );
      PaymentCalculatorService.hydrateCustomStateTaxRates(
        _settings['stateTaxRateOverrides'],
      );
    } catch (_) {}
  }

  /// Normalizes structured vehicle criteria AND extracts structured specs (Make, Model like
  /// "F150" -> "F-150", Trim like "XLT", Bed Length like "6.5ft bed", Cab Style, Engine,
  /// Year Range, Max Price, Max Mileage, Condition, Drivetrain, Color) from natural language.
  static Map<String, dynamic> _normalizeTargetMap(
    Map<String, dynamic> raw, {
    required String fallbackId,
    required String fallbackCreatedAt,
  }) {
    final parsed = NaturalLanguageVehicleParser.parseCriteriaMap(raw);
    final rawId = (raw['id']?.toString() ?? '').trim();
    final rawCreated = (raw['createdAt']?.toString() ?? '').trim();
    final rawCriteriaUpd = (raw['criteriaUpdatedAt']?.toString() ?? '').trim();
    final rawLastSearched = (raw['lastSearchedAt']?.toString() ?? '').trim();
    final cleanSpecific = InventoryQueryHelper.cleanOptionalVinOrStock(
      raw['specificVinOrStock']?.toString() ?? '',
    );

    return <String, dynamic>{
      'id': rawId.isNotEmpty ? rawId : fallbackId,
      'condition': parsed['condition'],
      'vehicleType': parsed['vehicleType'],
      'minYear': parsed['minYear'],
      'maxYear': parsed['maxYear'],
      'make': parsed['make'],
      'model': parsed['model'],
      'trim': parsed['trim'],
      'doors': parsed['doors'],
      'bedLength': parsed['bedLength'],
      'cabStyle': parsed['cabStyle'],
      'engineSpec': parsed['engineSpec'],
      'minPrice': parsed['minPrice'],
      'maxPrice': parsed['maxPrice'],
      'maxMileage': parsed['maxMileage'],
      'drivetrain': parsed['drivetrain'],
      'transmission': parsed['transmission'],
      'exteriorColor': parsed['exteriorColor'],
      'features': parsed['features'],
      'notes': parsed['notes'],
      if (cleanSpecific.isNotEmpty) 'specificVinOrStock': cleanSpecific,
      'createdAt': rawCreated.isNotEmpty ? rawCreated : fallbackCreatedAt,
      if (rawCriteriaUpd.isNotEmpty) 'criteriaUpdatedAt': rawCriteriaUpd,
      if (rawLastSearched.isNotEmpty) 'lastSearchedAt': rawLastSearched,
    };
  }

  static Map<String, dynamic> _normalizeGuestMap(Map<String, dynamic> raw) {
    final gid = (raw['id']?.toString() ?? '').trim();
    final createdAt = (raw['createdAt']?.toString() ??
            DateTime.now().toUtc().toIso8601String())
        .trim();
    final criteriaUpdatedAt =
        (raw['criteriaUpdatedAt']?.toString() ?? '').trim();
    final lastFullScanAt = (raw['lastFullScanAt']?.toString() ?? '').trim();

    final normalizedTargets = <Map<String, dynamic>>[];
    final rawTargets = raw['vehicleTargets'];
    if (rawTargets is List && rawTargets.isNotEmpty) {
      for (var i = 0; i < rawTargets.length; i++) {
        final item = rawTargets[i];
        if (item is Map) {
          normalizedTargets.add(
            _normalizeTargetMap(
              Map<String, dynamic>.from(item),
              fallbackId: '${gid.isNotEmpty ? gid : 'guest'}-vt-${i + 1}',
              fallbackCreatedAt: createdAt,
            ),
          );
        }
      }
    }

    if (normalizedTargets.isEmpty) {
      normalizedTargets.add(
        _normalizeTargetMap(
          <String, dynamic>{
            ...raw,
            if (lastFullScanAt.isNotEmpty &&
                (raw['lastSearchedAt']?.toString() ?? '').trim().isEmpty)
              'lastSearchedAt': lastFullScanAt,
          },
          fallbackId: '${gid.isNotEmpty ? gid : 'guest'}-primary',
          fallbackCreatedAt: createdAt,
        ),
      );
    }

    final deletedNoteSet = <String>{
      ...((raw['deletedNoteIds'] as List<dynamic>?)
              ?.map((e) => e.toString()) ??
          const <String>[]),
    };

    final normalizedNotes = <Map<String, dynamic>>[];
    final rawClientNotes = raw['clientNotes'];
    if (rawClientNotes is List) {
      final seenIds = <String>{};
      for (var i = 0; i < rawClientNotes.length; i++) {
        final item = rawClientNotes[i];
        if (item is Map) {
          final text = (item['text']?.toString() ?? '').trim();
          if (text.isEmpty) continue;
          final noteId = (item['id']?.toString() ?? '').isNotEmpty
              ? item['id'].toString()
              : '${gid.isNotEmpty ? gid : 'guest'}-note-${i + 1}';
          if (deletedNoteSet.contains(noteId) || !seenIds.add(noteId)) continue;
          final noteCreated = (item['createdAt']?.toString() ?? '').isNotEmpty
              ? item['createdAt'].toString()
              : createdAt;
          normalizedNotes.add(<String, dynamic>{
            'id': noteId,
            'text': text,
            'createdAt': noteCreated,
          });
        }
      }
    }
    normalizedNotes.sort(
      (a, b) => (b['createdAt'] ?? '')
          .toString()
          .compareTo((a['createdAt'] ?? '').toString()),
    );

    final seenVinSet = <String>{
      ...((raw['seenMatchVins'] as List<dynamic>?)
              ?.map((e) => e.toString().trim())
              .where((s) => s.isNotEmpty) ??
          const <String>[]),
    };
    final scheduledCallSet = <String>{
      ...((raw['scheduledCallVins'] as List<dynamic>?)
              ?.map((e) => e.toString().trim())
              .where((s) => s.isNotEmpty) ??
          const <String>[]),
    };
    final lastSearchedRaw = (raw['lastSearchedAt']?.toString() ?? '').trim();
    final initialDone =
        raw['initialSearchCompleted'] == true || lastSearchedRaw.isNotEmpty;

    final primary = normalizedTargets.first;

    return <String, dynamic>{
      ...raw,
      'condition': primary['condition'],
      'vehicleType': primary['vehicleType'],
      'minYear': primary['minYear'],
      'maxYear': primary['maxYear'],
      'make': primary['make'],
      'model': primary['model'],
      'trim': primary['trim'],
      'doors': primary['doors'],
      'bedLength': primary['bedLength'],
      'cabStyle': primary['cabStyle'],
      'engineSpec': primary['engineSpec'],
      'minPrice': primary['minPrice'],
      'maxPrice': primary['maxPrice'],
      'maxMileage': primary['maxMileage'],
      'drivetrain': primary['drivetrain'],
      'transmission': primary['transmission'],
      'exteriorColor': primary['exteriorColor'],
      'features': primary['features'],
      'notes': primary['notes'],
      'specificVinOrStock': primary['specificVinOrStock'] ?? '',
      'vehicleTargets': normalizedTargets,
      'clientNotes': normalizedNotes,
      'deletedNoteIds': deletedNoteSet.toList(),
      'initialSearchCompleted': initialDone,
      'seenMatchVins': seenVinSet.toList(),
      'scheduledCallVins': scheduledCallSet.toList(),
      if (criteriaUpdatedAt.isNotEmpty) 'criteriaUpdatedAt': criteriaUpdatedAt,
      if (lastFullScanAt.isNotEmpty) 'lastFullScanAt': lastFullScanAt,
    };
  }

  static Future<void> _persist() async {
    try {
      final payload = jsonEncode({
        'guests': _guests,
        'matches': _matches,
        'notifications': _notifications,
        'calendarEvents': _calendarEvents,
        'backups': _backups,
        'recallChecks': _recallChecks,
        'recentWindowStickers': _recentWindowStickers,
        'recentAutoCheckReports': _recentAutoCheckReports,
        'recallStatusOverrides': _recallStatusOverrides,
        'recallResultsByVin': _recallResultsByVin,
        'deletedGuestIds': _deletedGuestIds,
        'delistedWebsiteVins': _delistedWebsiteVins,
        'settings': _settings,
      });
      if (kIsWeb) {
        writeBrowserLocalStore(_webStoreKey, payload);
        return;
      }
      await _channel.invokeMethod('writeLocalStore', {'storeJson': payload});
    } catch (_) {}
    await _syncWidget();
  }

  static Future<void> _syncWidget() async {
    final sorted = [..._guests]..sort((a, b) => (b['createdAt'] ?? '')
        .toString()
        .compareTo((a['createdAt'] ?? '').toString()));
    final recentTen = sorted.take(10).map((g) {
      final profile = _hydrateGuest(g);
      return WidgetGuestEntry(
        id: profile.id,
        name: profile.name,
        targetSummary: profile.targetVehicleLabel,
        matchCount: profile.matchCount,
        createdAt: profile.createdAt,
      );
    }).toList();
    await WidgetSyncService.syncRecentTenGuests(recentTen);
  }

  static Future<void> _seedInitialGuests() async {
    final now = DateTime.now().toUtc();
    _guests = [
      {
        'id': 'guest-marcus-vance',
        'name': 'Marcus Vance',
        'phone': '(410) 555-0177',
        'email': 'mvance.fleet@example.com',
        'condition': 'New',
        'minYear': 2026,
        'maxYear': 2027,
        'make': 'Ford',
        'model': 'F-250',
        'trim': 'XL',
        'maxPrice': 60000.0,
        'maxMileage': null,
        'drivetrain': '4WD',
        'exteriorColor': 'White',
        'features': ['4WD', 'Bluetooth', 'Tow Hitch', 'Backup Camera'],
        'notes':
            'SuperCab (X2B) 4WD work truck, 7.3L V8 gas preferred, Oxford White exterior.',
        'active': true,
        'lastSearchedAt': null,
        'lastSearchSummary': '',
        'createdAt':
            now.subtract(const Duration(minutes: 20)).toIso8601String(),
      },
      {
        'id': 'guest-devon-brooks',
        'name': 'Devon Brooks',
        'phone': '(410) 555-0192',
        'email': 'dbrooks@example.com',
        'condition': 'New',
        'minYear': 2025,
        'maxYear': 2027,
        'make': 'Ford',
        'model': 'Bronco Sport',
        'trim': 'Big Bend',
        'maxPrice': 33000.0,
        'maxMileage': null,
        'drivetrain': '4WD',
        'exteriorColor': '',
        'features': [
          '4WD/AWD',
          'Apple CarPlay',
          'Android Auto',
          'Blind Spot Monitor',
          'Lane Keep Assist'
        ],
        'notes':
            'Targeting a New Ford Bronco Sport Big Bend 4x4 with SYNC 4 under \$33,000.',
        'active': true,
        'lastSearchedAt': null,
        'lastSearchSummary': '',
        'createdAt': now.subtract(const Duration(hours: 1)).toIso8601String(),
      },
      {
        'id': 'guest-rhonda-vanvorst',
        'name': 'Rhonda Vanvorst',
        'phone': '(302) 555-0148',
        'email': 'rhonda.v@example.com',
        'condition': 'Pre-Owned',
        'minYear': 2020,
        'maxYear': 2024,
        'make': 'Lincoln',
        'model': 'Nautilus',
        'trim': 'Reserve',
        'maxPrice': 30000.0,
        'maxMileage': 95000,
        'drivetrain': 'AWD',
        'exteriorColor': '',
        'features': [
          'Leather Seats',
          'Navigation System',
          'Apple CarPlay',
          'Blind Spot Monitor',
          'Sunroof/Moonroof'
        ],
        'notes':
            'Looking for a clean Pre-Owned or CPO Lincoln Nautilus Reserve with AWD under \$30,000.',
        'active': true,
        'lastSearchedAt': null,
        'lastSearchSummary': '',
        'createdAt': now.subtract(const Duration(hours: 2)).toIso8601String(),
      },
    ];
    await _persist();
    unawaited(
      runSearchForAllGuests(
        slotLabel: 'Initial Googlebook Sync',
        isInitialSearch: true,
        isSeedSearch: true,
      ),
    );
  }

  static bool _isMorning730SearchSlot(String slotLabel) {
    final lower = slotLabel.toLowerCase();
    return lower.contains('7:30') || lower.contains('07:30');
  }

  static String get lastRecallWatchCheckSlot =>
      (_settings['lastRecallWatchCheckSlot']?.toString() ?? '').trim();

  static List<String> get completedRecallWatchSlots => List<String>.from(
        (_settings['completedRecallWatchSlots'] as List<dynamic>? ?? const [])
            .map((e) => e.toString()),
      );

  static void _startOnDeviceScheduler() {
    _scheduleTimer?.cancel();
    _scheduleTimer = Timer.periodic(const Duration(seconds: 25), (_) async {
      await runScheduledClockTick();
    });
  }

  /// Evaluates scheduled daily slots against [nowOverride] (or current local time):
  /// - Guest Inventory Searches: 7:30 AM (07:30–09:00) and 2:00 PM (14:00–15:30).
  /// - Recall Watch Checks (vehicles on Recall Watch): 8:30 AM (08:30–10:00) and 2:00 PM (14:00–15:30).
  static Future<({bool guestSearchRan, bool recallWatchRan, int recallFixesTriggered})>
      runScheduledClockTick({DateTime? nowOverride}) async {
    await ensureInitialized();
    final now = nowOverride ?? DateTime.now();
    final dateKey =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final mins = now.hour * 60 + now.minute;

    bool guestSearchRan = false;
    bool recallWatchRan = false;
    int recallFixesTriggered = 0;

    final completed = List<String>.from(
      (_settings['completedSlots'] as List<dynamic>? ?? const [])
          .map((e) => e.toString()),
    );

    // 1a. 7:30 AM guest inventory search slot (with wake-up catch-up window through 9:00 AM)
    if (mins >= 7 * 60 + 30 && mins <= 9 * 60) {
      final key = '${dateKey}_07:30';
      if (!completed.contains(key)) {
        completed.add(key);
        _settings['completedSlots'] = completed.length > 30
            ? completed.sublist(completed.length - 30)
            : completed;
        await _persist();
        guestSearchRan = true;
        await runSearchForAllGuests(
          slotLabel: '7:30 AM Daily Search',
          skipRecallWatchInBatch: true,
        );
      }
    }

    // 1b. 2:00 PM guest inventory search slot (with wake-up catch-up window through 3:30 PM)
    if (mins >= 14 * 60 && mins <= 15 * 60 + 30) {
      final key = '${dateKey}_14:00';
      if (!completed.contains(key)) {
        completed.add(key);
        _settings['completedSlots'] = completed.length > 30
            ? completed.sublist(completed.length - 30)
            : completed;
        await _persist();
        guestSearchRan = true;
        await runSearchForAllGuests(
          slotLabel: '2:00 PM Daily Search',
          skipRecallWatchInBatch: true,
        );
      }
    }

    final completedRecallSlots = List<String>.from(
      (_settings['completedRecallWatchSlots'] as List<dynamic>? ?? const [])
          .map((e) => e.toString()),
    );

    // 2a. 8:30 AM Recall Watch check slot (with wake-up catch-up window through 10:00 AM)
    if (mins >= 8 * 60 + 30 && mins <= 10 * 60) {
      final rwKey = '${dateKey}_08:30';
      if (!completedRecallSlots.contains(rwKey)) {
        completedRecallSlots.add(rwKey);
        _settings['completedRecallWatchSlots'] =
            completedRecallSlots.length > 40
                ? completedRecallSlots.sublist(completedRecallSlots.length - 40)
                : completedRecallSlots;
        await _persist();
        recallWatchRan = true;
        recallFixesTriggered += await runScheduledRecallWatchCheck(
          slotLabel: '8:30 AM Recall Watch Check',
          nowOverride: now,
        );
      }
    }

    // 2b. 2:00 PM Recall Watch check slot (with wake-up catch-up window through 3:30 PM)
    if (mins >= 14 * 60 && mins <= 15 * 60 + 30) {
      final rwKey = '${dateKey}_14:00';
      if (!completedRecallSlots.contains(rwKey)) {
        completedRecallSlots.add(rwKey);
        _settings['completedRecallWatchSlots'] =
            completedRecallSlots.length > 40
                ? completedRecallSlots.sublist(completedRecallSlots.length - 40)
                : completedRecallSlots;
        await _persist();
        recallWatchRan = true;
        recallFixesTriggered += await runScheduledRecallWatchCheck(
          slotLabel: '2:00 PM Recall Watch Check',
          nowOverride: now,
        );
      }
    }

    return (
      guestSearchRan: guestSearchRan,
      recallWatchRan: recallWatchRan,
      recallFixesTriggered: recallFixesTriggered,
    );
  }

  /// Executes a scheduled twice-daily (8:30 AM or 2:00 PM) Recall Watch check
  /// across all vehicles currently in `"on recall watch"` status.
  static Future<int> runScheduledRecallWatchCheck({
    String slotLabel = '8:30 AM Recall Watch Check',
    DateTime? nowOverride,
  }) async {
    await ensureInitialized();
    final now = nowOverride ?? DateTime.now();
    final dateKey =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final lowerSlot = slotLabel.toLowerCase();
    final slotCode = (lowerSlot.contains('8:30') || lowerSlot.contains('08:30'))
        ? '08:30'
        : ((lowerSlot.contains('2:00') || lowerSlot.contains('14:00'))
            ? '14:00'
            : '');

    if (slotCode.isNotEmpty) {
      final completedRecallSlots = List<String>.from(
        (_settings['completedRecallWatchSlots'] as List<dynamic>? ?? const [])
            .map((e) => e.toString()),
      );
      final rwKey = '${dateKey}_$slotCode';
      if (!completedRecallSlots.contains(rwKey)) {
        completedRecallSlots.add(rwKey);
        _settings['completedRecallWatchSlots'] =
            completedRecallSlots.length > 40
                ? completedRecallSlots.sublist(completedRecallSlots.length - 40)
                : completedRecallSlots;
      }
    }

    _settings['lastRecallWatchCheckSlot'] = slotLabel;
    _settings['lastRecallWatchCheckedAt'] = now.toUtc().toIso8601String();
    await _persist();

    final fixes = await evaluateActiveRecallWatches(force: true);
    return fixes;
  }

  static Map<String, dynamic> _storedMatchToCandidateMap(
    Map<String, dynamic> m,
  ) {
    final matchedFeatures =
        (m['matchedFeatures'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();
    final allHighlights = (m['allHighlights'] as List<dynamic>? ??
            m['highlights'] as List<dynamic>? ??
            const [])
        .map((e) => e.toString())
        .toList();
    final combinedHighlights = <String>{
      ...allHighlights,
      ...matchedFeatures,
    }.toList();
    final featText = matchedFeatures.join(' ');
    final combinedComments = [
      (m['commentsSummary']?.toString() ?? '').trim(),
      (m['agentSummary']?.toString() ?? '').trim(),
      featText,
    ].where((s) => s.isNotEmpty).join(' ');

    int? inferredYear = _asInt(m['year']);
    final titleStr = (m['title']?.toString() ?? '').trim();
    if (inferredYear == null && titleStr.isNotEmpty) {
      final ym = RegExp(r'\b(20\d{2}|19\d{2})\b').firstMatch(titleStr);
      if (ym != null) inferredYear = int.tryParse(ym.group(1)!);
    }

    var inferredDoors = (m['doors']?.toString() ?? '').trim();
    if (inferredDoors.isEmpty && featText.isNotEmpty) {
      final dm = RegExp(r'\b([2345])\s*Doors?\b', caseSensitive: false)
          .firstMatch(featText);
      if (dm != null) inferredDoors = dm.group(1)!;
    }

    var inferredBed = (m['bedLength']?.toString() ?? '').trim();
    if (inferredBed.isEmpty) {
      inferredBed = NaturalLanguageVehicleParser.extractBedLengthFromVehicle(
        <String, dynamic>{
          'title': titleStr,
          'bodyStyle': m['bodyStyle']?.toString() ?? '',
        },
        fullCommentsClean: combinedComments,
      );
    }

    return NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle(
      <String, dynamic>{
        'vin': m['vin']?.toString() ?? '',
        'stockNumber': m['stockNumber']?.toString() ?? '',
        'title': titleStr,
        'year': inferredYear,
        'make': m['make']?.toString() ?? '',
        'model': m['model']?.toString() ?? '',
        'trim': m['trim']?.toString() ?? '',
        'condition': m['condition']?.toString() ?? '',
        'price': _asDouble(m['price']),
        'msrp': _asDouble(m['msrp']),
        'location': m['location']?.toString() ?? '',
        'mileage': m.containsKey('mileage') ? _asInt(m['mileage']) : null,
        'drivetrain': m['drivetrain']?.toString() ?? '',
        'transmission': m['transmission']?.toString() ?? '',
        'engine': m['engine']?.toString() ?? '',
        'doors': inferredDoors,
        'bedLength': inferredBed,
        'bodyStyle': m['bodyStyle']?.toString() ?? '',
        'exteriorColor': m['exteriorColor']?.toString() ?? '',
        'interiorColor': m['interiorColor']?.toString() ?? '',
        'highlights': combinedHighlights,
        'commentsSummary': combinedComments,
        'fullCommentsSearchText': combinedComments,
      },
      fullCommentsClean: combinedComments,
    );
  }

  /// Verifies whether a stored/cached vehicle match satisfies a given [VehicleSearchTarget].
  /// Used whenever a search is edited, loaded, or synced across devices so stale vehicles
  /// that no longer match the edited criteria are immediately removed.
  static bool doesStoredMatchSatisfyTarget(
    Map<String, dynamic> matchMap,
    VehicleSearchTarget target, {
    bool strictMissingSpecs = false,
  }) {
    final targetSpecific = target.specificVinOrStock.trim();
    if (targetSpecific.isNotEmpty) {
      final cleanAlnum = targetSpecific
          .toUpperCase()
          .replaceAll(RegExp(r'[^A-Z0-9]'), '');
      final mVin = (matchMap['vin']?.toString() ?? '').trim();
      final mStock = (matchMap['stockNumber']?.toString() ?? '').trim();
      final matchedType = InventoryQueryHelper.matchTypeForVehicle(
        vin: mVin,
        stockNumber: mStock,
        cleanAlnum: cleanAlnum,
      );
      if (matchedType == null) return false;
    }

    final spec = NaturalLanguageVehicleParser.parseCriteriaMap(target.toJson());
    final v = _storedMatchToCandidateMap(matchMap);

    final targetMake = (spec['make']?.toString() ?? '').trim();
    final targetModel = (spec['model']?.toString() ?? '').trim();
    final targetTrim = (spec['trim']?.toString() ?? '').trim();
    final targetDoors = (spec['doors']?.toString() ?? '').trim();
    final targetBed = (spec['bedLength']?.toString() ?? '').trim();
    final targetCab = (spec['cabStyle']?.toString() ?? '').trim();
    final targetEngine = (spec['engineSpec']?.toString() ?? '').trim();
    final targetDt = (spec['drivetrain']?.toString() ?? 'Any').trim();
    final targetTrans = (spec['transmission']?.toString() ?? 'Any').trim();
    final targetColor = (spec['exteriorColor']?.toString() ?? '').trim();
    final targetCondition = (spec['condition']?.toString() ?? 'Any').trim();
    final targetVehicleType = (spec['vehicleType']?.toString() ?? 'Any').trim();
    final minYear = _asInt(spec['minYear']);
    final maxYear = _asInt(spec['maxYear']);
    final minPrice = _asDouble(spec['minPrice']);
    final maxPrice = _asDouble(spec['maxPrice']);
    final maxMileage = _asInt(spec['maxMileage']);
    final locationHints = (spec['locationHints'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList();
    final strictPackages =
        (spec['strictPackages'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();

    if (targetVehicleType.isNotEmpty && targetVehicleType != 'Any') {
      final classifiedType = NaturalLanguageVehicleParser.classifyVehicleType(v);
      if (classifiedType.isNotEmpty) {
        if (classifiedType != targetVehicleType) return false;
      } else if (strictMissingSpecs) {
        return false;
      }
    }

    if (targetMake.isNotEmpty) {
      final hay = '${v['make'] ?? ''} ${v['title'] ?? ''}'.trim().toLowerCase();
      if (hay.isNotEmpty && !hay.contains(targetMake.toLowerCase())) {
        return false;
      }
    }

    if (targetModel.isNotEmpty &&
        !NaturalLanguageVehicleParser.doesVehicleMatchModel(targetModel, v)) {
      return false;
    }

    if (targetTrim.isNotEmpty &&
        ('${v['trim'] ?? ''}${v['title'] ?? ''}').trim().isNotEmpty &&
        !NaturalLanguageVehicleParser.doesVehicleMatchTrim(targetTrim, v)) {
      return false;
    }

    if (targetBed.isNotEmpty) {
      final normTargetBed = targetBed.replaceAll("'", '');
      final normVBed =
          (v['bedLength']?.toString() ?? '').replaceAll("'", '').trim();
      if (normVBed.isNotEmpty) {
        if (normVBed != normTargetBed) return false;
      } else if (strictMissingSpecs || matchMap.containsKey('bedLength')) {
        return false;
      }
    }

    if (targetCab.isNotEmpty) {
      final hasCabSignal = (v['bodyStyle']?.toString() ?? '').isNotEmpty ||
          RegExp(
            r'\b(?:regular\s+cab|reg\s+cab|single\s+cab|super\s*cab|extended\s+cab|super\s*crew|crew\s+cab|quad\s+cab|mega\s+cab|double\s+cab)\b',
            caseSensitive: false,
          ).hasMatch('${v['title'] ?? ''} ${v['commentsSummary'] ?? ''}');
      if ((hasCabSignal || strictMissingSpecs) &&
          !NaturalLanguageVehicleParser.doesVehicleMatchCabStyle(
            targetCab,
            v,
          )) {
        return false;
      }
    }

    if (targetDoors.isNotEmpty) {
      final hasDoorSignal = (v['doors']?.toString() ?? '').isNotEmpty ||
          (v['bodyStyle']?.toString() ?? '').isNotEmpty ||
          RegExp(
            r'\b(?:[2345][-\s]*door|regular\s+cab|super\s*cab|super\s*crew|crew\s+cab|bronco|wrangler|mustang)\b',
            caseSensitive: false,
          ).hasMatch('${v['title'] ?? ''} ${v['commentsSummary'] ?? ''}');
      if ((hasDoorSignal || strictMissingSpecs) &&
          !NaturalLanguageVehicleParser.doesVehicleMatchDoors(targetDoors, v)) {
        return false;
      }
    }

    if (targetEngine.isNotEmpty) {
      final hasEngineSignal = (v['engine']?.toString() ?? '').isNotEmpty;
      if ((hasEngineSignal || strictMissingSpecs) &&
          !NaturalLanguageVehicleParser.doesVehicleMatchEngine(
            targetEngine,
            v,
          )) {
        return false;
      }
    }

    if (targetDt.isNotEmpty && targetDt != 'Any') {
      final hasDtSignal = (v['drivetrain']?.toString() ?? '').isNotEmpty ||
          RegExp(r'\b(?:4wd|4x4|awd|fwd|rwd|2wd)\b', caseSensitive: false)
              .hasMatch(
                  '${v['title'] ?? ''} ${(v['highlights'] as List).join(' ')}');
      if ((hasDtSignal || strictMissingSpecs) &&
          !NaturalLanguageVehicleParser.doesVehicleMatchDrivetrain(
            targetDt,
            v,
          )) {
        return false;
      }
    }

    if (targetTrans.isNotEmpty && targetTrans != 'Any') {
      final hasTransSignal =
          (v['transmission']?.toString() ?? '').trim().isNotEmpty ||
              NaturalLanguageVehicleParser.classifyVehicleTransmission(v)
                  .isNotEmpty;
      if ((hasTransSignal || strictMissingSpecs) &&
          !NaturalLanguageVehicleParser.doesVehicleMatchTransmission(
            targetTrans,
            v,
          )) {
        return false;
      }
    }

    if (targetColor.isNotEmpty) {
      final hasColorSignal =
          (v['exteriorColor']?.toString() ?? '').trim().isNotEmpty;
      if ((hasColorSignal || strictMissingSpecs) &&
          !NaturalLanguageVehicleParser.doesVehicleMatchColor(targetColor, v)) {
        return false;
      }
    }

    if (strictPackages.isNotEmpty) {
      final hasComments =
          (matchMap['commentsSummary']?.toString() ?? '').trim().isNotEmpty;
      if ((hasComments || strictMissingSpecs) &&
          !NaturalLanguageVehicleParser.doesVehicleMatchStrictPackages(
            strictPackages,
            v,
          )) {
        return false;
      }
    }

    final yr = _asInt(v['year']);
    if (minYear != null && yr != null && yr < minYear) return false;
    if (maxYear != null && yr != null && yr > maxYear) return false;

    if (minPrice != null && minPrice > 0) {
      final pr = _asDouble(v['price']);
      final msrp = _asDouble(v['msrp']);
      final effectivePrice = (pr != null && pr > 0)
          ? pr
          : ((msrp != null && msrp > 0) ? msrp : null);
      if (effectivePrice == null && strictMissingSpecs) {
        return false;
      }
      if (effectivePrice != null && effectivePrice < minPrice) {
        return false;
      }
    }

    if (maxPrice != null && maxPrice > 0) {
      final pr = _asDouble(v['price']);
      final msrp = _asDouble(v['msrp']);
      final effectivePrice = (pr != null && pr > 0)
          ? pr
          : ((msrp != null && msrp > 0) ? msrp : null);
      if (effectivePrice != null && effectivePrice > maxPrice) {
        return false;
      }
    }

    final mi = _asInt(v['mileage']);
    if (maxMileage != null && mi != null && mi > maxMileage) {
      return false;
    }

    if (targetCondition.isNotEmpty && targetCondition != 'Any') {
      final vc = (v['condition']?.toString() ?? '').trim().toLowerCase();
      if (vc.isNotEmpty) {
        final c = targetCondition.toLowerCase();
        if (c == 'new' && !vc.contains('new')) return false;
        if (c == 'cpo' && !vc.contains('certified')) return false;
        if (c == 'pre-owned' && vc.contains('new') && !vc.contains('pre')) {
          return false;
        }
      }
    }

    if (locationHints.isNotEmpty) {
      final locHay = (v['location']?.toString() ?? '').trim().toLowerCase();
      if (locHay.isNotEmpty &&
          !locationHints.any((hint) => locHay.contains(hint))) {
        return false;
      }
    }

    return true;
  }

  static VehicleSearchTarget? resolveMatchingTargetForStoredMatch(
    Map<String, dynamic> matchMap,
    GuestProfile guest,
  ) {
    final allTargets = guest.effectiveTargets;
    if (allTargets.isEmpty) return null;
    if (allTargets.length == 1) {
      if (doesStoredMatchSatisfyTarget(matchMap, allTargets.first)) {
        return allTargets.first;
      }
      if (_isManuallyLinkedMap(matchMap) && _isSelectedCandidateMap(matchMap)) {
        return allTargets.first;
      }
      return null;
    }
    final mTid = (matchMap['targetId']?.toString() ?? '').trim();
    if (mTid.isNotEmpty) {
      for (final t in allTargets) {
        if (t.id == mTid && doesStoredMatchSatisfyTarget(matchMap, t)) {
          return t;
        }
      }
    }
    for (final t in allTargets) {
      if (doesStoredMatchSatisfyTarget(matchMap, t)) {
        return t;
      }
    }
    if (_isManuallyLinkedMap(matchMap) && _isSelectedCandidateMap(matchMap)) {
      return allTargets.first;
    }
    return null;
  }

  /// Filters a list of [VehicleMatch] instances so ONLY vehicles satisfying [guest]'s
  /// current search target(s) (or manually linked Selected Candidates) remain.
  static List<VehicleMatch> filterMatchesForGuest(
    GuestProfile guest,
    List<VehicleMatch> matches,
  ) {
    final out = <VehicleMatch>[];
    for (final m in matches) {
      final matchedTarget = resolveMatchingTargetForStoredMatch(
        m.toJson(),
        guest,
      );
      if (matchedTarget != null) {
        out.add(m);
      }
    }
    return out;
  }

  static bool _isThirdPartyMatchMap(Map<String, dynamic> m) {
    final rawSource = (m['sourceWebsite']?.toString().trim() ?? '');
    final isExternalSource = rawSource.isNotEmpty &&
        !rawSource.toLowerCase().contains('prestonmotor.com');
    return m['isThirdPartyCandidate'] == true ||
        m['isThirdPartyCandidate'] == 1 ||
        isExternalSource;
  }

  static bool _isSelectedCandidateMap(Map<String, dynamic> m) {
    return m['isSelectedCandidate'] == true || m['isSelectedCandidate'] == 1;
  }

  static bool _isManuallyLinkedMap(Map<String, dynamic>? m) {
    return m != null &&
        (m['isManuallyLinked'] == true || m['isManuallyLinked'] == 1);
  }

  static bool _isRecallWatchMap(Map<String, dynamic>? m) {
    return m != null &&
        (m['isOnRecallWatch'] == true || m['isOnRecallWatch'] == 1);
  }

  static int _pruneNonMatchingMatchesForGuestSync(String guestId) {
    final idx = _guests.indexWhere((g) => g['id']?.toString() == guestId);
    if (idx == -1) return 0;
    final normGuest = GuestProfile.fromJson(_normalizeGuestMap(_guests[idx]));
    int removed = 0;

    final kept = <Map<String, dynamic>>[];
    for (final m in _matches) {
      if (m['guestId']?.toString() != guestId) {
        kept.add(m);
        continue;
      }
      if (_isThirdPartyMatchMap(m) && !_isSelectedCandidateMap(m)) {
        removed++;
        continue;
      }
      final matchedTarget = resolveMatchingTargetForStoredMatch(m, normGuest);
      if (matchedTarget == null) {
        removed++;
        continue;
      }
      if (_isManuallyLinkedMap(m) &&
          !doesStoredMatchSatisfyTarget(m, matchedTarget)) {
        kept.add(m);
        continue;
      }
      final curTid = (m['targetId']?.toString() ?? '').trim();
      if (curTid.isNotEmpty && curTid != matchedTarget.id) {
        kept.add(<String, dynamic>{
          ...m,
          'targetId': matchedTarget.id,
          'targetLabel': matchedTarget.label,
        });
      } else {
        kept.add(m);
      }
    }
    _matches = kept;
    return removed;
  }

  static GuestProfile _hydrateGuest(Map<String, dynamic> rawG) {
    final g = _normalizeGuestMap(rawG);
    final gid = g['id']?.toString() ?? '';
    final tempProfile = GuestProfile.fromJson(g);
    int count = 0;
    int selectedCount = 0;
    double? lowest;
    for (final m in _matches) {
      if (m['guestId']?.toString() != gid) continue;
      if (_isThirdPartyMatchMap(m) && !_isSelectedCandidateMap(m)) continue;
      if (resolveMatchingTargetForStoredMatch(m, tempProfile) == null) {
        continue;
      }
      count++;
      if (_isSelectedCandidateMap(m)) {
        selectedCount++;
      }
      final p = (m['price'] as num?)?.toDouble();
      if (p != null && (lowest == null || p < lowest)) {
        lowest = p;
      }
    }
    return GuestProfile.fromJson({
      ...g,
      'matchCount': count,
      'selectedCandidateCount': selectedCount,
      'lowestMatchPrice': lowest,
    });
  }

  static Future<SystemStatus> getStatus() async {
    await ensureInitialized();
    final now = DateTime.now();
    final mins = now.hour * 60 + now.minute;
    String nextLabel;
    if (mins < 7 * 60 + 30) {
      nextLabel = 'Today at 7:30 AM';
    } else if (mins < 14 * 60) {
      nextLabel = 'Today at 2:00 PM';
    } else {
      nextLabel = 'Tomorrow at 7:30 AM';
    }
    final key = (_settings['geminiApiKey']?.toString() ?? '').trim();
    return SystemStatus(
      totalGuests: _guests.length,
      totalMatches: _matches.length,
      nextScheduledRunLabel: nextLabel,
      timeZone: _settings['timezone']?.toString() ?? 'America/New_York',
      isRunning: _isRunningBatch,
      geminiConfigured: key.isNotEmpty,
      geminiModel: _settings['geminiModel']?.toString() ?? 'gemini-2.5-flash',
    );
  }

  static Future<List<GuestProfile>> getAllGuests() async {
    await ensureInitialized();
    final sorted = [..._guests]..sort((a, b) => (b['createdAt'] ?? '')
        .toString()
        .compareTo((a['createdAt'] ?? '').toString()));
    return sorted.map(_hydrateGuest).toList();
  }

  static Future<List<({GuestProfile guest, List<VehicleMatch> matches})>>
      getAllGuestsWithMatches() async {
    await ensureInitialized();
    final sorted = [..._guests]..sort((a, b) => (b['createdAt'] ?? '')
        .toString()
        .compareTo((a['createdAt'] ?? '').toString()));
    final out = <({GuestProfile guest, List<VehicleMatch> matches})>[];
    for (final raw in sorted) {
      final gid = raw['id']?.toString() ?? '';
      final guest = _hydrateGuest(raw);
      final rawMatches = _matches
          .where((m) => m['guestId']?.toString() == gid)
          .map(VehicleMatch.fromJson)
          .toList();
      final qualified = filterMatchesForGuest(guest, rawMatches);
      out.add((guest: guest, matches: qualified));
    }
    return out;
  }

  static Future<List<WidgetGuestEntry>> getRecentTenWidgetGuests() async {
    final all = await getAllGuests();
    return all.take(10).map((g) {
      return WidgetGuestEntry(
        id: g.id,
        name: g.name,
        targetSummary: g.targetVehicleLabel,
        matchCount: g.matchCount,
        createdAt: g.createdAt,
      );
    }).toList();
  }

  static Future<({GuestProfile guest, int matchesFound, String summary})>
      createGuest({
    required String name,
    String phone = '',
    String email = '',
    String condition = 'Any',
    String vehicleType = 'Any',
    int? minYear,
    int? maxYear,
    String make = '',
    String model = '',
    String trim = '',
    String doors = '',
    String bedLength = '',
    double? minPrice,
    double? maxPrice,
    int? maxMileage,
    String drivetrain = 'Any',
    String transmission = 'Any',
    String exteriorColor = '',
    List<String> features = const [],
    String notes = '',
    String specificVinOrStock = '',
    List<VehicleMatch> associatedVehicles = const [],
    @visibleForTesting List<Map<String, dynamic>>? mockCandidatesOverride,
  }) async {
    await ensureInitialized();
    final id = 'guest-${DateTime.now().microsecondsSinceEpoch}';
    final nowIso = DateTime.now().toUtc().toIso8601String();

    final hasGeneralCriteria = make.trim().isNotEmpty ||
        model.trim().isNotEmpty ||
        trim.trim().isNotEmpty ||
        doors.trim().isNotEmpty ||
        bedLength.trim().isNotEmpty ||
        (condition.trim().isNotEmpty && condition.trim() != 'Any') ||
        (vehicleType.trim().isNotEmpty && vehicleType.trim() != 'Any') ||
        (transmission.trim().isNotEmpty && transmission.trim() != 'Any') ||
        (drivetrain.trim().isNotEmpty && drivetrain.trim() != 'Any') ||
        minYear != null ||
        maxYear != null ||
        minPrice != null ||
        maxPrice != null ||
        maxMileage != null ||
        exteriorColor.trim().isNotEmpty ||
        features.isNotEmpty ||
        notes.trim().isNotEmpty;

    final cleanTypedSpecific =
        InventoryQueryHelper.cleanOptionalVinOrStock(specificVinOrStock);
    final cleanTypedAlnum =
        cleanTypedSpecific.replaceAll(RegExp(r'[^A-Z0-9]'), '');

    final specificTargetTokens = <String>[];
    final seenAlnums = <String>{};

    bool typedMatchesChosenVehicle = false;
    for (final v in associatedVehicles) {
      final cleanVin = v.vin.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
      final cleanStock = v.stockNumber.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
      if (cleanTypedAlnum.isNotEmpty &&
          InventoryQueryHelper.matchTypeForVehicle(
                vin: v.vin,
                stockNumber: v.stockNumber,
                cleanAlnum: cleanTypedAlnum,
              ) !=
              null) {
        typedMatchesChosenVehicle = true;
        final exactMatchOnTyped =
            cleanTypedAlnum == cleanVin || cleanTypedAlnum == cleanStock;
        final resolvedToken = exactMatchOnTyped
            ? cleanTypedSpecific
            : (v.stockNumber.trim().isNotEmpty
                ? InventoryQueryHelper.cleanOptionalVinOrStock(v.stockNumber)
                : InventoryQueryHelper.cleanOptionalVinOrStock(v.vin));
        final resolvedAlnum =
            resolvedToken.replaceAll(RegExp(r'[^A-Z0-9]'), '');
        if (resolvedAlnum.isNotEmpty && seenAlnums.add(resolvedAlnum)) {
          specificTargetTokens.add(resolvedToken);
        }
        continue;
      }
      final preferred = v.stockNumber.trim().isNotEmpty
          ? InventoryQueryHelper.cleanOptionalVinOrStock(v.stockNumber)
          : InventoryQueryHelper.cleanOptionalVinOrStock(v.vin);
      final alnum = preferred.replaceAll(RegExp(r'[^A-Z0-9]'), '');
      if (alnum.isNotEmpty && seenAlnums.add(alnum)) {
        specificTargetTokens.add(preferred);
      }
    }

    if (cleanTypedAlnum.isNotEmpty &&
        !typedMatchesChosenVehicle &&
        seenAlnums.add(cleanTypedAlnum)) {
      specificTargetTokens.add(cleanTypedSpecific);
    }

    final initialTargets = <Map<String, dynamic>>[];
    if (hasGeneralCriteria || specificTargetTokens.isEmpty) {
      initialTargets.add(<String, dynamic>{
        'id': '$id-primary',
        'condition': condition,
        'vehicleType': vehicleType,
        'minYear': minYear,
        'maxYear': maxYear,
        'make': make,
        'model': model,
        'trim': trim,
        'doors': doors,
        'bedLength': bedLength,
        'minPrice': minPrice,
        'maxPrice': maxPrice,
        'maxMileage': maxMileage,
        'drivetrain': drivetrain,
        'transmission': transmission,
        'exteriorColor': exteriorColor,
        'features': features,
        'notes': notes,
        'createdAt': nowIso,
      });
      for (var i = 0; i < specificTargetTokens.length; i++) {
        initialTargets.add(<String, dynamic>{
          'id': '$id-specific-${i + 1}',
          'specificVinOrStock': specificTargetTokens[i],
          'createdAt': nowIso,
        });
      }
    } else {
      for (var i = 0; i < specificTargetTokens.length; i++) {
        initialTargets.add(<String, dynamic>{
          'id': i == 0 ? '$id-primary' : '$id-specific-${i + 1}',
          'specificVinOrStock': specificTargetTokens[i],
          'createdAt': nowIso,
        });
      }
    }

    final map = _normalizeGuestMap(<String, dynamic>{
      'id': id,
      'name': name,
      'phone': phone,
      'email': email,
      'condition': condition,
      'vehicleType': vehicleType,
      'minYear': minYear,
      'maxYear': maxYear,
      'make': make,
      'model': model,
      'trim': trim,
      'doors': doors,
      'bedLength': bedLength,
      'minPrice': minPrice,
      'maxPrice': maxPrice,
      'maxMileage': maxMileage,
      'drivetrain': drivetrain,
      'transmission': transmission,
      'exteriorColor': exteriorColor,
      'features': features,
      'notes': notes,
      'vehicleTargets': initialTargets,
      'active': true,
      'lastSearchedAt': null,
      'lastSearchSummary': '',
      'createdAt': nowIso,
      'updatedAt': nowIso,
    });
    _deletedGuestIds.remove(id);
    _guests.insert(0, map);
    await _persist();

    final searchRes = await runSearchForSingleGuest(
      id,
      slotLabel: 'Initial Intake Search',
      isInitialSearch: true,
      mockCandidatesOverride: mockCandidatesOverride,
    );

    // Attach any chosen specific vehicles as Selected Candidates & align with their specific target
    for (final v in associatedVehicles) {
      await linkInventoryVehicleToGuest(
        guestId: id,
        vehicle: v,
      );
    }

    // Also auto-mark any vehicle matched directly by a specificVinOrStock target during initial intake
    if (specificTargetTokens.isNotEmpty) {
      final hydrated = searchRes.guest;
      final specificTargets = hydrated.effectiveTargets
          .where((t) => t.specificVinOrStock.trim().isNotEmpty)
          .toList();
      bool mutatedSpecific = false;
      for (var i = 0; i < _matches.length; i++) {
        final m = _matches[i];
        if (m['guestId']?.toString() != id) continue;
        final mVin = (m['vin']?.toString() ?? '').trim();
        final mStock = (m['stockNumber']?.toString() ?? '').trim();
        for (final st in specificTargets) {
          final stAlnum = st.specificVinOrStock
              .toUpperCase()
              .replaceAll(RegExp(r'[^A-Z0-9]'), '');
          if (InventoryQueryHelper.matchTypeForVehicle(
                vin: mVin,
                stockNumber: mStock,
                cleanAlnum: stAlnum,
              ) !=
              null) {
            _matches[i] = <String, dynamic>{
              ...m,
              'isSelectedCandidate': true,
              'selectedAt': m['selectedAt'] ?? nowIso,
              'selectedUpdatedAt': nowIso,
              'isManuallyLinked': true,
              'targetId': st.id,
              'targetLabel': st.label,
            };
            mutatedSpecific = true;
            break;
          }
        }
      }
      if (mutatedSpecific) {
        await _persist();
      }
    }

    final finalRes = await getGuestWithMatches(id);
    _recordBackupSnapshotSync(label: 'Auto-Backup • Added $name');
    await _persist();
    return (
      guest: finalRes.guest,
      matchesFound: finalRes.matches.length,
      summary: searchRes.summary,
    );
  }

  static Future<({GuestProfile guest, List<VehicleMatch> matches})>
      getGuestWithMatches(String guestId) async {
    await ensureInitialized();
    final pruned = _pruneNonMatchingMatchesForGuestSync(guestId);
    if (pruned > 0) {
      await _persist();
    }
    final raw = _guests.firstWhere(
      (g) => g['id']?.toString() == guestId,
      orElse: () => throw Exception('Guest not found'),
    );
    final guestMatches = _matches
        .where((m) => m['guestId']?.toString() == guestId)
        .map((m) => VehicleMatch.fromJson(m))
        .toList()
      ..sort((a, b) {
        final cmp = b.matchScore.compareTo(a.matchScore);
        if (cmp != 0) return cmp;
        final pa = a.price ?? double.maxFinite;
        final pb = b.price ?? double.maxFinite;
        return pa.compareTo(pb);
      });
    return (guest: _hydrateGuest(raw), matches: guestMatches);
  }

  static Future<
          ({GuestProfile guest, List<VehicleMatch> matches, VehicleMatch match})>
      setMatchSelectedCandidate({
    required String guestId,
    required String vin,
    required bool selected,
  }) async {
    await ensureInitialized();
    final gIdx = _guests.indexWhere((g) => g['id']?.toString() == guestId);
    if (gIdx == -1) throw Exception('Guest not found');

    final cleanVin = vin.trim();
    final mIdx = _matches.indexWhere(
      (m) =>
          m['guestId']?.toString() == guestId &&
          (m['vin']?.toString() == cleanVin || m['id']?.toString() == cleanVin),
    );
    if (mIdx == -1) throw Exception('Vehicle match not found');

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final prev = _matches[mIdx];
    final title = (prev['title']?.toString() ?? '').trim();
    final updatedMap = <String, dynamic>{
      ...prev,
      'isSelectedCandidate': selected,
      'selectedAt': selected ? nowIso : null,
      'selectedUpdatedAt': nowIso,
      if (!selected) 'isManuallyLinked': false,
    };

    final normGuest = GuestProfile.fromJson(_normalizeGuestMap(_guests[gIdx]));
    final satisfiesGuestTargets = !selected
        ? normGuest.effectiveTargets
            .any((t) => doesStoredMatchSatisfyTarget(updatedMap, t))
        : true;

    // Third-party vehicles and manually linked non-criteria vehicles ONLY belong in Found Matches while selected!
    if (!selected &&
        (_isThirdPartyMatchMap(prev) ||
            (_isManuallyLinkedMap(prev) && !satisfiesGuestTargets))) {
      _matches.removeAt(mIdx);
    } else {
      _matches[mIdx] = updatedMap;
    }

    _guests[gIdx] = <String, dynamic>{
      ..._guests[gIdx],
      'updatedAt': nowIso,
    };

    _recordBackupSnapshotSync(
      label: selected
          ? 'Auto-Backup • Selected ${title.isNotEmpty ? title : cleanVin}'
          : 'Auto-Backup • Unselected ${title.isNotEmpty ? title : cleanVin}',
    );
    await _persist();
    onDataMutatedForCloudSave?.call();

    final refreshed = await getGuestWithMatches(guestId);
    return (
      guest: refreshed.guest,
      matches: refreshed.matches,
      match: VehicleMatch.fromJson(updatedMap),
    );
  }

  /// Attaches an individual vehicle from Simple Inventory Search (`InventorySearchScreen`)
  /// to a monitored guest and marks it as a `Selected Candidate` (`isSelectedCandidate: true`).
  static Future<
          ({GuestProfile guest, List<VehicleMatch> matches, VehicleMatch match})>
      linkInventoryVehicleToGuest({
    required String guestId,
    required VehicleMatch vehicle,
  }) async {
    await ensureInitialized();
    final gIdx = _guests.indexWhere((g) => g['id']?.toString() == guestId);
    if (gIdx == -1) throw Exception('Guest not found');

    final nowIso = DateTime.now().toUtc().toIso8601String();
    _guests[gIdx] = _normalizeGuestMap(_guests[gIdx]);
    final guest = _hydrateGuest(_guests[gIdx]);

    final cleanVin = vehicle.vin.trim().toUpperCase();
    final cleanStock = vehicle.stockNumber.trim().toUpperCase();
    final resolvedVin = cleanVin.isNotEmpty
        ? cleanVin
        : (cleanStock.isNotEmpty
            ? 'STK-$cleanStock'
            : 'LINK-${DateTime.now().millisecondsSinceEpoch}');

    final isExternal = vehicle.isThirdPartyCandidate &&
        !vehicle.sourceHostLabel.toLowerCase().contains('prestonmotor.com');
    final resolvedSourceWebsite = isExternal
        ? (vehicle.sourceWebsite.trim().isNotEmpty
            ? vehicle.sourceWebsite.trim()
            : vehicle.listingUrl.trim())
        : '';

    final existingIdx = _matches.indexWhere(
      (m) =>
          m['guestId']?.toString() == guestId &&
          ((m['vin']?.toString() ?? '').trim().toUpperCase() == resolvedVin ||
              (vehicle.id.trim().isNotEmpty &&
                  m['id']?.toString() == vehicle.id.trim())),
    );

    _delistedWebsiteVins.remove(resolvedVin);

    Map<String, dynamic> savedMap;
    if (existingIdx != -1) {
      final prev = _matches[existingIdx];
      savedMap = <String, dynamic>{
        ...prev,
        'vin': resolvedVin,
        if (vehicle.stockNumber.trim().isNotEmpty)
          'stockNumber': vehicle.stockNumber.trim(),
        if (vehicle.title.trim().isNotEmpty) 'title': vehicle.title.trim(),
        if (vehicle.price != null) 'price': vehicle.price,
        if (vehicle.location.trim().isNotEmpty)
          'location': vehicle.location.trim(),
        if (vehicle.photoUrl.trim().isNotEmpty)
          'photoUrl': vehicle.photoUrl.trim(),
        if (vehicle.listingUrl.trim().isNotEmpty)
          'listingUrl': vehicle.listingUrl.trim(),
        'isSelectedCandidate': true,
        'selectedAt': nowIso,
        'selectedUpdatedAt': nowIso,
        'isManuallyLinked': true,
        'lastSeenAt': nowIso,
        if (isExternal) 'isThirdPartyCandidate': true,
        if (resolvedSourceWebsite.isNotEmpty)
          'sourceWebsite': resolvedSourceWebsite,
      };
      _matches[existingIdx] = savedMap;
    } else {
      final probeMap = <String, dynamic>{
        ...vehicle.toJson(),
        'guestId': guestId,
        'vin': resolvedVin,
        'isThirdPartyCandidate': isExternal,
        'sourceWebsite': resolvedSourceWebsite,
      };
      VehicleSearchTarget? naturalTarget;
      for (final t in guest.effectiveTargets) {
        if (doesStoredMatchSatisfyTarget(probeMap, t)) {
          naturalTarget = t;
          break;
        }
      }

      final features = vehicle.matchedFeatures.isNotEmpty
          ? vehicle.matchedFeatures
          : (vehicle.allHighlights.isNotEmpty
              ? vehicle.allHighlights.take(4).toList()
              : const <String>['Linked from Inventory Search']);

      final createdMatch = VehicleMatch(
        id: 'match-linked-${DateTime.now().microsecondsSinceEpoch}-$resolvedVin',
        guestId: guestId,
        vin: resolvedVin,
        stockNumber: vehicle.stockNumber.trim(),
        title: vehicle.title.trim().isNotEmpty
            ? vehicle.title.trim()
            : '${vehicle.year ?? ''} ${vehicle.make} ${vehicle.model} ${vehicle.trim}'
                .trim(),
        year: vehicle.year,
        make: vehicle.make,
        model: vehicle.model,
        trim: vehicle.trim,
        condition: vehicle.condition,
        price: vehicle.price,
        msrp: vehicle.msrp,
        dealerFee: vehicle.dealerFee,
        location: vehicle.location.trim().isNotEmpty
            ? vehicle.location.trim()
            : 'Preston Automotive Group',
        mileage: vehicle.mileage,
        drivetrain: vehicle.drivetrain,
        transmission: vehicle.transmission,
        engine: vehicle.engine,
        doors: vehicle.doors,
        bedLength: vehicle.bedLength,
        bodyStyle: vehicle.bodyStyle,
        commentsSummary: vehicle.commentsSummary,
        exteriorColor: vehicle.exteriorColor,
        interiorColor: vehicle.interiorColor,
        photoUrl: vehicle.photoUrl,
        listingUrl: vehicle.listingUrl.trim().isNotEmpty
            ? vehicle.listingUrl.trim()
            : (resolvedSourceWebsite.isNotEmpty
                ? resolvedSourceWebsite
                : _prestonBase),
        matchedFeatures: features,
        allHighlights: vehicle.allHighlights,
        agentSummary: vehicle.agentSummary.trim().isNotEmpty
            ? vehicle.agentSummary.trim()
            : 'Manually linked to ${guest.name} from Simple Inventory Search.',
        matchScore: vehicle.matchScore > 0 ? vehicle.matchScore : 95,
        foundAt: nowIso,
        searchSlot: 'Linked from Inventory Search',
        lastSeenAt: nowIso,
        targetId: naturalTarget?.id ?? '',
        targetLabel: naturalTarget?.label ?? 'Linked from Inventory Search',
        isSelectedCandidate: true,
        selectedAt: nowIso,
        selectedUpdatedAt: nowIso,
        isThirdPartyCandidate: isExternal,
        sourceWebsite: resolvedSourceWebsite,
        isManuallyLinked: true,
      );
      savedMap = createdMatch.toJson();
      _matches.insert(0, savedMap);
    }

    final seenSet = <String>{
      ...((_guests[gIdx]['seenMatchVins'] as List<dynamic>?)
              ?.map((e) => e.toString().trim())
              .where((s) => s.isNotEmpty) ??
          const <String>[]),
      resolvedVin,
    };
    final schedSet = <String>{
      ...((_guests[gIdx]['scheduledCallVins'] as List<dynamic>?)
              ?.map((e) => e.toString().trim())
              .where((s) => s.isNotEmpty) ??
          const <String>[]),
      resolvedVin,
    };

    _guests[gIdx] = <String, dynamic>{
      ..._guests[gIdx],
      'seenMatchVins': seenSet.toList(),
      'scheduledCallVins': schedSet.toList(),
      'updatedAt': nowIso,
    };

    final titleLabel = (savedMap['title']?.toString() ?? '').trim();
    _recordBackupSnapshotSync(
      label:
          'Auto-Backup • Linked ${titleLabel.isNotEmpty ? titleLabel : resolvedVin} to ${guest.name}',
    );
    await _persist();
    onDataMutatedForCloudSave?.call();

    final refreshed = await getGuestWithMatches(guestId);
    return (
      guest: refreshed.guest,
      matches: refreshed.matches,
      match: VehicleMatch.fromJson(savedMap),
    );
  }

  static String _formatRecallCampaignLabels(
    List<NhtsaRecallCampaign> campaigns,
  ) {
    final labels = <String>[];
    for (final c in campaigns) {
      final numStr = c.campaignNumber.trim();
      final oemStr = c.oemRecallNumber.trim();
      if (numStr.isNotEmpty && oemStr.isNotEmpty) {
        labels.add('$numStr / OEM #$oemStr');
      } else if (numStr.isNotEmpty) {
        labels.add(numStr);
      } else if (oemStr.isNotEmpty) {
        labels.add('OEM #$oemStr');
      }
    }
    if (labels.isEmpty) return 'Open Recall';
    return labels.take(3).join(', ');
  }

  static ({
    Map<String, dynamic> updatedMatchMap,
    bool triggerFixAlert,
    List<NhtsaRecallCampaign> relevantCampaigns,
    String campaignBadge,
  }) _computeRecallWatchUpdateFromCheck({
    required Map<String, dynamic> currentMatch,
    required GuestProfile guest,
    required VinRecallCheckResult result,
    required String nowIso,
    required bool isInitialPlacement,
  }) {
    final prevStatus =
        (currentMatch['recallWatchStatus']?.toString() ?? '').trim();
    final prevNotifiedAt =
        (currentMatch['recallWatchFixNotifiedAt']?.toString() ?? '').trim();
    final prevCampaigns =
        ((currentMatch['recallWatchCampaigns'] as List<dynamic>?) ?? const [])
            .map((e) => e.toString().trim())
            .where((s) => s.isNotEmpty)
            .toList();
    final addedAt = (currentMatch['recallWatchAddedAt']?.toString() ?? '').trim();

    if (prevNotifiedAt.isNotEmpty) {
      return (
        updatedMatchMap: <String, dynamic>{
          ...currentMatch,
          'isOnRecallWatch': true,
          'recallWatchAddedAt': addedAt.isNotEmpty ? addedAt : nowIso,
          'recallWatchStatus': 'fix_available',
          'recallWatchLastCheckedAt': nowIso,
        },
        triggerFixAlert: false,
        relevantCampaigns: const <NhtsaRecallCampaign>[],
        campaignBadge: '',
      );
    }

    final incompleteNow =
        result.recalls.where((r) => r.isIncomplete).toList();
    final noRemedyNow =
        incompleteNow.where((r) => r.isRemedyUnavailable).toList();

    if (noRemedyNow.isNotEmpty) {
      final badge = _formatRecallCampaignLabels(noRemedyNow);
      final trackedIds = <String>[
        for (final r in incompleteNow)
          if (r.campaignNumber.trim().isNotEmpty) r.campaignNumber.trim(),
      ];
      return (
        updatedMatchMap: <String, dynamic>{
          ...currentMatch,
          'isOnRecallWatch': true,
          'recallWatchAddedAt': addedAt.isNotEmpty ? addedAt : nowIso,
          'recallWatchUpdatedAt': nowIso,
          'recallWatchStatus': 'watching_waiting_for_fix',
          'recallWatchSummary':
              'Active Recall ($badge) — Waiting for Manufacturer Fix • Checked Daily at 8:30 AM & 2:00 PM',
          'recallWatchCampaigns': trackedIds,
          'recallWatchLastCheckedAt': nowIso,
          'recallWatchFixNotifiedAt': null,
        },
        triggerFixAlert: false,
        relevantCampaigns: noRemedyNow,
        campaignBadge: badge,
      );
    }

    if (incompleteNow.isNotEmpty) {
      // Vehicle has an active recall AND all active recalls now have an available fix!
      final badge = _formatRecallCampaignLabels(incompleteNow);
      final trackedIds = <String>[
        for (final r in incompleteNow)
          if (r.campaignNumber.trim().isNotEmpty) r.campaignNumber.trim(),
      ];
      return (
        updatedMatchMap: <String, dynamic>{
          ...currentMatch,
          'isOnRecallWatch': true,
          'recallWatchAddedAt': addedAt.isNotEmpty ? addedAt : nowIso,
          'recallWatchUpdatedAt': nowIso,
          'recallWatchStatus': 'fix_available',
          'recallWatchSummary':
              'Recall Fix Available ($badge) — Call Appointment Added to Calendar',
          'recallWatchCampaigns': trackedIds,
          'recallWatchLastCheckedAt': nowIso,
          'recallWatchFixNotifiedAt': nowIso,
        },
        triggerFixAlert: true,
        relevantCampaigns: incompleteNow,
        campaignBadge: badge,
      );
    }

    // 0 incomplete recalls currently on VIN
    if (!isInitialPlacement && prevStatus == 'watching_waiting_for_fix') {
      // Previously had an active recall awaiting a fix, and now all open recalls are fixed/closed!
      final matchedComplete = result.recalls
          .where((r) => prevCampaigns.contains(r.campaignNumber.trim()))
          .toList();
      final badge = matchedComplete.isNotEmpty
          ? _formatRecallCampaignLabels(matchedComplete)
          : (prevCampaigns.isNotEmpty ? prevCampaigns.join(', ') : 'Recall');
      return (
        updatedMatchMap: <String, dynamic>{
          ...currentMatch,
          'isOnRecallWatch': true,
          'recallWatchAddedAt': addedAt.isNotEmpty ? addedAt : nowIso,
          'recallWatchUpdatedAt': nowIso,
          'recallWatchStatus': 'fix_available',
          'recallWatchSummary':
              'Recall Fix Completed ($badge) — Call Appointment Added to Calendar',
          'recallWatchCampaigns': prevCampaigns,
          'recallWatchLastCheckedAt': nowIso,
          'recallWatchFixNotifiedAt': nowIso,
        },
        triggerFixAlert: true,
        relevantCampaigns: matchedComplete,
        campaignBadge: badge,
      );
    }

    return (
      updatedMatchMap: <String, dynamic>{
        ...currentMatch,
        'isOnRecallWatch': true,
        'recallWatchAddedAt': addedAt.isNotEmpty ? addedAt : nowIso,
        'recallWatchUpdatedAt': nowIso,
        'recallWatchStatus': 'no_active_recall',
        'recallWatchSummary':
            'No Active Recalls Currently Open — Checked Daily at 8:30 AM & 2:00 PM',
        'recallWatchCampaigns': const <String>[],
        'recallWatchLastCheckedAt': nowIso,
        'recallWatchFixNotifiedAt': null,
      },
      triggerFixAlert: false,
      relevantCampaigns: const <NhtsaRecallCampaign>[],
      campaignBadge: '',
    );
  }

  static Future<MatchAlertNotification> _scheduleRecallFixCallAndCreateAlert({
    required GuestProfile guest,
    required Map<String, dynamic> matchMap,
    required List<NhtsaRecallCampaign> relevantCampaigns,
    required String campaignBadge,
    required String nowIso,
  }) async {
    final vinStr = (matchMap['vin']?.toString() ?? '').trim().toUpperCase();
    final makeStr = (matchMap['make']?.toString() ?? '').trim();
    final modelStr = (matchMap['model']?.toString() ?? '').trim();
    final titleStr = (matchMap['title']?.toString() ?? '').trim();
    final locationStr =
        (matchMap['location']?.toString() ?? '').trim().isNotEmpty
            ? matchMap['location'].toString().trim()
            : 'Preston Automotive Group';
    final modelLabel = MatchAlertNotification.extractVehicleModelLabel(
      make: makeStr,
      model: modelStr,
      title: titleStr,
    );
    final message = MatchAlertNotification.formatRecallFixMessage(
      clientName: guest.name,
      make: makeStr,
      model: modelStr,
      title: titleStr,
    );
    final summaryLine =
        (matchMap['recallWatchSummary']?.toString() ?? '').trim();
    final subtitle =
        'Recall fix available for ${titleStr.isNotEmpty ? titleStr : modelLabel}${campaignBadge.isNotEmpty ? ' ($campaignBadge)' : ''} • Call ${guest.name}';

    await CalendarService.instance.scheduleRecallFixCallForGuest(
      guest: guest,
      vehicle: matchMap,
      recallCampaigns: relevantCampaigns,
      recallSummary: summaryLine,
      timeZone: _settings['timezone']?.toString() ?? 'America/New_York',
    );
    _calendarEvents =
        CalendarService.instance.events.map((e) => e.toJson()).toList();

    final alert = MatchAlertNotification(
      id: 'notif-recall-fix-${guest.id}-$vinStr-${DateTime.now().microsecondsSinceEpoch}',
      guestId: guest.id,
      guestName: guest.name,
      guestPhone: guest.phone,
      vin: vinStr,
      vehicleModel: modelLabel,
      vehicleTitle: titleStr,
      message: message,
      alertType: 'recall_fix_available',
      subtitle: subtitle,
      location: locationStr,
      price: (matchMap['price'] as num?)?.toDouble(),
      createdAt: nowIso,
      read: false,
    );
    _notifications.insert(0, alert.toJson());
    return alert;
  }

  static Future<
      ({
        GuestProfile guest,
        List<VehicleMatch> matches,
        VehicleMatch match,
        bool fixTriggered,
      })> setMatchRecallWatch({
    required String guestId,
    required String vin,
    required bool watch,
  }) async {
    await ensureInitialized();
    final gIdx = _guests.indexWhere((g) => g['id']?.toString() == guestId);
    if (gIdx == -1) throw Exception('Guest not found');

    final cleanKey = vin.trim();
    final mIdx = _matches.indexWhere(
      (m) =>
          m['guestId']?.toString() == guestId &&
          (m['vin']?.toString() == cleanKey || m['id']?.toString() == cleanKey),
    );
    if (mIdx == -1) throw Exception('Vehicle match not found');

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final prev = _matches[mIdx];
    final title = (prev['title']?.toString() ?? '').trim();
    final rawMatchVin = (prev['vin']?.toString() ?? cleanKey).trim();

    if (!watch) {
      final clearedMap = <String, dynamic>{
        ...prev,
        'isOnRecallWatch': false,
        'recallWatchAddedAt': null,
        'recallWatchUpdatedAt': nowIso,
        'recallWatchStatus': '',
        'recallWatchSummary': '',
        'recallWatchCampaigns': const <String>[],
        'recallWatchLastCheckedAt': null,
        'recallWatchFixNotifiedAt': null,
      };
      _matches[mIdx] = clearedMap;
      _guests[gIdx] = <String, dynamic>{
        ..._guests[gIdx],
        'updatedAt': nowIso,
      };
      _recordBackupSnapshotSync(
        label:
            'Auto-Backup • Removed Recall Watch ${title.isNotEmpty ? title : rawMatchVin}',
      );
      await _persist();
      onDataMutatedForCloudSave?.call();
      final refreshed = await getGuestWithMatches(guestId);
      return (
        guest: refreshed.guest,
        matches: refreshed.matches,
        match: VehicleMatch.fromJson(clearedMap),
        fixTriggered: false,
      );
    }

    final validation = NhtsaRecallService.validateAndNormalizeVin(rawMatchVin);
    if (!validation.valid) {
      throw Exception(
        'Recall Watch requires a valid 17-character VIN on the vehicle listing.',
      );
    }

    _guests[gIdx] = _normalizeGuestMap(_guests[gIdx]);
    final guest = _hydrateGuest(_guests[gIdx]);
    final baseWatchingMap = <String, dynamic>{
      ...prev,
      'vin': validation.vin,
      'isOnRecallWatch': true,
      'recallWatchAddedAt': nowIso,
      'recallWatchUpdatedAt': nowIso,
      'recallWatchStatus': 'pending_check',
      'recallWatchSummary':
          'On Recall Watch — Checking NHTSA & OEM recall status...',
      'recallWatchCampaigns': const <String>[],
      'recallWatchLastCheckedAt': null,
      'recallWatchFixNotifiedAt': null,
    };

    Map<String, dynamic> finalMatchMap = baseWatchingMap;
    bool fixTriggered = false;
    final createdAlerts = <MatchAlertNotification>[];

    try {
      final checkRes = await checkVinRecalls(validation.vin);
      final eval = _computeRecallWatchUpdateFromCheck(
        currentMatch: baseWatchingMap,
        guest: guest,
        result: checkRes.result,
        nowIso: nowIso,
        isInitialPlacement: true,
      );
      finalMatchMap = eval.updatedMatchMap;
      if (eval.triggerFixAlert) {
        fixTriggered = true;
        final alert = await _scheduleRecallFixCallAndCreateAlert(
          guest: guest,
          matchMap: finalMatchMap,
          relevantCampaigns: eval.relevantCampaigns,
          campaignBadge: eval.campaignBadge,
          nowIso: nowIso,
        );
        createdAlerts.add(alert);
      }
    } catch (_) {
      finalMatchMap = <String, dynamic>{
        ...baseWatchingMap,
        'recallWatchStatus': 'pending_check',
        'recallWatchSummary':
            'On Recall Watch — Will check NHTSA recall status when online',
      };
    }

    // Re-locate index in case checkVinRecalls yielded async work
    final currentIdx = _matches.indexWhere(
      (m) =>
          m['guestId']?.toString() == guestId &&
          (m['vin']?.toString() == validation.vin ||
              m['vin']?.toString() == cleanKey ||
              m['id']?.toString() == prev['id']),
    );
    if (currentIdx != -1) {
      _matches[currentIdx] = finalMatchMap;
    }
    final latestGIdx = _guests.indexWhere((g) => g['id']?.toString() == guestId);
    if (latestGIdx != -1) {
      _guests[latestGIdx] = <String, dynamic>{
        ..._guests[latestGIdx],
        'updatedAt': nowIso,
      };
    }

    _recordBackupSnapshotSync(
      label:
          'Auto-Backup • Recall Watch ${title.isNotEmpty ? title : validation.vin}',
    );
    await _persist();
    if (createdAlerts.isNotEmpty) {
      await MatchNotificationService.instance
          .dispatchNewNotifications(createdAlerts);
    }
    onDataMutatedForCloudSave?.call();

    final refreshed = await getGuestWithMatches(guestId);
    return (
      guest: refreshed.guest,
      matches: refreshed.matches,
      match: VehicleMatch.fromJson(finalMatchMap),
      fixTriggered: fixTriggered,
    );
  }

  static bool _isEvaluatingRecallWatches = false;

  /// Re-checks all active Recall Watch vehicles (or for a specific [guestId]) and
  /// automatically dispatches a notification + adds a same-day `"Call <Guest>"`
  /// appointment to the calendar as soon as an active recall has a fix.
  static Future<int> evaluateActiveRecallWatches({
    String? guestId,
    bool force = false,
  }) async {
    await ensureInitialized();
    if (_isEvaluatingRecallWatches) return 0;

    final now = DateTime.now();
    final throttleBypassed = force || NhtsaRecallService.hasMockCheckHandler;

    final candidates = <Map<String, dynamic>>[];
    for (final m in _matches) {
      if (!_isRecallWatchMap(m)) continue;
      if (guestId != null && m['guestId']?.toString() != guestId) continue;
      final notifiedAt =
          (m['recallWatchFixNotifiedAt']?.toString() ?? '').trim();
      if (notifiedAt.isNotEmpty) continue;

      if (!throttleBypassed) {
        final lastCheckedStr =
            (m['recallWatchLastCheckedAt']?.toString() ?? '').trim();
        final lastChecked = DateTime.tryParse(lastCheckedStr);
        if (lastChecked != null &&
            now.difference(lastChecked) < const Duration(minutes: 10)) {
          continue;
        }
      }
      candidates.add(m);
    }

    if (candidates.isEmpty) return 0;

    _isEvaluatingRecallWatches = true;
    int fixesTriggered = 0;
    bool mutated = false;
    final createdAlerts = <MatchAlertNotification>[];
    final resultsByVin = <String, VinRecallCheckResult>{};

    try {
      for (final candidate in candidates) {
        final rawVin = (candidate['vin']?.toString() ?? '').trim();
        final validation = NhtsaRecallService.validateAndNormalizeVin(rawVin);
        if (!validation.valid) continue;

        VinRecallCheckResult? checkResult = resultsByVin[validation.vin];
        if (checkResult == null) {
          try {
            final res = await checkVinRecalls(validation.vin);
            checkResult = res.result;
            resultsByVin[validation.vin] = checkResult;
          } catch (_) {
            continue;
          }
        }

        final gid = (candidate['guestId']?.toString() ?? '').trim();
        final gIdx = _guests.indexWhere((g) => g['id']?.toString() == gid);
        if (gIdx == -1) continue;
        final mIdx = _matches.indexWhere(
          (m) =>
              m['guestId']?.toString() == gid &&
              (m['vin']?.toString() ?? '').trim().toUpperCase() ==
                  validation.vin,
        );
        if (mIdx == -1 || !_isRecallWatchMap(_matches[mIdx])) continue;

        final latestMatch = _matches[mIdx];
        if ((latestMatch['recallWatchFixNotifiedAt']?.toString() ?? '')
            .trim()
            .isNotEmpty) {
          continue;
        }

        _guests[gIdx] = _normalizeGuestMap(_guests[gIdx]);
        final guest = _hydrateGuest(_guests[gIdx]);
        final nowIso = DateTime.now().toUtc().toIso8601String();
        final prevStatus =
            (latestMatch['recallWatchStatus']?.toString() ?? '').trim();

        final eval = _computeRecallWatchUpdateFromCheck(
          currentMatch: latestMatch,
          guest: guest,
          result: checkResult,
          nowIso: nowIso,
          isInitialPlacement: prevStatus == 'pending_check' || prevStatus.isEmpty,
        );

        _matches[mIdx] = eval.updatedMatchMap;
        mutated = true;

        if (eval.triggerFixAlert) {
          fixesTriggered++;
          _guests[gIdx] = <String, dynamic>{
            ..._guests[gIdx],
            'updatedAt': nowIso,
          };
          final alert = await _scheduleRecallFixCallAndCreateAlert(
            guest: guest,
            matchMap: eval.updatedMatchMap,
            relevantCampaigns: eval.relevantCampaigns,
            campaignBadge: eval.campaignBadge,
            nowIso: nowIso,
          );
          createdAlerts.add(alert);
        }
      }

      if (mutated) {
        await _persist();
      }
      if (createdAlerts.isNotEmpty) {
        await MatchNotificationService.instance
            .dispatchNewNotifications(createdAlerts);
      }
      if (fixesTriggered > 0 && !_isRunningBatch) {
        onDataMutatedForCloudSave?.call();
      }
    } finally {
      _isEvaluatingRecallWatches = false;
    }

    return fixesTriggered;
  }

  static Future<ThirdPartySearchResult> searchThirdPartyDealershipWebsite({
    required String guestId,
    required String websiteUrl,
  }) async {
    await ensureInitialized();
    final idx = _guests.indexWhere((g) => g['id']?.toString() == guestId);
    if (idx == -1) throw Exception('Guest not found');

    _guests[idx] = _normalizeGuestMap(_guests[idx]);
    final guest = _hydrateGuest(_guests[idx]);
    final allTargets = guest.effectiveTargets;

    final fetched = await ThirdPartyDealerService.fetchDealershipInventory(
      rawWebsiteUrl: websiteUrl,
      guest: guest,
      geminiApiKey: (_settings['geminiApiKey']?.toString() ?? '').trim(),
      geminiModel:
          (_settings['geminiModel']?.toString() ?? 'gemini-2.5-flash').trim(),
    );

    final bestByVin = <String, Map<String, dynamic>>{};
    for (final target in allTargets) {
      final specGuest = _buildSingleTargetGuestSpec(guest, target);
      final eval = await _evaluateCandidates(specGuest, fetched.vehicles);
      for (final item in eval.matches) {
        final v = item['vehicle'] as Map<String, dynamic>;
        final vin = (v['vin']?.toString() ?? '').trim();
        if (vin.isEmpty) continue;
        final prev = bestByVin[vin];
        final score = (item['matchScore'] as num?)?.toInt() ?? 85;
        final prevScore = (prev?['matchScore'] as num?)?.toInt() ?? 0;
        if (prev == null || score >= prevScore) {
          bestByVin[vin] = <String, dynamic>{
            ...item,
            'targetId': target.id,
            'targetLabel': target.label,
          };
        }
      }
    }

    final existingSelectedByVinUpper = <String, Map<String, dynamic>>{};
    for (final m in _matches) {
      if (m['guestId']?.toString() == guestId && _isSelectedCandidateMap(m)) {
        final vUpper = (m['vin']?.toString() ?? '').trim().toUpperCase();
        if (vUpper.isNotEmpty) existingSelectedByVinUpper[vUpper] = m;
      }
    }

    final nowIso = DateTime.now().toUtc().toIso8601String();
    int seq = 0;
    final overlayMatches = <VehicleMatch>[];
    for (final item in bestByVin.values) {
      seq++;
      final v = item['vehicle'] as Map<String, dynamic>;
      final vin = (v['vin']?.toString() ?? '').trim();
      final existingSel = existingSelectedByVinUpper[vin.toUpperCase()];
      final alreadySelected = existingSel != null;

      overlayMatches.add(
        VehicleMatch(
          id: existingSel?['id']?.toString() ??
              'tp-${DateTime.now().microsecondsSinceEpoch}-$seq-$vin',
          guestId: guestId,
          vin: vin,
          stockNumber: v['stockNumber']?.toString() ?? '',
          title: v['title']?.toString() ?? '',
          year: _asInt(v['year']),
          make: v['make']?.toString() ?? '',
          model: v['model']?.toString() ?? '',
          trim: v['trim']?.toString() ?? '',
          condition: v['condition']?.toString() ?? '',
          price: _asDouble(v['price']),
          msrp: _asDouble(v['msrp']),
          dealerFee: _asDouble(v['dealerFee']),
          location: (v['location']?.toString() ?? '').trim().isNotEmpty
              ? v['location'].toString().trim()
              : fetched.dealershipName,
          mileage: _asInt(v['mileage']) ?? 0,
          drivetrain: v['drivetrain']?.toString() ?? '',
          transmission: v['transmission']?.toString() ?? '',
          engine: v['engine']?.toString() ?? '',
          doors: v['doors']?.toString() ?? '',
          bedLength: v['bedLength']?.toString() ?? '',
          bodyStyle: v['bodyStyle']?.toString() ?? '',
          commentsSummary: v['commentsSummary']?.toString() ?? '',
          exteriorColor: v['exteriorColor']?.toString() ?? '',
          interiorColor: v['interiorColor']?.toString() ?? '',
          photoUrl: v['photoUrl']?.toString() ?? '',
          listingUrl: (v['listingUrl']?.toString() ?? '').trim().isNotEmpty
              ? v['listingUrl'].toString().trim()
              : fetched.websiteUrl,
          matchedFeatures:
              (item['matchedFeatures'] as List<dynamic>? ?? const [])
                  .map((e) => e.toString())
                  .toList(),
          allHighlights: (v['highlights'] as List<dynamic>? ?? const [])
              .map((e) => e.toString())
              .toList(),
          agentSummary: item['agentSummary']?.toString() ??
              'Matched at ${fetched.dealershipName}',
          matchScore: (item['matchScore'] as num?)?.toInt() ?? 85,
          foundAt: existingSel?['foundAt']?.toString() ?? nowIso,
          searchSlot: 'Third-Party Search • ${fetched.dealershipName}',
          lastSeenAt: nowIso,
          targetId: item['targetId']?.toString() ?? '',
          targetLabel: item['targetLabel']?.toString() ?? '',
          isSelectedCandidate: alreadySelected,
          selectedAt: alreadySelected
              ? (existingSel['selectedAt']?.toString() ?? nowIso)
              : null,
          selectedUpdatedAt: alreadySelected
              ? (existingSel['selectedUpdatedAt']?.toString() ?? nowIso)
              : null,
          isThirdPartyCandidate: true,
          sourceWebsite: fetched.websiteUrl,
        ),
      );
    }

    overlayMatches.sort((a, b) {
      final cmp = b.matchScore.compareTo(a.matchScore);
      if (cmp != 0) return cmp;
      return (a.price ?? double.maxFinite).compareTo(b.price ?? double.maxFinite);
    });

    final summary = overlayMatches.isNotEmpty
        ? 'Found ${overlayMatches.length} matching vehicle${overlayMatches.length == 1 ? '' : 's'} out of ${fetched.vehicles.length} scanned at ${fetched.dealershipName}. Select a candidate to save it.'
        : 'Scanned ${fetched.vehicles.length} vehicle${fetched.vehicles.length == 1 ? '' : 's'} at ${fetched.dealershipName} — 0 matched ${guest.name}\'s criteria.';

    // Intentionally NEVER persists unselected third-party matches into `_matches`!
    return ThirdPartySearchResult(
      websiteUrl: fetched.websiteUrl,
      dealershipName: fetched.dealershipName,
      totalInventoryScanned: fetched.vehicles.length,
      matches: overlayMatches,
      summary: summary,
    );
  }

  static Future<
          ({GuestProfile guest, List<VehicleMatch> matches, VehicleMatch match})>
      selectThirdPartyCandidate({
    required String guestId,
    required VehicleMatch candidate,
  }) async {
    await ensureInitialized();
    final gIdx = _guests.indexWhere((g) => g['id']?.toString() == guestId);
    if (gIdx == -1) throw Exception('Guest not found');

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final cleanVin = candidate.vin.trim();
    final existingIdx = _matches.indexWhere(
      (m) =>
          m['guestId']?.toString() == guestId &&
          ((cleanVin.isNotEmpty &&
                  (m['vin']?.toString() ?? '').trim().toUpperCase() ==
                      cleanVin.toUpperCase()) ||
              m['id']?.toString() == candidate.id),
    );

    final savedModel = candidate.copyWith(
      isSelectedCandidate: true,
      selectedAt: nowIso,
      selectedUpdatedAt: nowIso,
      isThirdPartyCandidate: true,
      sourceWebsite: candidate.sourceWebsite.isNotEmpty
          ? candidate.sourceWebsite
          : candidate.listingUrl,
    );
    final savedMap = <String, dynamic>{
      ...savedModel.toJson(),
      'guestId': guestId,
      'lastSeenAt': nowIso,
    };

    if (existingIdx != -1) {
      _matches[existingIdx] = <String, dynamic>{
        ..._matches[existingIdx],
        ...savedMap,
      };
    } else {
      _matches.add(savedMap);
    }

    _guests[gIdx] = <String, dynamic>{
      ..._guests[gIdx],
      'updatedAt': nowIso,
    };

    _recordBackupSnapshotSync(
      label:
          'Auto-Backup • Selected Third-Party Candidate (${candidate.title.isNotEmpty ? candidate.title : cleanVin})',
    );
    await _persist();
    onDataMutatedForCloudSave?.call();

    final refreshed = await getGuestWithMatches(guestId);
    return (
      guest: refreshed.guest,
      matches: refreshed.matches,
      match: savedModel,
    );
  }

  static Future<({GuestProfile guest, List<VehicleMatch> matches})>
      cancelThirdPartyCandidatesSession({
    required String guestId,
    required List<String> addedVins,
  }) async {
    await ensureInitialized();
    final gIdx = _guests.indexWhere((g) => g['id']?.toString() == guestId);
    if (gIdx == -1) throw Exception('Guest not found');

    final upperSet = addedVins
        .map((v) => v.trim().toUpperCase())
        .where((v) => v.isNotEmpty)
        .toSet();
    if (upperSet.isNotEmpty) {
      final before = _matches.length;
      _matches.removeWhere((m) {
        if (m['guestId']?.toString() != guestId) return false;
        if (!_isThirdPartyMatchMap(m)) return false;
        final mv = (m['vin']?.toString() ?? '').trim().toUpperCase();
        final mid = (m['id']?.toString() ?? '').trim().toUpperCase();
        return upperSet.contains(mv) || upperSet.contains(mid);
      });
      if (_matches.length != before) {
        _guests[gIdx] = <String, dynamic>{
          ..._guests[gIdx],
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
        };
        await _persist();
        onDataMutatedForCloudSave?.call();
      }
    }
    return getGuestWithMatches(guestId);
  }

  static Future<void> deleteGuest(String guestId) async {
    await ensureInitialized();
    final existingIdx = _guests.indexWhere((g) => g['id']?.toString() == guestId);
    if (existingIdx != -1) {
      final deletedName =
          (_guests[existingIdx]['name']?.toString() ?? 'Guest').trim();
      _recordBackupSnapshotSync(
        label: 'Auto-Backup • Before Deleting $deletedName',
      );
    }
    _deletedGuestIds[guestId] = DateTime.now().toUtc().toIso8601String();
    _guests.removeWhere((g) => g['id']?.toString() == guestId);
    _matches.removeWhere((m) => m['guestId']?.toString() == guestId);
    _notifications.removeWhere((n) => n['guestId']?.toString() == guestId);
    _calendarEvents.removeWhere((e) => e['guestId']?.toString() == guestId);
    MatchNotificationService.instance.hydratePersistedNotifications(
      _notifications.map(MatchAlertNotification.fromJson).toList(),
    );
    CalendarService.instance.hydratePersistedState(
      events: _calendarEvents.map(CalendarCallEvent.fromJson).toList(),
      permissionGranted: _settings['calendarPermissionGranted'] == true,
      promptDismissed: _settings['calendarPromptDismissed'] == true,
    );
    await _persist();
    onDataMutatedForCloudSave?.call();
  }

  static Future<List<MatchAlertNotification>> getNotifications() async {
    await ensureInitialized();
    final list = _notifications.map(MatchAlertNotification.fromJson).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }

  static Future<void> markAllNotificationsRead() async {
    await ensureInitialized();
    for (var i = 0; i < _notifications.length; i++) {
      _notifications[i] = <String, dynamic>{
        ..._notifications[i],
        'read': true,
      };
    }
    MatchNotificationService.instance.markAllReadLocally();
    await _persist();
  }

  static Future<void> clearNotifications() async {
    await ensureInitialized();
    _notifications = [];
    MatchNotificationService.instance.clearAllLocally();
    await _persist();
  }

  static Future<List<CalendarCallEvent>> getCalendarEvents() async {
    await ensureInitialized();
    final list = _calendarEvents.map(CalendarCallEvent.fromJson).toList()
      ..sort((a, b) => b.startAt.compareTo(a.startAt));
    return list;
  }

  static Future<void> saveCalendarPermissionState({
    required bool permissionGranted,
    required bool promptDismissed,
    bool keepActivePermanently = false,
    bool suppressCloudAutoSave = false,
  }) async {
    await ensureInitialized();
    final stickyPermanent = keepActivePermanently ||
        permissionGranted ||
        _settings['keepCalendarPermissionPermanently'] == true ||
        _settings['calendarPermissionGranted'] == true;
    final effectiveGranted = stickyPermanent || permissionGranted;
    final effectiveDismissed =
        stickyPermanent || promptDismissed || _settings['calendarPromptDismissed'] == true;

    final changed = _settings['calendarPermissionGranted'] != effectiveGranted ||
        _settings['keepCalendarPermissionPermanently'] != stickyPermanent ||
        _settings['calendarPromptDismissed'] != effectiveDismissed;

    _settings['calendarPermissionGranted'] = effectiveGranted;
    _settings['keepCalendarPermissionPermanently'] = stickyPermanent;
    _settings['calendarPromptDismissed'] = effectiveDismissed;
    CalendarService.instance.hydratePersistedState(
      events: _calendarEvents.map(CalendarCallEvent.fromJson).toList(),
      permissionGranted: effectiveGranted,
      promptDismissed: effectiveDismissed,
      keepActivePermanently: stickyPermanent,
    );
    await _persist();
    if (changed && !suppressCloudAutoSave) {
      onDataMutatedForCloudSave?.call();
    }
  }

  static Future<void> clearCalendarEvents() async {
    await ensureInitialized();
    _calendarEvents = [];
    CalendarService.instance.clearEventsLocally();
    await _persist();
  }

  static Future<Map<String, dynamic>> getSettings() async {
    await ensureInitialized();
    final key = (_settings['geminiApiKey']?.toString() ?? '').trim();
    return {
      'geminiConfigured': key.isNotEmpty,
      'geminiKeyMasked': key.length >= 8
          ? '${key.substring(0, 4)}••••••••${key.substring(key.length - 4)}'
          : (key.isNotEmpty ? '••••' : ''),
      'geminiModel': _settings['geminiModel']?.toString() ?? 'gemini-2.5-flash',
      'timezone': _settings['timezone']?.toString() ?? 'America/New_York',
      'googleOAuthClientId':
          _settings['googleOAuthClientId']?.toString() ?? '',
    };
  }

  static Future<void> updateSettings({
    String? geminiApiKey,
    String? geminiModel,
    String? timezone,
    String? googleOAuthClientId,
  }) async {
    await ensureInitialized();
    if (geminiApiKey != null) _settings['geminiApiKey'] = geminiApiKey.trim();
    if (geminiModel != null && geminiModel.trim().isNotEmpty) {
      _settings['geminiModel'] = geminiModel.trim();
    }
    if (timezone != null && timezone.trim().isNotEmpty) {
      _settings['timezone'] = timezone.trim();
    }
    if (googleOAuthClientId != null) {
      _settings['googleOAuthClientId'] = googleOAuthClientId.trim();
    }
    await _persist();
    onDataMutatedForCloudSave?.call();
  }

  static Future<void> runSearchForAllGuests({
    String slotLabel = 'Scheduled Search',
    bool isInitialSearch = false,
    bool isSeedSearch = false,
    bool skipRecallWatchInBatch = false,
  }) async {
    if (_isRunningBatch) return;
    _isRunningBatch = true;
    final skipRw = skipRecallWatchInBatch ||
        isSeedSearch ||
        isInitialSearch ||
        _isMorning730SearchSlot(slotLabel);
    try {
      for (final g in [..._guests]) {
        if (g['active'] == false) continue;
        final id = g['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        try {
          await runSearchForSingleGuest(
            id,
            slotLabel: slotLabel,
            isInitialSearch: isInitialSearch,
            isSeedSearch: isSeedSearch,
            skipRecallWatchCheck: true,
          );
        } catch (_) {}
      }
      try {
        await verifyStoredMatchesOnWebsite(
          force: true,
          skipRecallWatchCheck: true,
        );
      } catch (_) {}
      if (!skipRw) {
        try {
          final lowerSlot = slotLabel.toLowerCase();
          if (lowerSlot.contains('2:00') || lowerSlot.contains('14:00')) {
            await runScheduledRecallWatchCheck(
              slotLabel: '2:00 PM Recall Watch Check',
            );
          } else {
            await evaluateActiveRecallWatches(force: true);
          }
        } catch (_) {}
      }
    } finally {
      _isRunningBatch = false;
      onDataMutatedForCloudSave?.call();
    }
  }

  static GuestProfile _buildSingleTargetGuestSpec(
    GuestProfile parentGuest,
    VehicleSearchTarget target,
  ) {
    return GuestProfile(
      id: parentGuest.id,
      name: parentGuest.name,
      phone: parentGuest.phone,
      email: parentGuest.email,
      condition: target.condition,
      vehicleType: target.vehicleType,
      minYear: target.minYear,
      maxYear: target.maxYear,
      make: target.make,
      model: target.model,
      trim: target.trim,
      doors: target.doors,
      bedLength: target.bedLength,
      cabStyle: target.cabStyle,
      engineSpec: target.engineSpec,
      minPrice: target.minPrice,
      maxPrice: target.maxPrice,
      maxMileage: target.maxMileage,
      drivetrain: target.drivetrain,
      transmission: target.transmission,
      exteriorColor: target.exteriorColor,
      features: target.features,
      notes: target.notes,
      specificVinOrStock: target.specificVinOrStock,
      vehicleTargets: [target],
      active: parentGuest.active,
      createdAt: parentGuest.createdAt,
    );
  }

  static Future<
      ({
        GuestProfile guest,
        List<VehicleMatch> matches,
        String summary,
      })> addVehicleTargetToGuest({
    required String guestId,
    String condition = 'Any',
    String vehicleType = 'Any',
    int? minYear,
    int? maxYear,
    String make = '',
    String model = '',
    String trim = '',
    String doors = '',
    String bedLength = '',
    double? minPrice,
    double? maxPrice,
    int? maxMileage,
    String drivetrain = 'Any',
    String transmission = 'Any',
    String exteriorColor = '',
    List<String> features = const [],
    String notes = '',
    String specificVinOrStock = '',
    @visibleForTesting List<Map<String, dynamic>>? mockCandidatesOverride,
  }) async {
    await ensureInitialized();
    final idx = _guests.indexWhere((g) => g['id']?.toString() == guestId);
    if (idx == -1) throw Exception('Guest not found');

    _guests[idx] = _normalizeGuestMap(_guests[idx]);
    final currentHydrated = _hydrateGuest(_guests[idx]);
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final newTargetId = 'vt-${DateTime.now().microsecondsSinceEpoch}';

    final newTargetMap = _normalizeTargetMap(
      <String, dynamic>{
        'id': newTargetId,
        'condition': condition,
        'vehicleType': vehicleType,
        'minYear': minYear,
        'maxYear': maxYear,
        'make': make,
        'model': model,
        'trim': trim,
        'doors': doors,
        'bedLength': bedLength,
        'minPrice': minPrice,
        'maxPrice': maxPrice,
        'maxMileage': maxMileage,
        'drivetrain': drivetrain,
        'transmission': transmission,
        'exteriorColor': exteriorColor,
        'features': features,
        'notes': notes,
        'specificVinOrStock': specificVinOrStock,
        'createdAt': nowIso,
      },
      fallbackId: newTargetId,
      fallbackCreatedAt: nowIso,
    );

    final newTargetModel = VehicleSearchTarget.fromJson(newTargetMap);
    final hasAnyCriteria = newTargetModel.make.isNotEmpty ||
        newTargetModel.model.isNotEmpty ||
        newTargetModel.trim.isNotEmpty ||
        newTargetModel.doors.isNotEmpty ||
        newTargetModel.bedLength.isNotEmpty ||
        newTargetModel.exteriorColor.isNotEmpty ||
        newTargetModel.minPrice != null ||
        newTargetModel.maxPrice != null ||
        newTargetModel.minYear != null ||
        newTargetModel.maxYear != null ||
        newTargetModel.notes.isNotEmpty ||
        newTargetModel.specificVinOrStock.isNotEmpty ||
        newTargetModel.features.isNotEmpty ||
        newTargetModel.condition != 'Any' ||
        newTargetModel.vehicleType != 'Any' ||
        newTargetModel.drivetrain != 'Any' ||
        newTargetModel.transmission != 'Any';
    if (!hasAnyCriteria) {
      throw Exception(
        'Please enter at least a make, model, vehicle type, specific VIN/Stock #, budget, color, or requirement for the vehicle.',
      );
    }

    // Backfill targetId/targetLabel on legacy single-vehicle matches before adding 2nd vehicle
    if (currentHydrated.effectiveTargets.length == 1) {
      final primaryTarget = currentHydrated.effectiveTargets.first;
      for (var i = 0; i < _matches.length; i++) {
        if (_matches[i]['guestId']?.toString() == guestId &&
            (_matches[i]['targetId']?.toString() ?? '').isEmpty) {
          _matches[i] = <String, dynamic>{
            ..._matches[i],
            'targetId': primaryTarget.id,
            'targetLabel': primaryTarget.label,
          };
        }
      }
    }

    final existingTargets = List<Map<String, dynamic>>.from(
      (_guests[idx]['vehicleTargets'] as List<dynamic>? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map)),
    );
    existingTargets.add(newTargetMap);

    _guests[idx] = _normalizeGuestMap(<String, dynamic>{
      ..._guests[idx],
      'vehicleTargets': existingTargets,
      'updatedAt': nowIso,
    });
    await _persist();

    final res = await runSearchForSingleGuest(
      guestId,
      slotLabel: 'Added Vehicle Search (${newTargetModel.label})',
      onlyTargetId: newTargetId,
      isInitialSearch: true,
      mockCandidatesOverride: mockCandidatesOverride,
    );
    _recordBackupSnapshotSync(
      label: 'Auto-Backup • Added Vehicle (${currentHydrated.name})',
    );
    await _persist();
    return res;
  }

  static Future<
      ({
        GuestProfile guest,
        List<VehicleMatch> matches,
        String summary,
      })> updateVehicleTargetOnGuest({
    required String guestId,
    required String targetId,
    String condition = 'Any',
    String vehicleType = 'Any',
    int? minYear,
    int? maxYear,
    String make = '',
    String model = '',
    String trim = '',
    String doors = '',
    String bedLength = '',
    double? minPrice,
    double? maxPrice,
    int? maxMileage,
    String drivetrain = 'Any',
    String transmission = 'Any',
    String exteriorColor = '',
    List<String> features = const [],
    String notes = '',
    String specificVinOrStock = '',
    @visibleForTesting List<Map<String, dynamic>>? mockCandidatesOverride,
  }) async {
    await ensureInitialized();
    final idx = _guests.indexWhere((g) => g['id']?.toString() == guestId);
    if (idx == -1) throw Exception('Guest not found');

    _guests[idx] = _normalizeGuestMap(_guests[idx]);
    final currentHydrated = _hydrateGuest(_guests[idx]);
    final existingTargets = List<Map<String, dynamic>>.from(
      (_guests[idx]['vehicleTargets'] as List<dynamic>? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map)),
    );

    var targetIdx = existingTargets.indexWhere(
      (t) => t['id']?.toString() == targetId,
    );
    if (targetIdx == -1 && existingTargets.length == 1) {
      targetIdx = 0;
    }
    if (targetIdx == -1) {
      throw Exception('Vehicle target not found on guest.');
    }

    final oldTarget = existingTargets[targetIdx];
    final oldTargetModel = VehicleSearchTarget.fromJson(oldTarget);
    final resolvedId = (oldTarget['id']?.toString() ?? '').isNotEmpty
        ? oldTarget['id'].toString()
        : targetId;
    final preservedCreatedAt =
        (oldTarget['createdAt']?.toString() ?? '').isNotEmpty
            ? oldTarget['createdAt'].toString()
            : currentHydrated.createdAt;
    final nowIso = DateTime.now().toUtc().toIso8601String();

    final updatedTargetMap = _normalizeTargetMap(
      <String, dynamic>{
        'id': resolvedId,
        'condition': condition,
        'vehicleType': vehicleType,
        'minYear': minYear,
        'maxYear': maxYear,
        'make': make,
        'model': model,
        'trim': trim,
        'doors': doors,
        'bedLength': bedLength,
        'minPrice': minPrice,
        'maxPrice': maxPrice,
        'maxMileage': maxMileage,
        'drivetrain': drivetrain,
        'transmission': transmission,
        'exteriorColor': exteriorColor,
        'features': features,
        'notes': notes,
        'specificVinOrStock': specificVinOrStock,
        'createdAt': preservedCreatedAt,
        'criteriaUpdatedAt': nowIso,
      },
      fallbackId: resolvedId,
      fallbackCreatedAt: preservedCreatedAt,
    );

    final updatedTargetModel = VehicleSearchTarget.fromJson(updatedTargetMap);
    final hasAnyCriteria = updatedTargetModel.make.isNotEmpty ||
        updatedTargetModel.model.isNotEmpty ||
        updatedTargetModel.trim.isNotEmpty ||
        updatedTargetModel.doors.isNotEmpty ||
        updatedTargetModel.bedLength.isNotEmpty ||
        updatedTargetModel.exteriorColor.isNotEmpty ||
        updatedTargetModel.minPrice != null ||
        updatedTargetModel.maxPrice != null ||
        updatedTargetModel.minYear != null ||
        updatedTargetModel.maxYear != null ||
        updatedTargetModel.notes.isNotEmpty ||
        updatedTargetModel.specificVinOrStock.isNotEmpty ||
        updatedTargetModel.features.isNotEmpty ||
        updatedTargetModel.condition != 'Any' ||
        updatedTargetModel.vehicleType != 'Any' ||
        updatedTargetModel.drivetrain != 'Any' ||
        updatedTargetModel.transmission != 'Any';
    if (!hasAnyCriteria) {
      throw Exception(
        'Please enter at least a make, model, vehicle type, specific VIN/Stock #, budget, color, or requirement for the vehicle.',
      );
    }

    existingTargets[targetIdx] = updatedTargetMap;
    final validTargetIds = existingTargets
        .map((t) => (t['id']?.toString() ?? '').trim())
        .where((id) => id.isNotEmpty)
        .toSet();

    // Snapshot previous matches by VIN so surviving vehicles preserve original foundAt & Selected Candidate state
    final preservedMatchesByVin = <String, Map<String, dynamic>>{};
    final removedTargetMatches = <Map<String, dynamic>>[];
    for (final m in _matches) {
      if (m['guestId']?.toString() != guestId) continue;
      final v = (m['vin']?.toString() ?? '').trim();
      if (v.isNotEmpty) {
        preservedMatchesByVin[v] = Map<String, dynamic>.from(m);
      }
      final mTid = (m['targetId']?.toString() ?? '').trim();
      final belongsToEdited = existingTargets.length <= 1 ||
          mTid == resolvedId ||
          mTid == targetId ||
          (targetIdx == 0 && mTid.isEmpty) ||
          (mTid.isNotEmpty && !validTargetIds.contains(mTid));
      if (belongsToEdited) {
        removedTargetMatches.add(Map<String, dynamic>.from(m));
      }
    }

    final strictAddedSpec = (updatedTargetModel.doors.isNotEmpty &&
            updatedTargetModel.doors != oldTargetModel.doors) ||
        (updatedTargetModel.bedLength.isNotEmpty &&
            updatedTargetModel.bedLength != oldTargetModel.bedLength) ||
        (updatedTargetModel.cabStyle.isNotEmpty &&
            updatedTargetModel.cabStyle != oldTargetModel.cabStyle) ||
        (updatedTargetModel.engineSpec.isNotEmpty &&
            updatedTargetModel.engineSpec != oldTargetModel.engineSpec);

    // Remove previous Preston matches belonging to the edited target; keep selected third-party candidates ONLY if they still satisfy updated criteria
    _matches.removeWhere((m) {
      if (m['guestId']?.toString() != guestId) return false;
      if (_isThirdPartyMatchMap(m)) {
        if (!_isSelectedCandidateMap(m)) return true;
        final mTid = (m['targetId']?.toString() ?? '').trim();
        final belongsToEdited = existingTargets.length <= 1 ||
            mTid == resolvedId ||
            mTid == targetId ||
            (targetIdx == 0 && mTid.isEmpty) ||
            (mTid.isNotEmpty && !validTargetIds.contains(mTid));
        if (!belongsToEdited) return false;
        return !doesStoredMatchSatisfyTarget(
          m,
          updatedTargetModel,
          strictMissingSpecs: strictAddedSpec,
        );
      }
      if (existingTargets.length <= 1) return true;
      final mTid = (m['targetId']?.toString() ?? '').trim();
      if (mTid == resolvedId || mTid == targetId) return true;
      if (targetIdx == 0 && mTid.isEmpty) return true;
      if (mTid.isNotEmpty && !validTargetIds.contains(mTid)) return true;
      return false;
    });

    _guests[idx] = _normalizeGuestMap(<String, dynamic>{
      ..._guests[idx],
      'vehicleTargets': existingTargets,
      'updatedAt': nowIso,
      'criteriaUpdatedAt': nowIso,
    });

    final res = await runSearchForSingleGuest(
      guestId,
      slotLabel: 'Edited Search (${updatedTargetModel.label})',
      onlyTargetId: resolvedId,
      isInitialSearch: true,
      preservedMatchesByVin: preservedMatchesByVin,
      offlineFallbackTargetMatches: removedTargetMatches,
      offlineStrictMissingSpecs: strictAddedSpec,
      mockCandidatesOverride: mockCandidatesOverride,
    );
    _recordBackupSnapshotSync(
      label: 'Auto-Backup • Edited Search (${currentHydrated.name})',
    );
    await _persist();
    return res;
  }

  static Future<({GuestProfile guest, List<VehicleMatch> matches})>
      removeVehicleTargetFromGuest(String guestId, String targetId) async {
    await ensureInitialized();
    final idx = _guests.indexWhere((g) => g['id']?.toString() == guestId);
    if (idx == -1) throw Exception('Guest not found');

    _guests[idx] = _normalizeGuestMap(_guests[idx]);
    final existingTargets = List<Map<String, dynamic>>.from(
      (_guests[idx]['vehicleTargets'] as List<dynamic>? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map)),
    );
    if (existingTargets.length <= 1) {
      throw Exception('A guest must have at least one vehicle target.');
    }

    final remaining = existingTargets
        .where((t) => t['id']?.toString() != targetId)
        .toList();
    if (remaining.length == existingTargets.length) {
      throw Exception('Vehicle target not found on guest.');
    }

    final nowIso = DateTime.now().toUtc().toIso8601String();
    _matches.removeWhere(
      (m) =>
          m['guestId']?.toString() == guestId &&
          m['targetId']?.toString() == targetId,
    );

    _guests[idx] = _normalizeGuestMap(<String, dynamic>{
      ..._guests[idx],
      'vehicleTargets': remaining,
      'updatedAt': nowIso,
      'criteriaUpdatedAt': nowIso,
    });
    _pruneNonMatchingMatchesForGuestSync(guestId);
    _recordBackupSnapshotSync(
      label:
          'Auto-Backup • Removed Vehicle (${_guests[idx]['name'] ?? 'Guest'})',
    );
    await _persist();
    onDataMutatedForCloudSave?.call();

    return getGuestWithMatches(guestId);
  }

  static Future<GuestProfile> updateGuestContactInfo({
    required String guestId,
    required String name,
    String phone = '',
    String email = '',
  }) async {
    await ensureInitialized();
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw Exception('Client name cannot be empty.');
    }
    final trimmedPhone = phone.trim();
    final trimmedEmail = email.trim();

    final idx = _guests.indexWhere((g) => g['id']?.toString() == guestId);
    if (idx == -1) throw Exception('Guest not found');

    _guests[idx] = _normalizeGuestMap(_guests[idx]);
    final prevName = (_guests[idx]['name']?.toString() ?? '').trim();
    final nowIso = DateTime.now().toUtc().toIso8601String();

    _guests[idx] = _normalizeGuestMap(<String, dynamic>{
      ..._guests[idx],
      'name': trimmedName,
      'phone': trimmedPhone,
      'email': trimmedEmail,
      'updatedAt': nowIso,
    });

    // Keep saved notifications & same-day call calendar events aligned with updated contact info
    bool notifsChanged = false;
    for (var i = 0; i < _notifications.length; i++) {
      if (_notifications[i]['guestId']?.toString() != guestId) continue;
      final modelLbl =
          (_notifications[i]['vehicleModel']?.toString() ?? 'Vehicle').trim();
      _notifications[i] = <String, dynamic>{
        ..._notifications[i],
        'guestName': trimmedName,
        'guestPhone': trimmedPhone,
        if (prevName != trimmedName)
          'message': '$trimmedName - Match Found - $modelLbl',
      };
      notifsChanged = true;
    }
    if (notifsChanged) {
      MatchNotificationService.instance.hydratePersistedNotifications(
        _notifications.map(MatchAlertNotification.fromJson).toList(),
      );
    }

    bool calChanged = false;
    for (var i = 0; i < _calendarEvents.length; i++) {
      if (_calendarEvents[i]['guestId']?.toString() != guestId) continue;
      final curTitle = (_calendarEvents[i]['title']?.toString() ?? '').trim();
      final oldPrefix = 'Call $prevName';
      final nextTitle =
          (prevName.isNotEmpty && curTitle.startsWith(oldPrefix))
              ? 'Call $trimmedName${curTitle.substring(oldPrefix.length)}'
              : curTitle;
      var nextDesc = _calendarEvents[i]['description']?.toString() ?? '';
      if (prevName.isNotEmpty && prevName != trimmedName) {
        nextDesc =
            nextDesc.replaceFirst('Client: $prevName', 'Client: $trimmedName');
      }
      if (RegExp(r'^Phone:.*$', multiLine: true).hasMatch(nextDesc)) {
        nextDesc = nextDesc.replaceFirst(
          RegExp(r'^Phone:.*$', multiLine: true),
          trimmedPhone.isNotEmpty
              ? 'Phone: $trimmedPhone'
              : 'Phone: Not provided',
        );
      } else if (trimmedPhone.isNotEmpty) {
        nextDesc =
            nextDesc.isEmpty ? 'Phone: $trimmedPhone' : '$nextDesc\nPhone: $trimmedPhone';
      }
      if (RegExp(r'^Email:.*$', multiLine: true).hasMatch(nextDesc)) {
        nextDesc = nextDesc.replaceFirst(
          RegExp(r'^Email:.*$', multiLine: true),
          trimmedEmail.isNotEmpty
              ? 'Email: $trimmedEmail'
              : 'Email: Not provided',
        );
      } else if (trimmedEmail.isNotEmpty) {
        nextDesc =
            nextDesc.isEmpty ? 'Email: $trimmedEmail' : '$nextDesc\nEmail: $trimmedEmail';
      }
      _calendarEvents[i] = <String, dynamic>{
        ..._calendarEvents[i],
        'guestName': trimmedName,
        'guestPhone': trimmedPhone,
        'title': nextTitle,
        'description': nextDesc,
      };
      calChanged = true;
    }
    if (calChanged) {
      CalendarService.instance.hydratePersistedState(
        events: _calendarEvents.map(CalendarCallEvent.fromJson).toList(),
        permissionGranted: _settings['calendarPermissionGranted'] == true,
        promptDismissed: _settings['calendarPromptDismissed'] == true,
      );
    }

    _recordBackupSnapshotSync(
      label: 'Auto-Backup • Updated Contact ($trimmedName)',
    );
    await _persist();
    onDataMutatedForCloudSave?.call();
    return _hydrateGuest(_guests[idx]);
  }

  static Future<GuestProfile> addGuestNote({
    required String guestId,
    required String text,
  }) async {
    await ensureInitialized();
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw Exception('Note text cannot be empty.');
    }

    final idx = _guests.indexWhere((g) => g['id']?.toString() == guestId);
    if (idx == -1) throw Exception('Guest not found');

    _guests[idx] = _normalizeGuestMap(_guests[idx]);
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final newNote = <String, dynamic>{
      'id': 'note-${DateTime.now().microsecondsSinceEpoch}',
      'text': trimmed,
      'createdAt': nowIso,
    };

    final existingNotes = List<Map<String, dynamic>>.from(
      (_guests[idx]['clientNotes'] as List<dynamic>? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map)),
    );
    existingNotes.insert(0, newNote);

    _guests[idx] = _normalizeGuestMap(<String, dynamic>{
      ..._guests[idx],
      'clientNotes': existingNotes,
      'updatedAt': nowIso,
    });
    _recordBackupSnapshotSync(
      label: 'Auto-Backup • Added Note (${_guests[idx]['name'] ?? 'Guest'})',
    );
    await _persist();
    onDataMutatedForCloudSave?.call();
    return _hydrateGuest(_guests[idx]);
  }

  static Future<GuestProfile> deleteGuestNote({
    required String guestId,
    required String noteId,
  }) async {
    await ensureInitialized();
    final idx = _guests.indexWhere((g) => g['id']?.toString() == guestId);
    if (idx == -1) throw Exception('Guest not found');

    _guests[idx] = _normalizeGuestMap(_guests[idx]);
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final remainingNotes = List<Map<String, dynamic>>.from(
      (_guests[idx]['clientNotes'] as List<dynamic>? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .where((n) => n['id']?.toString() != noteId),
    );
    final deletedNoteIds = <String>{
      ...((_guests[idx]['deletedNoteIds'] as List<dynamic>?)
              ?.map((e) => e.toString()) ??
          const <String>[]),
      noteId,
    }.toList();

    _guests[idx] = _normalizeGuestMap(<String, dynamic>{
      ..._guests[idx],
      'clientNotes': remainingNotes,
      'deletedNoteIds': deletedNoteIds,
      'updatedAt': nowIso,
    });
    _recordBackupSnapshotSync(
      label: 'Auto-Backup • Removed Note (${_guests[idx]['name'] ?? 'Guest'})',
    );
    await _persist();
    onDataMutatedForCloudSave?.call();
    return _hydrateGuest(_guests[idx]);
  }

  /// Verifies a batch of VINs directly against live prestonmotor.com New & Pre-Owned/CPO
  /// Cosmos SRP endpoints (?Vin=V1,V2,...) in chunks of 50. Returns `verified: true` ONLY
  /// when every chunk succeeds on both New and Pre-Owned endpoints so offline/transient errors
  /// never delete cached vehicles.
  static Future<({bool verified, Map<String, Map<String, dynamic>> liveByVin})>
      _verifyVinsOnWebsiteRaw(Iterable<String> rawVins) async {
    final uniqueVins = <String>{
      for (final raw in rawVins)
        raw.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), ''),
    }.where((v) => v.length >= 8).toList();
    if (uniqueVins.isEmpty) {
      return (verified: true, liveByVin: <String, Map<String, dynamic>>{});
    }

    if (_mockWebsiteVinsVerifier != null) {
      final mocked = await _mockWebsiteVinsVerifier!(uniqueVins);
      if (mocked == null) {
        return (verified: false, liveByVin: <String, Map<String, dynamic>>{});
      }
      final normalized = <String, Map<String, dynamic>>{};
      for (final entry in mocked.entries) {
        normalized[entry.key.trim().toUpperCase()] = entry.value;
      }
      return (verified: true, liveByVin: normalized);
    }

    if (kIsWeb) {
      try {
        final catalog = await fetchEntirePrestonCatalog(forceRefresh: true);
        if (catalog.isEmpty) {
          return (verified: false, liveByVin: <String, Map<String, dynamic>>{});
        }
        final wanted = uniqueVins.toSet();
        final byVin = <String, Map<String, dynamic>>{};
        for (final v in catalog) {
          final clean = (v['vin']?.toString() ?? '').trim().toUpperCase();
          if (wanted.contains(clean)) {
            byVin[clean] = v;
          }
        }
        return (verified: true, liveByVin: byVin);
      } catch (_) {
        return (verified: false, liveByVin: <String, Map<String, dynamic>>{});
      }
    }

    final liveByVin = <String, Map<String, dynamic>>{};
    const chunkSize = 50;
    final client = http.Client();
    try {
      await _refreshPrestonConfig(client);
      for (var i = 0; i < uniqueVins.length; i += chunkSize) {
        final end = (i + chunkSize < uniqueVins.length)
            ? i + chunkSize
            : uniqueVins.length;
        final vinParam = uniqueVins.sublist(i, end).join(',');
        bool newOk = false;
        bool usedOk = false;

        final results = await Future.wait([
          _querySingleCosmosPage(
            client,
            _newPageId,
            {'Vin': vinParam},
            1,
            onHttpSuccess: () => newOk = true,
          ),
          _querySingleCosmosPage(
            client,
            _usedPageId,
            {'Vin': vinParam},
            1,
            onHttpSuccess: () => usedOk = true,
          ),
        ]);

        if (!newOk || !usedOk) {
          return (verified: false, liveByVin: <String, Map<String, dynamic>>{});
        }

        final verifiedVehicles = <Map<String, dynamic>>[
          ...results[0].vehicles,
          ...results[1].vehicles,
        ];
        await _enrichLincolnVehiclesFromVdp(client, verifiedVehicles);
        for (final v in verifiedVehicles) {
          final cleanVin = (v['vin']?.toString() ?? '').trim().toUpperCase();
          if (cleanVin.isNotEmpty) {
            liveByVin[cleanVin] = v;
          }
        }
      }
      return (verified: true, liveByVin: liveByVin);
    } catch (_) {
      return (verified: false, liveByVin: <String, Map<String, dynamic>>{});
    } finally {
      client.close();
    }
  }

  static Future<int> _purgeConfirmedDelistedVinsAcrossAllSearches(
    Iterable<String> candidateGoneVins,
    String nowIso,
  ) async {
    final res = await _verifyVinsOnWebsiteRaw(candidateGoneVins);
    if (!res.verified) return 0;

    final trulyGone = <String>{
      for (final v in candidateGoneVins)
        if (v.trim().length >= 8 &&
            !res.liveByVin.containsKey(v.trim().toUpperCase()))
          v.trim().toUpperCase(),
    };
    if (trulyGone.isEmpty) return 0;

    for (final goneVin in trulyGone) {
      _delistedWebsiteVins[goneVin] = nowIso;
    }
    _capDelistedWebsiteVinsSync();

    final affectedGuests = <String>{};
    int removedOtherMatches = 0;
    _matches.removeWhere((m) {
      final mv = (m['vin']?.toString() ?? '').trim().toUpperCase();
      if (trulyGone.contains(mv)) {
        final gid = (m['guestId']?.toString() ?? '').trim();
        if (gid.isNotEmpty) affectedGuests.add(gid);
        removedOtherMatches++;
        return true;
      }
      return false;
    });

    if (affectedGuests.isNotEmpty) {
      for (var i = 0; i < _guests.length; i++) {
        final gid = (_guests[i]['id']?.toString() ?? '').trim();
        if (affectedGuests.contains(gid)) {
          _guests[i] = <String, dynamic>{
            ..._guests[i],
            'updatedAt': nowIso,
          };
        }
      }
    }
    return removedOtherMatches;
  }

  /// Verifies stored found vehicles (for a single [guestId] or across ALL searches) directly
  /// against live prestonmotor.com inventory and removes any vehicle no longer on the website.
  static Future<
      ({
        bool verified,
        int removedCount,
        List<String> removedVins,
      })> verifyStoredMatchesOnWebsite({
    String? guestId,
    bool force = false,
    bool suppressCloudAutoSave = false,
    bool skipRecallWatchCheck = false,
    @visibleForTesting Set<String>? mockLiveWebsiteVins,
  }) async {
    await ensureInitialized();
    final now = DateTime.now();
    if (guestId == null &&
        !force &&
        mockLiveWebsiteVins == null &&
        _mockWebsiteVinsVerifier == null &&
        _lastGlobalWebsiteReconcileAt != null &&
        now.difference(_lastGlobalWebsiteReconcileAt!) <
            const Duration(seconds: 45)) {
      return (verified: true, removedCount: 0, removedVins: const <String>[]);
    }

    final scopedMatches = (guestId != null
            ? _matches.where((m) => m['guestId']?.toString() == guestId)
            : _matches)
        .where((m) => !_isThirdPartyMatchMap(m))
        .toList();

    if (scopedMatches.isEmpty) {
      if (guestId == null) _lastGlobalWebsiteReconcileAt = now;
      return (verified: true, removedCount: 0, removedVins: const <String>[]);
    }

    final uniqueVins = <String>{
      for (final m in scopedMatches)
        if ((m['vin']?.toString() ?? '').trim().isNotEmpty)
          m['vin'].toString().trim().toUpperCase(),
    }.toList();

    bool verified = false;
    Map<String, Map<String, dynamic>> liveByVin = {};
    final hasLiveCardDetails = mockLiveWebsiteVins == null;

    if (mockLiveWebsiteVins != null) {
      verified = true;
      for (final v in mockLiveWebsiteVins) {
        final clean = v.trim().toUpperCase();
        if (clean.isNotEmpty) liveByVin[clean] = const <String, dynamic>{};
      }
    } else {
      final rawRes = await _verifyVinsOnWebsiteRaw(uniqueVins);
      verified = rawRes.verified;
      liveByVin = rawRes.liveByVin;
    }

    if (!verified) {
      return (verified: false, removedCount: 0, removedVins: const <String>[]);
    }

    if (guestId == null) {
      _lastGlobalWebsiteReconcileAt = DateTime.now();
    }

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final delistedSet = <String>{
      for (final vin in uniqueVins)
        if (!liveByVin.containsKey(vin)) vin,
    };
    final affectedGuestIds = <String>{
      for (final m in scopedMatches)
        if ((m['guestId']?.toString() ?? '').trim().isNotEmpty)
          m['guestId'].toString().trim(),
    };

    for (final goneVin in delistedSet) {
      _delistedWebsiteVins[goneVin] = nowIso;
    }
    for (final liveVin in liveByVin.keys) {
      _delistedWebsiteVins.remove(liveVin);
    }
    _capDelistedWebsiteVinsSync();

    int removedCount = 0;
    if (delistedSet.isNotEmpty) {
      _matches.removeWhere((m) {
        if (_isThirdPartyMatchMap(m)) return false;
        final mv = (m['vin']?.toString() ?? '').trim().toUpperCase();
        if (delistedSet.contains(mv)) {
          final gid = (m['guestId']?.toString() ?? '').trim();
          if (gid.isNotEmpty) affectedGuestIds.add(gid);
          removedCount++;
          return true;
        }
        return false;
      });
    }

    // Refresh live price/mileage/location and lastSeenAt on vehicles confirmed still on the website
    for (var i = 0; i < _matches.length; i++) {
      if (_isThirdPartyMatchMap(_matches[i])) continue;
      final mv = (_matches[i]['vin']?.toString() ?? '').trim().toUpperCase();
      final liveCard = liveByVin[mv];
      if (liveCard == null) continue;
      if (hasLiveCardDetails && liveCard.isNotEmpty) {
        final existingTrim = (_matches[i]['trim']?.toString() ?? '').trim();
        final liveTrim = (liveCard['trim']?.toString() ?? '').trim();
        final isLinc = NaturalLanguageVehicleParser.isLincolnContext(
          make: (liveCard['make'] ?? _matches[i]['make'] ?? '').toString(),
          model: (liveCard['model'] ?? _matches[i]['model'] ?? '').toString(),
          title: (liveCard['title'] ?? _matches[i]['title'] ?? '').toString(),
          trim: '$existingTrim $liveTrim',
        );
        final existingLinc = isLinc
            ? NaturalLanguageVehicleParser.parseLincolnTrimDescriptor(
                existingTrim,
                lincolnContext: true,
              )
            : null;
        final liveLinc = isLinc
            ? NaturalLanguageVehicleParser.parseLincolnTrimDescriptor(
                liveTrim,
                lincolnContext: true,
              )
            : null;
        final keepExistingGranularTrim = existingLinc?.level != null &&
            liveLinc?.level == null;
        final resolvedTrim = keepExistingGranularTrim
            ? existingTrim
            : (liveTrim.isNotEmpty ? liveTrim : existingTrim);
        final baseTitle = ((liveCard['title']?.toString() ?? '').trim().isNotEmpty &&
                !keepExistingGranularTrim)
            ? liveCard['title'].toString().trim()
            : (_matches[i]['title']?.toString() ?? '').trim();
        final resolvedTitle = isLinc
            ? NaturalLanguageVehicleParser.upgradeLincolnTitleWithGranularTrim(
                baseTitle,
                resolvedTrim,
              )
            : baseTitle;
        _matches[i] = <String, dynamic>{
          ..._matches[i],
          if (resolvedTrim.isNotEmpty) 'trim': resolvedTrim,
          if (resolvedTitle.isNotEmpty) 'title': resolvedTitle,
          'price': liveCard['price'] ?? _matches[i]['price'],
          'msrp': liveCard['msrp'] ?? _matches[i]['msrp'],
          'dealerFee': liveCard['dealerFee'] ?? _matches[i]['dealerFee'],
          'location': (liveCard['location']?.toString() ?? '').isNotEmpty
              ? liveCard['location']
              : _matches[i]['location'],
          'mileage': liveCard['mileage'] ?? _matches[i]['mileage'],
          if ((liveCard['transmission']?.toString() ?? '').isNotEmpty)
            'transmission': liveCard['transmission'],
          if ((liveCard['photoUrl']?.toString() ?? '').isNotEmpty)
            'photoUrl': liveCard['photoUrl'],
          if ((liveCard['listingUrl']?.toString() ?? '').isNotEmpty)
            'listingUrl': liveCard['listingUrl'],
          'lastSeenAt': nowIso,
        };
      } else {
        _matches[i] = <String, dynamic>{
          ..._matches[i],
          'lastSeenAt': nowIso,
        };
      }
    }

    for (final gid in affectedGuestIds) {
      removedCount += _pruneNonMatchingMatchesForGuestSync(gid);
    }

    if (removedCount > 0) {
      for (var i = 0; i < _guests.length; i++) {
        final gid = (_guests[i]['id']?.toString() ?? '').trim();
        if (affectedGuestIds.contains(gid)) {
          _guests[i] = <String, dynamic>{
            ..._guests[i],
            'updatedAt': nowIso,
          };
        }
      }
      await _persist();
      if (!suppressCloudAutoSave && !_isRunningBatch) {
        onDataMutatedForCloudSave?.call();
      }
    }

    if (!skipRecallWatchCheck &&
        (mockLiveWebsiteVins == null ||
            NhtsaRecallService.hasMockCheckHandler)) {
      await evaluateActiveRecallWatches(guestId: guestId, force: force);
    }

    return (
      verified: true,
      removedCount: removedCount,
      removedVins: delistedSet.toList(),
    );
  }

  static Future<
      ({
        GuestProfile guest,
        List<VehicleMatch> matches,
        String summary,
      })> runSearchForSingleGuest(
    String guestId, {
    String slotLabel = 'On-Demand Gemini Search',
    String? onlyTargetId,
    bool isInitialSearch = false,
    bool isSeedSearch = false,
    bool skipRecallWatchCheck = false,
    Map<String, Map<String, dynamic>>? preservedMatchesByVin,
    List<Map<String, dynamic>>? offlineFallbackTargetMatches,
    bool offlineStrictMissingSpecs = false,
    @visibleForTesting List<Map<String, dynamic>>? mockCandidatesOverride,
  }) async {
    await ensureInitialized();
    final idx = _guests.indexWhere((g) => g['id']?.toString() == guestId);
    if (idx == -1) throw Exception('Guest not found');

    // Determine BEFORE updating lastSearchedAt whether this client already completed their initial search.
    // Notifications are ONLY emitted for new VIN matches discovered AFTER the initial search!
    final hadCompletedInitialSearch = !isInitialSearch &&
        ((_guests[idx]['initialSearchCompleted'] == true) ||
            ((_guests[idx]['lastSearchedAt']?.toString() ?? '')
                .trim()
                .isNotEmpty));

    // Ensure normalized specs across all vehicleTargets are persisted
    _guests[idx] = _normalizeGuestMap(_guests[idx]);
    final guest = _hydrateGuest(_guests[idx]);
    final allTargets = guest.effectiveTargets;
    final targetsToRun = onlyTargetId != null
        ? allTargets.where((t) => t.id == onlyTargetId).toList()
        : allTargets;

    if (targetsToRun.isEmpty) {
      final unchanged = await getGuestWithMatches(guestId);
      return (
        guest: unchanged.guest,
        matches: unchanged.matches,
        summary: 'No vehicle criteria found to search.',
      );
    }

    int totalCandidatesScanned = 0;
    bool anyLiveFetchSucceeded = false;
    final succeededTargetIds = <String>{};
    final scannedCandidateVinsUpper = <String>{};
    final bestByVin = <String, Map<String, dynamic>>{};
    final targetSummaries = <String>[];

    for (final target in targetsToRun) {
      final specGuest = _buildSingleTargetGuestSpec(guest, target);
      List<Map<String, dynamic>> candidates;
      if (mockCandidatesOverride != null) {
        candidates = mockCandidatesOverride;
        anyLiveFetchSucceeded = true;
        succeededTargetIds.add(target.id);
      } else {
        final fetchRes = await _fetchPrestonCandidatesWithMeta(specGuest);
        candidates = fetchRes.vehicles;
        if (fetchRes.fetchSucceeded) {
          anyLiveFetchSucceeded = true;
          succeededTargetIds.add(target.id);
        }
      }
      for (final c in candidates) {
        final cv = (c['vin']?.toString() ?? '').trim().toUpperCase();
        if (cv.isNotEmpty) scannedCandidateVinsUpper.add(cv);
      }

      final eval = await _evaluateCandidates(specGuest, candidates);
      totalCandidatesScanned += candidates.length;
      targetSummaries.add('${target.label}: ${eval.matches.length} match(es)');

      for (final item in eval.matches) {
        final v = item['vehicle'] as Map<String, dynamic>;
        final vin = v['vin']?.toString() ?? '';
        if (vin.isEmpty) continue;
        final prev = bestByVin[vin];
        final score = (item['matchScore'] as num?)?.toInt() ?? 85;
        final prevScore = (prev?['matchScore'] as num?)?.toInt() ?? 0;
        if (prev == null || score >= prevScore) {
          bestByVin[vin] = <String, dynamic>{
            ...item,
            'targetId': target.id,
            'targetLabel': target.label,
          };
        }
      }
    }

    final nowIso = DateTime.now().toUtc().toIso8601String();

    // Index existing + preserved matches for O(1) VIN lookup when saving 1,000+ matches
    final existingByVin = <String, Map<String, dynamic>>{
      ...?preservedMatchesByVin,
    };
    for (final m in _matches) {
      if (m['guestId']?.toString() == guestId) {
        final v = m['vin']?.toString() ?? '';
        if (v.isNotEmpty) existingByVin[v] = m;
      }
    }

    final seenSet = <String>{
      ...existingByVin.keys,
      ...((_guests[idx]['seenMatchVins'] as List<dynamic>?)
              ?.map((e) => e.toString().trim())
              .where((s) => s.isNotEmpty) ??
          const <String>[]),
    };
    final scheduledCallSet = <String>{
      ...((_guests[idx]['scheduledCallVins'] as List<dynamic>?)
              ?.map((e) => e.toString().trim())
              .where((s) => s.isNotEmpty) ??
          const <String>[]),
    };
    final existingNotifKeys = <String>{
      for (final n in _notifications)
        if (n['alertType']?.toString() != 'recall_fix_available')
          '${n['guestId']?.toString() ?? ''}::${n['vin']?.toString() ?? ''}',
    };
    final createdAlerts = <MatchAlertNotification>[];
    final vehiclesNeedingCallEvent = <Map<String, dynamic>>[];
    final calPermGranted = CalendarService.instance.permissionGranted;
    final canPruneLive = anyLiveFetchSucceeded || mockCandidatesOverride != null;
    final removedGuestVinsUpper = <String>{};
    final matchedVinsUpper = <String>{
      for (final k in bestByVin.keys)
        if (k.trim().isNotEmpty) k.trim().toUpperCase(),
    };

    if (canPruneLive) {
      if (preservedMatchesByVin != null) {
        for (final entry in preservedMatchesByVin.entries) {
          if (_isThirdPartyMatchMap(entry.value) ||
              (_isManuallyLinkedMap(entry.value) &&
                  _isSelectedCandidateMap(entry.value))) {
            continue;
          }
          final upper = entry.key.trim().toUpperCase();
          if (upper.isNotEmpty && !matchedVinsUpper.contains(upper)) {
            removedGuestVinsUpper.add(upper);
          }
        }
      }

      if (onlyTargetId != null) {
        final validTargetIds = allTargets.map((t) => t.id).toSet();
        final isPrimaryTarget =
            allTargets.isNotEmpty && allTargets.first.id == onlyTargetId;
        // Keep matches belonging to the guest's other vehicle targets, selected third-party candidates, & manually linked candidates
        _matches.removeWhere((m) {
          if (m['guestId']?.toString() != guestId) return false;
          final mVin = (m['vin']?.toString() ?? '').trim();
          if (_isThirdPartyMatchMap(m)) {
            if (!_isSelectedCandidateMap(m)) return true;
            return bestByVin.containsKey(mVin);
          }
          if (_isManuallyLinkedMap(m) && _isSelectedCandidateMap(m)) {
            return bestByVin.containsKey(mVin);
          }
          if (allTargets.length <= 1) {
            if (mVin.isNotEmpty && !matchedVinsUpper.contains(mVin.toUpperCase())) {
              removedGuestVinsUpper.add(mVin.toUpperCase());
            }
            return true;
          }
          final mTarget = (m['targetId']?.toString() ?? '').trim();
          final shouldRemove = mTarget == onlyTargetId ||
              (isPrimaryTarget && mTarget.isEmpty) ||
              (mTarget.isNotEmpty && !validTargetIds.contains(mTarget)) ||
              bestByVin.containsKey(mVin);
          if (shouldRemove &&
              mVin.isNotEmpty &&
              !matchedVinsUpper.contains(mVin.toUpperCase())) {
            removedGuestVinsUpper.add(mVin.toUpperCase());
          }
          return shouldRemove;
        });
      } else {
        // Full scan across all vehicleTargets: rebuild Preston matches while preserving selected third-party & manually linked candidates
        _matches.removeWhere((m) {
          if (m['guestId']?.toString() != guestId) return false;
          final mVin = (m['vin']?.toString() ?? '').trim();
          if (_isThirdPartyMatchMap(m)) {
            if (!_isSelectedCandidateMap(m)) return true;
            return bestByVin.containsKey(mVin);
          }
          if (_isManuallyLinkedMap(m) && _isSelectedCandidateMap(m)) {
            return bestByVin.containsKey(mVin);
          }
          final upper = mVin.toUpperCase();
          if (upper.isNotEmpty && !matchedVinsUpper.contains(upper)) {
            removedGuestVinsUpper.add(upper);
          }
          return true;
        });
      }

      int seq = 0;
      for (final item in bestByVin.values) {
        final v = item['vehicle'] as Map<String, dynamic>;
        final vin = v['vin']?.toString() ?? '';
        if (vin.isEmpty) continue;
        seq++;

        _delistedWebsiteVins.remove(vin.trim().toUpperCase());

        final isBrandNewVin = !seenSet.contains(vin);
        seenSet.add(vin);

        final needsCallEvent = !scheduledCallSet.contains(vin);
        scheduledCallSet.add(vin);
        if (!isSeedSearch && calPermGranted && needsCallEvent) {
          vehiclesNeedingCallEvent.add(Map<String, dynamic>.from(v));
        }

        final prev = existingByVin[vin];
        _matches.add({
          'id': prev?['id'] ??
              'match-${DateTime.now().microsecondsSinceEpoch}-$seq-$vin',
          'guestId': guestId,
          'vin': vin,
          'stockNumber': v['stockNumber'] ?? '',
          'title': v['title'] ?? '',
          'year': v['year'],
          'make': v['make'] ?? '',
          'model': v['model'] ?? '',
          'trim': v['trim'] ?? '',
          'condition': v['condition'] ?? '',
          'price': v['price'],
          'msrp': v['msrp'],
          'dealerFee': v['dealerFee'],
          'location': v['location'] ?? 'Preston Automotive Group',
          'mileage': v['mileage'] ?? 0,
          'drivetrain': v['drivetrain'] ?? '',
          'transmission': v['transmission'] ?? '',
          'engine': v['engine'] ?? '',
          'doors': v['doors'] ?? '',
          'bedLength': v['bedLength'] ?? '',
          'bodyStyle': v['bodyStyle'] ?? '',
          'commentsSummary': v['commentsSummary'] ?? '',
          'exteriorColor': v['exteriorColor'] ?? '',
          'interiorColor': v['interiorColor'] ?? '',
          'photoUrl': v['photoUrl'] ?? '',
          'listingUrl': v['listingUrl'] ?? _prestonBase,
          'matchedFeatures': item['matchedFeatures'] ?? const <String>[],
          'allHighlights': v['highlights'] ?? const <String>[],
          'agentSummary': item['agentSummary'] ?? '',
          'matchScore': item['matchScore'] ?? 85,
          'foundAt': prev?['foundAt'] ?? nowIso,
          'searchSlot': prev?['searchSlot'] ?? slotLabel,
          'lastSeenAt': nowIso,
          'targetId': item['targetId'] ?? '',
          'targetLabel': item['targetLabel'] ?? '',
          'isSelectedCandidate': prev?['isSelectedCandidate'] == true ||
              prev?['isSelectedCandidate'] == 1,
          'selectedAt': prev?['selectedAt'],
          'selectedUpdatedAt': prev?['selectedUpdatedAt'],
          if (_isManuallyLinkedMap(prev)) 'isManuallyLinked': true,
          'isOnRecallWatch': _isRecallWatchMap(prev),
          if (prev?['recallWatchAddedAt'] != null)
            'recallWatchAddedAt': prev?['recallWatchAddedAt'],
          if (prev?['recallWatchUpdatedAt'] != null)
            'recallWatchUpdatedAt': prev?['recallWatchUpdatedAt'],
          if ((prev?['recallWatchStatus']?.toString() ?? '').isNotEmpty)
            'recallWatchStatus': prev?['recallWatchStatus'],
          if ((prev?['recallWatchSummary']?.toString() ?? '').isNotEmpty)
            'recallWatchSummary': prev?['recallWatchSummary'],
          if (prev?['recallWatchCampaigns'] != null)
            'recallWatchCampaigns': prev?['recallWatchCampaigns'],
          if (prev?['recallWatchLastCheckedAt'] != null)
            'recallWatchLastCheckedAt': prev?['recallWatchLastCheckedAt'],
          if (prev?['recallWatchFixNotifiedAt'] != null)
            'recallWatchFixNotifiedAt': prev?['recallWatchFixNotifiedAt'],
        });

        // Fire OS notification ONLY when a brand-new VIN is discovered AFTER initial search
        final notifKey = '$guestId::$vin';
        if (isBrandNewVin &&
            hadCompletedInitialSearch &&
            existingNotifKeys.add(notifKey)) {
          final makeStr = v['make']?.toString() ?? '';
          final modelStr = v['model']?.toString() ?? '';
          final titleStr = v['title']?.toString() ?? '';
          final modelLabel = MatchAlertNotification.extractVehicleModelLabel(
            make: makeStr,
            model: modelStr,
            title: titleStr,
          );
          final message = MatchAlertNotification.formatMessage(
            clientName: guest.name,
            make: makeStr,
            model: modelStr,
            title: titleStr,
          );
          final alert = MatchAlertNotification(
            id: 'notif-${DateTime.now().microsecondsSinceEpoch}-$seq-$vin',
            guestId: guestId,
            guestName: guest.name,
            guestPhone: guest.phone,
            vin: vin,
            vehicleModel: modelLabel,
            vehicleTitle: titleStr,
            message: message,
            location:
                v['location']?.toString() ?? 'Preston Automotive Group',
            price: (v['price'] as num?)?.toDouble(),
            createdAt: nowIso,
            read: false,
          );
          _notifications.insert(0, alert.toJson());
          createdAlerts.add(alert);
        }
      }

      // If any previously found VIN disappeared from website inventory, remove it across ALL searches too
      final missingFromCandidates = removedGuestVinsUpper
          .where((v) => !scannedCandidateVinsUpper.contains(v))
          .toList();
      if (missingFromCandidates.isNotEmpty) {
        if (mockCandidatesOverride != null) {
          for (final goneVin in missingFromCandidates) {
            _delistedWebsiteVins[goneVin] = nowIso;
          }
          _capDelistedWebsiteVinsSync();
          _matches.removeWhere((m) {
            final mv = (m['vin']?.toString() ?? '').trim().toUpperCase();
            return missingFromCandidates.contains(mv);
          });
        } else {
          await _purgeConfirmedDelistedVinsAcrossAllSearches(
            missingFromCandidates,
            nowIso,
          );
        }
      }

      // When scanning a single target on a multi-target guest, also verify sibling targets' stored matches
      if (onlyTargetId != null &&
          allTargets.length > 1 &&
          mockCandidatesOverride == null) {
        await verifyStoredMatchesOnWebsite(
          guestId: guestId,
          force: true,
          suppressCloudAutoSave: true,
        );
      }
    } else if (offlineFallbackTargetMatches != null &&
        targetsToRun.length == 1) {
      // Device is offline during Edit Search: keep ONLY cached vehicles that still satisfy the edited criteria
      final editedTarget = targetsToRun.first;
      for (final cached in offlineFallbackTargetMatches) {
        if (doesStoredMatchSatisfyTarget(
          cached,
          editedTarget,
          strictMissingSpecs: offlineStrictMissingSpecs,
        )) {
          _matches.add(<String, dynamic>{
            ...cached,
            'targetId': editedTarget.id,
            'targetLabel': editedTarget.label,
            'lastSeenAt': nowIso,
          });
        }
      }
    }

    // Always prune any remaining stored matches that no longer satisfy the guest's current targets
    _pruneNonMatchingMatchesForGuestSync(guestId);

    final activeGuestMatches =
        _matches.where((m) => m['guestId']?.toString() == guestId).toList();
    final locCount = canPruneLive
        ? bestByVin.values
            .map((m) => (m['vehicle'] as Map)['location']?.toString() ?? '')
            .toSet()
            .length
        : activeGuestMatches
            .map((m) => m['location']?.toString() ?? '')
            .toSet()
            .length;
    final summaryText = (!canPruneLive && offlineFallbackTargetMatches != null)
        ? 'Updated criteria to ${targetsToRun.first.label}; filtered cached matches to ${activeGuestMatches.length} qualifying vehicle(s) across $locCount Preston location(s).'
        : (targetsToRun.length > 1
            ? 'Scanned ${targetsToRun.length} vehicle criteria (${targetSummaries.join(' • ')}) — ${bestByVin.length} match(es) across $locCount Preston location(s).'
            : 'Scanned $totalCandidatesScanned live prestonmotor.com vehicles for ${targetsToRun.first.label}; verified ${bestByVin.length} match(es) across $locCount Preston location(s).');

    final updatedTargetMaps = List<Map<String, dynamic>>.from(
      (_guests[idx]['vehicleTargets'] as List<dynamic>? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map)),
    ).map((tm) {
      final tid = (tm['id']?.toString() ?? '').trim();
      if (canPruneLive && succeededTargetIds.contains(tid)) {
        return <String, dynamic>{
          ...tm,
          'lastSearchedAt': nowIso,
        };
      }
      return tm;
    }).toList();

    final isFullGuestScan = canPruneLive &&
        (onlyTargetId == null || allTargets.length <= 1) &&
        allTargets.every((t) => succeededTargetIds.contains(t.id));

    _guests[idx] = {
      ..._guests[idx],
      'vehicleTargets': updatedTargetMaps,
      'initialSearchCompleted': true,
      'seenMatchVins': seenSet.toList(),
      'scheduledCallVins': scheduledCallSet.toList(),
      'lastSearchedAt': nowIso,
      if (isFullGuestScan) 'lastFullScanAt': nowIso,
      'lastSearchSummary': summaryText,
      'updatedAt': nowIso,
    };

    if (!isSeedSearch &&
        calPermGranted &&
        vehiclesNeedingCallEvent.isNotEmpty) {
      final freshGuest = _hydrateGuest(_guests[idx]);
      final todayEventDate =
          CalendarCallEvent.computeSameDaySlot(DateTime.now()).eventDate;
      final alreadyHasTodayEvent = CalendarService.instance.events.any(
        (e) => e.guestId == guestId && e.eventDate == todayEventDate,
      );

      final callSheetVehicles = <Map<String, dynamic>>[
        ...vehiclesNeedingCallEvent,
      ];
      if (alreadyHasTodayEvent) {
        final includedVins = <String>{
          for (final v in callSheetVehicles) v['vin']?.toString() ?? '',
        };
        for (final m in _matches) {
          if (m['guestId']?.toString() != guestId) continue;
          final mVin = m['vin']?.toString() ?? '';
          if (mVin.isEmpty || !includedVins.add(mVin)) continue;
          callSheetVehicles.add(Map<String, dynamic>.from(m));
        }
      }

      await CalendarService.instance.scheduleSameDayCallForGuest(
        guest: freshGuest,
        matchedVehicles: callSheetVehicles,
        timeZone: _settings['timezone']?.toString() ?? 'America/New_York',
      );
      _calendarEvents =
          CalendarService.instance.events.map((e) => e.toJson()).toList();
    }

    await _persist();
    if (createdAlerts.isNotEmpty) {
      await MatchNotificationService.instance
          .dispatchNewNotifications(createdAlerts);
    }
    if (!isSeedSearch &&
        !skipRecallWatchCheck &&
        !_isMorning730SearchSlot(slotLabel)) {
      await evaluateActiveRecallWatches(guestId: guestId, force: true);
    }
    if (!_isRunningBatch) {
      onDataMutatedForCloudSave?.call();
    }

    final updated = await getGuestWithMatches(guestId);
    return (
      guest: updated.guest,
      matches: updated.matches,
      summary: summaryText,
    );
  }

  static String _cleanKeywordFromNotes(String notes) {
    if (notes.trim().isEmpty) return '';
    return notes
        .split(RegExp(r'[.,;\n]'))
        .first
        .replaceAll(
          RegExp(
            r'\b(?:between|from)\s+\$?\s*\d+(?:,\d{3})*(?:\.\d+)?\s*(?:k|thousand)?\s+(?:and|to|through|thru)\s+\$?\s*\d+(?:,\d{3})*(?:\.\d+)?\s*(?:k|thousand)?\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'\b(?:under|below|max(?:\s+price)?|maximum(?:\s+price)?|up\s+to|less\s+than|no\s+more\s+than|around|budget(?:\s+of)?|over|above|min(?:\s+price)?|minimum(?:\s+price)?|at\s+least|more\s+than|starting\s+(?:at|from))\s*\$?\s*\d+(?:,\d{3})*(?:\.\d+)?\s*(?:k|thousand)?\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(r'\$\s*\d+(?:,\d{3})*(?:\.\d+)?\s*(?:k|thousand)?\s*\+?',
              caseSensitive: false),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'\b(?:pickup\s+trucks?|pickups?|trucks?|suvs?|cuvs?|crossovers?|sport\s+utility(?:\s+vehicles?)?|cargo\s+vans?|passenger\s+vans?|work\s+vans?|minivans?|vans?|sedans?|coupes?|hatchbacks?|convertibles?|wagons?|cars?|new|used|pre-owned|certified|cpo|4wd|4x4|awd|fwd|rwd|automatic|manual)\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
              r'\b(?:looking\s+for|wants?|needs?|targeting|a|an|the|at|in|with)\b',
              caseSensitive: false),
          ' ',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static Future<void> _refreshPrestonConfig(
    http.Client client, {
    bool force = false,
  }) async {
    final now = DateTime.now();
    if (!force &&
        _configFetchedAt != null &&
        now.difference(_configFetchedAt!) < const Duration(hours: 6)) {
      return;
    }
    try {
      final results = await Future.wait([
        client
            .get(
              Uri.parse('$_prestonBase/searchnew.aspx'),
              headers: const {
                'User-Agent':
                    'Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36',
              },
            )
            .timeout(const Duration(seconds: 10)),
        client
            .get(
              Uri.parse('$_prestonBase/searchused.aspx'),
              headers: const {
                'User-Agent':
                    'Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36',
              },
            )
            .timeout(const Duration(seconds: 10)),
      ]);

      Map<String, dynamic>? extractSrpModel(String html) {
        final m = RegExp(
          r'''id=["']dlron-srp-model["'][^>]*>([\s\S]*?)</script>''',
          caseSensitive: false,
        ).firstMatch(html);
        if (m == null) return null;
        final raw = jsonDecode((m.group(1) ?? '').trim());
        return raw is Map ? Map<String, dynamic>.from(raw) : null;
      }

      final newModel =
          results[0].statusCode == 200 ? extractSrpModel(results[0].body) : null;
      final usedModel =
          results[1].statusCode == 200 ? extractSrpModel(results[1].body) : null;

      _dealerId = _asInt(newModel?['DealerId']) ??
          _asInt(usedModel?['DealerId']) ??
          _dealerId;
      _newPageId = _asInt(newModel?['PageId']) ?? _newPageId;
      _usedPageId = _asInt(usedModel?['PageId']) ?? _usedPageId;
      _configFetchedAt = now;
    } catch (_) {
      _configFetchedAt = now;
    }
  }

  static Future<List<Map<String, dynamic>>> _fetchPrestonCandidates(
    GuestProfile guest,
  ) async {
    final res = await _fetchPrestonCandidatesWithMeta(guest);
    return res.vehicles;
  }

  static Future<({List<Map<String, dynamic>> vehicles, bool fetchSucceeded})>
      _fetchPrestonCandidatesWithMeta(GuestProfile guest) async {
    final normalizedSpec = NaturalLanguageVehicleParser.parseCriteriaMap({
      'condition': guest.condition,
      'vehicleType': guest.vehicleType,
      'minYear': guest.minYear,
      'maxYear': guest.maxYear,
      'make': guest.make,
      'model': guest.model,
      'trim': guest.trim,
      'bedLength': guest.bedLength,
      'cabStyle': guest.cabStyle,
      'engineSpec': guest.engineSpec,
      'minPrice': guest.minPrice,
      'maxPrice': guest.maxPrice,
      'maxMileage': guest.maxMileage,
      'drivetrain': guest.drivetrain,
      'transmission': guest.transmission,
      'exteriorColor': guest.exteriorColor,
      'features': guest.features,
      'notes': guest.notes,
    });

    final cond =
        (normalizedSpec['condition']?.toString() ?? 'Any').toLowerCase();
    final specificRaw = guest.specificVinOrStock.trim();

    if (_mockPrestonCatalogForTest != null) {
      return (vehicles: _mockPrestonCatalogForTest!, fetchSucceeded: true);
    }

    if (kIsWeb || (specificRaw.isNotEmpty && _cachedFullCatalog.isNotEmpty)) {
      final catalog = await fetchEntirePrestonCatalog();
      if (catalog.isEmpty) {
        return (vehicles: const <Map<String, dynamic>>[], fetchSucceeded: false);
      }
      if (cond == 'new') {
        return (
          vehicles: catalog
              .where((v) =>
                  (v['condition']?.toString() ?? '').toLowerCase() == 'new')
              .toList(),
          fetchSucceeded: true,
        );
      }
      if (cond == 'pre-owned' ||
          cond == 'used' ||
          cond == 'cpo' ||
          cond == 'certified pre-owned') {
        return (
          vehicles: catalog
              .where((v) =>
                  (v['condition']?.toString() ?? '').toLowerCase() != 'new')
              .toList(),
          fetchSucceeded: true,
        );
      }
      return (vehicles: catalog, fetchSucceeded: true);
    }

    if (specificRaw.isNotEmpty) {
      final cleanQ = InventoryQueryHelper.cleanOptionalVinOrStock(specificRaw);
      final cleanAlnum = cleanQ.replaceAll(RegExp(r'[^A-Z0-9]'), '');
      final byVinSpecific = <String, Map<String, dynamic>>{};
      bool okSpecific = false;
      final client = http.Client();
      try {
        await _refreshPrestonConfig(client);
        final pids = cond == 'new'
            ? <int>[_newPageId]
            : (cond == 'pre-owned' ||
                    cond == 'used' ||
                    cond == 'cpo' ||
                    cond == 'certified pre-owned')
                ? <int>[_usedPageId]
                : <int>[_newPageId, _usedPageId];
        final paramSets = <Map<String, String>>[
          if (cleanAlnum.length == 17) {'Vin': cleanAlnum},
          {'Stock': cleanQ},
          {'q': cleanQ},
        ];
        for (final pid in pids) {
          for (final pset in paramSets) {
            final res = await _querySingleCosmosPage(
              client,
              pid,
              pset,
              1,
              onHttpSuccess: () => okSpecific = true,
            );
            for (final v in res.vehicles) {
              final vin = (v['vin']?.toString() ?? '').trim();
              if (vin.isNotEmpty) {
                byVinSpecific.putIfAbsent(vin, () => v);
              }
            }
          }
        }
      } catch (_) {
      } finally {
        client.close();
      }
      if (byVinSpecific.isEmpty &&
          cleanAlnum.length >= 6 &&
          cleanAlnum.length < 17) {
        try {
          final full = await fetchEntirePrestonCatalog();
          if (full.isNotEmpty) {
            okSpecific = true;
            for (final v in full) {
              final mType = InventoryQueryHelper.matchTypeForVehicle(
                vin: v['vin']?.toString() ?? '',
                stockNumber: v['stockNumber']?.toString() ?? '',
                cleanAlnum: cleanAlnum,
              );
              if (mType != null) {
                final vin = (v['vin']?.toString() ?? '').trim();
                if (vin.isNotEmpty) {
                  byVinSpecific.putIfAbsent(vin, () => v);
                }
              }
            }
          }
        } catch (_) {}
      }
      return (
        vehicles: byVinSpecific.values.toList(),
        fetchSucceeded: okSpecific,
      );
    }

    final byVin = <String, Map<String, dynamic>>{};
    bool fetchSucceeded = false;
    void markSuccess() {
      fetchSucceeded = true;
    }

    final make = (normalizedSpec['make']?.toString() ?? '').trim();
    final model = (normalizedSpec['model']?.toString() ?? '').trim();
    final trim = (normalizedSpec['trim']?.toString() ?? '').trim();
    final isLincolnQuery = NaturalLanguageVehicleParser.isLincolnContext(
      make: make,
      model: model,
      trim: trim,
      title: guest.notes,
    );
    final lincolnTrimInfo = NaturalLanguageVehicleParser.parseLincolnTrimDescriptor(
      trim,
      lincolnContext: isLincolnQuery,
    );
    // DealerOn SRP `q=` rejects granular sub-levels ("II", "2", "Premier") because SRP cards only
    // carry generic "Premiere" / "Reserve" on VehicleTrim. Fetch all Lincoln units and evaluate locally.
    final querySafeTrim = lincolnTrimInfo != null
        ? (lincolnTrimInfo.family == 'Black Label' ? 'Black Label' : '')
        : trim;
    final bedLength = (normalizedSpec['bedLength']?.toString() ?? '').trim();
    final maxPrice = _asDouble(normalizedSpec['maxPrice']);
    final variants =
        NaturalLanguageVehicleParser.expandPrestonModelVariants(make, model);
    final bedFacets =
        NaturalLanguageVehicleParser.bedLengthToCosmosFacetValues(bedLength);
    final bodyTypeQuery =
        NaturalLanguageVehicleParser.vehicleTypeToCosmosBodyTypeQuery(
      normalizedSpec['vehicleType'],
    );

    final client = http.Client();
    List<Map<String, dynamic>> finalVehicles = const [];
    try {
      await _refreshPrestonConfig(client);

      final pageIds = <int>[];
      if (cond == 'new') {
        pageIds.add(_newPageId);
      } else if (cond == 'pre-owned' ||
          cond == 'used' ||
          cond == 'cpo' ||
          cond == 'certified pre-owned') {
        pageIds.add(_usedPageId);
      } else {
        pageIds.addAll([_newPageId, _usedPageId]);
      }

      for (final pid in pageIds) {
        final batch = <Map<String, dynamic>>[];

        // Strategy 0: Exact DMS BedLength facet query when truck bed length is specified (e.g. "6.5ft bed")
        if (bedFacets.isNotEmpty) {
          final targetModels = variants.isNotEmpty ? variants : const [''];
          for (final mv in targetModels) {
            for (final bedFacet in bedFacets) {
              final facetParams = <String, String>{
                'BedLength': bedFacet,
                if (make.isNotEmpty) 'Make': make,
                if (mv.isNotEmpty) 'Model': mv,
              };
              batch.addAll(await _queryAllCosmosPages(
                client,
                pid,
                facetParams,
                maxPrice: maxPrice,
                facetBedLength: bedLength,
                onHttpSuccess: markSuccess,
              ));
            }
          }
        }

        // Strategy 0b: Direct DealerOn BodyType facet query when Vehicle Type (Car, SUV, Truck, Van)
        // is specified without a Make/Model.
        if (make.isEmpty && variants.isEmpty && bodyTypeQuery.isNotEmpty) {
          batch.addAll(await _queryAllCosmosPages(
            client,
            pid,
            {'BodyType': bodyTypeQuery},
            maxPrice: maxPrice,
            onHttpSuccess: markSuccess,
          ));
        }

        // Strategy 1: Exact Make + Model facet query across all pages
        if (make.isNotEmpty && variants.isNotEmpty) {
          for (final mv in variants) {
            batch.addAll(await _queryAllCosmosPages(
              client,
              pid,
              {'Make': make, 'Model': mv},
              maxPrice: maxPrice,
              onHttpSuccess: markSuccess,
            ));
          }
        }

        // Strategy 2: Make-only (or Make + Trim) full multi-page scan — e.g. "Ford under $60K"
        if (make.isNotEmpty && variants.isEmpty) {
          final params = <String, String>{'Make': make};
          if (querySafeTrim.isNotEmpty) params['q'] = '$make $querySafeTrim';
          batch.addAll(await _queryAllCosmosPages(
            client,
            pid,
            params,
            maxPrice: maxPrice,
            onHttpSuccess: markSuccess,
          ));
          if (batch.isEmpty && querySafeTrim.isNotEmpty) {
            batch.addAll(await _queryAllCosmosPages(
              client,
              pid,
              {'Make': make},
              maxPrice: maxPrice,
              onHttpSuccess: markSuccess,
            ));
          }
        }

        // Strategy 3: Keyword fallback when Make+Model returned < 5 units or Make was not specified
        if (batch.length < 5 && (make.isEmpty || model.isNotEmpty)) {
          final kw = [make, model, querySafeTrim]
              .where((s) => s.isNotEmpty)
              .join(' ');
          final qp = <String, String>{};
          if (make.isNotEmpty) qp['Make'] = make;
          if (kw.isNotEmpty) {
            qp['q'] = kw;
          } else {
            final cleaned = _cleanKeywordFromNotes(guest.notes);
            if (cleaned.isNotEmpty && !isLincolnQuery) qp['q'] = cleaned;
          }
          if (qp.isNotEmpty) {
            batch.addAll(await _queryAllCosmosPages(
              client,
              pid,
              qp,
              maxPrice: maxPrice,
              onHttpSuccess: markSuccess,
            ));
          }
        }

        // Strategy 4: Broad full-catalog fallback
        if (batch.isEmpty) {
          final fallback = make.isNotEmpty
              ? <String, String>{'Make': make}
              : <String, String>{};
          batch.addAll(await _queryAllCosmosPages(
            client,
            pid,
            fallback,
            maxPrice: maxPrice,
            onHttpSuccess: markSuccess,
          ));
        }

        for (final v in batch) {
          final vin = v['vin']?.toString() ?? '';
          if (vin.isEmpty) continue;
          final existing = byVin[vin];
          if (existing == null) {
            byVin[vin] = v;
          } else if ((existing['bedLength']?.toString() ?? '').isEmpty &&
              (v['bedLength']?.toString() ?? '').isNotEmpty) {
            byVin[vin] = <String, dynamic>{
              ...existing,
              'bedLength': v['bedLength'],
              'highlights': v['highlights'],
            };
          }
        }
      }
      finalVehicles = byVin.values.toList();
      await _enrichLincolnVehiclesFromVdp(client, finalVehicles);
    } finally {
      client.close();
    }
    return (vehicles: finalVehicles, fetchSucceeded: fetchSucceeded);
  }

  static Future<({List<Map<String, dynamic>> vehicles, int totalPages})>
      _querySingleCosmosPage(
    http.Client client,
    int pageId,
    Map<String, String> params,
    int pageNumber, {
    String facetBedLength = '',
    void Function()? onHttpSuccess,
  }) async {
    final queryParams = <String, String>{
      ...params,
      'pn': '96',
      'host': _prestonHost,
      if (pageNumber > 1) 'pt': '$pageNumber',
    };
    final rawUri = Uri.https(
      _prestonHost,
      '/api/vhcliaa/vehicle-pages/cosmos/srp/vehicles/$_dealerId/$pageId',
      queryParams,
    );
    final uri = (queryParams.containsKey('Vin') ||
            queryParams.containsKey('BodyType'))
        ? Uri.parse(
            rawUri.toString().replaceAllMapped(
                  RegExp(r'(Vin|BodyType)=([^&]*)'),
                  (m) =>
                      '${m.group(1)}=${m.group(2)!.replaceAll(RegExp(r'%2C', caseSensitive: false), ',')}',
                ),
          )
        : rawUri;

    for (int attempt = 0; attempt < 2; attempt++) {
      try {
        final res = await client.get(uri, headers: {
          'User-Agent':
              'Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36',
          'Accept': 'application/json',
        }).timeout(const Duration(seconds: 20));

        if (res.statusCode != 200) {
          if (attempt == 0 && res.statusCode != 400) {
            await Future<void>.delayed(const Duration(milliseconds: 350));
            continue;
          }
          return (vehicles: <Map<String, dynamic>>[], totalPages: 1);
        }

        if (res.body.trim().isEmpty) {
          return (vehicles: <Map<String, dynamic>>[], totalPages: 1);
        }

        final data = jsonDecode(res.body) as Map<String, dynamic>;
        onHttpSuccess?.call();

        final cards = data['DisplayCards'] as List<dynamic>? ?? [];
        final out = <Map<String, dynamic>>[];
        for (final item in cards) {
          if (item is! Map || item['IsAdCard'] == true) continue;
          final vc = item['VehicleCard'];
          if (vc is! Map) continue;
          try {
            final parsed = _parseVehicleCard(
              Map<String, dynamic>.from(vc),
              facetBedLength: facetBedLength,
            );
            if (parsed != null) out.add(parsed);
          } catch (_) {
            // Isolate individual malformed VehicleCard so remaining vehicles on the page still parse
          }
        }

        final paging =
            (data['Paging'] as Map?)?['PaginationDataModel'] as Map?;
        final totalCount = _asInt(paging?['TotalCount']) ?? out.length;
        final pageSize = _asInt(paging?['PageSize']) ?? 96;
        final computedPages =
            pageSize > 0 ? (totalCount / pageSize).ceil() : 1;
        final rawTotalPages = _asInt(paging?['TotalPages']) ?? computedPages;
        final totalPages = rawTotalPages.clamp(1, 45);

        return (vehicles: out, totalPages: totalPages);
      } catch (_) {
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
          continue;
        }
      }
    }
    return (vehicles: <Map<String, dynamic>>[], totalPages: 1);
  }

  /// Paginates across ALL result pages (pt = 1 .. totalPages, 96 vehicles/page)
  /// in concurrent batches of 3 so every matching vehicle across every Preston
  /// dealership (including Boulevard Ford in Millsboro, DE) is retrieved.
  static Future<List<Map<String, dynamic>>> _queryAllCosmosPages(
    http.Client client,
    int pageId,
    Map<String, String> params, {
    double? maxPrice,
    String facetBedLength = '',
    int concurrency = 3,
    void Function()? onHttpSuccess,
  }) async {
    final first = await _querySingleCosmosPage(
      client,
      pageId,
      params,
      1,
      facetBedLength: facetBedLength,
      onHttpSuccess: onHttpSuccess,
    );
    final all = <Map<String, dynamic>>[...first.vehicles];
    if (first.totalPages <= 1) return all;

    for (int startPt = 2;
        startPt <= first.totalPages;
        startPt += concurrency) {
      final pageNums = <int>[];
      for (int pt = startPt;
          pt < startPt + concurrency && pt <= first.totalPages;
          pt++) {
        pageNums.add(pt);
      }

      final batchRes = await Future.wait(
        pageNums.map(
          (pt) => _querySingleCosmosPage(
            client,
            pageId,
            params,
            pt,
            facetBedLength: facetBedLength,
            onHttpSuccess: onHttpSuccess,
          ),
        ),
      );

      bool batchAllOverCap = false;
      for (final page in batchRes) {
        all.addAll(page.vehicles);

        if (maxPrice != null && maxPrice > 0 && page.vehicles.length >= 40) {
          final priced = page.vehicles
              .where((v) => (_asDouble(v['price']) ?? 0) > 0)
              .toList();
          if (priced.length >= 40 &&
              priced.every((v) {
                final p = _asDouble(v['price']) ?? 0.0;
                final m = _asDouble(v['msrp']);
                return p > maxPrice * 1.25 &&
                    (m == null || m > maxPrice * 1.25);
              })) {
            batchAllOverCap = true;
          }
        }
      }

      if (batchAllOverCap) break;
    }

    return all;
  }

  static String _formatDealershipLocation(Map<String, dynamic> vc) {
    final city = (vc['DealerLocatedAtCity']?.toString() ?? '').trim();
    final state = (vc['DealerLocatedAtState']?.toString() ?? '').trim();
    final cityState =
        [city, state].where((s) => s.isNotEmpty).join(', ');
    final branch = (vc['VehicleLocationLabel']?.toString() ??
            vc['VehicleLocation']?.toString() ??
            vc['DealerName']?.toString() ??
            'Preston Automotive Group')
        .trim();

    if (cityState.isEmpty) return branch;
    if (city.isNotEmpty &&
        branch.toLowerCase().contains(city.toLowerCase())) {
      if (state.isNotEmpty &&
          !branch.toLowerCase().contains(', ${state.toLowerCase()}')) {
        return '$branch, $state';
      }
      return branch;
    }
    return '$branch ($cityState)';
  }

  static Map<String, dynamic>? _parseVehicleCard(
    Map<String, dynamic> vc, {
    String facetBedLength = '',
  }) {
    final vin = vc['VehicleVin']?.toString() ?? '';
    if (vin.isEmpty) return null;

    double? finalPrice;
    double? msrp;
    double? dealerFee;
    final b64 = vc['VehiclePriceLibrary']?.toString() ?? '';
    if (b64.isNotEmpty) {
      try {
        final decoded = utf8.decode(base64Decode(b64));
        final kv = <String, double>{};
        for (final entry in decoded.split(';')) {
          final idx = entry.indexOf(':');
          if (idx == -1) continue;
          final k = entry.substring(0, idx).trim();
          final v = double.tryParse(entry.substring(idx + 1).trim());
          if (v != null && v > 0) kv[k] = v;
        }
        msrp = kv['MSRP'] ?? kv['calc_MSRP'];
        finalPrice = kv['calc_FINAL PRICE'] ??
            kv['Internet Price'] ??
            kv['Selling Price'] ??
            kv['calc_INTERNET PRICE'] ??
            msrp;
        dealerFee = kv['Dealer Processing Fee'] ?? kv['calc_Dealer Doc Fee'];
      } catch (_) {}
    }

    final vcInternetPrice = _asDouble(vc['VehicleInternetPrice']);
    final vcMsrp = _asDouble(vc['VehicleMsrp']);
    finalPrice ??= (vcInternetPrice != null && vcInternetPrice > 0)
        ? vcInternetPrice
        : ((vcMsrp != null && vcMsrp > 0) ? vcMsrp : null);
    msrp ??= (vcMsrp != null && vcMsrp > 0) ? vcMsrp : null;

    final rawHighlights =
        ((vc['VehicleHighlightsModel'] as Map?)?['Highlights'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            <String>[];

    final comments = (vc['VehicleComments']?.toString() ?? '')
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final bodyStyle =
        (vc['VehicleBodyStyle'] ?? vc['VehicleBodyType'] ?? '').toString();
    final bodyType = (vc['VehicleBodyType'] ?? '').toString();
    final bedLength = NaturalLanguageVehicleParser.extractBedLengthFromVehicle(
      vc,
      fullCommentsClean: comments,
      facetBedLength: facetBedLength,
    );
    final cabStyle = NaturalLanguageVehicleParser.extractCabStyleFromText(
      '$bodyStyle ${vc['VehicleName'] ?? ''} $comments',
    );
    final doors = NaturalLanguageVehicleParser.extractDoorsFromVehicle(
      vc,
      fullCommentsClean: comments,
    );

    final transmission =
        (vc['VehicleTransmission'] ?? vc['VehicleTrans'] ?? '')
            .toString()
            .trim();
    final highlights = <String>[...rawHighlights];
    if (NaturalLanguageVehicleParser.classifyTransmissionString(transmission) ==
            'Manual' &&
        !highlights.any((h) => h.toLowerCase().contains('manual'))) {
      highlights.insert(0, 'Manual Transmission');
    }
    if (bedLength.isNotEmpty) {
      final bedLabel = NaturalLanguageVehicleParser.formatBedLengthLabel(bedLength);
      if (bedLabel.isNotEmpty &&
          !highlights.any((h) => h.toLowerCase().contains(bedLabel.toLowerCase()))) {
        highlights.insert(0, bedLabel);
      }
    }

    final rawDt =
        '${vc['VehicleDriveTrain'] ?? ''} ${rawHighlights.join(' ')} $comments'
            .toUpperCase();
    String drivetrain = '';
    if (rawDt.contains('4X4') || rawDt.contains('FOUR WHEEL DRIVE')) {
      drivetrain = '4WD';
    } else if (rawDt.contains('ALL WHEEL DRIVE') ||
        rawDt.contains('ALL-WHEEL')) {
      drivetrain = 'AWD';
    } else if (rawDt.contains('4WD/AWD')) {
      drivetrain = 'AWD / 4WD';
    } else if (rawDt.contains('4WD')) {
      drivetrain = '4WD';
    } else if (rawDt.contains('FWD')) {
      drivetrain = 'FWD';
    } else if (rawDt.contains('RWD')) {
      drivetrain = 'RWD';
    }

    final imgModel = vc['VehicleImageModel'] as Map?;
    final carousel = imgModel?['VehicleImageCarouselModel'] as Map?;
    final photoList = carousel?['PhotoList'] as List?;
    final rawPhoto = (photoList != null && photoList.isNotEmpty)
        ? photoList.first.toString()
        : (imgModel?['VehiclePhotoSrc']?.toString() ?? '');
    final photoUrl = rawPhoto.isEmpty
        ? ''
        : (rawPhoto.startsWith('http') ? rawPhoto : '$_prestonBase$rawPhoto');

    final rawDetail = imgModel?['VehicleDetailUrl']?.toString() ?? _prestonBase;
    final listingUrl =
        rawDetail.startsWith('http') ? rawDetail : '$_prestonBase$rawDetail';

    final isCpo = vc['VehicleCpo'] == true ||
        vc['VehicleCpo']?.toString().toLowerCase() == 'true';
    final condition = isCpo
        ? 'Certified Pre-Owned'
        : (vc['VehicleCondition']?.toString() ??
            (vc['VehicleType'] == 'new' ? 'New' : 'Pre-Owned'));

    final parsedYear = _asInt(vc['VehicleYear']);
    final fallbackTitle =
        [parsedYear, vc['VehicleMake'], vc['VehicleModel']]
            .where((x) => x != null && x.toString().trim().isNotEmpty)
            .join(' ')
            .trim();
    final rawTitle = (vc['VehicleName']?.toString() ?? '').trim();

    final cachedVdp = _lincolnVdpCache[vin.toUpperCase()];
    final cachedLabels = (cachedVdp != null &&
            DateTime.now().difference(cachedVdp.cachedAt) <
                const Duration(hours: 12))
        ? cachedVdp.labels
        : const <String>[];

    return NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle(
      {
        'vin': vin,
        'stockNumber': vc['VehicleStockNumber']?.toString() ?? '',
        'modelCode': (vc['VehicleModelCode']?.toString() ?? '').trim(),
        'title': rawTitle.isNotEmpty ? rawTitle : fallbackTitle,
        'year': parsedYear,
        'make': (vc['VehicleMake']?.toString() ?? '').trim(),
        'model': (vc['VehicleModel']?.toString() ?? '').trim(),
        'trim': (vc['VehicleTrim'] ?? vc['VehicleRuleAdjustedTrim'] ?? '')
            .toString()
            .trim(),
        'bodyStyle': bodyStyle,
        'bodyType': bodyType,
        'doors': doors,
        'bedLength': bedLength,
        'cabStyle': cabStyle,
        'vehicleLength': _asDouble(vc['Length']),
        'condition': condition,
        'price': finalPrice,
        'msrp': msrp,
        'dealerFee': dealerFee,
        'location': _formatDealershipLocation(vc),
        'dealerCity': (vc['DealerLocatedAtCity']?.toString() ?? '').trim(),
        'dealerState': (vc['DealerLocatedAtState']?.toString() ?? '').trim(),
        'mileage': _asInt(vc['VehicleMileage']) ?? 0,
        'drivetrain': drivetrain,
        'transmission': transmission,
        'engine': vc['VehicleEngine']?.toString() ?? '',
        'fuelType': vc['VehicleFuelType']?.toString() ?? '',
        'exteriorColor': vc['ExteriorColorLabel']?.toString() ?? '',
        'interiorColor': vc['InteriorColorLabel']?.toString() ?? '',
        'photoUrl': photoUrl,
        'listingUrl': listingUrl,
        'highlights': highlights,
        'commentsSummary':
            comments.length > 900 ? comments.substring(0, 900) : comments,
        'fullCommentsSearchText':
            comments.length > 3500 ? comments.substring(0, 3500) : comments,
      },
      extraText: cachedLabels.join(' | '),
    );
  }

  static Future<void> _enrichLincolnVehiclesFromVdp(
    http.Client client,
    List<Map<String, dynamic>> vehicles,
  ) async {
    if (kIsWeb || vehicles.isEmpty) return;
    final now = DateTime.now();
    final pendingIndices = <int>[];

    for (var i = 0; i < vehicles.length; i++) {
      final v = vehicles[i];
      if (!NaturalLanguageVehicleParser.isLincolnContext(
        make: v['make']?.toString() ?? '',
        model: v['model']?.toString() ?? '',
        title: v['title']?.toString() ?? '',
        trim: v['trim']?.toString() ?? '',
      )) {
        continue;
      }

      final currentParsed =
          NaturalLanguageVehicleParser.parseLincolnTrimDescriptor(
        v['trim']?.toString() ?? '',
        lincolnContext: true,
      );
      if (currentParsed != null &&
          (currentParsed.level != null ||
              currentParsed.family == 'Black Label')) {
        continue;
      }

      final vin = (v['vin']?.toString() ?? '').trim().toUpperCase();
      if (vin.isEmpty) continue;
      final cached = _lincolnVdpCache[vin];
      if (cached != null &&
          now.difference(cached.cachedAt) < const Duration(hours: 12)) {
        if (cached.labels.isNotEmpty) {
          vehicles[i] =
              NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle(
            v,
            extraText: cached.labels.join(' | '),
          );
        }
        continue;
      }

      final url = (v['listingUrl']?.toString() ?? '').trim();
      if (url.startsWith('http') && url != _prestonBase) {
        pendingIndices.add(i);
      }
    }

    if (pendingIndices.isEmpty) return;

    const batchSize = 6;
    for (var offset = 0; offset < pendingIndices.length; offset += batchSize) {
      final slice = pendingIndices.sublist(
        offset,
        offset + batchSize < pendingIndices.length
            ? offset + batchSize
            : pendingIndices.length,
      );
      await Future.wait(
        slice.map((idx) async {
          final v = vehicles[idx];
          final vin = (v['vin']?.toString() ?? '').trim().toUpperCase();
          final url = (v['listingUrl']?.toString() ?? '').trim();
          try {
            final res = await client.get(Uri.parse(url), headers: {
              'User-Agent':
                  'Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36',
              'Accept': 'text/html,application/xhtml+xml,*/*;q=0.8',
            }).timeout(const Duration(seconds: 12));
            if (res.statusCode == 200 && res.body.isNotEmpty) {
              final labels = NaturalLanguageVehicleParser
                  .extractLincolnVdpPackageLabelsFromHtml(res.body);
              _lincolnVdpCache[vin] = (labels: labels, cachedAt: DateTime.now());
              if (labels.isNotEmpty) {
                vehicles[idx] = NaturalLanguageVehicleParser
                    .upgradeLincolnVehicleTrimAndTitle(
                  v,
                  extraText: labels.join(' | '),
                );
              }
            }
          } catch (_) {
            // Keep SRP trim if VDP HTML fetch times out
          }
        }),
      );
    }
  }

  static Map<String, dynamic> _guestToCriteriaMap(GuestProfile guest) {
    return NaturalLanguageVehicleParser.parseCriteriaMap(<String, dynamic>{
      'condition': guest.condition,
      'vehicleType': guest.vehicleType,
      'minYear': guest.minYear,
      'maxYear': guest.maxYear,
      'make': guest.make,
      'model': guest.model,
      'trim': guest.trim,
      'doors': guest.doors,
      'bedLength': guest.bedLength,
      'cabStyle': guest.cabStyle,
      'engineSpec': guest.engineSpec,
      'minPrice': guest.minPrice,
      'maxPrice': guest.maxPrice,
      'maxMileage': guest.maxMileage,
      'drivetrain': guest.drivetrain,
      'transmission': guest.transmission,
      'exteriorColor': guest.exteriorColor,
      'features': guest.features,
      'notes': guest.notes,
    });
  }

  static List<Map<String, dynamic>> _preFilter(
      GuestProfile guest, List<Map<String, dynamic>> candidates) {
    final spec = _guestToCriteriaMap(guest);
    final targetVehicleType = (spec['vehicleType']?.toString() ?? 'Any').trim();
    final targetMake = (spec['make']?.toString() ?? '').trim();
    final targetModel = (spec['model']?.toString() ?? '').trim();
    final targetTrim = (spec['trim']?.toString() ?? '').trim();
    final targetDoors = (spec['doors']?.toString() ?? '').trim();
    final targetBed = (spec['bedLength']?.toString() ?? '').trim();
    final targetCab = (spec['cabStyle']?.toString() ?? '').trim();
    final targetEngine = (spec['engineSpec']?.toString() ?? '').trim();
    final targetDt = (spec['drivetrain']?.toString() ?? 'Any').trim();
    final targetTrans = (spec['transmission']?.toString() ?? 'Any').trim();
    final targetColor = (spec['exteriorColor']?.toString() ?? '').trim();
    final targetCondition = (spec['condition']?.toString() ?? 'Any').trim();
    final minYear = _asInt(spec['minYear']);
    final maxYear = _asInt(spec['maxYear']);
    final minPrice = _asDouble(spec['minPrice']);
    final maxPrice = _asDouble(spec['maxPrice']);
    final maxMileage = _asInt(spec['maxMileage']);
    final locationHints = (spec['locationHints'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList();
    final strictPackages =
        (spec['strictPackages'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();

    final cleanSpecific =
        InventoryQueryHelper.cleanOptionalVinOrStock(guest.specificVinOrStock);
    final cleanSpecificAlnum =
        cleanSpecific.replaceAll(RegExp(r'[^A-Z0-9]'), '');

    return candidates.where((v) {
      if (cleanSpecificAlnum.isNotEmpty) {
        final matchedSpecific = InventoryQueryHelper.matchTypeForVehicle(
          vin: v['vin']?.toString() ?? '',
          stockNumber: v['stockNumber']?.toString() ?? '',
          cleanAlnum: cleanSpecificAlnum,
        );
        if (matchedSpecific == null) {
          return false;
        }
      }

      if (targetVehicleType.isNotEmpty &&
          targetVehicleType != 'Any' &&
          !NaturalLanguageVehicleParser.doesVehicleMatchVehicleType(
            targetVehicleType,
            v,
          )) {
        return false;
      }

      if (targetMake.isNotEmpty) {
        final m = targetMake.toLowerCase();
        final hay = '${v['make'] ?? ''} ${v['title'] ?? ''}'.toLowerCase();
        if (!hay.contains(m)) return false;
      }

      if (targetModel.isNotEmpty &&
          !NaturalLanguageVehicleParser.doesVehicleMatchModel(targetModel, v)) {
        return false;
      }

      if (targetTrim.isNotEmpty &&
          !NaturalLanguageVehicleParser.doesVehicleMatchTrim(targetTrim, v)) {
        return false;
      }

      if (targetDoors.isNotEmpty &&
          !NaturalLanguageVehicleParser.doesVehicleMatchDoors(targetDoors, v)) {
        return false;
      }

      if (targetBed.isNotEmpty) {
        final vBed = NaturalLanguageVehicleParser.extractBedLengthFromVehicle(
          v,
          fullCommentsClean:
              (v['fullCommentsSearchText'] ?? v['commentsSummary'] ?? '')
                  .toString(),
        );
        if (vBed.isEmpty ||
            vBed.replaceAll("'", '') != targetBed.replaceAll("'", '')) {
          return false;
        }
      }

      if (targetCab.isNotEmpty &&
          !NaturalLanguageVehicleParser.doesVehicleMatchCabStyle(
            targetCab,
            v,
          )) {
        return false;
      }

      if (targetEngine.isNotEmpty &&
          !NaturalLanguageVehicleParser.doesVehicleMatchEngine(
            targetEngine,
            v,
          )) {
        return false;
      }

      if (targetDt.isNotEmpty &&
          targetDt != 'Any' &&
          !NaturalLanguageVehicleParser.doesVehicleMatchDrivetrain(
            targetDt,
            v,
          )) {
        return false;
      }

      if (targetTrans.isNotEmpty &&
          targetTrans != 'Any' &&
          !NaturalLanguageVehicleParser.doesVehicleMatchTransmission(
            targetTrans,
            v,
          )) {
        return false;
      }

      if (targetColor.isNotEmpty &&
          !NaturalLanguageVehicleParser.doesVehicleMatchColor(targetColor, v)) {
        return false;
      }

      if (strictPackages.isNotEmpty &&
          !NaturalLanguageVehicleParser.doesVehicleMatchStrictPackages(
            strictPackages,
            v,
          )) {
        return false;
      }

      final yr = _asInt(v['year']);
      if (minYear != null && yr != null && yr < minYear) {
        return false;
      }
      if (maxYear != null && yr != null && yr > maxYear) {
        return false;
      }

      if (minPrice != null && minPrice > 0) {
        final pr = _asDouble(v['price']);
        final msrp = _asDouble(v['msrp']);
        final effectivePrice = (pr != null && pr > 0)
            ? pr
            : ((msrp != null && msrp > 0) ? msrp : null);
        if (effectivePrice == null || effectivePrice < minPrice) {
          return false;
        }
      }

      if (maxPrice != null && maxPrice > 0) {
        final pr = _asDouble(v['price']);
        final msrp = _asDouble(v['msrp']);
        final effectivePrice = (pr != null && pr > 0)
            ? pr
            : ((msrp != null && msrp > 0) ? msrp : null);
        if (effectivePrice == null || effectivePrice > maxPrice) {
          return false;
        }
      }

      final mi = _asInt(v['mileage']) ?? 0;
      if (maxMileage != null && mi > maxMileage) {
        return false;
      }

      if (targetCondition.isNotEmpty && targetCondition != 'Any') {
        final c = targetCondition.toLowerCase();
        final vc = (v['condition']?.toString() ?? '').toLowerCase();
        if (c == 'new' && !vc.contains('new')) return false;
        if (c == 'cpo' && !vc.contains('certified')) return false;
        if (c == 'pre-owned' && vc.contains('new') && !vc.contains('pre')) {
          return false;
        }
      }

      if (locationHints.isNotEmpty) {
        final locHay =
            '${v['location'] ?? ''} ${v['dealerCity'] ?? ''} ${v['dealerState'] ?? ''}'
                .toLowerCase();
        if (!locationHints.any((hint) => locHay.contains(hint))) {
          return false;
        }
      }

      return true;
    }).toList();
  }

  static List<Map<String, dynamic>> _deterministicEvaluate(
      GuestProfile guest, List<Map<String, dynamic>> filtered) {
    final spec = _guestToCriteriaMap(guest);
    final strictFiltered = _preFilter(guest, filtered);
    final targetVehicleType = (spec['vehicleType']?.toString() ?? 'Any').trim();
    final targetMake = (spec['make']?.toString() ?? '').trim();
    final targetTrim = (spec['trim']?.toString() ?? '').trim();
    final targetDoors = (spec['doors']?.toString() ?? '').trim();
    final targetBed = (spec['bedLength']?.toString() ?? '').trim();
    final targetCab = (spec['cabStyle']?.toString() ?? '').trim();
    final targetEngine = (spec['engineSpec']?.toString() ?? '').trim();
    final targetDt = (spec['drivetrain']?.toString() ?? 'Any').trim();
    final targetTrans = (spec['transmission']?.toString() ?? 'Any').trim();
    final targetColor = (spec['exteriorColor']?.toString() ?? '').trim();
    final minPrice = _asDouble(spec['minPrice']);
    final maxPrice = _asDouble(spec['maxPrice']);
    final strictPackages =
        (spec['strictPackages'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();

    final out = <Map<String, dynamic>>[];

    for (final v in strictFiltered) {
      final matched = <String>[];
      int score = 84;

      final vBed = NaturalLanguageVehicleParser.extractBedLengthFromVehicle(
        v,
        fullCommentsClean:
            (v['fullCommentsSearchText'] ?? v['commentsSummary'] ?? '')
                .toString(),
      );

      if (targetBed.isNotEmpty) {
        matched.add(
            '${NaturalLanguageVehicleParser.formatBedLengthLabel(targetBed)} (Verified)');
        score += 6;
      } else if (vBed.isNotEmpty) {
        matched.add(NaturalLanguageVehicleParser.formatBedLengthLabel(vBed));
      }

      final vTrim = (v['trim']?.toString() ?? '').trim();
      if (targetTrim.isNotEmpty) {
        matched.add('${vTrim.isNotEmpty ? vTrim : targetTrim} Trim Package');
        score += 5;
      } else if (vTrim.isNotEmpty) {
        matched.add('$vTrim Trim');
      }

      if (targetDoors.isNotEmpty) {
        matched.add(
            '${NaturalLanguageVehicleParser.formatDoorsLabel(targetDoors)} Configuration');
        score += 4;
      }

      if (targetCab.isNotEmpty) {
        final bStyle = (v['bodyStyle']?.toString() ?? '').trim();
        matched.add(bStyle.isNotEmpty ? bStyle : targetCab);
        score += 3;
      }

      if (targetEngine.isNotEmpty) {
        matched.add('$targetEngine Powertrain');
        score += 3;
      }

      final vDt = (v['drivetrain']?.toString() ?? '').trim();
      if (targetDt.isNotEmpty && targetDt != 'Any') {
        matched.add('${vDt.isNotEmpty ? vDt : targetDt} Drivetrain');
        score += 4;
      } else if (vDt.isNotEmpty) {
        matched.add('$vDt Drivetrain');
      }

      final vTransClass =
          NaturalLanguageVehicleParser.classifyVehicleTransmission(v);
      if (targetTrans.isNotEmpty && targetTrans != 'Any') {
        matched.add(
            '${vTransClass.isNotEmpty ? vTransClass : targetTrans} Transmission');
        score += 5;
      } else if (vTransClass == 'Manual') {
        matched.add('Manual Transmission');
      }

      final vTypeClass = NaturalLanguageVehicleParser.classifyVehicleType(v);
      if (targetVehicleType.isNotEmpty && targetVehicleType != 'Any') {
        matched.add(
            '${vTypeClass.isNotEmpty ? vTypeClass : targetVehicleType} Vehicle Type');
        score += 4;
      }

      if (targetMake.isNotEmpty && (v['make']?.toString() ?? '').isNotEmpty) {
        matched.add(
            '${v['year'] ?? ''} ${v['make']} ${v['model']} (${v['condition']})'
                .trim());
      }

      final pr = _asDouble(v['price']);
      if (minPrice != null && maxPrice != null && pr != null) {
        matched.add(
            '\$${pr.toStringAsFixed(0)} Preston Price (Within \$${minPrice.toStringAsFixed(0)}–\$${maxPrice.toStringAsFixed(0)} range)');
        score += 4;
      } else if (maxPrice != null && pr != null) {
        final diff = (maxPrice - pr).round();
        matched.add(diff > 0
            ? '\$${pr.toStringAsFixed(0)} Preston Price (\$$diff under \$${maxPrice.toStringAsFixed(0)} cap)'
            : 'Within \$${maxPrice.toStringAsFixed(0)} Budget');
        score += 4;
      } else if (minPrice != null && pr != null) {
        matched.add(
            '\$${pr.toStringAsFixed(0)} Preston Price (Meets \$${minPrice.toStringAsFixed(0)}+ min price)');
        score += 4;
      }

      if (targetColor.isNotEmpty &&
          (v['exteriorColor']?.toString() ?? '').isNotEmpty) {
        matched.add('${v['exteriorColor']} Exterior');
        score += 3;
      }

      for (final pkg in strictPackages) {
        matched.add(pkg);
        score += 3;
      }

      final highlights = (v['highlights'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList();
      for (final req in guest.features) {
        final hit = highlights.firstWhere(
          (h) => h.toLowerCase().contains(req.toLowerCase()),
          orElse: () => '',
        );
        if (hit.isNotEmpty) {
          matched.add(hit);
          score += 2;
        }
      }
      for (final h in highlights.take(6)) {
        if (matched.length >= 6) break;
        final hLower = h.toLowerCase();
        final alreadyCovered = matched.any(
          (mf) =>
              mf.toLowerCase() == hLower ||
              mf.toLowerCase().contains(hLower) ||
              (hLower == '4wd/awd' && mf.toLowerCase().contains('drivetrain')),
        );
        if (!alreadyCovered) matched.add(h);
      }

      out.add({
        'vehicle': v,
        'matchScore': score.clamp(1, 99),
        'matchedFeatures': matched.toSet().take(8).toList(),
        'agentSummary':
            'Verified match at ${v['location']}: ${v['title']} (${v['condition']}) priced at ${pr != null ? '\$${pr.toStringAsFixed(0)}' : 'Call for Price'} meets ${guest.name}\'s ${guest.targetVehicleLabel} criteria.',
      });
    }

    out.sort((a, b) {
      final sa = _asInt(a['matchScore']) ?? 80;
      final sb = _asInt(b['matchScore']) ?? 80;
      if (sb != sa) return sb.compareTo(sa);
      final pa = _asDouble((a['vehicle'] as Map)['price']) ?? double.maxFinite;
      final pb = _asDouble((b['vehicle'] as Map)['price']) ?? double.maxFinite;
      return pa.compareTo(pb);
    });

    return out;
  }

  static List<Map<String, dynamic>> _sampleAcrossLocations(
      List<Map<String, dynamic>> vehicles, int limit) {
    if (vehicles.length <= limit) return vehicles;
    final byLoc = <String, List<Map<String, dynamic>>>{};
    for (final v in vehicles) {
      final loc = v['location']?.toString() ?? 'Preston Automotive Group';
      byLoc.putIfAbsent(loc, () => []).add(v);
    }
    final picked = <Map<String, dynamic>>[];
    int idx = 0;
    while (picked.length < limit) {
      bool added = false;
      for (final list in byLoc.values) {
        if (idx < list.length) {
          picked.add(list[idx]);
          added = true;
          if (picked.length >= limit) break;
        }
      }
      if (!added) break;
      idx++;
    }
    return picked;
  }

  static Future<({List<Map<String, dynamic>> matches, String summary})>
      _evaluateCandidates(
          GuestProfile guest, List<Map<String, dynamic>> candidates) async {
    final filtered = _preFilter(guest, candidates);
    if (filtered.isEmpty) {
      return (
        matches: <Map<String, dynamic>>[],
        summary:
            'Scanned ${candidates.length} live prestonmotor.com vehicles; 0 met ${guest.targetVehicleLabel} criteria.',
      );
    }

    final fullDeterministic = _deterministicEvaluate(guest, filtered);
    final detByVin = <String, Map<String, dynamic>>{
      for (final dm in fullDeterministic)
        (dm['vehicle'] as Map)['vin'].toString(): dm,
    };
    final apiKey = (_settings['geminiApiKey']?.toString() ?? '').trim();
    final model = _settings['geminiModel']?.toString() ?? 'gemini-2.5-flash';

    if (apiKey.isNotEmpty) {
      try {
        final sampled = _sampleAcrossLocations(filtered, 30);
        final compact = sampled
            .map((v) => {
                  'vin': v['vin'],
                  'title': v['title'],
                  'make': v['make'],
                  'model': v['model'],
                  'trim': v['trim'],
                  'bodyStyle': v['bodyStyle'],
                  'doors': v['doors'],
                  'bedLength': v['bedLength'],
                  'condition': v['condition'],
                  'price': v['price'],
                  'location': v['location'],
                  'mileage': v['mileage'],
                  'drivetrain': v['drivetrain'],
                  'transmission': v['transmission'],
                  'exteriorColor': v['exteriorColor'],
                  'highlights': v['highlights'],
                  'comments': v['commentsSummary'],
                })
            .toList();

        final uri = Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/${Uri.encodeComponent(model)}:generateContent?key=${Uri.encodeComponent(apiKey)}');
        final res = await http
            .post(
              uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'systemInstruction': {
                  'parts': [
                    {
                      'text':
                          'Evaluate live prestonmotor.com vehicles against the guest\'s exact requirements (vehicleType, make, exact model, exact trim, doors, bedLength, cabStyle, drivetrain, transmission, exteriorColors — matching ANY listed color when multiple colors are chosen — and minPrice/maxPrice budget bounds). Only include vehicles that satisfy every specified criterion. Return JSON with overallSummary and matches (array of {vin, matchScore, matchedFeatures, agentSummary}).'
                    }
                  ]
                },
                'contents': [
                  {
                    'role': 'user',
                    'parts': [
                      {
                        'text': jsonEncode({
                          'guest': {
                            'name': guest.name,
                            'target': guest.targetVehicleLabel,
                            'vehicleType': guest.vehicleType,
                            'make': guest.make,
                            'model': guest.model,
                            'trim': guest.trim,
                            'doors': guest.doors,
                            'bedLength': guest.bedLength,
                            'cabStyle': guest.cabStyle,
                            'drivetrain': guest.drivetrain,
                            'transmission': guest.transmission,
                            'exteriorColor': guest.exteriorColor,
                            'exteriorColors': NaturalLanguageVehicleParser
                                .parseExteriorColors(guest.exteriorColor),
                            'minPrice': guest.minPrice,
                            'maxPrice': guest.maxPrice,
                            'features': guest.features,
                            'notes': guest.notes,
                          },
                          'totalQualifyingCount': filtered.length,
                          'candidatesSample': compact,
                        })
                      }
                    ]
                  }
                ],
                'generationConfig': {
                  'temperature': 0.1,
                  'responseMimeType': 'application/json',
                  'responseSchema': {
                    'type': 'OBJECT',
                    'properties': {
                      'overallSummary': {'type': 'STRING'},
                      'matches': {
                        'type': 'ARRAY',
                        'items': {
                          'type': 'OBJECT',
                          'properties': {
                            'vin': {'type': 'STRING'},
                            'matchScore': {'type': 'INTEGER'},
                            'matchedFeatures': {
                              'type': 'ARRAY',
                              'items': {'type': 'STRING'},
                            },
                            'agentSummary': {'type': 'STRING'},
                          },
                          'required': [
                            'vin',
                            'matchScore',
                            'matchedFeatures',
                            'agentSummary',
                          ],
                        },
                      },
                    },
                    'required': ['overallSummary', 'matches'],
                  },
                }
              }),
            )
            .timeout(const Duration(seconds: 25));

        if (res.statusCode == 200) {
          final body = jsonDecode(res.body) as Map<String, dynamic>;
          final text = body['candidates']?[0]?['content']?['parts']?[0]?['text']
                  ?.toString() ??
              '{}';
          final parsed = jsonDecode(text) as Map<String, dynamic>;
          final byVin = {for (final v in filtered) v['vin'].toString(): v};
          final geminiByVin = <String, Map<String, dynamic>>{};

          for (final m in (parsed['matches'] as List<dynamic>? ?? [])) {
            if (m is! Map) continue;
            final vin = m['vin']?.toString() ?? '';
            final v = byVin[vin];
            if (v == null || !detByVin.containsKey(vin)) continue;
            final detFeatures =
                (detByVin[vin]?['matchedFeatures'] as List<dynamic>? ?? const [])
                    .map((e) => e.toString())
                    .toList();
            final combinedFeatures = <String>{
              if (guest.doors.isNotEmpty)
                '${NaturalLanguageVehicleParser.formatDoorsLabel(guest.doors)} Configuration',
              if (guest.bedLength.isNotEmpty)
                '${NaturalLanguageVehicleParser.formatBedLengthLabel(guest.bedLength)} (Verified)',
              if (guest.trim.isNotEmpty)
                '${(v['trim']?.toString() ?? '').isNotEmpty ? v['trim'] : guest.trim} Trim Package',
              ...((m['matchedFeatures'] as List<dynamic>? ?? const [])
                  .map((e) => e.toString())),
              ...detFeatures,
            }.take(8).toList();

            geminiByVin[vin] = {
              'vehicle': v,
              'matchScore': _asInt(m['matchScore']) ?? 90,
              'matchedFeatures': combinedFeatures,
              'agentSummary': m['agentSummary']?.toString() ??
                  (detByVin[vin]?['agentSummary']?.toString() ?? ''),
            };
          }

          final hasCustomNotes = guest.notes.trim().isNotEmpty;
          List<Map<String, dynamic>> merged;
          if (geminiByVin.isEmpty) {
            merged = fullDeterministic;
          } else if (filtered.length <= 30 && hasCustomNotes) {
            merged = geminiByVin.values.toList();
          } else {
            merged = fullDeterministic.map((dm) {
              final vin = (dm['vehicle'] as Map)['vin'].toString();
              return geminiByVin[vin] ?? dm;
            }).toList();
          }

          final locCount = merged
              .map((m) => (m['vehicle'] as Map)['location']?.toString() ?? '')
              .toSet()
              .length;
          return (
            matches: merged,
            summary:
                'Gemini Agent ($model) scanned ${candidates.length} prestonmotor.com vehicles and verified ${merged.length} match(es) across $locCount Preston location(s).',
          );
        }
      } catch (_) {}
    }

    final locCount = fullDeterministic
        .map((m) => (m['vehicle'] as Map)['location']?.toString() ?? '')
        .toSet()
        .length;
    return (
      matches: fullDeterministic,
      summary:
          'Scanned ${candidates.length} live prestonmotor.com vehicles across all pages; found ${fullDeterministic.length} match(es) across $locCount Preston dealership location(s).',
    );
  }

  // --- Multi-Device Google Drive Cloud Sync & Auth Persistence ---

  static Future<Map<String, dynamic>> getLocalAuthConfig() async {
    await ensureInitialized();
    final session = _settings['googleAuthSession'];
    final biometricAuth = _settings['biometricAuth'];
    return <String, dynamic>{
      'googleOAuthClientId':
          _settings['googleOAuthClientId']?.toString() ?? '',
      'googleOAuthClientSecret':
          _settings['googleOAuthClientSecret']?.toString() ?? '',
      'syncServerUrl': _settings['syncServerUrl']?.toString() ?? '',
      'driveSyncFileId': _settings['driveSyncFileId']?.toString() ?? '',
      'session': session is Map
          ? Map<String, dynamic>.from(session)
          : <String, dynamic>{},
      'biometricAuth': biometricAuth is Map
          ? Map<String, dynamic>.from(biometricAuth)
          : <String, dynamic>{},
    };
  }

  static Future<void> saveLocalAuthConfig({
    String? googleOAuthClientId,
    String? googleOAuthClientSecret,
    String? syncServerUrl,
    String? driveSyncFileId,
    Map<String, dynamic>? session,
    Map<String, dynamic>? biometricAuth,
  }) async {
    await ensureInitialized();
    if (googleOAuthClientId != null) {
      _settings['googleOAuthClientId'] = googleOAuthClientId.trim();
    }
    if (googleOAuthClientSecret != null) {
      _settings['googleOAuthClientSecret'] = googleOAuthClientSecret.trim();
    }
    if (syncServerUrl != null) {
      _settings['syncServerUrl'] = syncServerUrl.trim();
    }
    if (driveSyncFileId != null) {
      _settings['driveSyncFileId'] = driveSyncFileId.trim();
    }
    if (session != null) {
      _settings['googleAuthSession'] = session;
    }
    if (biometricAuth != null) {
      _settings['biometricAuth'] = biometricAuth;
    }
    await _persist();
  }

  static Future<void> saveStateTaxRateOverride(
    String stateCode,
    double ratePercent,
  ) async {
    await ensureInitialized();
    PaymentCalculatorService.setStateTaxRate(stateCode, ratePercent);
    _settings['stateTaxRateOverrides'] =
        PaymentCalculatorService.exportCustomStateTaxRates();
    await _persist();
  }

  static Future<void> resetStateTaxRateOverride(String stateCode) async {
    await ensureInitialized();
    PaymentCalculatorService.resetStateTaxRate(stateCode);
    _settings['stateTaxRateOverrides'] =
        PaymentCalculatorService.exportCustomStateTaxRates();
    await _persist();
  }

  static Future<void> resetAllStateTaxRateOverrides() async {
    await ensureInitialized();
    PaymentCalculatorService.resetAllStateTaxRates();
    _settings.remove('stateTaxRateOverrides');
    await _persist();
  }

  static Future<Map<String, dynamic>> exportCloudSnapshot({
    String deviceLabel = 'Preston Guest Scout Device',
  }) async {
    await ensureInitialized();
    return _buildCloudSnapshotSync(deviceLabel: deviceLabel);
  }

  static Map<String, dynamic> _buildCloudSnapshotSync({
    String deviceLabel = 'Preston Guest Scout Device',
  }) {
    final compactMatches = _matches.map((m) {
      final hl = (m['allHighlights'] as List<dynamic>? ?? [])
          .take(8)
          .map((e) => e.toString())
          .toList();
      return <String, dynamic>{
        ...m,
        'allHighlights': hl,
      };
    }).toList();

    return <String, dynamic>{
      'schemaVersion': 2,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      'updatedByDevice': deviceLabel,
      'guests': _guests,
      'deletedGuestIds': Map<String, String>.from(_deletedGuestIds),
      'delistedWebsiteVins': Map<String, String>.from(_delistedWebsiteVins),
      'matches': compactMatches,
      'backups': _backups.take(maxBackups).toList(),
      'settings': <String, dynamic>{
        'geminiModel': _settings['geminiModel']?.toString() ?? 'gemini-2.5-flash',
        'timezone': _settings['timezone']?.toString() ?? 'America/New_York',
        'geminiApiKey': _settings['geminiApiKey']?.toString() ?? '',
        'googleOAuthClientId':
            _settings['googleOAuthClientId']?.toString() ?? '',
        'calendarPermissionGranted':
            _settings['calendarPermissionGranted'] == true ||
                _settings['keepCalendarPermissionPermanently'] == true ||
                CalendarService.instance.permissionGranted,
        'keepCalendarPermissionPermanently':
            _settings['keepCalendarPermissionPermanently'] == true ||
                _settings['calendarPermissionGranted'] == true ||
                CalendarService.instance.keepPermissionPermanently,
        'calendarPromptDismissed':
            _settings['calendarPromptDismissed'] == true ||
                CalendarService.instance.promptDismissed ||
                CalendarService.instance.permissionGranted,
        'stateTaxRateOverrides':
            PaymentCalculatorService.exportCustomStateTaxRates(),
      },
    };
  }

  /// Conflict-free multi-device merge of remote Google Drive snapshot into local store.
  /// Preserves guests created/updated on any device, applies delete tombstones across
  /// devices, merges vehicle matches by (guestId, vin) keeping earliest foundAt, and
  /// dispatches Android notifications for brand-new matches found after a guest's initial search.
  static Future<({int totalGuests, int totalMatches, bool localChanged})>
      mergeCloudSnapshot(Map<String, dynamic> remote) async {
    await ensureInitialized();

    // Snapshot pre-merge seen VINs for guests who ALREADY completed their initial search on this device
    final preMergeSeenByGuest = <String, Set<String>>{};
    for (final g in _guests) {
      final gid = g['id']?.toString() ?? '';
      if (gid.isEmpty) continue;
      final initialDone = (g['initialSearchCompleted'] == true) ||
          ((g['lastSearchedAt']?.toString() ?? '').trim().isNotEmpty);
      if (!initialDone) continue;

      final seen = <String>{
        ...((g['seenMatchVins'] as List<dynamic>?)
                ?.map((e) => e.toString().trim())
                .where((s) => s.isNotEmpty) ??
            const <String>[]),
      };
      for (final m in _matches) {
        if (m['guestId']?.toString() == gid) {
          final v = (m['vin']?.toString() ?? '').trim();
          if (v.isNotEmpty) seen.add(v);
        }
      }
      preMergeSeenByGuest[gid] = seen;
    }

    final existingNotifKeys = <String>{
      for (final n in _notifications)
        '${n['guestId']?.toString() ?? ''}::${n['vin']?.toString() ?? ''}',
    };

    final res = _mergeCloudSnapshotSync(remote);

    final cloudAlerts = <MatchAlertNotification>[];
    if (preMergeSeenByGuest.isNotEmpty) {
      final guestById = <String, Map<String, dynamic>>{
        for (final g in _guests) (g['id']?.toString() ?? ''): g,
      };
      final nowIso = DateTime.now().toUtc().toIso8601String();
      int seq = 0;

      for (final m in _matches) {
        final gid = m['guestId']?.toString() ?? '';
        final vin = (m['vin']?.toString() ?? '').trim();
        if (gid.isEmpty || vin.isEmpty) continue;

        final prevSeen = preMergeSeenByGuest[gid];
        if (prevSeen == null || prevSeen.contains(vin)) continue;
        prevSeen.add(vin);

        final notifKey = '$gid::$vin';
        if (!existingNotifKeys.add(notifKey)) continue;

        final gMap = guestById[gid];
        final guestName = (gMap?['name']?.toString() ?? 'Guest').trim();
        final guestPhone = (gMap?['phone']?.toString() ?? '').trim();
        final makeStr = m['make']?.toString() ?? '';
        final modelStr = m['model']?.toString() ?? '';
        final titleStr = m['title']?.toString() ?? '';
        final modelLabel = MatchAlertNotification.extractVehicleModelLabel(
          make: makeStr,
          model: modelStr,
          title: titleStr,
        );
        final message = MatchAlertNotification.formatMessage(
          clientName: guestName,
          make: makeStr,
          model: modelStr,
          title: titleStr,
        );
        seq++;
        final alert = MatchAlertNotification(
          id: 'notif-cloud-${DateTime.now().microsecondsSinceEpoch}-$seq-$vin',
          guestId: gid,
          guestName: guestName,
          guestPhone: guestPhone,
          vin: vin,
          vehicleModel: modelLabel,
          vehicleTitle: titleStr,
          message: message,
          location: m['location']?.toString() ?? 'Preston Automotive Group',
          price: _asDouble(m['price']),
          createdAt: m['foundAt']?.toString() ?? nowIso,
          read: false,
        );
        _notifications.insert(0, alert.toJson());
        cloudAlerts.add(alert);
      }
    }

    if (res.localChanged || cloudAlerts.isNotEmpty) {
      await _persist();
    } else {
      await _syncWidget();
    }
    if (cloudAlerts.isNotEmpty) {
      await MatchNotificationService.instance
          .dispatchNewNotifications(cloudAlerts);
    }
    unawaited(_repairZeroScannedGuestsIfNeeded());
    return res;
  }

  static List<Map<String, dynamic>> _mergeTargetSearchStamps(
    List<dynamic>? baseRaw,
    List<dynamic>? otherRaw,
  ) {
    if (baseRaw == null || baseRaw.isEmpty) return <Map<String, dynamic>>[];
    final otherById = <String, Map<String, dynamic>>{};
    if (otherRaw != null) {
      for (final item in otherRaw) {
        if (item is Map) {
          final tid = (item['id']?.toString() ?? '').trim();
          if (tid.isNotEmpty) {
            otherById[tid] = Map<String, dynamic>.from(item);
          }
        }
      }
    }
    return baseRaw.whereType<Map>().map((b) {
      final bm = Map<String, dynamic>.from(b);
      final tid = (bm['id']?.toString() ?? '').trim();
      final om = tid.isNotEmpty ? otherById[tid] : null;
      if (om == null) return bm;
      final bSearch = (bm['lastSearchedAt']?.toString() ?? '').trim();
      final oSearch = (om['lastSearchedAt']?.toString() ?? '').trim();
      final merged = oSearch.compareTo(bSearch) > 0 ? oSearch : bSearch;
      if (merged.isEmpty) return bm;
      return <String, dynamic>{
        ...bm,
        'lastSearchedAt': merged,
      };
    }).toList();
  }

  static ({int totalGuests, int totalMatches, bool localChanged})
      _mergeCloudSnapshotSync(Map<String, dynamic> remote) {
    bool localChanged = false;

    // 1. Merge remote deletedGuestIds tombstones & delistedWebsiteVins tombstones
    final remoteDeleted = remote['deletedGuestIds'];
    if (remoteDeleted is Map) {
      remoteDeleted.forEach((key, value) {
        final delId = key?.toString() ?? '';
        final delIso = value?.toString() ?? '';
        if (delId.isEmpty || delIso.isEmpty) return;

        final prevTomb = _deletedGuestIds[delId] ?? '';
        if (delIso.compareTo(prevTomb) > 0) {
          _deletedGuestIds[delId] = delIso;
        }

        final existingIdx =
            _guests.indexWhere((g) => g['id']?.toString() == delId);
        if (existingIdx != -1) {
          final existing = _guests[existingIdx];
          final localStamp = (existing['updatedAt'] ??
                  existing['lastSearchedAt'] ??
                  existing['createdAt'] ??
                  '')
              .toString();
          if (delIso.compareTo(localStamp) >= 0) {
            _guests.removeAt(existingIdx);
            _matches.removeWhere((m) => m['guestId']?.toString() == delId);
            localChanged = true;
          }
        }
      });
    }

    final remoteDelistedVins = remote['delistedWebsiteVins'];
    if (remoteDelistedVins is Map) {
      remoteDelistedVins.forEach((key, value) {
        final cleanVin = (key?.toString() ?? '').trim().toUpperCase();
        final cleanIso = (value?.toString() ?? '').trim();
        if (cleanVin.isEmpty || cleanIso.isEmpty) return;
        final prev = _delistedWebsiteVins[cleanVin] ?? '';
        if (cleanIso.compareTo(prev) > 0) {
          _delistedWebsiteVins[cleanVin] = cleanIso;
          localChanged = true;
        }
      });
      _capDelistedWebsiteVinsSync();
    }

    // 2. Merge remote guests
    final localGuestsById = <String, int>{};
    for (var i = 0; i < _guests.length; i++) {
      final id = _guests[i]['id']?.toString() ?? '';
      if (id.isNotEmpty) localGuestsById[id] = i;
    }

    final remoteGuests = remote['guests'];
    if (remoteGuests is List) {
      for (final item in remoteGuests) {
        if (item is! Map) continue;
        final rg = _normalizeGuestMap(Map<String, dynamic>.from(item));
        final id = rg['id']?.toString() ?? '';
        final name = rg['name']?.toString() ?? '';
        if (id.isEmpty || name.isEmpty) continue;

        final rgStamp = (rg['updatedAt'] ??
                rg['lastSearchedAt'] ??
                rg['createdAt'] ??
                DateTime.now().toUtc().toIso8601String())
            .toString();
        rg['updatedAt'] = rgStamp;

        final tomb = _deletedGuestIds[id];
        if (tomb != null && tomb.compareTo(rgStamp) >= 0) continue;

        final existingIdx = localGuestsById[id];
        if (existingIdx == null) {
          _guests.add(rg);
          localGuestsById[id] = _guests.length - 1;
          localChanged = true;
        } else {
          final existing = _normalizeGuestMap(_guests[existingIdx]);
          final localStamp = (existing['updatedAt'] ??
                  existing['lastSearchedAt'] ??
                  existing['createdAt'] ??
                  '')
              .toString();

          // Conflict-free union merge of dated clientNotes + deletedNoteIds across devices
          final mergedDelSet = <String>{
            ...((existing['deletedNoteIds'] as List<dynamic>?)
                    ?.map((e) => e.toString()) ??
                const <String>[]),
            ...((rg['deletedNoteIds'] as List<dynamic>?)
                    ?.map((e) => e.toString()) ??
                const <String>[]),
          };
          final notesById = <String, Map<String, dynamic>>{};
          for (final n in [
            ...(existing['clientNotes'] as List<dynamic>? ?? []),
            ...(rg['clientNotes'] as List<dynamic>? ?? []),
          ]) {
            if (n is! Map) continue;
            final nid = n['id']?.toString() ?? '';
            final ntext = (n['text']?.toString() ?? '').trim();
            if (nid.isEmpty || ntext.isEmpty || mergedDelSet.contains(nid)) {
              continue;
            }
            notesById[nid] = Map<String, dynamic>.from(n);
          }
          final mergedNotesList = notesById.values.toList()
            ..sort((a, b) => (b['createdAt'] ?? '')
                .toString()
                .compareTo((a['createdAt'] ?? '').toString()));

          final mergedSeenVins = <String>{
            ...((existing['seenMatchVins'] as List<dynamic>?)
                    ?.map((e) => e.toString().trim())
                    .where((s) => s.isNotEmpty) ??
                const <String>[]),
            ...((rg['seenMatchVins'] as List<dynamic>?)
                    ?.map((e) => e.toString().trim())
                    .where((s) => s.isNotEmpty) ??
                const <String>[]),
          };
          final mergedScheduledVins = <String>{
            ...((existing['scheduledCallVins'] as List<dynamic>?)
                    ?.map((e) => e.toString().trim())
                    .where((s) => s.isNotEmpty) ??
                const <String>[]),
            ...((rg['scheduledCallVins'] as List<dynamic>?)
                    ?.map((e) => e.toString().trim())
                    .where((s) => s.isNotEmpty) ??
                const <String>[]),
          };
          final mergedInitialDone =
              (existing['initialSearchCompleted'] == true) ||
                  (rg['initialSearchCompleted'] == true);

          final localFullScan =
              (existing['lastFullScanAt']?.toString() ?? '').trim();
          final remoteFullScan =
              (rg['lastFullScanAt']?.toString() ?? '').trim();
          final mergedFullScan = remoteFullScan.compareTo(localFullScan) > 0
              ? remoteFullScan
              : localFullScan;

          if (rgStamp.compareTo(localStamp) > 0) {
            final mergedTargets = _mergeTargetSearchStamps(
              rg['vehicleTargets'] as List<dynamic>?,
              existing['vehicleTargets'] as List<dynamic>?,
            );
            _guests[existingIdx] = _normalizeGuestMap(<String, dynamic>{
              ...rg,
              if (mergedTargets.isNotEmpty) 'vehicleTargets': mergedTargets,
              'clientNotes': mergedNotesList,
              'deletedNoteIds': mergedDelSet.toList(),
              'initialSearchCompleted': mergedInitialDone,
              'seenMatchVins': mergedSeenVins.toList(),
              'scheduledCallVins': mergedScheduledVins.toList(),
              if (mergedFullScan.isNotEmpty) 'lastFullScanAt': mergedFullScan,
            });
            localChanged = true;
          } else {
            final mergedLocalTargets = _mergeTargetSearchStamps(
              existing['vehicleTargets'] as List<dynamic>?,
              rg['vehicleTargets'] as List<dynamic>?,
            );
            final targetsChanged = jsonEncode(mergedLocalTargets) !=
                jsonEncode(existing['vehicleTargets'] ?? const []);
            final prevNotesLen =
                (existing['clientNotes'] as List<dynamic>? ?? []).length;
            final prevDelLen =
                (existing['deletedNoteIds'] as List<dynamic>? ?? []).length;
            final prevSeenLen =
                (existing['seenMatchVins'] as List<dynamic>? ?? []).length;
            final prevSchedLen =
                (existing['scheduledCallVins'] as List<dynamic>? ?? []).length;
            if (targetsChanged ||
                mergedFullScan != localFullScan ||
                mergedNotesList.length != prevNotesLen ||
                mergedDelSet.length != prevDelLen ||
                mergedSeenVins.length != prevSeenLen ||
                mergedScheduledVins.length != prevSchedLen ||
                mergedInitialDone !=
                    (existing['initialSearchCompleted'] == true)) {
              _guests[existingIdx] = _normalizeGuestMap(<String, dynamic>{
                ...existing,
                if (mergedLocalTargets.isNotEmpty)
                  'vehicleTargets': mergedLocalTargets,
                'clientNotes': mergedNotesList,
                'deletedNoteIds': mergedDelSet.toList(),
                'initialSearchCompleted': mergedInitialDone,
                'seenMatchVins': mergedSeenVins.toList(),
                'scheduledCallVins': mergedScheduledVins.toList(),
                if (mergedFullScan.isNotEmpty) 'lastFullScanAt': mergedFullScan,
              });
              localChanged = true;
            }
          }
        }
      }
    }

    // Sort guests newest-first by createdAt
    _guests.sort((a, b) => (b['createdAt'] ?? '')
        .toString()
        .compareTo((a['createdAt'] ?? '').toString()));

    // 3. Merge remote matches for active non-deleted guests (rejecting pre-edit, non-matching, or website-delisted vehicles)
    final activeGuestsById = <String, GuestProfile>{};
    for (final g in _guests) {
      final gid = (g['id']?.toString() ?? '').trim();
      if (gid.isNotEmpty) {
        activeGuestsById[gid] = GuestProfile.fromJson(_normalizeGuestMap(g));
      }
    }

    bool isMatchDelistedOrStale(
      Map<String, dynamic> matchMap,
      String rawVin,
      String seenIso,
      GuestProfile mergedGuest,
      VehicleSearchTarget matchedTarget,
    ) {
      if (_isThirdPartyMatchMap(matchMap)) {
        return !_isSelectedCandidateMap(matchMap);
      }
      final upperVin = rawVin.trim().toUpperCase();
      final seen = seenIso.trim();
      if (upperVin.isNotEmpty) {
        final delistedIso = _delistedWebsiteVins[upperVin] ?? '';
        if (delistedIso.isNotEmpty) {
          if (seen.isEmpty || seen.compareTo(delistedIso) <= 0) {
            return true;
          }
          // Vehicle was seen on prestonmotor.com AFTER delistedIso (relisted)
          _delistedWebsiteVins.remove(upperVin);
        }
      }
      if (_isManuallyLinkedMap(matchMap) && _isSelectedCandidateMap(matchMap)) {
        return false;
      }
      final guestScan = (mergedGuest.lastFullScanAt ?? '').trim();
      final targetScan = (matchedTarget.lastSearchedAt ?? '').trim();
      final scanCutoff =
          targetScan.compareTo(guestScan) > 0 ? targetScan : guestScan;
      if (scanCutoff.isNotEmpty &&
          seen.isNotEmpty &&
          seen.compareTo(scanCutoff) < 0) {
        return true;
      }
      return false;
    }

    final beforePruneLen = _matches.length;
    _matches.removeWhere((m) {
      final gid = (m['guestId']?.toString() ?? '').trim();
      final mergedGuest = activeGuestsById[gid];
      if (mergedGuest == null) return true;
      final matchedTarget = resolveMatchingTargetForStoredMatch(m, mergedGuest);
      if (matchedTarget == null) return true;
      final localSeen = (m['lastSeenAt'] ?? m['foundAt'] ?? '').toString();
      final mVin = (m['vin']?.toString() ?? '').trim();
      return isMatchDelistedOrStale(
          m, mVin, localSeen, mergedGuest, matchedTarget);
    });
    if (_matches.length != beforePruneLen) {
      localChanged = true;
    }

    final localMatchesByKey = <String, int>{};
    for (var i = 0; i < _matches.length; i++) {
      final gid = _matches[i]['guestId']?.toString() ?? '';
      final vin = _matches[i]['vin']?.toString() ?? '';
      if (gid.isNotEmpty && vin.isNotEmpty) {
        localMatchesByKey['$gid::$vin'] = i;
      }
    }

    final remoteMatches = remote['matches'];
    if (remoteMatches is List) {
      for (final item in remoteMatches) {
        if (item is! Map) continue;
        final rm = Map<String, dynamic>.from(item);
        final gid = rm['guestId']?.toString() ?? '';
        final vin = rm['vin']?.toString() ?? '';
        final mergedGuest = activeGuestsById[gid];
        if (gid.isEmpty || vin.isEmpty || mergedGuest == null) {
          continue;
        }

        final matchedTarget = resolveMatchingTargetForStoredMatch(
          rm,
          mergedGuest,
        );
        if (matchedTarget == null) {
          localChanged = true;
          continue;
        }

        final key = '$gid::$vin';
        final rmSeen = (rm['lastSeenAt'] ?? rm['foundAt'] ?? '').toString();
        if (isMatchDelistedOrStale(
            rm, vin, rmSeen, mergedGuest, matchedTarget)) {
          localChanged = true;
          continue;
        }

        final existingIdx = localMatchesByKey[key];

        if (existingIdx == null) {
          final isLinkedSel =
              _isManuallyLinkedMap(rm) && _isSelectedCandidateMap(rm);
          final rmTid = (rm['targetId']?.toString() ?? '').trim();
          final guestTargets = mergedGuest.effectiveTargets;
          if (!isLinkedSel &&
              rmTid.isNotEmpty &&
              guestTargets.length > 1 &&
              !guestTargets.any((t) => t.id == rmTid)) {
            localChanged = true;
            continue;
          }
          final targetCutoff =
              (matchedTarget.criteriaUpdatedAt ?? mergedGuest.criteriaUpdatedAt ?? '')
                  .trim();
          if (!isLinkedSel &&
              !_isThirdPartyMatchMap(rm) &&
              targetCutoff.isNotEmpty &&
              rmSeen.isNotEmpty &&
              rmSeen.compareTo(targetCutoff) < 0) {
            localChanged = true;
            continue;
          }

          _matches.add(<String, dynamic>{
            ...rm,
            if (!isLinkedSel && (rm['targetId']?.toString() ?? '').trim().isEmpty)
              'targetId': matchedTarget.id,
          });
          localMatchesByKey[key] = _matches.length - 1;
          localChanged = true;
        } else {
          final existing = _matches[existingIdx];
          final localSeen =
              (existing['lastSeenAt'] ?? existing['foundAt'] ?? '').toString();
          final rmSelUpd =
              (rm['selectedUpdatedAt'] ?? rm['selectedAt'] ?? '').toString();
          final locSelUpd =
              (existing['selectedUpdatedAt'] ?? existing['selectedAt'] ?? '')
                  .toString();
          final remoteSelWins = (rmSelUpd.isNotEmpty &&
                  rmSelUpd.compareTo(locSelUpd) >= 0) ||
              (locSelUpd.isEmpty &&
                  (rm['isSelectedCandidate'] == true ||
                      rm['isSelectedCandidate'] == 1));
          final mergedIsSel = remoteSelWins
              ? (rm['isSelectedCandidate'] == true ||
                  rm['isSelectedCandidate'] == 1)
              : (existing['isSelectedCandidate'] == true ||
                  existing['isSelectedCandidate'] == 1);
          final mergedSelAt =
              remoteSelWins ? rm['selectedAt'] : existing['selectedAt'];
          final mergedSelUpd =
              remoteSelWins ? rm['selectedUpdatedAt'] : existing['selectedUpdatedAt'];
          final mergedIsManuallyLinked = mergedIsSel &&
              (_isManuallyLinkedMap(rm) || _isManuallyLinkedMap(existing));

          final rmRwUpd =
              (rm['recallWatchUpdatedAt'] ?? rm['recallWatchAddedAt'] ?? '')
                  .toString();
          final locRwUpd = (existing['recallWatchUpdatedAt'] ??
                  existing['recallWatchAddedAt'] ??
                  '')
              .toString();
          final remoteRwWins =
              (rmRwUpd.isNotEmpty && rmRwUpd.compareTo(locRwUpd) >= 0) ||
                  (locRwUpd.isEmpty && _isRecallWatchMap(rm));
          final rwSrc = remoteRwWins ? rm : existing;
          final mergedRwFields = <String, dynamic>{
            'isOnRecallWatch': _isRecallWatchMap(rwSrc),
            'recallWatchAddedAt': rwSrc['recallWatchAddedAt'],
            'recallWatchUpdatedAt': rwSrc['recallWatchUpdatedAt'],
            'recallWatchStatus': rwSrc['recallWatchStatus'] ?? '',
            'recallWatchSummary': rwSrc['recallWatchSummary'] ?? '',
            'recallWatchCampaigns':
                rwSrc['recallWatchCampaigns'] ?? const <String>[],
            'recallWatchLastCheckedAt': rwSrc['recallWatchLastCheckedAt'],
            'recallWatchFixNotifiedAt':
                (rm['recallWatchFixNotifiedAt']?.toString().trim().isNotEmpty ??
                        false)
                    ? rm['recallWatchFixNotifiedAt']
                    : existing['recallWatchFixNotifiedAt'],
          };
          if (!_isRecallWatchMap(rwSrc)) {
            mergedRwFields['recallWatchFixNotifiedAt'] = null;
          }

          if (rmSeen.compareTo(localSeen) > 0) {
            final localFound = (existing['foundAt'] ?? rmSeen).toString();
            final remoteFound = (rm['foundAt'] ?? rmSeen).toString();
            final earliestFound =
                remoteFound.isNotEmpty && remoteFound.compareTo(localFound) < 0
                    ? remoteFound
                    : localFound;
            _matches[existingIdx] = <String, dynamic>{
              ...existing,
              ...rm,
              'foundAt': earliestFound,
              'isSelectedCandidate': mergedIsSel,
              'selectedAt': mergedSelAt,
              'selectedUpdatedAt': mergedSelUpd,
              'isManuallyLinked': mergedIsManuallyLinked,
              ...mergedRwFields,
            };
            localChanged = true;
          } else if ((rmSelUpd.isNotEmpty && rmSelUpd.compareTo(locSelUpd) > 0) ||
              (rmRwUpd.isNotEmpty && rmRwUpd.compareTo(locRwUpd) > 0)) {
            _matches[existingIdx] = <String, dynamic>{
              ...existing,
              'isSelectedCandidate': mergedIsSel,
              'selectedAt': mergedSelAt,
              'selectedUpdatedAt': mergedSelUpd,
              'isManuallyLinked': mergedIsManuallyLinked,
              ...mergedRwFields,
            };
            localChanged = true;
          }
        }
      }
    }

    // Enforce invariant: unselected third-party matches never remain in Found Matches
    final preThirdPartySweep = _matches.length;
    _matches.removeWhere(
      (m) => _isThirdPartyMatchMap(m) && !_isSelectedCandidateMap(m),
    );
    if (_matches.length != preThirdPartySweep) {
      localChanged = true;
    }

    // Ensure all synced match VINs are recorded in each guest's seenMatchVins and scheduledCallVins
    for (var i = 0; i < _guests.length; i++) {
      final gid = _guests[i]['id']?.toString() ?? '';
      if (gid.isEmpty) continue;
      final seenSet = <String>{
        ...((_guests[i]['seenMatchVins'] as List<dynamic>?)
                ?.map((e) => e.toString().trim())
                .where((s) => s.isNotEmpty) ??
            const <String>[]),
      };
      final schedSet = <String>{
        ...((_guests[i]['scheduledCallVins'] as List<dynamic>?)
                ?.map((e) => e.toString().trim())
                .where((s) => s.isNotEmpty) ??
            const <String>[]),
      };
      final prevSeenLen = seenSet.length;
      final prevSchedLen = schedSet.length;
      for (final m in _matches) {
        if (m['guestId']?.toString() == gid) {
          final v = (m['vin']?.toString() ?? '').trim();
          if (v.isNotEmpty) {
            seenSet.add(v);
            schedSet.add(v);
          }
        }
      }
      if (seenSet.length != prevSeenLen || schedSet.length != prevSchedLen) {
        _guests[i] = <String, dynamic>{
          ..._guests[i],
          'seenMatchVins': seenSet.toList(),
          'scheduledCallVins': schedSet.toList(),
        };
      }
    }

    // 4. Sync shared settings (Gemini API key if empty locally, model, timezone, OAuth client ID)
    final remoteSettings = remote['settings'];
    if (remoteSettings is Map) {
      final localKey = (_settings['geminiApiKey']?.toString() ?? '').trim();
      final remKey = (remoteSettings['geminiApiKey']?.toString() ?? '').trim();
      if (localKey.isEmpty && remKey.isNotEmpty) {
        _settings['geminiApiKey'] = remKey;
        localChanged = true;
      }
      final remModel = (remoteSettings['geminiModel']?.toString() ?? '').trim();
      if (remModel.isNotEmpty && remModel != _settings['geminiModel']) {
        _settings['geminiModel'] = remModel;
        localChanged = true;
      }
      final remTz = (remoteSettings['timezone']?.toString() ?? '').trim();
      if (remTz.isNotEmpty && remTz != _settings['timezone']) {
        _settings['timezone'] = remTz;
        localChanged = true;
      }
      final localOAuth =
          (_settings['googleOAuthClientId']?.toString() ?? '').trim();
      final remOAuth =
          (remoteSettings['googleOAuthClientId']?.toString() ?? '').trim();
      if (localOAuth.isEmpty && remOAuth.isNotEmpty) {
        _settings['googleOAuthClientId'] = remOAuth;
        localChanged = true;
      }
      final remCalGranted = remoteSettings['calendarPermissionGranted'] == true ||
          remoteSettings['keepCalendarPermissionPermanently'] == true;
      final remCalDismissed =
          remCalGranted || remoteSettings['calendarPromptDismissed'] == true;
      if (remCalGranted &&
          (_settings['calendarPermissionGranted'] != true ||
              _settings['keepCalendarPermissionPermanently'] != true)) {
        _settings['calendarPermissionGranted'] = true;
        _settings['keepCalendarPermissionPermanently'] = true;
        _settings['calendarPromptDismissed'] = true;
        localChanged = true;
      } else if (remCalDismissed &&
          _settings['calendarPromptDismissed'] != true) {
        _settings['calendarPromptDismissed'] = true;
        localChanged = true;
      }
      CalendarService.instance.hydratePersistedState(
        events: _calendarEvents.map(CalendarCallEvent.fromJson).toList(),
        permissionGranted: _settings['calendarPermissionGranted'] == true ||
            _settings['keepCalendarPermissionPermanently'] == true,
        promptDismissed: _settings['calendarPromptDismissed'] == true,
        keepActivePermanently:
            _settings['keepCalendarPermissionPermanently'] == true ||
                _settings['calendarPermissionGranted'] == true,
      );
      final remTaxOverrides = remoteSettings['stateTaxRateOverrides'];
      if (remTaxOverrides is Map && remTaxOverrides.isNotEmpty) {
        final mergedOverrides = <String, dynamic>{
          ...remTaxOverrides.map((k, v) => MapEntry(k.toString(), v)),
          ...PaymentCalculatorService.exportCustomStateTaxRates(),
        };
        final before = PaymentCalculatorService.exportCustomStateTaxRates();
        PaymentCalculatorService.hydrateCustomStateTaxRates(mergedOverrides);
        final after = PaymentCalculatorService.exportCustomStateTaxRates();
        if (!mapEquals(before, after)) {
          _settings['stateTaxRateOverrides'] = after;
          localChanged = true;
        }
      }
    }

    // 5. Merge remote rolling backups (strictly keep last 5 newest)
    final remoteBackups = remote['backups'];
    if (remoteBackups is List && remoteBackups.isNotEmpty) {
      final byId = <String, Map<String, dynamic>>{
        for (final b in _backups)
          if ((b['id']?.toString() ?? '').isNotEmpty) b['id'].toString(): b,
      };
      for (final item in remoteBackups) {
        if (item is! Map) continue;
        final rb = Map<String, dynamic>.from(item);
        final bid = rb['id']?.toString() ?? '';
        final bCreated = rb['createdAt']?.toString() ?? '';
        if (bid.isEmpty || bCreated.isEmpty) continue;
        if (!byId.containsKey(bid)) {
          byId[bid] = rb;
          localChanged = true;
        }
      }
      final mergedList = byId.values.toList()
        ..sort(
          (a, b) => (b['createdAt'] ?? '')
              .toString()
              .compareTo((a['createdAt'] ?? '').toString()),
        );
      _backups = mergedList.take(maxBackups).toList();
    }

    return (
      totalGuests: _guests.length,
      totalMatches: _matches.length,
      localChanged: localChanged,
    );
  }

  // --- Last 5 Backups, Conflict Detection, & Overwrite / Duplicate Restore ---

  static String _computeBackupSignature(
    List<Map<String, dynamic>> guests,
    List<Map<String, dynamic>> matches,
  ) {
    final gParts = [...guests]
        .map((g) {
          final norm = _normalizeGuestMap(g);
          final targets = (norm['vehicleTargets'] as List<dynamic>? ?? [])
              .whereType<Map>()
              .map(
                (t) =>
                    '${t['condition']}|${t['vehicleType'] ?? 'Any'}|${t['minYear']}|${t['maxYear']}|${t['make']}|${t['model']}|${t['trim']}|${t['doors']}|${t['bedLength']}|${t['cabStyle']}|${t['minPrice']}|${t['maxPrice']}|${t['maxMileage']}|${t['drivetrain']}|${t['transmission'] ?? 'Any'}|${t['exteriorColor']}|${(t['features'] as List<dynamic>? ?? []).join(',')}|${t['notes']}',
              )
              .join(';;');
          final notes = (norm['clientNotes'] as List<dynamic>? ?? [])
              .whereType<Map>()
              .map((n) => '${n['id']}:${n['text']}')
              .join(';;');
          return '${norm['id']}|${norm['name']}|${norm['phone']}|${norm['email']}|$targets|$notes';
        })
        .toList()
      ..sort();

    final mParts = [...matches]
        .map(
          (m) =>
              '${m['guestId']}::${m['vin']}::${m['price']}::${(m['isSelectedCandidate'] == true || m['isSelectedCandidate'] == 1) ? '1' : '0'}::${_isRecallWatchMap(m) ? '1' : '0'}:${m['recallWatchStatus'] ?? ''}',
        )
        .toList()
      ..sort();

    return '${gParts.join('###')}@@@${mParts.join('###')}';
  }

  static String _buildGuestComparableSignature(
    Map<String, dynamic> rawGuest,
    int matchCount,
  ) {
    final g = _normalizeGuestMap(rawGuest);
    final targets = (g['vehicleTargets'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map(
          (t) =>
              '${t['condition']}|${t['vehicleType'] ?? 'Any'}|${t['minYear']}|${t['maxYear']}|${t['make']}|${t['model']}|${t['trim']}|${t['doors']}|${t['bedLength']}|${t['cabStyle']}|${t['minPrice']}|${t['maxPrice']}|${t['maxMileage']}|${t['drivetrain']}|${t['transmission'] ?? 'Any'}|${t['exteriorColor']}|${(t['features'] as List<dynamic>? ?? []).join(',')}|${t['notes']}',
        )
        .join(';;');
    final notes = (g['clientNotes'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((n) => (n['text']?.toString() ?? '').trim())
        .join(';;');
    return '${(g['name'] ?? '').toString().trim()}|${(g['phone'] ?? '').toString().trim()}|${(g['email'] ?? '').toString().trim()}|$targets|$notes|$matchCount';
  }

  static Map<String, dynamic>? _recordBackupSnapshotSync({
    required String label,
    String deviceLabel = 'Android / Googlebook',
    bool force = false,
  }) {
    final copiedGuests = _guests
        .map(
          (g) => jsonDecode(jsonEncode(_normalizeGuestMap(g)))
              as Map<String, dynamic>,
        )
        .toList();
    final copiedMatches = _matches.map((m) {
      final cloned = jsonDecode(jsonEncode(m)) as Map<String, dynamic>;
      final hl = (cloned['allHighlights'] as List<dynamic>? ?? [])
          .take(8)
          .map((e) => e.toString())
          .toList();
      cloned['allHighlights'] = hl;
      return cloned;
    }).toList();

    final signature = _computeBackupSignature(copiedGuests, copiedMatches);
    if (!force &&
        _backups.isNotEmpty &&
        _backups.first['signature']?.toString() == signature) {
      return null;
    }

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final backupMap = <String, dynamic>{
      'id':
          'backup-${DateTime.now().microsecondsSinceEpoch}-${_backups.length + 1}',
      'label': label.trim().isNotEmpty ? label.trim() : 'Data Backup',
      'deviceLabel': deviceLabel,
      'signature': signature,
      'createdAt': nowIso,
      'guests': copiedGuests,
      'matches': copiedMatches,
    };

    _backups.insert(0, backupMap);
    if (_backups.length > maxBackups) {
      _backups = _backups.take(maxBackups).toList();
    }
    return backupMap;
  }

  static BackupEntry _hydrateBackupEntry(Map<String, dynamic> rawBackup) {
    final bGuests = (rawBackup['guests'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => _normalizeGuestMap(Map<String, dynamic>.from(e)))
        .toList();
    final bMatches = (rawBackup['matches'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    final matchCountsByGuest = <String, int>{};
    for (final m in bMatches) {
      final gid = m['guestId']?.toString() ?? '';
      if (gid.isNotEmpty) {
        matchCountsByGuest[gid] = (matchCountsByGuest[gid] ?? 0) + 1;
      }
    }

    final previews = bGuests.map((g) {
      final gid = g['id']?.toString() ?? '';
      final profile = GuestProfile.fromJson({
        ...g,
        'matchCount': matchCountsByGuest[gid] ?? 0,
      });
      return BackupGuestPreview(
        id: profile.id,
        name: profile.name,
        phone: profile.phone,
        email: profile.email,
        targetSummary: profile.targetVehicleLabel,
        noteCount: profile.clientNotes.length,
        matchCount: matchCountsByGuest[gid] ?? 0,
      );
    }).toList();

    return BackupEntry(
      id: rawBackup['id']?.toString() ?? '',
      createdAt: rawBackup['createdAt']?.toString() ?? '',
      label: rawBackup['label']?.toString() ?? 'Data Backup',
      deviceLabel: rawBackup['deviceLabel']?.toString() ?? '',
      guestCount: bGuests.length,
      matchCount: bMatches.length,
      guestsPreview: previews,
    );
  }

  static Map<String, dynamic>? _findMatchingCurrentGuestMap(
    Map<String, dynamic> backupGuest,
    List<Map<String, dynamic>> currentGuests,
  ) {
    final bgId = (backupGuest['id']?.toString() ?? '').trim();
    final bgNameLower =
        (backupGuest['name']?.toString() ?? '').trim().toLowerCase();
    if (bgId.isNotEmpty) {
      for (final cg in currentGuests) {
        if ((cg['id']?.toString() ?? '').trim() == bgId) return cg;
      }
    }
    if (bgNameLower.isNotEmpty) {
      for (final cg in currentGuests) {
        if ((cg['name']?.toString() ?? '').trim().toLowerCase() ==
            bgNameLower) {
          return cg;
        }
      }
    }
    return null;
  }

  static String _makeUniqueDuplicateName(
    String baseName,
    Set<String> takenLowerNames,
  ) {
    final clean = baseName.trim().isNotEmpty ? baseName.trim() : 'Guest';
    final first = '$clean (Copy)';
    if (takenLowerNames.add(first.toLowerCase())) {
      return first;
    }
    int idx = 2;
    while (idx < 1000) {
      final candidate = '$clean (Copy $idx)';
      if (takenLowerNames.add(candidate.toLowerCase())) {
        return candidate;
      }
      idx++;
    }
    return '$clean (${DateTime.now().millisecondsSinceEpoch})';
  }

  static Future<List<BackupEntry>> getBackups() async {
    await ensureInitialized();
    if (_guests.isNotEmpty && _backups.isEmpty) {
      _recordBackupSnapshotSync(
        label: 'Initial Data Backup',
        force: true,
      );
      await _persist();
    }
    final sorted = [..._backups]
      ..sort(
        (a, b) => (b['createdAt'] ?? '')
            .toString()
            .compareTo((a['createdAt'] ?? '').toString()),
      );
    return sorted.take(maxBackups).map(_hydrateBackupEntry).toList();
  }

  static Future<List<BackupEntry>> createManualBackup({
    String label = 'Manual Backup',
  }) async {
    await ensureInitialized();
    _recordBackupSnapshotSync(
      label: label.trim().isNotEmpty ? label.trim() : 'Manual Backup',
      force: true,
    );
    await _persist();
    onDataMutatedForCloudSave?.call();
    return getBackups();
  }

  static Future<BackupConflictPreview> inspectBackupConflicts(
    String backupId,
  ) async {
    await ensureInitialized();
    final rawBackup = _backups.firstWhere(
      (b) => b['id']?.toString() == backupId,
      orElse: () => throw Exception('Selected backup was not found.'),
    );

    final bGuests = (rawBackup['guests'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => _normalizeGuestMap(Map<String, dynamic>.from(e)))
        .toList();
    final bMatches = (rawBackup['matches'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    final bMatchCount = <String, int>{};
    for (final m in bMatches) {
      final gid = m['guestId']?.toString() ?? '';
      if (gid.isNotEmpty) bMatchCount[gid] = (bMatchCount[gid] ?? 0) + 1;
    }

    final cMatchCount = <String, int>{};
    for (final m in _matches) {
      final gid = m['guestId']?.toString() ?? '';
      if (gid.isNotEmpty) cMatchCount[gid] = (cMatchCount[gid] ?? 0) + 1;
    }

    final conflictingNames = <String>[];
    final modifiedNames = <String>[];
    final nonConflictingNames = <String>[];

    for (final bg in bGuests) {
      final name = (bg['name']?.toString() ?? '').trim();
      if (name.isEmpty) continue;
      final existing = _findMatchingCurrentGuestMap(bg, _guests);
      if (existing != null) {
        conflictingNames.add(name);
        final bgSig = _buildGuestComparableSignature(
          bg,
          bMatchCount[bg['id']?.toString() ?? ''] ?? 0,
        );
        final cgSig = _buildGuestComparableSignature(
          existing,
          cMatchCount[existing['id']?.toString() ?? ''] ?? 0,
        );
        if (bgSig != cgSig) {
          modifiedNames.add(name);
        }
      } else {
        nonConflictingNames.add(name);
      }
    }

    return BackupConflictPreview(
      backup: _hydrateBackupEntry(rawBackup),
      hasConflicts: conflictingNames.isNotEmpty,
      conflictingGuestNames: conflictingNames,
      modifiedConflictNames: modifiedNames,
      nonConflictingGuestNames: nonConflictingNames,
    );
  }

  static Future<BackupRestoreResult> restoreBackup(
    String backupId, {
    BackupConflictResolution? resolution,
  }) async {
    await ensureInitialized();
    final targetBackup = _backups.firstWhere(
      (b) => b['id']?.toString() == backupId,
      orElse: () => throw Exception('Selected backup was not found.'),
    );

    final bGuests = (targetBackup['guests'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map(
          (e) => _normalizeGuestMap(
            jsonDecode(jsonEncode(e)) as Map<String, dynamic>,
          ),
        )
        .toList();
    final bMatches = (targetBackup['matches'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => jsonDecode(jsonEncode(e)) as Map<String, dynamic>)
        .toList();

    final preRestoreGuests = [..._guests];
    final hasAnyConflict = bGuests.any(
      (bg) => _findMatchingCurrentGuestMap(bg, preRestoreGuests) != null,
    );

    if (hasAnyConflict && resolution == null) {
      throw Exception(
        'Conflicting guest entries exist. Please choose Overwrite or Duplicate.',
      );
    }

    // Preserve pre-restore state in backup history if it differs from newest backup
    if (_guests.isNotEmpty) {
      _recordBackupSnapshotSync(
        label: 'Auto-Backup • Pre-Restore Snapshot',
        force: false,
      );
    }

    final matchesByGuestId = <String, List<Map<String, dynamic>>>{};
    for (final m in bMatches) {
      final gid = m['guestId']?.toString() ?? '';
      if (gid.isEmpty) continue;
      matchesByGuestId.putIfAbsent(gid, () => []).add(m);
    }

    final takenLowerNames = <String>{
      for (final cg in _guests)
        if ((cg['name']?.toString() ?? '').trim().isNotEmpty)
          cg['name'].toString().trim().toLowerCase(),
    };

    final nowIso = DateTime.now().toUtc().toIso8601String();
    int restoredCount = 0;
    int overwrittenCount = 0;
    int duplicatedCount = 0;
    int seq = 0;

    for (final bg in bGuests) {
      final rawName = (bg['name']?.toString() ?? '').trim();
      if (rawName.isEmpty) continue;
      seq++;

      final origId =
          (bg['id']?.toString() ?? '').trim().isNotEmpty
              ? bg['id'].toString().trim()
              : 'guest-restored-${DateTime.now().microsecondsSinceEpoch}-$seq';
      final guestMatches = matchesByGuestId[origId] ?? const [];
      final existing = _findMatchingCurrentGuestMap(bg, preRestoreGuests);

      String targetGuestId = origId;
      String targetName = rawName;
      String createdAtToUse = (bg['createdAt']?.toString() ?? nowIso).trim();
      if (createdAtToUse.isEmpty) createdAtToUse = nowIso;
      final targetIdRemap = <String, String>{};
      final isDuplicate =
          existing != null && resolution == BackupConflictResolution.duplicate;

      if (existing == null) {
        restoredCount++;
        takenLowerNames.add(targetName.toLowerCase());
        _deletedGuestIds.remove(targetGuestId);
      } else if (resolution == BackupConflictResolution.overwrite) {
        overwrittenCount++;
        targetGuestId = existing['id']?.toString() ?? origId;
        _deletedGuestIds.remove(targetGuestId);
        _deletedGuestIds.remove(origId);
        _guests.removeWhere(
          (g) =>
              g['id']?.toString() == targetGuestId ||
              g['id']?.toString() == origId,
        );
        _matches.removeWhere(
          (m) =>
              m['guestId']?.toString() == targetGuestId ||
              m['guestId']?.toString() == origId,
        );
      } else {
        duplicatedCount++;
        targetGuestId =
            'guest-dup-${DateTime.now().microsecondsSinceEpoch}-$seq';
        targetName = _makeUniqueDuplicateName(rawName, takenLowerNames);
        createdAtToUse = nowIso;
      }

      final rawTargets = (bg['vehicleTargets'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final remappedTargets = <Map<String, dynamic>>[];
      for (var i = 0; i < rawTargets.length; i++) {
        final oldTid =
            (rawTargets[i]['id']?.toString() ?? '$origId-vt-${i + 1}');
        final newTid = isDuplicate ? '$targetGuestId-vt-${i + 1}' : oldTid;
        targetIdRemap[oldTid] = newTid;
        remappedTargets.add(<String, dynamic>{
          ...rawTargets[i],
          'id': newTid,
        });
      }

      final remappedNotes = <Map<String, dynamic>>[];
      final rawNotes = (bg['clientNotes'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      for (var i = 0; i < rawNotes.length; i++) {
        remappedNotes.add(<String, dynamic>{
          ...rawNotes[i],
          'id': isDuplicate
              ? '$targetGuestId-note-${i + 1}'
              : (rawNotes[i]['id']?.toString() ??
                    '$targetGuestId-note-${i + 1}'),
        });
      }

      final matchVins = guestMatches
          .map((m) => (m['vin']?.toString() ?? '').trim())
          .where((v) => v.isNotEmpty)
          .toSet();
      final seenVins = <String>{
        ...((bg['seenMatchVins'] as List<dynamic>? ?? [])
            .map((e) => e.toString().trim())
            .where((s) => s.isNotEmpty)),
        ...matchVins,
      }.toList();
      final schedVins = <String>{
        ...((bg['scheduledCallVins'] as List<dynamic>? ?? [])
            .map((e) => e.toString().trim())
            .where((s) => s.isNotEmpty)),
        ...matchVins,
      }.toList();

      final normalizedRestored = _normalizeGuestMap(<String, dynamic>{
        ...bg,
        'id': targetGuestId,
        'name': targetName,
        'vehicleTargets': remappedTargets,
        'clientNotes': remappedNotes,
        if (isDuplicate) 'deletedNoteIds': <String>[],
        'initialSearchCompleted':
            (bg['initialSearchCompleted'] == true) ||
            ((bg['lastSearchedAt']?.toString() ?? '').isNotEmpty) ||
            matchVins.isNotEmpty,
        'seenMatchVins': seenVins,
        'scheduledCallVins': schedVins,
        'createdAt': createdAtToUse,
        'updatedAt': nowIso,
      });

      _guests.insert(0, normalizedRestored);

      int mSeq = 0;
      for (final m in guestMatches) {
        final vin = (m['vin']?.toString() ?? '').trim();
        if (vin.isEmpty) continue;
        mSeq++;
        final oldTid = m['targetId']?.toString() ?? '';
        final mappedTid = targetIdRemap[oldTid] ?? oldTid;
        _matches.add(<String, dynamic>{
          ...m,
          'id': isDuplicate
              ? 'match-dup-${DateTime.now().microsecondsSinceEpoch}-$seq-$mSeq'
              : (m['id']?.toString() ??
                    'match-${DateTime.now().microsecondsSinceEpoch}-$seq-$mSeq'),
          'guestId': targetGuestId,
          'targetId': mappedTid,
          'lastSeenAt': nowIso,
        });
      }
    }

    _guests.sort(
      (a, b) => (b['createdAt'] ?? '')
          .toString()
          .compareTo((a['createdAt'] ?? '').toString()),
    );

    await _persist();
    onDataMutatedForCloudSave?.call();

    final parts = <String>[];
    if (overwrittenCount > 0) parts.add('$overwrittenCount overwritten');
    if (duplicatedCount > 0) parts.add('$duplicatedCount duplicated');
    if (restoredCount > 0) parts.add('$restoredCount restored');
    final detail = parts.isNotEmpty ? parts.join(', ') : '0 changes';

    return BackupRestoreResult(
      backupId: backupId,
      resolution: hasAnyConflict ? resolution!.wireValue : 'none',
      restoredGuests: restoredCount,
      overwrittenGuests: overwrittenCount,
      duplicatedGuests: duplicatedCount,
      totalGuests: _guests.length,
      totalMatches: _matches.length,
      summary:
          'Backup loaded ($detail) • ${_guests.length} active guest(s), ${_matches.length} match(es).',
    );
  }

  static Future<List<RecentVinRecallEntry>> getRecentVinRecallChecks() async {
    await ensureInitialized();
    final sorted = [..._recallChecks]..sort(
        (a, b) => (b['checkedAt']?.toString() ?? '')
            .compareTo(a['checkedAt']?.toString() ?? ''),
      );
    return sorted
        .take(15)
        .map((r) => RecentVinRecallEntry.fromJson(r))
        .toList();
  }

  static Map<String, String> _getRecallOverridesForVin(String vin) {
    final cleanVin = vin.trim().toUpperCase();
    final prefix = '$cleanVin::';
    final out = <String, String>{};
    for (final entry in _recallStatusOverrides.entries) {
      if (entry.key.startsWith(prefix)) {
        out[entry.key.substring(prefix.length)] = entry.value;
      }
    }
    return out;
  }

  static Future<({VinRecallCheckResult result, List<RecentVinRecallEntry> recent})>
      _saveAndReturnRecallResult(VinRecallCheckResult result) async {
    _recallResultsByVin[result.vin] = result.toJson();

    final entry = RecentVinRecallEntry(
      vin: result.vin,
      vehicleTitle: result.vehicleTitle,
      hasRecalls: result.hasRecalls,
      recallCount: result.recallCount,
      incompleteCount: result.incompleteCount,
      completeCount: result.completeCount,
      verdictHeadline: result.verdictHeadline,
      checkedAt: result.checkedAt,
    ).toJson();

    _recallChecks.removeWhere(
      (r) => (r['vin']?.toString() ?? '').toUpperCase() == result.vin,
    );
    _recallChecks.insert(0, entry);
    if (_recallChecks.length > 15) {
      final keepVins = _recallChecks
          .take(15)
          .map((r) => (r['vin']?.toString() ?? '').toUpperCase())
          .toSet();
      _recallChecks = _recallChecks.take(15).toList();
      _recallResultsByVin.removeWhere((k, _) => !keepVins.contains(k));
    }
    await _persist();
    if (!_isEvaluatingRecallWatches) {
      await _applyKnownRecallResultToWatchedMatches(result);
    }

    final recent = _recallChecks
        .map((r) => RecentVinRecallEntry.fromJson(r))
        .toList();
    return (result: result, recent: recent);
  }

  static Future<void> _applyKnownRecallResultToWatchedMatches(
    VinRecallCheckResult result,
  ) async {
    final targetVin = result.vin.trim().toUpperCase();
    if (targetVin.isEmpty) return;

    bool mutated = false;
    int fixesTriggered = 0;
    final createdAlerts = <MatchAlertNotification>[];
    final nowIso = DateTime.now().toUtc().toIso8601String();

    for (var mIdx = 0; mIdx < _matches.length; mIdx++) {
      final m = _matches[mIdx];
      if (!_isRecallWatchMap(m)) continue;
      final mVin = (m['vin']?.toString() ?? '').trim().toUpperCase();
      if (mVin != targetVin) continue;
      if ((m['recallWatchFixNotifiedAt']?.toString() ?? '')
          .trim()
          .isNotEmpty) {
        continue;
      }

      final gid = (m['guestId']?.toString() ?? '').trim();
      final gIdx = _guests.indexWhere((g) => g['id']?.toString() == gid);
      if (gIdx == -1) continue;

      _guests[gIdx] = _normalizeGuestMap(_guests[gIdx]);
      final guest = _hydrateGuest(_guests[gIdx]);
      final prevStatus = (m['recallWatchStatus']?.toString() ?? '').trim();
      final eval = _computeRecallWatchUpdateFromCheck(
        currentMatch: m,
        guest: guest,
        result: result,
        nowIso: nowIso,
        isInitialPlacement: prevStatus == 'pending_check' || prevStatus.isEmpty,
      );

      _matches[mIdx] = eval.updatedMatchMap;
      mutated = true;

      if (eval.triggerFixAlert) {
        fixesTriggered++;
        _guests[gIdx] = <String, dynamic>{
          ..._guests[gIdx],
          'updatedAt': nowIso,
        };
        final alert = await _scheduleRecallFixCallAndCreateAlert(
          guest: guest,
          matchMap: eval.updatedMatchMap,
          relevantCampaigns: eval.relevantCampaigns,
          campaignBadge: eval.campaignBadge,
          nowIso: nowIso,
        );
        createdAlerts.add(alert);
      }
    }

    if (mutated) {
      await _persist();
    }
    if (createdAlerts.isNotEmpty) {
      await MatchNotificationService.instance
          .dispatchNewNotifications(createdAlerts);
    }
    if (fixesTriggered > 0 && !_isRunningBatch) {
      onDataMutatedForCloudSave?.call();
    }
  }

  static Future<({VinRecallCheckResult result, List<RecentVinRecallEntry> recent})>
      checkVinRecalls(String rawVin) async {
    await ensureInitialized();
    final validation = NhtsaRecallService.validateAndNormalizeVin(rawVin);
    if (!validation.valid) {
      throw Exception(validation.error);
    }
    final apiKey = (_settings['geminiApiKey']?.toString() ?? '').trim();
    final model = (_settings['geminiModel']?.toString() ?? 'gemini-2.5-flash')
        .trim();
    final manualOverrides = _getRecallOverridesForVin(validation.vin);

    final result = await NhtsaRecallService.checkVinRecalls(
      rawVin: validation.vin,
      geminiApiKey: apiKey,
      geminiModel: model.isNotEmpty ? model : 'gemini-2.5-flash',
      manualOverrides: manualOverrides,
    );

    return _saveAndReturnRecallResult(result);
  }

  static Future<({VinRecallCheckResult result, List<RecentVinRecallEntry> recent})>
      updateVinRecallStatus({
    required String vin,
    required String campaignNumber,
    required String status,
  }) async {
    await ensureInitialized();
    final validation = NhtsaRecallService.validateAndNormalizeVin(vin);
    if (!validation.valid) {
      throw Exception(validation.error);
    }
    final cleanCampaign = campaignNumber.trim();
    final cleanStatus = status.trim().toLowerCase();
    final key = '${validation.vin}::$cleanCampaign';

    if (cleanStatus == 'auto' || cleanStatus == 'reset') {
      _recallStatusOverrides.remove(key);
      _cachedNautilusHybridScan = null;
      _cachedNautilusHybridScanAt = null;
      return checkVinRecalls(validation.vin);
    }

    _recallStatusOverrides[key] = cleanStatus;
    _cachedNautilusHybridScan = null;
    _cachedNautilusHybridScanAt = null;
    final cachedJson = _recallResultsByVin[validation.vin];
    if (cachedJson == null) {
      return checkVinRecalls(validation.vin);
    }

    final current = VinRecallCheckResult.fromJson(cachedJson);
    final updated = NhtsaRecallService.applyManualOverridesToResult(
      current,
      {cleanCampaign: cleanStatus},
    );
    return _saveAndReturnRecallResult(updated);
  }

  static List<Map<String, dynamic>> _cachedFullCatalog = [];
  static DateTime? _cachedFullCatalogAt;
  static NautilusHybridRecallScanResult? _cachedNautilusHybridScan;
  static DateTime? _cachedNautilusHybridScanAt;

  static Future<Map<String, dynamic>?> _fetchWebJsonFeed(
    String fileName,
  ) async {
    final bucket = DateTime.now().millisecondsSinceEpoch ~/ 180000;
    final candidates = <Uri>[
      Uri.base.resolve('data/$fileName?b=$bucket'),
      Uri.parse('$_publicWebFeedBase/$fileName?b=$bucket'),
    ];
    for (final uri in candidates) {
      try {
        final res = await http
            .get(uri, headers: const {'Accept': 'application/json'})
            .timeout(const Duration(seconds: 20));
        if (res.statusCode == 200) {
          final parsed = jsonDecode(res.body);
          if (parsed is Map) {
            return Map<String, dynamic>.from(parsed);
          }
        }
      } catch (_) {}
    }
    return null;
  }

  static Future<List<Map<String, dynamic>>> fetchEntirePrestonCatalog({
    bool forceRefresh = false,
  }) async {
    final now = DateTime.now();
    if (!forceRefresh &&
        _cachedFullCatalog.isNotEmpty &&
        _cachedFullCatalogAt != null &&
        now.difference(_cachedFullCatalogAt!) < const Duration(minutes: 5)) {
      return _cachedFullCatalog;
    }

    if (kIsWeb) {
      final feed = await _fetchWebJsonFeed('preston_inventory.json');
      final rawVehicles = feed?['vehicles'] as List<dynamic>? ?? const [];
      final merged = rawVehicles
          .whereType<Map>()
          .map((e) => NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle(
                Map<String, dynamic>.from(e),
              ))
          .where((v) => (v['vin']?.toString() ?? '').trim().isNotEmpty)
          .toList();
      if (merged.isNotEmpty) {
        _cachedFullCatalog = merged;
        _cachedFullCatalogAt = now;
      }
      return merged;
    }

    final client = http.Client();
    try {
      await _refreshPrestonConfig(client);
      final results = await Future.wait([
        _queryAllCosmosPages(
          client,
          _newPageId,
          const {},
          concurrency: 6,
        ),
        _queryAllCosmosPages(
          client,
          _usedPageId,
          const {},
          concurrency: 6,
        ),
      ]);
      final byVin = <String, Map<String, dynamic>>{};
      for (final list in results) {
        for (final v in list) {
          final vin = v['vin']?.toString() ?? '';
          if (vin.isEmpty) continue;
          byVin.putIfAbsent(vin, () => v);
        }
      }
      final merged = byVin.values.toList();
      await _enrichLincolnVehiclesFromVdp(client, merged);
      if (merged.isNotEmpty) {
        _cachedFullCatalog = merged;
        _cachedFullCatalogAt = now;
      }
      return merged;
    } finally {
      client.close();
    }
  }

  static Future<NautilusHybridRecallScanResult>
      scan2026NautilusHybridsRecallFree({
    bool forceRefresh = false,
    @visibleForTesting List<Map<String, dynamic>>? mockInventoryOverride,
    @visibleForTesting
    Future<({DecodedVinVehicle vehicle, VinOpenRecallLookup openCheck})>
            Function(String vin)?
        mockPerVinInspector,
    @visibleForTesting List<NhtsaRecallCampaign>? mockSharedModelRecalls,
  }) async {
    if (NhtsaRecallService.hasMockNautilusHybridScanHandler) {
      return NhtsaRecallService.scan2026NautilusHybridsRecallFree(
        nautilusInventory: const [],
        forceRefresh: forceRefresh,
      );
    }
    await ensureInitialized();

    final now = DateTime.now();
    if (!forceRefresh &&
        mockInventoryOverride == null &&
        _cachedNautilusHybridScan != null &&
        _cachedNautilusHybridScanAt != null &&
        now.difference(_cachedNautilusHybridScanAt!) <
            const Duration(minutes: 3)) {
      return _cachedNautilusHybridScan!;
    }

    if (kIsWeb && mockInventoryOverride == null) {
      final feed = await _fetchWebJsonFeed('nautilus_hybrids_2026.json');
      if (feed != null && feed.containsKey('recallFreeVehicles')) {
        final parsed = NautilusHybridRecallScanResult.fromJson(feed);
        _cachedNautilusHybridScan = parsed;
        _cachedNautilusHybridScanAt = now;
        return parsed;
      }
    }

    List<Map<String, dynamic>> nautilusInv;
    if (mockInventoryOverride != null) {
      nautilusInv = mockInventoryOverride;
    } else {
      final probeGuest = GuestProfile(
        id: 'probe-2026-nautilus-hybrid',
        name: '2026 Lincoln Nautilus Probe',
        condition: 'Any',
        make: 'Lincoln',
        model: 'Nautilus',
        createdAt: DateTime.now().toUtc().toIso8601String(),
      );
      nautilusInv = await _fetchPrestonCandidates(probeGuest);
    }

    final apiKey = (_settings['geminiApiKey']?.toString() ?? '').trim();
    final model =
        (_settings['geminiModel']?.toString() ?? 'gemini-2.5-flash').trim();

    final result = await NhtsaRecallService.scan2026NautilusHybridsRecallFree(
      nautilusInventory: nautilusInv,
      forceRefresh: forceRefresh,
      geminiApiKey: apiKey,
      geminiModel: model.isNotEmpty ? model : 'gemini-2.5-flash',
      getManualOverridesForVin: _getRecallOverridesForVin,
      mockPerVinInspector: mockPerVinInspector,
      mockSharedModelRecalls: mockSharedModelRecalls,
    );

    if (mockInventoryOverride == null && result.total2026NautilusInStock > 0) {
      _cachedNautilusHybridScan = result;
      _cachedNautilusHybridScanAt = DateTime.now();
    }
    return result;
  }

  static Future<DealerInventoryRecallScanResult>
      scanDealerInventoryRecallFree({
    required String websiteUrl,
    String make = '',
    String model = '',
    String trim = '',
    @visibleForTesting List<Map<String, dynamic>>? mockInventoryOverride,
    @visibleForTesting
    Future<({DecodedVinVehicle vehicle, VinOpenRecallLookup openCheck})>
            Function(String vin)?
        mockPerVinInspector,
    @visibleForTesting
    Map<String, List<NhtsaRecallCampaign>>? mockModelRecallsByYearMakeModel,
  }) async {
    if (NhtsaRecallService.hasMockDealerInventoryRecallScanHandler) {
      return NhtsaRecallService.scanDealerInventoryRecallFree(
        dealershipName: '',
        websiteUrl: websiteUrl,
        dealerInventory: const [],
        make: make,
        model: model,
        trim: trim,
      );
    }

    await ensureInitialized();
    final norm = ThirdPartyDealerService.normalizeDealershipWebsiteUrl(
      websiteUrl,
    );

    final normalizedSpec = NaturalLanguageVehicleParser.parseCriteriaMap({
      'condition': 'Any',
      'make': make.trim(),
      'model': model.trim(),
      'trim': trim.trim(),
    });
    final targetMake = (normalizedSpec['make']?.toString() ?? make).trim();
    final targetModel = (normalizedSpec['model']?.toString() ?? model).trim();
    final targetTrim = (normalizedSpec['trim']?.toString() ?? trim).trim();

    if (targetMake.isEmpty && targetModel.isEmpty) {
      throw Exception('Please enter a Make or Model to search.');
    }

    final apiKey = (_settings['geminiApiKey']?.toString() ?? '').trim();
    final geminiModel =
        (_settings['geminiModel']?.toString() ?? 'gemini-2.5-flash').trim();

    String resolvedDealerName = norm.fallbackDealerName;
    String resolvedWebsiteUrl = norm.entryUri.toString();
    List<Map<String, dynamic>> dealerInventory;

    if (mockInventoryOverride != null) {
      dealerInventory = mockInventoryOverride;
    } else if (kIsWeb &&
        norm.host.contains('prestonmotor.com') &&
        ThirdPartyDealerService.mockInventoryFetcher == null) {
      resolvedDealerName = 'Preston Automotive Group';
      dealerInventory = await fetchEntirePrestonCatalog();
    } else {
      final probeGuest = GuestProfile(
        id: 'probe-dealer-recall-scan',
        name: 'Dealer Recall Probe',
        condition: 'Any',
        make: targetMake,
        model: targetModel,
        trim: targetTrim,
        createdAt: DateTime.now().toUtc().toIso8601String(),
      );
      final fetched = await ThirdPartyDealerService.fetchDealershipInventory(
        rawWebsiteUrl: websiteUrl,
        guest: probeGuest,
        geminiApiKey: apiKey,
        geminiModel: geminiModel.isNotEmpty ? geminiModel : 'gemini-2.5-flash',
      );
      resolvedDealerName = fetched.dealershipName;
      resolvedWebsiteUrl = fetched.websiteUrl;
      dealerInventory = fetched.vehicles;
    }

    return NhtsaRecallService.scanDealerInventoryRecallFree(
      dealershipName: resolvedDealerName,
      websiteUrl: resolvedWebsiteUrl,
      dealerInventory: dealerInventory,
      make: targetMake,
      model: targetModel,
      trim: targetTrim,
      geminiApiKey: apiKey,
      geminiModel: geminiModel.isNotEmpty ? geminiModel : 'gemini-2.5-flash',
      getManualOverridesForVin: _getRecallOverridesForVin,
      mockPerVinInspector: mockPerVinInspector,
      mockModelRecallsByYearMakeModel: mockModelRecallsByYearMakeModel,
    );
  }

  static Future<DocumentEquivalentSearchResult>
      findEquivalentVehiclesFromDocument({
    required PickedDocumentFile document,
    String extraNotes = '',
    @visibleForTesting List<Map<String, dynamic>>? mockCatalogOverride,
  }) async {
    if (DocumentEquivalentService.hasMockSearchHandler) {
      return DocumentEquivalentService.findClosestEquivalents(
        document: document,
        entireCatalog: const <Map<String, dynamic>>[],
        extraNotes: extraNotes,
      );
    }
    await ensureInitialized();
    final catalog = mockCatalogOverride ?? await fetchEntirePrestonCatalog();
    final apiKey = (_settings['geminiApiKey']?.toString() ?? '').trim();
    final model =
        (_settings['geminiModel']?.toString() ?? 'gemini-2.5-flash').trim();

    return DocumentEquivalentService.findClosestEquivalents(
      document: document,
      entireCatalog: catalog,
      geminiApiKey: apiKey,
      geminiModel: model.isNotEmpty ? model : 'gemini-2.5-flash',
      extraNotes: extraNotes,
    );
  }

  static ({String username, String password}) _resolveStickerPullCreds() {
    final savedUser = (_settings['stickerPullUsername']?.toString() ?? '').trim();
    final savedPass = _settings['stickerPullPassword']?.toString() ?? '';
    return (
      username:
          savedUser.isNotEmpty ? savedUser : WindowStickerService.defaultUsername,
      password:
          savedPass.isNotEmpty ? savedPass : WindowStickerService.defaultPassword,
    );
  }

  static Future<
      ({
        String portalUrl,
        String accountEmail,
        List<RecentWindowStickerEntry> recent,
      })> getRecentWindowStickers() async {
    await ensureInitialized();
    final creds = _resolveStickerPullCreds();
    final combined = <RecentWindowStickerEntry>[
      for (final raw in _recentWindowStickers)
        RecentWindowStickerEntry.fromJson(raw),
    ];
    final seen = combined.map((e) => e.vin).toSet();

    final remote = await WindowStickerService.fetchRemoteStickerHistory(
      username: creds.username,
      password: creds.password,
    );
    for (final item in remote) {
      if (item.vin.length == 17 && !seen.contains(item.vin)) {
        seen.add(item.vin);
        combined.add(item);
      }
    }

    return (
      portalUrl: WindowStickerService.stickerPullPortalUrl,
      accountEmail: creds.username,
      recent: combined.take(15).toList(),
    );
  }

  static Future<
      ({
        WindowStickerResult result,
        List<RecentWindowStickerEntry> recent,
      })> pullWindowSticker(String vin) async {
    await ensureInitialized();
    final creds = _resolveStickerPullCreds();
    final apiKey = (_settings['geminiApiKey']?.toString() ?? '').trim();
    final model =
        (_settings['geminiModel']?.toString() ?? 'gemini-2.5-flash').trim();

    final result = await WindowStickerService.pullWindowSticker(
      rawVin: vin,
      username: creds.username,
      password: creds.password,
      geminiApiKey: apiKey,
      geminiModel: model.isNotEmpty ? model : 'gemini-2.5-flash',
    );

    final newEntry = RecentWindowStickerEntry(
      vin: result.vin,
      year: result.year,
      make: result.make,
      model: result.model,
      trim: result.trim,
      vehicleTitle: result.displayTitle,
      pulledAt: result.pulledAt,
      pdfUrl: result.pdfUrl,
      ipacketViewerUrl: result.ipacketViewerUrl,
      totalMsrp: result.totalMsrp,
    );

    _recentWindowStickers.removeWhere(
      (e) => (e['vin']?.toString() ?? '').toUpperCase() == result.vin,
    );
    _recentWindowStickers.insert(0, newEntry.toJson());
    if (_recentWindowStickers.length > 15) {
      _recentWindowStickers = _recentWindowStickers.take(15).toList();
    }
    await _persist();

    final recentList = _recentWindowStickers
        .map(RecentWindowStickerEntry.fromJson)
        .toList();
    return (result: result, recent: recentList);
  }

  static Future<
      ({
        String portalUrl,
        String accountEmail,
        List<RecentAutoCheckEntry> recent,
      })> getRecentAutoCheckReports() async {
    await ensureInitialized();
    final creds = _resolveStickerPullCreds();
    final mocked = await AutoCheckService.fetchRemoteOrMockedRecent();
    if (mocked.isNotEmpty) {
      return (
        portalUrl: AutoCheckService.ipacketPortalUrl,
        accountEmail: creds.username,
        recent: mocked,
      );
    }
    final recent = _recentAutoCheckReports
        .map(RecentAutoCheckEntry.fromJson)
        .take(15)
        .toList();
    return (
      portalUrl: AutoCheckService.ipacketPortalUrl,
      accountEmail: creds.username,
      recent: recent,
    );
  }

  static Future<
      ({
        AutoCheckReportResult result,
        List<RecentAutoCheckEntry> recent,
      })> pullAutoCheckReport(String rawQuery) async {
    await ensureInitialized();
    final creds = _resolveStickerPullCreds();
    final apiKey = (_settings['geminiApiKey']?.toString() ?? '').trim();
    final model =
        (_settings['geminiModel']?.toString() ?? 'gemini-2.5-flash').trim();

    final result = await AutoCheckService.pullAutoCheckReport(
      rawQuery: rawQuery,
      username: creds.username,
      password: creds.password,
      geminiApiKey: apiKey,
      geminiModel: model.isNotEmpty ? model : 'gemini-2.5-flash',
      stockToVinResolver: (q) async {
        final lookup = await lookupInventoryByVinOrStock(query: q);
        if (lookup.vehicles.isEmpty) return null;
        final v = lookup.vehicles.first;
        return (vin: v.vin, stockNumber: v.stockNumber);
      },
    );

    final newEntry = RecentAutoCheckEntry(
      vin: result.vin,
      stockNumber: result.stockNumber,
      queryUsed: result.queryUsed,
      year: result.year,
      make: result.make,
      model: result.model,
      trim: result.trim,
      vehicleTitle: result.displayTitle,
      storeName: result.storeName,
      autoCheckScore: result.autoCheckScore,
      ownerCount: result.ownerCount,
      accidentStatus: result.accidentDamageStatus,
      pulledAt: result.pulledAt,
      reportUrl: result.reportUrl,
    );

    _recentAutoCheckReports.removeWhere((e) {
      final eVin = (e['vin']?.toString() ?? '').trim().toUpperCase();
      final eStock = (e['stockNumber']?.toString() ?? '').trim().toUpperCase();
      if (result.vin.isNotEmpty && eVin == result.vin.toUpperCase()) {
        return true;
      }
      if (result.stockNumber.isNotEmpty &&
          eStock == result.stockNumber.toUpperCase()) {
        return true;
      }
      return false;
    });
    _recentAutoCheckReports.insert(0, newEntry.toJson());
    if (_recentAutoCheckReports.length > 15) {
      _recentAutoCheckReports = _recentAutoCheckReports.take(15).toList();
    }
    await _persist();

    final recentList = _recentAutoCheckReports
        .map(RecentAutoCheckEntry.fromJson)
        .toList();
    return (result: result, recent: recentList);
  }

  static Future<({String portalUrl, String username})>
      saveStickerPullCredentials({
    required String username,
    required String password,
  }) async {
    await ensureInitialized();
    final cleanUser = username.trim();
    if (cleanUser.isEmpty || password.isEmpty) {
      throw Exception('Both username and password are required.');
    }
    _settings['stickerPullUsername'] = cleanUser;
    _settings['stickerPullPassword'] = password;
    await _persist();
    return (
      portalUrl: WindowStickerService.stickerPullPortalUrl,
      username: cleanUser,
    );
  }

  static VehicleMatch _rawVehicleMapToLookupMatch(
    Map<String, dynamic> v, {
    required String dealershipName,
    required String websiteUrl,
    required bool isExternalDealer,
    required String nowIso,
    required int seq,
    List<String> matchedFeatures = const [],
    int matchScore = 100,
    String? agentSummary,
  }) {
    final upgraded =
        NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle(v);
    final vin = (upgraded['vin']?.toString() ?? '').trim().toUpperCase();
    final stock = (upgraded['stockNumber']?.toString() ?? '').trim();
    final rawHighlights = (upgraded['highlights'] ??
            upgraded['allHighlights']) as List<dynamic>? ??
        const [];
    return VehicleMatch(
      id: 'inv-lookup-$seq-${vin.isNotEmpty ? vin : stock}',
      guestId: 'inventory-lookup',
      vin: vin,
      stockNumber: stock,
      title: upgraded['title']?.toString() ?? '',
      year: _asInt(upgraded['year']),
      make: upgraded['make']?.toString() ?? '',
      model: upgraded['model']?.toString() ?? '',
      trim: upgraded['trim']?.toString() ?? '',
      condition: upgraded['condition']?.toString() ?? '',
      price: _asDouble(upgraded['price']),
      msrp: _asDouble(upgraded['msrp']),
      dealerFee: _asDouble(upgraded['dealerFee']),
      location: (upgraded['location']?.toString() ?? '').trim().isNotEmpty
          ? upgraded['location'].toString().trim()
          : dealershipName,
      mileage: _asInt(upgraded['mileage']) ?? 0,
      drivetrain: upgraded['drivetrain']?.toString() ?? '',
      transmission: upgraded['transmission']?.toString() ?? '',
      engine: upgraded['engine']?.toString() ?? '',
      doors: upgraded['doors']?.toString() ?? '',
      bedLength: upgraded['bedLength']?.toString() ?? '',
      bodyStyle: upgraded['bodyStyle']?.toString() ?? '',
      commentsSummary: upgraded['commentsSummary']?.toString() ?? '',
      exteriorColor: upgraded['exteriorColor']?.toString() ?? '',
      interiorColor: upgraded['interiorColor']?.toString() ?? '',
      photoUrl: upgraded['photoUrl']?.toString() ?? '',
      listingUrl: (upgraded['listingUrl']?.toString() ?? '').trim().isNotEmpty
          ? upgraded['listingUrl'].toString().trim()
          : websiteUrl,
      matchedFeatures: matchedFeatures,
      allHighlights: rawHighlights
          .map((e) => e.toString().trim())
          .where((s) => s.isNotEmpty)
          .toList(),
      agentSummary: agentSummary ?? 'Live inventory lookup at $dealershipName',
      matchScore: matchScore,
      foundAt: nowIso,
      searchSlot: 'Simple Inventory Search • $dealershipName',
      lastSeenAt: nowIso,
      isThirdPartyCandidate: isExternalDealer,
      sourceWebsite: isExternalDealer ? websiteUrl : '',
    );
  }

  static bool _looksLikeNaturalLanguageVehicleQuery(String rawQuery) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return false;
    // Never treat explicit VIN / Stock # prefixes or 17-char VINs as natural language
    if (RegExp(
      r'^\s*(?:vin\s*(?:number|#|no\.?)?|stock\s*(?:number|#|no\.?)?|stk\s*(?:number|#|no\.?)?|#)',
      caseSensitive: false,
    ).hasMatch(trimmed)) {
      return false;
    }
    if (RegExp(r'\b[A-HJ-NPR-Z0-9]{17}\b', caseSensitive: false)
            .hasMatch(trimmed) &&
        RegExp(r'[A-Za-z]').hasMatch(trimmed) &&
        RegExp(r'\d').hasMatch(trimmed)) {
      return false;
    }
    if (!RegExp(r'\s').hasMatch(trimmed)) {
      // Single-word known Make or Model (e.g. "Passport", "Bronco", "Honda")
      final spec =
          NaturalLanguageVehicleParser.parseCriteriaMap({'notes': trimmed});
      final hasMakeOrModel =
          (spec['make']?.toString() ?? '').trim().isNotEmpty ||
              (spec['model']?.toString() ?? '').trim().isNotEmpty ||
              ((spec['vehicleType']?.toString() ?? 'Any') != 'Any');
      return hasMakeOrModel && !RegExp(r'\d').hasMatch(trimmed);
    }
    final spec =
        NaturalLanguageVehicleParser.parseCriteriaMap({'notes': trimmed});
    return (spec['make']?.toString() ?? '').trim().isNotEmpty ||
        (spec['model']?.toString() ?? '').trim().isNotEmpty ||
        ((spec['vehicleType']?.toString() ?? 'Any') != 'Any') ||
        (spec['minPrice'] != null) ||
        (spec['maxPrice'] != null);
  }

  static Future<InventoryLookupResult> _lookupInventoryByNaturalLanguage({
    required String naturalLanguageQuery,
    String vinOrStockFilter = '',
    String? dealerWebsiteUrl,
    List<Map<String, dynamic>>? mockPrestonCatalogOverride,
  }) async {
    final cleanNl = naturalLanguageQuery.trim();
    final cleanVinOrStock = vinOrStockFilter.trim();
    final rawDealerUrl = (dealerWebsiteUrl ?? '').trim();
    final nowIso = DateTime.now().toUtc().toIso8601String();

    final spec =
        NaturalLanguageVehicleParser.parseCriteriaMap({'notes': cleanNl});
    final residualKeywords =
        NaturalLanguageVehicleParser.extractUnmatchedQueryKeywords(
      cleanNl,
      spec,
    );
    final previewChips =
        NaturalLanguageVehicleParser.buildNaturalLanguageSearchPreviewChips(
      cleanNl,
    );
    final qFilter = cleanVinOrStock.isNotEmpty
        ? InventoryQueryHelper.normalizeQuery(cleanVinOrStock)
        : null;

    final specGuest = GuestProfile(
      id: 'inventory-nl-lookup',
      name: 'Inventory Search',
      createdAt: nowIso,
      condition: (spec['condition']?.toString() ?? 'Any').trim(),
      vehicleType: (spec['vehicleType']?.toString() ?? 'Any').trim(),
      minYear: _asInt(spec['minYear']),
      maxYear: _asInt(spec['maxYear']),
      make: (spec['make']?.toString() ?? '').trim(),
      model: (spec['model']?.toString() ?? '').trim(),
      trim: (spec['trim']?.toString() ?? '').trim(),
      doors: (spec['doors']?.toString() ?? '').trim(),
      bedLength: (spec['bedLength']?.toString() ?? '').trim(),
      cabStyle: (spec['cabStyle']?.toString() ?? '').trim(),
      engineSpec: (spec['engineSpec']?.toString() ?? '').trim(),
      minPrice: _asDouble(spec['minPrice']),
      maxPrice: _asDouble(spec['maxPrice']),
      maxMileage: _asInt(spec['maxMileage']),
      drivetrain: (spec['drivetrain']?.toString() ?? 'Any').trim(),
      transmission: (spec['transmission']?.toString() ?? 'Any').trim(),
      exteriorColor: (spec['exteriorColor']?.toString() ?? '').trim(),
      notes: cleanNl,
    );

    List<VehicleMatch> evaluateAndConvert(
      List<Map<String, dynamic>> rawItems, {
      required String dealershipName,
      required String websiteUrl,
      required bool isExternalDealer,
    }) {
      final deduped = <Map<String, dynamic>>[];
      final seenKeys = <String>{};
      for (final rawItem in rawItems) {
        final upgraded =
            NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle(
          rawItem,
        );
        final vin = (upgraded['vin']?.toString() ?? '').trim();
        final stock = (upgraded['stockNumber']?.toString() ?? '').trim();
        final key = vin.isNotEmpty
            ? vin.toUpperCase()
            : (stock.isNotEmpty
                ? 'STK:${stock.toUpperCase()}'
                : (upgraded['listingUrl']?.toString() ??
                    upgraded['title']?.toString() ??
                    ''));
        if (key.isEmpty || !seenKeys.add(key)) continue;

        if (qFilter != null) {
          final mType = InventoryQueryHelper.matchTypeForVehicle(
            vin: vin,
            stockNumber: stock,
            cleanAlnum: qFilter.cleanAlnum,
          );
          if (mType == null) continue;
        }
        deduped.add(upgraded);
      }

      final structMatched = _preFilter(specGuest, deduped)
          .where(
            (v) => NaturalLanguageVehicleParser.doesVehicleMatchResidualKeywords(
              residualKeywords,
              v,
            ),
          )
          .toList();

      final evaluated = _deterministicEvaluate(specGuest, structMatched);
      evaluated.sort((a, b) {
        final sa = _asInt(a['matchScore']) ?? 80;
        final sb = _asInt(b['matchScore']) ?? 80;
        if (sb != sa) return sb.compareTo(sa);
        final va = a['vehicle'] as Map<String, dynamic>;
        final vb = b['vehicle'] as Map<String, dynamic>;
        final ya = _asInt(va['year']) ?? 0;
        final yb = _asInt(vb['year']) ?? 0;
        if (yb != ya) return yb.compareTo(ya);
        final pa = _asDouble(va['price']) ?? double.maxFinite;
        final pb = _asDouble(vb['price']) ?? double.maxFinite;
        return pa.compareTo(pb);
      });

      int seq = 0;
      return evaluated.map((entry) {
        seq++;
        final vMap = Map<String, dynamic>.from(entry['vehicle'] as Map);
        final mf = (entry['matchedFeatures'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();
        final ms = _asInt(entry['matchScore']) ?? 95;
        return _rawVehicleMapToLookupMatch(
          vMap,
          dealershipName: dealershipName,
          websiteUrl: websiteUrl,
          isExternalDealer: isExternalDealer,
          nowIso: nowIso,
          seq: seq,
          matchedFeatures: mf,
          matchScore: ms,
          agentSummary: entry['agentSummary']?.toString(),
        );
      }).toList();
    }

    final displayQuery = qFilter != null
        ? '$cleanNl (${qFilter.cleanQuery})'
        : cleanNl;

    if (rawDealerUrl.isNotEmpty) {
      final apiKey = (_settings['geminiApiKey']?.toString() ?? '').trim();
      final geminiModel =
          (_settings['geminiModel']?.toString() ?? 'gemini-2.5-flash').trim();
      final fetched = await ThirdPartyDealerService.fetchDealershipInventory(
        rawWebsiteUrl: rawDealerUrl,
        guest: specGuest,
        geminiApiKey: apiKey,
        geminiModel: geminiModel.isNotEmpty ? geminiModel : 'gemini-2.5-flash',
      );
      final vehicles = evaluateAndConvert(
        fetched.vehicles,
        dealershipName: fetched.dealershipName,
        websiteUrl: fetched.websiteUrl,
        isExternalDealer: true,
      );
      final summary = vehicles.isNotEmpty
          ? 'Found ${vehicles.length} matching vehicle${vehicles.length == 1 ? '' : 's'} for "$displayQuery" at ${fetched.dealershipName}.'
          : 'No in-stock vehicles matching "$displayQuery" were found at ${fetched.dealershipName}.';
      return InventoryLookupResult(
        query: displayQuery,
        queryType: 'natural_language',
        naturalLanguageQuery: cleanNl,
        parsedCriteriaChips: previewChips,
        isExternalDealer: true,
        dealershipName: fetched.dealershipName,
        websiteUrl: fetched.websiteUrl,
        searchedAt: nowIso,
        totalInventoryScanned: fetched.vehicles.length,
        vehicles: vehicles,
        summary: summary,
      );
    }

    List<VehicleMatch> vehicles = [];
    int totalScanned = 0;

    final injectedCatalog =
        mockPrestonCatalogOverride ?? _mockPrestonCatalogForTest;
    if (injectedCatalog != null) {
      totalScanned = injectedCatalog.length;
      vehicles = evaluateAndConvert(
        injectedCatalog,
        dealershipName: 'Preston Automotive Group',
        websiteUrl: _prestonBase,
        isExternalDealer: false,
      );
    } else if (kIsWeb || _cachedFullCatalog.isNotEmpty) {
      final catalog = await fetchEntirePrestonCatalog();
      totalScanned = catalog.length;
      vehicles = evaluateAndConvert(
        catalog,
        dealershipName: 'Preston Automotive Group',
        websiteUrl: _prestonBase,
        isExternalDealer: false,
      );
    } else {
      final fetchRes = await _fetchPrestonCandidatesWithMeta(specGuest);
      totalScanned = fetchRes.vehicles.length;
      vehicles = evaluateAndConvert(
        fetchRes.vehicles,
        dealershipName: 'Preston Automotive Group',
        websiteUrl: _prestonBase,
        isExternalDealer: false,
      );
      if (vehicles.isEmpty) {
        final catalog = await fetchEntirePrestonCatalog();
        totalScanned = catalog.length;
        vehicles = evaluateAndConvert(
          catalog,
          dealershipName: 'Preston Automotive Group',
          websiteUrl: _prestonBase,
          isExternalDealer: false,
        );
      }
    }

    final summary = vehicles.isNotEmpty
        ? 'Found ${vehicles.length} matching vehicle${vehicles.length == 1 ? '' : 's'} for "$displayQuery" in Preston Automotive Group inventory.'
        : 'No in-stock vehicles matching "$displayQuery" were found in Preston Automotive Group inventory.';

    return InventoryLookupResult(
      query: displayQuery,
      queryType: 'natural_language',
      naturalLanguageQuery: cleanNl,
      parsedCriteriaChips: previewChips,
      isExternalDealer: false,
      dealershipName: 'Preston Automotive Group',
      websiteUrl: _prestonBase,
      searchedAt: nowIso,
      totalInventoryScanned: totalScanned,
      vehicles: vehicles,
      summary: summary,
    );
  }

  /// Searches Preston Automotive Group (`prestonmotor.com`) by default — or an external
  /// dealership website when [dealerWebsiteUrl] is provided — for a natural-language
  /// vehicle query (such as `"honda passport"`), a VIN, or a Stock Number.
  static Future<InventoryLookupResult> lookupInventoryByVinOrStock({
    String query = '',
    String naturalLanguageQuery = '',
    String? dealerWebsiteUrl,
    @visibleForTesting List<Map<String, dynamic>>? mockPrestonCatalogOverride,
  }) async {
    if (_mockInventoryLookupHandler != null) {
      return _mockInventoryLookupHandler!(
        query: query,
        naturalLanguageQuery: naturalLanguageQuery,
        dealerWebsiteUrl: dealerWebsiteUrl,
      );
    }

    await ensureInitialized();
    final cleanNl = naturalLanguageQuery.trim();
    final cleanQuery = query.trim();

    if (cleanNl.isNotEmpty) {
      return _lookupInventoryByNaturalLanguage(
        naturalLanguageQuery: cleanNl,
        vinOrStockFilter: cleanQuery,
        dealerWebsiteUrl: dealerWebsiteUrl,
        mockPrestonCatalogOverride: mockPrestonCatalogOverride,
      );
    }

    if (cleanQuery.isEmpty) {
      throw Exception(
        'Please enter a natural-language vehicle search (for example: "honda passport") or a VIN / Stock Number.',
      );
    }

    if (_looksLikeNaturalLanguageVehicleQuery(cleanQuery)) {
      return _lookupInventoryByNaturalLanguage(
        naturalLanguageQuery: cleanQuery,
        dealerWebsiteUrl: dealerWebsiteUrl,
        mockPrestonCatalogOverride: mockPrestonCatalogOverride,
      );
    }

    final q = InventoryQueryHelper.normalizeQuery(query);
    final rawDealerUrl = (dealerWebsiteUrl ?? '').trim();
    final nowIso = DateTime.now().toUtc().toIso8601String();

    if (rawDealerUrl.isNotEmpty) {
      final apiKey = (_settings['geminiApiKey']?.toString() ?? '').trim();
      final geminiModel =
          (_settings['geminiModel']?.toString() ?? 'gemini-2.5-flash').trim();
      final res = await ThirdPartyDealerService.lookupVehiclesByVinOrStock(
        rawWebsiteUrl: rawDealerUrl,
        rawQuery: query,
        geminiApiKey: apiKey,
        geminiModel: geminiModel.isNotEmpty ? geminiModel : 'gemini-2.5-flash',
      );
      int seq = 0;
      final vehicles = res.vehicles.map((v) {
        seq++;
        return _rawVehicleMapToLookupMatch(
          v,
          dealershipName: res.dealershipName,
          websiteUrl: res.websiteUrl,
          isExternalDealer: true,
          nowIso: nowIso,
          seq: seq,
        );
      }).toList();

      final labelType =
          res.resolvedQueryType == 'vin' ? 'VIN' : 'Stock Number';
      final summary = vehicles.isNotEmpty
          ? 'Found ${vehicles.length} matching vehicle${vehicles.length == 1 ? '' : 's'} for $labelType ${q.cleanQuery} at ${res.dealershipName}.'
          : 'No in-stock vehicle matching ${q.cleanQuery} was found at ${res.dealershipName}.';

      return InventoryLookupResult(
        query: q.cleanQuery,
        queryType: res.resolvedQueryType,
        isExternalDealer: true,
        dealershipName: res.dealershipName,
        websiteUrl: res.websiteUrl,
        searchedAt: nowIso,
        totalInventoryScanned: res.totalScanned,
        vehicles: vehicles,
        summary: summary,
      );
    }

    // Default: Search Preston Automotive Group (`prestonmotor.com`)
    String resolvedType = q.queryType == 'vin' ? 'vin' : 'stock';
    List<Map<String, dynamic>> filterCatalog(List<Map<String, dynamic>> list) {
      final out = <Map<String, dynamic>>[];
      final seen = <String>{};
      for (final item in list) {
        final vin = (item['vin']?.toString() ?? '').trim();
        final stock = (item['stockNumber']?.toString() ?? '').trim();
        final mType = InventoryQueryHelper.matchTypeForVehicle(
          vin: vin,
          stockNumber: stock,
          cleanAlnum: q.cleanAlnum,
        );
        if (mType == null) continue;
        resolvedType = mType;
        final key = vin.isNotEmpty ? vin.toUpperCase() : stock.toUpperCase();
        if (seen.add(key)) {
          out.add(item);
        }
      }
      return out;
    }

    List<Map<String, dynamic>> matchedRaw = [];
    int totalScanned = 0;

    final injectedCatalog =
        mockPrestonCatalogOverride ?? _mockPrestonCatalogForTest;
    if (injectedCatalog != null) {
      totalScanned = injectedCatalog.length;
      matchedRaw = filterCatalog(injectedCatalog);
    } else if (kIsWeb || _cachedFullCatalog.isNotEmpty) {
      final catalog = await fetchEntirePrestonCatalog();
      totalScanned = catalog.length;
      matchedRaw = filterCatalog(catalog);
    } else {
      // Native IO with cold catalog cache: run targeted fast Cosmos SRP query first
      final client = http.Client();
      try {
        await _refreshPrestonConfig(client);
        final paramSets = <Map<String, String>>[
          if (q.queryType == 'vin') {'Vin': q.cleanAlnum},
          {'Stock': q.cleanQuery},
          {'q': q.cleanQuery},
        ];
        final futures =
            <Future<({List<Map<String, dynamic>> vehicles, int totalPages})>>[];
        for (final pid in <int>[_newPageId, _usedPageId]) {
          for (final extra in paramSets) {
            futures.add(_querySingleCosmosPage(client, pid, extra, 1));
          }
        }
        final pages = await Future.wait(futures);
        final combined = <Map<String, dynamic>>[];
        for (final p in pages) {
          combined.addAll(p.vehicles);
        }
        totalScanned = combined.length;
        matchedRaw = filterCatalog(combined);
        if (matchedRaw.isNotEmpty) {
          await _enrichLincolnVehiclesFromVdp(client, matchedRaw);
        }
      } finally {
        client.close();
      }

      // Fallback to full Preston catalog if targeted query returned 0 (e.g., partial VIN suffix)
      if (matchedRaw.isEmpty) {
        final catalog = await fetchEntirePrestonCatalog();
        totalScanned = catalog.length;
        matchedRaw = filterCatalog(catalog);
      }
    }

    int seq = 0;
    final vehicles = matchedRaw.map((v) {
      seq++;
      return _rawVehicleMapToLookupMatch(
        v,
        dealershipName: 'Preston Automotive Group',
        websiteUrl: _prestonBase,
        isExternalDealer: false,
        nowIso: nowIso,
        seq: seq,
      );
    }).toList();

    final labelType = resolvedType == 'vin' ? 'VIN' : 'Stock Number';
    final summary = vehicles.isNotEmpty
        ? 'Found ${vehicles.length} matching vehicle${vehicles.length == 1 ? '' : 's'} for $labelType ${q.cleanQuery} in Preston Automotive Group inventory.'
        : 'No in-stock vehicle matching ${q.cleanQuery} was found in Preston Automotive Group inventory.';

    return InventoryLookupResult(
      query: q.cleanQuery,
      queryType: resolvedType,
      isExternalDealer: false,
      dealershipName: 'Preston Automotive Group',
      websiteUrl: _prestonBase,
      searchedAt: nowIso,
      totalInventoryScanned: totalScanned,
      vehicles: vehicles,
      summary: summary,
    );
  }

  @visibleForTesting
  static void cancelSchedulerForTest() {
    _scheduleTimer?.cancel();
    _scheduleTimer = null;
  }

  @visibleForTesting
  static void resetForTest() {
    _scheduleTimer?.cancel();
    _scheduleTimer = null;
    _initialized = false;
    _initFuture = null;
    _isRepairingZeroScannedGuests = false;
    _isEvaluatingRecallWatches = false;
    _configFetchedAt = null;
    _lastGlobalWebsiteReconcileAt = null;
    _mockWebsiteVinsVerifier = null;
    _mockInventoryLookupHandler = null;
    _mockPrestonCatalogForTest = null;
    _cachedFullCatalog = [];
    _cachedFullCatalogAt = null;
    _cachedNautilusHybridScan = null;
    _cachedNautilusHybridScanAt = null;
    _guests = [];
    _matches = [];
    _notifications = [];
    _calendarEvents = [];
    _backups = [];
    _recallChecks = [];
    _recentWindowStickers = [];
    _recentAutoCheckReports = [];
    _recallStatusOverrides = {};
    _recallResultsByVin = {};
    _deletedGuestIds = {};
    _delistedWebsiteVins = {};
    _settings.remove('stickerPullUsername');
    _settings.remove('stickerPullPassword');
    _settings.remove('googleAuthSession');
    _settings.remove('biometricAuth');
    _settings['calendarPermissionGranted'] = false;
    _settings['keepCalendarPermissionPermanently'] = false;
    _settings['calendarPromptDismissed'] = false;
    _settings['completedSlots'] = <String>[];
    _settings['completedRecallWatchSlots'] = <String>[];
    _settings.remove('lastRecallWatchCheckSlot');
    _settings.remove('lastRecallWatchCheckedAt');
    _settings.remove('stateTaxRateOverrides');
    WindowStickerService.resetMocksAndCacheForTest();
    AutoCheckService.resetMocksAndCacheForTest();
    ThirdPartyDealerService.resetMocksForTest();
    NhtsaRecallService.resetMocksForTest();
    ReadOnlyShareService.resetForTest();
    MatchNotificationService.instance.resetForTest();
    CalendarService.instance.resetForTest();
    PaymentCalculatorService.resetForTest();
  }

  @visibleForTesting
  static Map<String, dynamic>? parseVehicleCardForTest(
    Map<String, dynamic> vc, {
    String facetBedLength = '',
  }) =>
      _parseVehicleCard(vc, facetBedLength: facetBedLength);

  @visibleForTesting
  static Map<String, dynamic> normalizeSpecsForTest(Map<String, dynamic> raw) =>
      _normalizeGuestMap(raw);

  @visibleForTesting
  static List<Map<String, dynamic>> evaluateAllForTest(
    GuestProfile guest,
    List<Map<String, dynamic>> candidates,
  ) =>
      _deterministicEvaluate(guest, _preFilter(guest, candidates));

  @visibleForTesting
  static List<Map<String, dynamic>> evaluateMultiTargetGuestForTest(
    GuestProfile guest,
    List<Map<String, dynamic>> candidates,
  ) {
    final bestByVin = <String, Map<String, dynamic>>{};
    for (final target in guest.effectiveTargets) {
      final specGuest = _buildSingleTargetGuestSpec(guest, target);
      final matched =
          _deterministicEvaluate(specGuest, _preFilter(specGuest, candidates));
      for (final item in matched) {
        final v = item['vehicle'] as Map<String, dynamic>;
        final vin = v['vin']?.toString() ?? '';
        if (vin.isEmpty) continue;
        final prev = bestByVin[vin];
        final score = (item['matchScore'] as num?)?.toInt() ?? 85;
        final prevScore = (prev?['matchScore'] as num?)?.toInt() ?? 0;
        if (prev == null || score >= prevScore) {
          bestByVin[vin] = <String, dynamic>{
            ...item,
            'targetId': target.id,
            'targetLabel': target.label,
          };
        }
      }
    }
    return bestByVin.values.toList();
  }

  @visibleForTesting
  static Map<String, dynamic> simulateMultiDeviceCloudMergeForTest({
    required Map<String, dynamic> deviceASnapshot,
    required Map<String, dynamic> deviceBSnapshot,
  }) {
    _guests = [];
    _matches = [];
    _deletedGuestIds = {};
    _delistedWebsiteVins = {};
    _mergeCloudSnapshotSync(deviceASnapshot);
    _mergeCloudSnapshotSync(deviceBSnapshot);
    return _buildCloudSnapshotSync(deviceLabel: 'TestMergedDevice');
  }
}


