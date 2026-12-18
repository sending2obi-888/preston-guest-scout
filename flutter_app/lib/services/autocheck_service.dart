import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../models/models.dart';
import 'natural_language_parser.dart';
import 'nhtsa_recall_service.dart';
import 'window_sticker_service.dart';

/// On-device Auto iPacket (`https://dpapp.autoipacket.com` / `https://djapi.autoipacket.com`)
/// + Google Gemini (`gemini-2.5-flash`) AutoCheck Vehicle History Report service.
/// Supports searching by either a 17-character VIN, partial VIN suffix (last 6–8 digits),
/// or Dealership Stock Number (e.g. `LZ681B`, `F260104`), and allows downloading the report.
class AutoCheckService {
  static const String ipacketPortalUrl = 'https://dpapp.autoipacket.com';
  static const String authLoginUrl = WindowStickerService.authLoginUrl;
  static const String authRefreshUrl = WindowStickerService.authRefreshUrl;
  static const String djApiBaseUrl = WindowStickerService.djApiBaseUrl;
  static const int aipClientId = WindowStickerService.aipClientId;
  static const String aipAppVersion = WindowStickerService.aipAppVersion;

  static const String defaultUsername = WindowStickerService.defaultUsername;
  static const String defaultPassword = WindowStickerService.defaultPassword;

  static const String vpicDecodeBase = WindowStickerService.vpicDecodeBase;
  static const String geminiApiBase = WindowStickerService.geminiApiBase;

  static const MethodChannel _nativeDocChannel =
      MethodChannel('com.prestonmotor.scout/window_sticker');

  static String _cachedUsername = '';
  static String _cachedAccessToken = '';
  static String _cachedRefreshToken = '';
  static DateTime? _tokenObtainedAt;

  @visibleForTesting
  static Future<AutoCheckReportResult> Function(String query)? mockPullHandler;

  @visibleForTesting
  static Future<List<RecentAutoCheckEntry>> Function()? mockRecentHandler;

  static bool get hasMockPullHandler => mockPullHandler != null;

  static Future<List<RecentAutoCheckEntry>> fetchRemoteOrMockedRecent() async {
    if (mockRecentHandler != null) {
      return mockRecentHandler!();
    }
    return const [];
  }

  static void resetMocksAndCacheForTest() {
    mockPullHandler = null;
    mockRecentHandler = null;
    _cachedUsername = '';
    _cachedAccessToken = '';
    _cachedRefreshToken = '';
    _tokenObtainedAt = null;
  }

  /// Validates and normalizes either a 17-character VIN, a partial VIN suffix,
  /// or a Dealership Stock Number (e.g. `LZ681B`, `Stock #F260104`, or `1FTER4LR0SLE06844`).
  static ({
    bool valid,
    String cleanQuery,
    String cleanAlnum,
    String queryType,
    String error,
  }) validateAndNormalizeInput(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      return (
        valid: false,
        cleanQuery: '',
        cleanAlnum: '',
        queryType: '',
        error: 'Please enter a 17-character VIN or Dealership Stock Number.',
      );
    }

    final hasExplicitStockPrefix = RegExp(
      r'^\s*(?:stock|stk)\b',
      caseSensitive: false,
    ).hasMatch(trimmed);
    final hasExplicitVinPrefix = RegExp(
      r'^\s*vin\b',
      caseSensitive: false,
    ).hasMatch(trimmed);

    final upper = trimmed.toUpperCase();
    if (!hasExplicitStockPrefix) {
      final embeddedVin =
          RegExp(r'\b([A-HJ-NPR-Z0-9]{17})\b').firstMatch(upper)?.group(1);
      if (embeddedVin != null &&
          RegExp(r'[A-Z]').hasMatch(embeddedVin) &&
          RegExp(r'[0-9]').hasMatch(embeddedVin)) {
        return (
          valid: true,
          cleanQuery: embeddedVin,
          cleanAlnum: embeddedVin,
          queryType: 'vin',
          error: '',
        );
      }
    }

    var stripped = trimmed
        .replaceFirst(
          RegExp(
            r'^\s*(?:vin\s*(?:number|#|no\.?)?|stock\s*(?:number|#|no\.?)?|stk\s*(?:number|#|no\.?)?)\s*[:#\-]?\s*',
            caseSensitive: false,
          ),
          '',
        )
        .replaceFirst(RegExp(r'^#+'), '')
        .trim();

    final collapsed = stripped.replaceAll(RegExp(r'[\s\-]+'), '').toUpperCase();
    final alnum = collapsed.replaceAll(RegExp(r'[^A-Z0-9]'), '');

    if (alnum.length < 2) {
      return (
        valid: false,
        cleanQuery: collapsed,
        cleanAlnum: alnum,
        queryType: '',
        error:
            'Please enter a valid VIN or Stock Number (at least 2 alphanumeric characters).',
      );
    }

    if ((hasExplicitVinPrefix || collapsed.length == 17) &&
        !hasExplicitStockPrefix &&
        collapsed.length == 17) {
      if (RegExp(r'[IOQ]').hasMatch(collapsed)) {
        return (
          valid: false,
          cleanQuery: collapsed,
          cleanAlnum: alnum,
          queryType: 'vin',
          error:
              'Standard 17-character VINs never contain the letters I, O, or Q.',
        );
      }
      if (!RegExp(r'^[A-HJ-NPR-Z0-9]{17}$').hasMatch(collapsed)) {
        return (
          valid: false,
          cleanQuery: collapsed,
          cleanAlnum: alnum,
          queryType: 'vin',
          error:
              'VIN must contain only letters A–Z (excluding I, O, Q) and digits 0–9.',
        );
      }
      return (
        valid: true,
        cleanQuery: collapsed,
        cleanAlnum: collapsed,
        queryType: 'vin',
        error: '',
      );
    }

    if (collapsed.length > 17 && !hasExplicitStockPrefix) {
      return (
        valid: false,
        cleanQuery: collapsed.substring(0, 17),
        cleanAlnum: alnum.substring(0, alnum.length.clamp(0, 17)),
        queryType: '',
        error:
            'Input "${stripped.trim()}" is longer than a 17-character VIN. Enter a 17-character VIN or Stock Number.',
      );
    }

    final cleanStockQuery =
        stripped.replaceAll(RegExp(r'\s+'), '').toUpperCase();
    return (
      valid: true,
      cleanQuery: cleanStockQuery,
      cleanAlnum: alnum,
      queryType: 'stock',
      error: '',
    );
  }

  static Map<String, String> _buildAipHeaders(String accessToken) => {
        'Authorization': 'bearer $accessToken',
        'AIP-Application-Type': '3',
        'AIP-Application-Version': aipAppVersion,
        'AIP-Time-Zone': 'America/New_York',
        'Accept': 'application/json',
      };

  static Future<String> _authenticateAutoIPacket({
    required String username,
    required String password,
    bool forceFresh = false,
  }) async {
    final now = DateTime.now();
    if (!forceFresh &&
        _cachedAccessToken.isNotEmpty &&
        _cachedUsername == username &&
        _tokenObtainedAt != null &&
        now.difference(_tokenObtainedAt!).inMinutes < 25) {
      return _cachedAccessToken;
    }

    if (!forceFresh &&
        _cachedRefreshToken.isNotEmpty &&
        _cachedUsername == username) {
      try {
        final refRes = await http
            .post(
              Uri.parse(authRefreshUrl),
              headers: {
                'Authorization': 'bearer $_cachedRefreshToken',
                'Accept': 'application/json',
              },
            )
            .timeout(const Duration(seconds: 12));
        if (refRes.statusCode >= 200 && refRes.statusCode < 300) {
          final refData = jsonDecode(refRes.body) as Map<String, dynamic>;
          final nextAccess = refData['access_token']?.toString() ?? '';
          if (nextAccess.isNotEmpty) {
            _cachedUsername = username;
            _cachedAccessToken = nextAccess;
            final nextRefresh = refData['refresh_token']?.toString() ?? '';
            if (nextRefresh.isNotEmpty) _cachedRefreshToken = nextRefresh;
            _tokenObtainedAt = DateTime.now();
            return _cachedAccessToken;
          }
        }
      } catch (_) {}
    }

    final res = await http
        .post(
          Uri.parse(authLoginUrl),
          headers: const {
            'Accept': 'application/json',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'username': username,
            'password': password,
            'client_id': aipClientId,
          }),
        )
        .timeout(const Duration(seconds: 15));

    Map<String, dynamic> data = const {};
    try {
      data = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {}

    final token = data['access_token']?.toString() ?? '';
    if (res.statusCode < 200 || res.statusCode >= 300 || token.isEmpty) {
      final detail = data['detail']?.toString() ??
          data['error_code']?.toString() ??
          'Auto iPacket login failed (HTTP ${res.statusCode}).';
      throw Exception(
        'Unable to sign in to Auto iPacket ($ipacketPortalUrl): $detail',
      );
    }

    _cachedUsername = username;
    _cachedAccessToken = token;
    _cachedRefreshToken = data['refresh_token']?.toString() ?? '';
    _tokenObtainedAt = DateTime.now();
    return token;
  }

  static Future<http.Response> _getAipWithRetry({
    required Uri uri,
    required String username,
    required String password,
    Duration timeout = const Duration(seconds: 18),
  }) async {
    var token = await _authenticateAutoIPacket(
      username: username,
      password: password,
    );
    var res =
        await http.get(uri, headers: _buildAipHeaders(token)).timeout(timeout);
    if (res.statusCode == 401 || res.statusCode == 403) {
      token = await _authenticateAutoIPacket(
        username: username,
        password: password,
        forceFresh: true,
      );
      res = await http
          .get(uri, headers: _buildAipHeaders(token))
          .timeout(timeout);
    }
    return res;
  }

  static Map<String, dynamic>? _pickBestMatchingIpacketVehicle(
    List<Map<String, dynamic>> vehicles,
    String cleanAlnum,
  ) {
    if (vehicles.isEmpty) return null;
    // 1. Exact full VIN match
    for (final v in vehicles) {
      final vin = (v['vin']?.toString() ?? '')
          .trim()
          .toUpperCase()
          .replaceAll(RegExp(r'[^A-Z0-9]'), '');
      if (vin.isNotEmpty && vin == cleanAlnum) return v;
    }
    // 2. Exact Stock Number match
    for (final v in vehicles) {
      final stock = (v['stock']?.toString() ?? '')
          .trim()
          .toUpperCase()
          .replaceAll(RegExp(r'[^A-Z0-9]'), '');
      if (stock.isNotEmpty && stock == cleanAlnum) return v;
    }
    // 3. Partial VIN suffix (last 6–16 chars)
    if (cleanAlnum.length >= 6 && cleanAlnum.length < 17) {
      for (final v in vehicles) {
        final vin = (v['vin']?.toString() ?? '')
            .trim()
            .toUpperCase()
            .replaceAll(RegExp(r'[^A-Z0-9]'), '');
        if (vin.length == 17 && vin.endsWith(cleanAlnum)) return v;
      }
    }
    // 4. Stock substring / single returned search result
    if (vehicles.length == 1) return vehicles.first;
    for (final v in vehicles) {
      final stock = (v['stock']?.toString() ?? '')
          .trim()
          .toUpperCase()
          .replaceAll(RegExp(r'[^A-Z0-9]'), '');
      if (stock.isNotEmpty && stock.contains(cleanAlnum)) return v;
    }
    return null;
  }

  /// Prepares standalone, self-contained HTML suitable for offline file download,
  /// browser iframe viewing, and Android WebView PDF generation.
  static String prepareStandaloneAutoCheckHtml(
    String rawHtml, {
    String vehicleTitle = '',
    String vin = '',
  }) {
    if (rawHtml.trim().isEmpty) return '';
    // Strip relative anti-bot script paths that only exist on djapi origin
    var cleaned = rawHtml.replaceAll(
      RegExp(
        r'<script[^>]+src="\/[^"]+"[^>]*>\s*<\/script>',
        caseSensitive: false,
      ),
      '',
    );
    // Upgrade any protocol-relative URLs to https://
    cleaned = cleaned.replaceAll('href="//', 'href="https://');
    cleaned = cleaned.replaceAll('src="//', 'src="https://');

    const headInjection = '''
<base href="https://www.autocheck.com/">
<style>
  body { background-color: #ffffff !important; }
  @media print {
    .no-print, .modal, .modal-backdrop { display: none !important; }
    body { -webkit-print-color-adjust: exact; print-color-adjust: exact; }
  }
</style>''';

    if (!cleaned.toLowerCase().contains('<base ')) {
      final headMatch =
          RegExp(r'<head[^>]*>', caseSensitive: false).firstMatch(cleaned);
      if (headMatch != null) {
        cleaned = cleaned.substring(0, headMatch.end) +
            headInjection +
            cleaned.substring(headMatch.end);
      } else {
        cleaned = '$headInjection\n$cleaned';
      }
    }

    if (vehicleTitle.isNotEmpty &&
        !RegExp(r'<title[^>]*>', caseSensitive: false).hasMatch(cleaned)) {
      final titleTag =
          '<title>AutoCheck History Report - $vehicleTitle${vin.isNotEmpty ? ' ($vin)' : ''}</title>';
      final headMatch =
          RegExp(r'<head[^>]*>', caseSensitive: false).firstMatch(cleaned);
      if (headMatch != null) {
        cleaned = cleaned.substring(0, headMatch.end) +
            titleTag +
            cleaned.substring(headMatch.end);
      }
    }
    return cleaned;
  }

  static String _decodeHtmlEntities(String input) {
    return input
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&times;', ' ')
        .replaceAll('&ndash;', '–')
        .replaceAll('&mdash;', '—')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _stripHtmlTags(String html) {
    final noScripts = html
        .replaceAll(
          RegExp(r'<script[\s\S]*?<\/script>', caseSensitive: false),
          ' ',
        )
        .replaceAll(
          RegExp(r'<style[\s\S]*?<\/style>', caseSensitive: false),
          ' ',
        );
    return _decodeHtmlEntities(noScripts.replaceAll(RegExp(r'<[^>]+>'), ' '));
  }

  /// Deterministically parses Experian AutoCheck HTML returned by Auto iPacket (`v3/fetch_autocheck/<JWT>`)
  /// into structured KPIs, Vehicle History at a Glance checks, owner count, and chronological history events.
  static ({
    String reportRunAt,
    String decodedHeaderTitle,
    String extractedVin,
    String vehicleClass,
    String countryOfAssembly,
    String estimatedInService,
    String lastReportedOdometer,
    String vehicleUsage,
    int? autoCheckScore,
    int? similarScoreMin,
    int? similarScoreMax,
    int? fiveYearOutlookPercent,
    bool buybackProtectionEligible,
    int? ownerCount,
    String titleBrandStatus,
    String accidentDamageStatus,
    String openRecallStatus,
    String odometerStatus,
    String serviceRecordsSummary,
    List<AutoCheckGlanceItem> atAGlanceChecks,
    List<AutoCheckHistoryEvent> historyEvents,
  }) parseAutoCheckReportHtml(String html) {
    final plain = _stripHtmlTags(html);

    String extractBetween(RegExp pattern, [int group = 1]) {
      final m = pattern.firstMatch(plain);
      return m != null ? (m.group(group)?.trim() ?? '') : '';
    }

    final reportRunAt = extractBetween(
      RegExp(
        r'Report\s+run:\s*([0-9]{1,2}\/[0-9]{1,2}\/[0-9]{4}(?:\s+[0-9:]{4,8}\s*[A-Z]{2,4})?)',
        caseSensitive: false,
      ),
    );

    final extractedVin = extractBetween(
      RegExp(r'\bVIN:\s*([A-HJ-NPR-Z0-9]{17})\b', caseSensitive: false),
    ).toUpperCase();

    final decodedHeaderTitle = extractBetween(
      RegExp(
        r'((?:19|20)\d{2}\s+[A-Za-z0-9\-]+(?:\s+[A-Za-z0-9\-\/().]+){1,9})\s+VIN:\s*[A-HJ-NPR-Z0-9]{17}',
      ),
    );

    final vehicleClass = extractBetween(
      RegExp(
        r'Class:\s*(.+?)(?=\s+(?:Country\s+of\s+Assembly|Vehicle\s+Age|Estimated\s+In\s+Service|Last\s+Reported\s+Odometer)\s*:)',
        caseSensitive: false,
      ),
    );

    final countryOfAssembly = extractBetween(
      RegExp(
        r'Country\s+of\s+Assembly:\s*(.+?)(?=\s+(?:Vehicle\s+Age|Estimated\s+In\s+Service|Last\s+Reported\s+Odometer)\s*:)',
        caseSensitive: false,
      ),
    );

    final estimatedInService = extractBetween(
      RegExp(
        r'Estimated\s+In\s+Service:\s*([0-9]{1,2}\/[0-9]{1,2}\/[0-9]{4}|[0-9]{1,2}\/[0-9]{4})',
        caseSensitive: false,
      ),
    );

    final lastReportedOdometer = extractBetween(
      RegExp(
        r'Last\s+Reported\s+Odometer:\s*([0-9,]+(?:\s*\([0-9\/]+\))?)',
        caseSensitive: false,
      ),
    );

    String vehicleUsage = extractBetween(
      RegExp(
        r'Vehicle\s+Usage\s+([A-Za-z][A-Za-z\s\/\-]{1,28}?)(?=\s+(?:AutoCheck\s+Score|Calculated\s+Owners|Multiple\s+Owners|Owner\s+History))',
        caseSensitive: false,
      ),
    );
    if (vehicleUsage.isEmpty) {
      vehicleUsage = extractBetween(
        RegExp(
          r'Usage:\s*([A-Za-z][A-Za-z\s\/\-]{1,24}?)(?=\s+Event\s+Date)',
          caseSensitive: false,
        ),
      );
    }

    int? autoCheckScore;
    int? similarMin;
    int? similarMax;

    final scoreTriplet = RegExp(
      r'AutoCheck\s+Score\s+(\d{1,3})\s+(\d{1,3})\s+(\d{1,3})\s+AutoCheck\s+Score',
      caseSensitive: false,
    ).firstMatch(plain);
    if (scoreTriplet != null) {
      autoCheckScore = int.tryParse(scoreTriplet.group(1) ?? '');
      similarMin = int.tryParse(scoreTriplet.group(2) ?? '');
      similarMax = int.tryParse(scoreTriplet.group(3) ?? '');
    }

    final rangeMatch = RegExp(
      r'Similar\s+vehicles\s+usually\s+range\s+between\s+(\d{1,3})\s+and\s+(\d{1,3})',
      caseSensitive: false,
    ).firstMatch(plain);
    if (rangeMatch != null) {
      similarMin ??= int.tryParse(rangeMatch.group(1) ?? '');
      similarMax ??= int.tryParse(rangeMatch.group(2) ?? '');
    }

    if (autoCheckScore == null) {
      final scoreSingle = RegExp(
        r'AutoCheck\s+Score\s+(\d{1,3})\b',
        caseSensitive: false,
      ).firstMatch(plain);
      if (scoreSingle != null) {
        final parsed = int.tryParse(scoreSingle.group(1) ?? '');
        if (parsed != null && parsed >= 1 && parsed <= 100) {
          autoCheckScore = parsed;
        }
      }
    }

    final outlookMatch = RegExp(
      r'has\s+a\s+(\d{1,3})%\s+likelihood\s+that\s+it\s+will\s+be\s+on\s+the\s+road\s+in\s+5\s+years',
      caseSensitive: false,
    ).firstMatch(plain);
    final fiveYearOutlook = outlookMatch != null
        ? int.tryParse(outlookMatch.group(1) ?? '')
        : null;

    final buybackEligible = RegExp(
          r'eligible\s+for\s+Buyback\s+Protection',
          caseSensitive: false,
        ).hasMatch(plain) &&
        !RegExp(
          r'not\s+eligible\s+for\s+Buyback\s+Protection|does\s+not\s+qualify\s+for\s+Buyback\s+Protection',
          caseSensitive: false,
        ).hasMatch(plain);

    // Owner Count (from Calculated Owners or highest "Owner N" section header)
    int? ownerCount;
    final calcOwners = RegExp(
      r'(?:Calculated\s+Owners|Number\s+of\s+Owners|ONE\s+OWNER|SINGLE\s+OWNER)\s*:?\s*(\d+)?',
      caseSensitive: false,
    ).firstMatch(plain);
    if (calcOwners != null) {
      final matchedFull = calcOwners.group(0)!.toUpperCase();
      if (matchedFull.contains('ONE OWNER') ||
          matchedFull.contains('SINGLE OWNER')) {
        ownerCount = 1;
      } else if (calcOwners.group(1) != null) {
        ownerCount = int.tryParse(calcOwners.group(1)!);
      }
    }
    int maxOwnerHeader = 0;
    for (final m in RegExp(r'\b(?:19|20)\d{2}\s+Owner\s+(\d{1,2})\b')
        .allMatches(plain)) {
      final n = int.tryParse(m.group(1) ?? '') ?? 0;
      if (n > maxOwnerHeader) maxOwnerHeader = n;
    }
    if (maxOwnerHeader > 0 && (ownerCount == null || maxOwnerHeader > ownerCount)) {
      ownerCount = maxOwnerHeader;
    }

    // Vehicle History at a Glance extraction
    const glanceCategories = <String>[
      'State Title Brand',
      'Auction Brand / Issues',
      'Accident / Damage',
      'Open Recall Check',
      'Insurance Loss / Transfer',
      'Odometer Check',
      'Certified Pre-Owned',
      'Service / Repair',
      'Additional History',
    ];

    final glanceItems = <AutoCheckGlanceItem>[];
    String titleBrandStatus = 'Clean';
    String accidentDamageStatus = 'No Accidents or Damage Reported';
    String openRecallStatus = 'No Open Recalls';
    String odometerStatus = 'No Issue';
    String serviceRecordsSummary = '';

    final glanceBlockMatch = RegExp(
      r'Vehicle\s+History\s+at\s+a\s+Glance([\s\S]{0,1800}?)(?:This\s+vehicle\s+is\s+(?:not\s+)?eligible\s+for\s+Buyback|Accident\s+&\s+Damage\s+Back\s+To\s+Top)',
      caseSensitive: false,
    ).firstMatch(plain);
    final glanceText =
        glanceBlockMatch != null ? glanceBlockMatch.group(1)! : plain;

    for (var i = 0; i < glanceCategories.length; i++) {
      final currentCat = glanceCategories[i];
      final nextCats = glanceCategories
          .skip(i + 1)
          .map(RegExp.escape)
          .join('|');
      final boundary = nextCats.isNotEmpty
          ? '(?=\\s+(?:$nextCats)\\b)'
          : r'(?=\s*(?:-->|$|This\s+vehicle))';
      final re = RegExp(
        '${RegExp.escape(currentCat)}\\s+(.+?)$boundary',
        caseSensitive: false,
      );
      final m = re.firstMatch(glanceText);
      if (m == null) continue;
      var rawVal = (m.group(1) ?? '')
          .replaceAll('VIEW SERVICE HISTORY', '')
          .replaceAll('-->', '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (rawVal.isEmpty) continue;

      final lower = rawVal.toLowerCase();
      final hasProblem = (lower.contains('issue reported') ||
              lower.contains('brand reported') ||
              lower.contains('accident reported') ||
              lower.contains('damage reported') ||
              lower.contains('open recall') ||
              lower.contains('salvage') ||
              lower.contains('lemon') ||
              lower.contains('flood') ||
              lower.contains('discrepancy') ||
              lower.contains('problem')) &&
          !lower.contains('no issue') &&
          !lower.contains('no issues') &&
          !lower.contains('no open recall') &&
          !lower.contains('no accident');

      String shortStatus = rawVal;
      String detail = '';
      if (rawVal.endsWith('No Issue') && rawVal.length > 'No Issue'.length) {
        detail =
            rawVal.substring(0, rawVal.length - 'No Issue'.length).trim();
        shortStatus = detail.isNotEmpty ? detail : 'No Issue';
      }

      glanceItems.add(
        AutoCheckGlanceItem(
          category: currentCat,
          status: shortStatus,
          detail: detail,
          passed: !hasProblem,
        ),
      );

      if (currentCat == 'State Title Brand') titleBrandStatus = shortStatus;
      if (currentCat == 'Accident / Damage') {
        accidentDamageStatus = shortStatus;
      }
      if (currentCat == 'Open Recall Check') openRecallStatus = shortStatus;
      if (currentCat == 'Odometer Check') odometerStatus = shortStatus;
      if (currentCat == 'Service / Repair') serviceRecordsSummary = shortStatus;
    }

    // Parse Detailed Chronological Vehicle History table rows (`<tr>...<td>...</td>...</tr>`)
    final historyEvents = <AutoCheckHistoryEvent>[];
    final trMatches = RegExp(
      r'<tr[^>]*>([\s\S]*?)<\/tr>',
      caseSensitive: false,
    ).allMatches(html);
    for (final tr in trMatches) {
      final rowHtml = tr.group(1) ?? '';
      final tdMatches = RegExp(
        r'<td[^>]*>([\s\S]*?)<\/td>',
        caseSensitive: false,
      ).allMatches(rowHtml).toList();
      if (tdMatches.length >= 4) {
        final cells =
            tdMatches.map((td) => _stripHtmlTags(td.group(1) ?? '')).toList();
        final dateCell = cells[0];
        if (RegExp(r'^\d{2}\/\d{2}\/\d{4}$').hasMatch(dateCell)) {
          final loc = cells.length >= 5 ? cells[1] : '';
          final odo = cells.length >= 5 ? cells[2] : cells[1];
          final src = cells.length >= 5 ? cells[3] : cells[2];
          final det = cells.length >= 5
              ? cells.sublist(4).join(' • ')
              : cells.sublist(3).join(' • ');
          historyEvents.add(
            AutoCheckHistoryEvent(
              eventDate: dateCell,
              location: loc,
              odometer: odo,
              dataSource: src,
              details: det,
            ),
          );
        }
      }
    }

    return (
      reportRunAt: reportRunAt,
      decodedHeaderTitle: decodedHeaderTitle,
      extractedVin: extractedVin,
      vehicleClass: vehicleClass,
      countryOfAssembly: countryOfAssembly,
      estimatedInService: estimatedInService,
      lastReportedOdometer: lastReportedOdometer,
      vehicleUsage: vehicleUsage,
      autoCheckScore: autoCheckScore,
      similarScoreMin: similarMin,
      similarScoreMax: similarMax,
      fiveYearOutlookPercent: fiveYearOutlook,
      buybackProtectionEligible: buybackEligible,
      ownerCount: ownerCount,
      titleBrandStatus: titleBrandStatus,
      accidentDamageStatus: accidentDamageStatus,
      openRecallStatus: openRecallStatus,
      odometerStatus: odometerStatus,
      serviceRecordsSummary: serviceRecordsSummary,
      atAGlanceChecks: glanceItems,
      historyEvents: historyEvents,
    );
  }

  static Future<Map<String, dynamic>?> _decodeVinNhtsaVpic(String vin) async {
    if (vin.length != 17) return null;
    try {
      final res = await http
          .get(
            Uri.parse(
              '$vpicDecodeBase/${Uri.encodeComponent(vin)}?format=json',
            ),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final results = data['Results'] as List<dynamic>? ?? const [];
      if (results.isEmpty || results.first is! Map) return null;
      final row = Map<String, dynamic>.from(results.first as Map);
      final yr = int.tryParse((row['ModelYear']?.toString() ?? '').trim());
      final dispL = (row['DisplacementL']?.toString() ?? '').trim();
      final cyl = (row['EngineCylinders']?.toString() ?? '').trim();
      final fuel = (row['FuelTypePrimary']?.toString() ?? '').trim();
      final engineParts = [
        if (dispL.isNotEmpty) '${dispL}L',
        if (cyl.isNotEmpty) '$cyl-Cyl',
        if (fuel.isNotEmpty) fuel,
      ];
      final trimVal = (row['Trim']?.toString() ?? '').trim();
      final seriesVal = (row['Series']?.toString() ?? '').trim();
      return <String, dynamic>{
        'year': yr,
        'make': (row['Make']?.toString() ?? '').trim(),
        'model': (row['Model']?.toString() ?? '').trim(),
        'trim': trimVal.isNotEmpty ? trimVal : seriesVal,
        'bodyStyle': (row['BodyClass']?.toString() ?? '').trim(),
        'drivetrain': (row['DriveType']?.toString() ?? '').trim(),
        'engine': engineParts.join(' '),
        'transmission': (row['TransmissionStyle']?.toString() ?? '').trim(),
      };
    } catch (_) {
      return null;
    }
  }

  static Future<
      ({
        Map<String, dynamic>? ipacketVehicle,
        Map<String, dynamic>? packetDetails,
        String reportUrl,
        String msrpPdfUrl,
        String reportHtml,
        String resolvedVin,
        String resolvedStock,
      })> _executeAutoCheckPullOnAutoIPacket({
    required String cleanQuery,
    required String cleanAlnum,
    required String queryType,
    required String username,
    required String password,
    Future<({String vin, String stockNumber})?> Function(String query)?
        stockToVinResolver,
  }) async {
    Map<String, dynamic>? matchedVehicle;

    Future<Map<String, dynamic>?> searchIpacket(
      String searchTerm,
      String targetAlnum,
    ) async {
      final filterUri = Uri.parse(
        '$djApiBaseUrl/v3/filter/vehicle?search=${Uri.encodeQueryComponent(searchTerm)}&page=1&page_size=25',
      );
      final filterRes = await _getAipWithRetry(
        uri: filterUri,
        username: username,
        password: password,
      );
      if (filterRes.statusCode < 200 || filterRes.statusCode >= 300) {
        throw Exception(
          'Auto iPacket vehicle lookup failed (HTTP ${filterRes.statusCode}).',
        );
      }
      final body = jsonDecode(filterRes.body) as Map<String, dynamic>;
      final resultsMap = body['results'];
      final rawList = resultsMap is Map
          ? (resultsMap['vehicles'] as List<dynamic>? ?? const [])
          : (resultsMap is List ? resultsMap : const <dynamic>[]);
      final candidates = rawList
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      return _pickBestMatchingIpacketVehicle(candidates, targetAlnum);
    }

    matchedVehicle = await searchIpacket(cleanQuery, cleanAlnum);

    String fallbackResolvedVin = queryType == 'vin' ? cleanAlnum : '';
    String fallbackResolvedStock = queryType == 'stock' ? cleanQuery : '';

    // If user entered a Stock Number (or partial VIN) not matched on the first pass,
    // resolve Stock # -> 17-character VIN against prestonmotor.com inventory and re-query Auto iPacket!
    if (matchedVehicle == null && stockToVinResolver != null) {
      try {
        final resolved = await stockToVinResolver(cleanQuery);
        if (resolved != null && resolved.vin.trim().length == 17) {
          fallbackResolvedVin = resolved.vin.trim().toUpperCase();
          if (resolved.stockNumber.trim().isNotEmpty) {
            fallbackResolvedStock = resolved.stockNumber.trim().toUpperCase();
          }
          matchedVehicle = await searchIpacket(
            fallbackResolvedVin,
            fallbackResolvedVin,
          );
        }
      } catch (_) {}
    }

    Map<String, dynamic>? packetDetails;
    String reportUrl = '';
    String msrpPdfUrl = '';
    String reportHtml = '';

    if (matchedVehicle != null) {
      final vehicleId = (matchedVehicle['vehicle_id'] as num?)?.toInt() ??
          int.tryParse(matchedVehicle['vehicle_id']?.toString() ?? '');
      if (vehicleId != null) {
        final results = await Future.wait([
          _getAipWithRetry(
            uri: Uri.parse('$djApiBaseUrl/v1/packets/vehicle/$vehicleId'),
            username: username,
            password: password,
          ).catchError((_) => http.Response('{}', 500)),
          _getAipWithRetry(
            uri: Uri.parse(
              '$djApiBaseUrl/v1/packets/vehicle/module-v2/$vehicleId',
            ),
            username: username,
            password: password,
          ),
        ]);

        if (results[0].statusCode >= 200 && results[0].statusCode < 300) {
          try {
            final parsed = jsonDecode(results[0].body);
            if (parsed is Map) {
              packetDetails = Map<String, dynamic>.from(parsed);
            }
          } catch (_) {}
        }

        if (results[1].statusCode >= 200 && results[1].statusCode < 300) {
          Map<String, dynamic> modJson = const {};
          try {
            modJson = jsonDecode(results[1].body) as Map<String, dynamic>;
          } catch (_) {}
          final modules = (modJson['modules'] as List<dynamic>? ?? const [])
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList();

          for (final m in modules) {
            final label = (m['label']?.toString() ?? '').toLowerCase();
            final name = (m['module_name']?.toString() ?? '').toLowerCase();
            final url = (m['url']?.toString() ?? '').trim();
            final modId = (m['module_id'] as num?)?.toInt();

            if (reportUrl.isEmpty &&
                url.isNotEmpty &&
                (modId == 2047 ||
                    label.contains('autocheck') ||
                    name.contains('authisrep') ||
                    url.toLowerCase().contains('fetch_autocheck'))) {
              reportUrl = url;
            }
            if (msrpPdfUrl.isEmpty &&
                url.isNotEmpty &&
                (modId == 7 ||
                    name == 'msrp' ||
                    label.contains('msrp') ||
                    label.contains('window sticker'))) {
              msrpPdfUrl = url;
            }
          }
        }

        if (reportUrl.isNotEmpty) {
          final htmlRes = await http
              .get(Uri.parse(reportUrl))
              .timeout(const Duration(seconds: 25));
          if (htmlRes.statusCode >= 200 && htmlRes.statusCode < 300) {
            reportHtml = utf8.decode(htmlRes.bodyBytes, allowMalformed: true);
          } else {
            throw Exception(
              'Auto iPacket returned HTTP ${htmlRes.statusCode} when retrieving the AutoCheck History Report.',
            );
          }
        }
      }
    }

    final resolvedVin = ((packetDetails?['vin'] ??
                matchedVehicle?['vin'] ??
                fallbackResolvedVin)
            ?.toString() ??
        '')
        .trim()
        .toUpperCase();
    final resolvedStock = ((packetDetails?['stock'] ??
                matchedVehicle?['stock'] ??
                fallbackResolvedStock)
            ?.toString() ??
        '')
        .trim();

    // Fallback for valid 17-char off-lot VINs (or New vehicles not yet carrying module 2047)
    // via Preston Automotive Group's Experian AutoCheck Member portal on non-web platforms.
    if (reportHtml.trim().isEmpty && !kIsWeb && resolvedVin.length == 17) {
      try {
        final encodedVin = Uri.encodeQueryComponent(
          NhtsaRecallService.encodeVinUtf16LeBase64(resolvedVin),
        );
        final fallbackUrl =
            '${NhtsaRecallService.prestonAutoCheckUrl}?vin=$encodedVin&account=${NhtsaRecallService.prestonAutoCheckAccount}';
        final fbRes = await http
            .get(Uri.parse(fallbackUrl))
            .timeout(const Duration(seconds: 20));
        if (fbRes.statusCode >= 200 && fbRes.statusCode < 300) {
          final body = utf8.decode(fbRes.bodyBytes, allowMalformed: true);
          if (body.toLowerCase().contains('autocheck')) {
            reportHtml = body;
            if (reportUrl.isEmpty) reportUrl = fallbackUrl;
          }
        }
      } catch (_) {}
    }

    if (matchedVehicle == null && reportHtml.trim().isEmpty) {
      throw Exception(
        queryType == 'stock'
            ? 'No vehicle matching Stock Number "$cleanQuery" was found in Auto iPacket or Preston Automotive Group inventory.'
            : 'No AutoCheck History Report was found in Auto iPacket for "$cleanQuery". Verify the VIN or Stock Number is in Auto iPacket inventory.',
      );
    }

    if (reportHtml.trim().isEmpty) {
      final vehicleLabel = [
        matchedVehicle?['year'],
        matchedVehicle?['make'],
        matchedVehicle?['model'],
      ].where((e) => (e?.toString() ?? '').trim().isNotEmpty).join(' ');
      throw Exception(
        'Vehicle ${vehicleLabel.isNotEmpty ? vehicleLabel : resolvedVin} was found in Auto iPacket, but an AutoCheck History Report module is not attached to this packet yet.',
      );
    }

    return (
      ipacketVehicle: matchedVehicle,
      packetDetails: packetDetails,
      reportUrl: reportUrl,
      msrpPdfUrl: msrpPdfUrl,
      reportHtml: reportHtml,
      resolvedVin: resolvedVin,
      resolvedStock: resolvedStock,
    );
  }

  /// Pulls the vehicle's official AutoCheck History Report from Auto iPacket (`dpapp.autoipacket.com`)
  /// by either **VIN** or **Stock Number**, in the same way `WindowStickerService` pulls Window Stickers.
  static Future<AutoCheckReportResult> pullAutoCheckReport({
    required String rawQuery,
    String username = defaultUsername,
    String password = defaultPassword,
    String geminiApiKey = '',
    String geminiModel = 'gemini-2.5-flash',
    Future<({String vin, String stockNumber})?> Function(String query)?
        stockToVinResolver,
  }) async {
    final check = validateAndNormalizeInput(rawQuery);
    if (!check.valid) {
      throw Exception(check.error);
    }

    if (mockPullHandler != null) {
      return mockPullHandler!(check.cleanQuery);
    }

    final cleanUser =
        username.trim().isEmpty ? defaultUsername : username.trim();
    final cleanPass = password.isEmpty ? defaultPassword : password;
    final cleanKey = geminiApiKey.trim();
    final cleanModel =
        geminiModel.trim().isEmpty ? 'gemini-2.5-flash' : geminiModel.trim();

    ({
      Map<String, dynamic>? ipacketVehicle,
      Map<String, dynamic>? packetDetails,
      String reportUrl,
      String msrpPdfUrl,
      String reportHtml,
      String resolvedVin,
      String resolvedStock,
    })? bundle;
    bool geminiToolInvoked = false;

    // 1. Let Gemini invoke `pull_autoipacket_autocheck_report` tool when API key is configured
    if (cleanKey.isNotEmpty) {
      try {
        final toolUri = Uri.parse(
          '$geminiApiBase/${Uri.encodeComponent(cleanModel)}:generateContent?key=${Uri.encodeComponent(cleanKey)}',
        );
        final toolRes = await http
            .post(
              toolUri,
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({
                'systemInstruction': {
                  'parts': [
                    {
                      'text':
                          'You are the Preston Automotive Group AutoCheck History Report Agent. Always call `pull_autoipacket_autocheck_report` to retrieve the official Experian AutoCheck History Report from Auto iPacket (https://dpapp.autoipacket.com) for the requested VIN or Stock Number.',
                    },
                  ],
                },
                'contents': [
                  {
                    'role': 'user',
                    'parts': [
                      {
                        'text':
                            'Pull the official AutoCheck History Report from Auto iPacket for ${check.queryType == 'vin' ? 'VIN' : 'Stock Number'} ${check.cleanQuery}.',
                      },
                    ],
                  },
                ],
                'tools': [
                  {
                    'functionDeclarations': [
                      {
                        'name': 'pull_autoipacket_autocheck_report',
                        'description':
                            'Authenticates with Auto iPacket (https://dpapp.autoipacket.com) and retrieves the official Experian AutoCheck Vehicle History Report by 17-character VIN or Dealership Stock Number.',
                        'parameters': {
                          'type': 'OBJECT',
                          'properties': {
                            'query': {
                              'type': 'STRING',
                              'description':
                                  '17-character VIN or Dealership Stock Number',
                            },
                          },
                          'required': ['query'],
                        },
                      },
                    ],
                  },
                ],
                'toolConfig': {
                  'functionCallingConfig': {
                    'mode': 'ANY',
                    'allowedFunctionNames': [
                      'pull_autoipacket_autocheck_report',
                    ],
                  },
                },
              }),
            )
            .timeout(const Duration(seconds: 14));

        if (toolRes.statusCode == 200) {
          final toolJson = jsonDecode(toolRes.body) as Map<String, dynamic>;
          final candidates =
              toolJson['candidates'] as List<dynamic>? ?? const [];
          if (candidates.isNotEmpty) {
            final content =
                (candidates.first as Map)['content'] as Map? ?? const {};
            final parts = content['parts'] as List<dynamic>? ?? const [];
            for (final part in parts) {
              if (part is Map && part['functionCall'] is Map) {
                final fnCall = Map<String, dynamic>.from(
                  part['functionCall'] as Map,
                );
                if (fnCall['name'] == 'pull_autoipacket_autocheck_report') {
                  bundle = await _executeAutoCheckPullOnAutoIPacket(
                    cleanQuery: check.cleanQuery,
                    cleanAlnum: check.cleanAlnum,
                    queryType: check.queryType,
                    username: cleanUser,
                    password: cleanPass,
                    stockToVinResolver: stockToVinResolver,
                  );
                  geminiToolInvoked = true;
                  break;
                }
              }
            }
          }
        }
      } catch (_) {
        // Fallback to direct Auto iPacket pull below
      }
    }

    bundle ??= await _executeAutoCheckPullOnAutoIPacket(
      cleanQuery: check.cleanQuery,
      cleanAlnum: check.cleanAlnum,
      queryType: check.queryType,
      username: cleanUser,
      password: cleanPass,
      stockToVinResolver: stockToVinResolver,
    );

    final parsedHtml = parseAutoCheckReportHtml(bundle.reportHtml);
    final finalVin = bundle.resolvedVin.isNotEmpty
        ? bundle.resolvedVin
        : (parsedHtml.extractedVin.isNotEmpty
            ? parsedHtml.extractedVin
            : check.cleanAlnum);
    final vpic = await _decodeVinNhtsaVpic(finalVin);

    final pv = bundle.packetDetails ?? bundle.ipacketVehicle ?? const {};
    String pickStr(List<dynamic> candidates) {
      for (final c in candidates) {
        final s = (c?.toString() ?? '').trim();
        if (s.isNotEmpty && s.toLowerCase() != 'null') return s;
      }
      return '';
    }

    final year = int.tryParse(pv['year']?.toString() ?? '') ??
        (vpic?['year'] as num?)?.toInt();
    final make = pickStr([pv['make'], vpic?['make']]);
    final model = pickStr([pv['model'], vpic?['model']]);
    final rawTrim = pickStr([pv['trim'], vpic?['trim']]);
    final isLincoln = NaturalLanguageVehicleParser.isLincolnContext(
      make: make,
      model: model,
      trim: rawTrim,
    );
    final titleParts = <String>[
      if (year != null) '$year',
      if (make.isNotEmpty) make,
      if (model.isNotEmpty) model,
      if (rawTrim.isNotEmpty &&
          !model.toLowerCase().contains(rawTrim.toLowerCase()))
        rawTrim,
    ];
    final builtTitle = titleParts.isNotEmpty
        ? titleParts.join(' ')
        : (parsedHtml.decodedHeaderTitle.isNotEmpty
            ? parsedHtml.decodedHeaderTitle
            : (finalVin.isNotEmpty ? 'VIN $finalVin' : check.cleanQuery));
    final vehicleTitle = isLincoln
        ? NaturalLanguageVehicleParser.upgradeLincolnTitleWithGranularTrim(
            builtTitle,
            rawTrim,
          )
        : builtTitle;

    String storeName = '';
    final cs = pv['company_store_id'];
    if (cs is Map) {
      storeName = pickStr([cs['store_full_name'], cs['name']]);
    }

    double? price;
    final vp = pv['vehicle_price'];
    if (vp is List) {
      for (final item in vp) {
        if (item is Map) {
          final p = double.tryParse(item['price']?.toString() ?? '');
          if (p != null && p > 0) {
            price = p;
            final pt = item['price_type_id'];
            if (pt is Map && pt['price_type_id'] == 2) break;
          }
        }
      }
    }

    final mileage = int.tryParse(
          (pv['miles']?.toString() ?? '').replaceAll(RegExp(r'[^0-9]'), ''),
        ) ??
        int.tryParse(
          parsedHtml.lastReportedOdometer
              .split('(')
              .first
              .replaceAll(RegExp(r'[^0-9]'), ''),
        );

    final standaloneHtml = prepareStandaloneAutoCheckHtml(
      bundle.reportHtml,
      vehicleTitle: vehicleTitle,
      vin: finalVin,
    );
    final reportBytes = utf8.encode(standaloneHtml);

    // 2. Optional Gemini concise salesperson history summary
    String geminiSummary = '';
    bool geminiAnalyzed = false;
    if (cleanKey.isNotEmpty) {
      try {
        final extractUri = Uri.parse(
          '$geminiApiBase/${Uri.encodeComponent(cleanModel)}:generateContent?key=${Uri.encodeComponent(cleanKey)}',
        );
        final extractRes = await http
            .post(
              extractUri,
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({
                'contents': [
                  {
                    'role': 'user',
                    'parts': [
                      {
                        'text':
                            'Write a concise, factual 2-sentence salesperson AutoCheck History Report summary for $vehicleTitle (VIN $finalVin${bundle.resolvedStock.isNotEmpty ? ', Stock #${bundle.resolvedStock}' : ''}) based on these Auto iPacket AutoCheck findings:\n${jsonEncode({
                              'autoCheckScore': parsedHtml.autoCheckScore,
                              'similarVehiclesScoreRange': (parsedHtml.similarScoreMin != null && parsedHtml.similarScoreMax != null) ? '${parsedHtml.similarScoreMin}-${parsedHtml.similarScoreMax}' : null,
                              'ownerCount': parsedHtml.ownerCount,
                              'titleBrandStatus': parsedHtml.titleBrandStatus,
                              'accidentDamageStatus': parsedHtml.accidentDamageStatus,
                              'openRecallStatus': parsedHtml.openRecallStatus,
                              'odometerStatus': parsedHtml.odometerStatus,
                              'lastReportedOdometer': parsedHtml.lastReportedOdometer,
                              'serviceRecordsSummary': parsedHtml.serviceRecordsSummary,
                              'buybackProtectionEligible': parsedHtml.buybackProtectionEligible,
                              'vehicleUsage': parsedHtml.vehicleUsage,
                            })}',
                      },
                    ],
                  },
                ],
                'generationConfig': {
                  'temperature': 0.1,
                  'responseMimeType': 'application/json',
                  'responseSchema': {
                    'type': 'OBJECT',
                    'properties': {
                      'salesSummary': {'type': 'STRING'},
                    },
                    'required': ['salesSummary'],
                  },
                },
              }),
            )
            .timeout(const Duration(seconds: 15));

        if (extractRes.statusCode == 200) {
          final extractJson =
              jsonDecode(extractRes.body) as Map<String, dynamic>;
          final candidates =
              extractJson['candidates'] as List<dynamic>? ?? const [];
          if (candidates.isNotEmpty) {
            final content =
                (candidates.first as Map)['content'] as Map? ?? const {};
            final outParts = content['parts'] as List<dynamic>? ?? const [];
            if (outParts.isNotEmpty) {
              final rawText = (outParts.first as Map)['text']?.toString() ?? '';
              if (rawText.isNotEmpty) {
                final parsed =
                    Map<String, dynamic>.from(jsonDecode(rawText) as Map);
                final s = (parsed['salesSummary']?.toString() ?? '').trim();
                if (s.isNotEmpty) {
                  geminiSummary = s;
                  geminiAnalyzed = true;
                }
              }
            }
          }
        }
      } catch (_) {}
    }

    final defaultSummaryParts = <String>[
      'Official Experian AutoCheck History Report retrieved via Auto iPacket for $vehicleTitle${finalVin.isNotEmpty ? ' (VIN $finalVin)' : ''}${bundle.resolvedStock.isNotEmpty ? ' • Stock #${bundle.resolvedStock}' : ''}.',
      if (parsedHtml.autoCheckScore != null)
        'AutoCheck Score: ${parsedHtml.autoCheckScore}/100${(parsedHtml.similarScoreMin != null && parsedHtml.similarScoreMax != null) ? ' (similar vehicles: ${parsedHtml.similarScoreMin}–${parsedHtml.similarScoreMax})' : ''}.',
      if (parsedHtml.ownerCount != null)
        '${parsedHtml.ownerCount} reported owner${parsedHtml.ownerCount == 1 ? '' : 's'}.',
      'Title: ${parsedHtml.titleBrandStatus} • Accidents/Damage: ${parsedHtml.accidentDamageStatus}.',
      if (parsedHtml.serviceRecordsSummary.isNotEmpty)
        '${parsedHtml.serviceRecordsSummary}.',
    ];

    final cleanIdForFile = finalVin.isNotEmpty
        ? finalVin
        : (bundle.resolvedStock.isNotEmpty
            ? bundle.resolvedStock.toUpperCase()
            : check.cleanAlnum);

    return AutoCheckReportResult(
      vin: finalVin,
      stockNumber: bundle.resolvedStock,
      queryUsed: check.cleanQuery,
      queryType: check.queryType,
      vehicleId: (pv['vehicle_id'] as num?)?.toInt() ??
          int.tryParse(pv['vehicle_id']?.toString() ?? ''),
      portalUrl: ipacketPortalUrl,
      accountEmail: cleanUser,
      pulledAt: DateTime.now().toUtc().toIso8601String(),
      reportRunAt: parsedHtml.reportRunAt,
      year: year,
      make: make,
      model: model,
      trim: rawTrim,
      vehicleTitle: vehicleTitle,
      storeName: storeName,
      condition: pickStr([pv['vehicle_condition_label'], pv['stock_type']]),
      price: price,
      mileage: mileage,
      exteriorColor: pickStr([pv['color']]),
      interiorColor: pickStr([pv['interior_color']]),
      engine: pickStr([pv['engine_description'], vpic?['engine']]),
      transmission:
          pickStr([pv['transmission_description'], vpic?['transmission']]),
      drivetrain: pickStr([pv['drive_train'], vpic?['drivetrain']]),
      vehicleClass: parsedHtml.vehicleClass,
      countryOfAssembly: parsedHtml.countryOfAssembly,
      estimatedInService: parsedHtml.estimatedInService,
      lastReportedOdometer: parsedHtml.lastReportedOdometer,
      vehicleUsage: parsedHtml.vehicleUsage,
      autoCheckScore: parsedHtml.autoCheckScore,
      similarScoreMin: parsedHtml.similarScoreMin,
      similarScoreMax: parsedHtml.similarScoreMax,
      fiveYearOutlookPercent: parsedHtml.fiveYearOutlookPercent,
      buybackProtectionEligible: parsedHtml.buybackProtectionEligible,
      ownerCount: parsedHtml.ownerCount,
      titleBrandStatus: parsedHtml.titleBrandStatus,
      accidentDamageStatus: parsedHtml.accidentDamageStatus,
      openRecallStatus: parsedHtml.openRecallStatus,
      odometerStatus: parsedHtml.odometerStatus,
      serviceRecordsSummary: parsedHtml.serviceRecordsSummary,
      atAGlanceChecks: parsedHtml.atAGlanceChecks,
      historyEvents: parsedHtml.historyEvents,
      salesSummary: geminiSummary.isNotEmpty
          ? geminiSummary
          : defaultSummaryParts.join(' '),
      reportUrl: bundle.reportUrl,
      msrpPdfUrl: bundle.msrpPdfUrl,
      fileName: 'AutoCheck-$cleanIdForFile.html',
      reportHtml: standaloneHtml,
      reportSizeBytes: reportBytes.length,
      geminiAnalyzed: geminiAnalyzed,
      geminiToolInvoked: geminiToolInvoked,
    );
  }

  /// Converts the standalone AutoCheck HTML report into multi-page PDF bytes natively on Android / Googlebook.
  static Future<Uint8List> convertHtmlToPdfOnAndroid(String htmlContent) async {
    if (kIsWeb || htmlContent.trim().isEmpty) return Uint8List(0);
    try {
      final raw = await _nativeDocChannel.invokeMethod<Uint8List>(
        'convertHtmlToPdf',
        <String, dynamic>{'html': htmlContent},
      );
      return raw ?? Uint8List(0);
    } catch (_) {
      return Uint8List(0);
    }
  }

  /// Saves a downloaded report (`.pdf` or `.html`) directly to the device's `Downloads` folder on Android / Googlebook.
  static Future<({bool ok, String displayPath, String uri})>
      saveFileToDownloadsOnAndroid({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
  }) async {
    if (kIsWeb || bytes.isEmpty) {
      return (ok: false, displayPath: '', uri: '');
    }
    try {
      final raw = await _nativeDocChannel.invokeMethod<Map<dynamic, dynamic>>(
        'saveFileToDownloads',
        <String, dynamic>{
          'bytes': bytes,
          'fileName': fileName,
          'mimeType': mimeType,
        },
      );
      if (raw == null) return (ok: false, displayPath: '', uri: '');
      return (
        ok: raw['ok'] == true,
        displayPath: raw['displayPath']?.toString() ?? '',
        uri: raw['uri']?.toString() ?? '',
      );
    } catch (_) {
      return (ok: false, displayPath: '', uri: '');
    }
  }

  /// Opens Android / Googlebook's native system Print / Save-as-PDF dialog for the AutoCheck HTML report.
  static Future<bool> printHtmlReportOnAndroid({
    required String htmlContent,
    required String jobName,
  }) async {
    if (kIsWeb || htmlContent.trim().isEmpty) return false;
    try {
      final ok = await _nativeDocChannel.invokeMethod<bool>(
        'printHtmlReport',
        <String, dynamic>{
          'html': htmlContent,
          'jobName': jobName,
        },
      );
      return ok == true;
    } catch (_) {
      return false;
    }
  }
}
