import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/models.dart';
import 'natural_language_parser.dart';

typedef MockThirdPartyInventoryFetcher = Future<
        ({
          String dealershipName,
          List<Map<String, dynamic>> vehicles,
        })>
    Function(String normalizedUrl, GuestProfile guest);

class ThirdPartyDealerService {
  ThirdPartyDealerService._();

  static MockThirdPartyInventoryFetcher? mockInventoryFetcher;

  static void resetMocksForTest() {
    mockInventoryFetcher = null;
  }

  static ({
    Uri entryUri,
    String baseOrigin,
    String host,
    String fallbackDealerName,
  }) normalizeDealershipWebsiteUrl(String rawInput) {
    var trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw Exception(
        'Please enter a dealership website URL (for example: koonsford.com).',
      );
    }
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      trimmed = 'https://$trimmed';
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null ||
        parsed.host.trim().isEmpty ||
        !parsed.host.contains('.')) {
      throw Exception(
        'Please enter a valid dealership website (for example: koonsford.com).',
      );
    }

    final host = parsed.host.trim().toLowerCase();
    final scheme = parsed.scheme.isEmpty ? 'https' : parsed.scheme;
    final portSuffix = parsed.hasPort &&
            !((scheme == 'https' && parsed.port == 443) ||
                (scheme == 'http' && parsed.port == 80))
        ? ':${parsed.port}'
        : '';
    final baseOrigin = '$scheme://$host$portSuffix';
    final cleanDomain = host.startsWith('www.') ? host.substring(4) : host;
    final slug = cleanDomain.split('.').first;
    final words = slug
        .split(RegExp(r'[-_]+'))
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');

    return (
      entryUri: parsed,
      baseOrigin: baseOrigin,
      host: host,
      fallbackDealerName: words.isNotEmpty ? words : cleanDomain,
    );
  }

  static Future<
      ({
        String websiteUrl,
        String dealershipName,
        List<Map<String, dynamic>> vehicles,
      })> fetchDealershipInventory({
    required String rawWebsiteUrl,
    required GuestProfile guest,
    String geminiApiKey = '',
    String geminiModel = 'gemini-2.5-flash',
  }) async {
    final norm = normalizeDealershipWebsiteUrl(rawWebsiteUrl);

    if (mockInventoryFetcher != null) {
      final mocked =
          await mockInventoryFetcher!(norm.entryUri.toString(), guest);
      return (
        websiteUrl: norm.entryUri.toString(),
        dealershipName: mocked.dealershipName.trim().isNotEmpty
            ? mocked.dealershipName.trim()
            : norm.fallbackDealerName,
        vehicles: mocked.vehicles
            .map(NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle)
            .toList(),
      );
    }

    final byVin = <String, Map<String, dynamic>>{};
    String detectedDealerName = '';

    void mergeVehicles(Iterable<Map<String, dynamic>> items) {
      for (final rawItem in items) {
        final item = NaturalLanguageVehicleParser
            .upgradeLincolnVehicleTrimAndTitle(rawItem);
        final vin = (item['vin']?.toString() ?? '').trim().toUpperCase();
        final key = vin.isNotEmpty
            ? vin
            : (item['listingUrl']?.toString() ??
                item['title']?.toString() ??
                '');
        if (key.isEmpty) continue;
        final existing = byVin[key];
        if (existing == null ||
            (existing['price'] == null && item['price'] != null)) {
          byVin[key] = item;
        }
        if (detectedDealerName.isEmpty) {
          final loc = (item['location']?.toString() ?? '').trim();
          if (loc.isNotEmpty && loc != norm.fallbackDealerName) {
            detectedDealerName = loc;
          }
        }
      }
    }

    final primaryMake = guest.effectiveTargets
        .map((t) => t.make.trim())
        .firstWhere((m) => m.isNotEmpty, orElse: () => '');
    final primaryModel = guest.effectiveTargets
        .map((t) => t.model.trim())
        .firstWhere((m) => m.isNotEmpty, orElse: () => '');
    final wantsNew = guest.effectiveTargets.any(
      (t) => t.condition == 'Any' || t.condition.toLowerCase() == 'new',
    );
    final wantsUsed = guest.effectiveTargets.any(
      (t) => t.condition == 'Any' || t.condition.toLowerCase() != 'new',
    );

    // 1. Try DealerOn & Entry HTML / JSON-LD / HTML Cards
    final entryHasCustomPath =
        norm.entryUri.path.isNotEmpty && norm.entryUri.path != '/';
    final pagesToProbe = <String>[
      if (entryHasCustomPath) norm.entryUri.toString(),
      if (wantsNew) '${norm.baseOrigin}/searchnew.aspx',
      if (wantsUsed) '${norm.baseOrigin}/searchused.aspx',
      if (!entryHasCustomPath) norm.baseOrigin,
    ];

    final probedHtmls = await Future.wait(
      pagesToProbe.take(3).map((u) => _fetchUrlText(u)),
    );

    final dealerOnPages =
        <({int dealerId, int pageId, String type, String dealerName})>[];
    for (var i = 0; i < probedHtmls.length; i++) {
      final html = probedHtmls[i];
      if (html == null || html.isEmpty) continue;

      if (detectedDealerName.isEmpty) {
        detectedDealerName = _extractDealerNameFromHtml(html);
      }

      final srpCfg = _extractDealerOnConfig(html);
      if (srpCfg != null) {
        final exists = dealerOnPages.any(
          (p) => p.dealerId == srpCfg.dealerId && p.pageId == srpCfg.pageId,
        );
        if (!exists) {
          dealerOnPages.add(srpCfg);
        }
        if (srpCfg.dealerName.isNotEmpty && detectedDealerName.isEmpty) {
          detectedDealerName = srpCfg.dealerName;
        }
      }

      mergeVehicles(
        _extractStructuredAndHtmlVehicles(
          html,
          baseOrigin: norm.baseOrigin,
          dealerName: detectedDealerName.isNotEmpty
              ? detectedDealerName
              : norm.fallbackDealerName,
        ),
      );
    }

    // 1b. If DealerOn config discovered, query Cosmos SRP JSON API directly
    if (dealerOnPages.isNotEmpty) {
      for (final cfg in dealerOnPages) {
        for (int pageNum = 1; pageNum <= 3; pageNum++) {
          final qp = <String, String>{
            'host': norm.host,
            'displayCardsShown': '100',
            'pn': '$pageNum',
            if (primaryMake.isNotEmpty) 'Make': primaryMake,
          };
          final cosmosUrl = Uri.parse(
            '${norm.baseOrigin}/api/vhcliaa/vehicle-pages/cosmos/srp/vehicles/${cfg.dealerId}/${cfg.pageId}',
          ).replace(queryParameters: qp);
          final body = await _fetchUrlText(cosmosUrl.toString());
          if (body == null || body.isEmpty) break;
          try {
            final decoded = jsonDecode(body);
            if (decoded is Map) {
              final cards = decoded['DisplayCards'] as List?;
              if (cards == null || cards.isEmpty) break;
              for (final item in cards) {
                final vc = (item as Map?)?['VehicleCard'];
                if (vc is Map) {
                  final parsed = _parseDealerOnVehicleCard(
                    Map<String, dynamic>.from(vc),
                    baseOrigin: norm.baseOrigin,
                    fallbackDealerName: detectedDealerName.isNotEmpty
                        ? detectedDealerName
                        : norm.fallbackDealerName,
                  );
                  if (parsed != null) mergeVehicles([parsed]);
                }
              }
              final paging = (decoded['Paging'] as Map?)?['PaginationDataModel'];
              final totalCount = _asInt((paging as Map?)?['TotalCount']) ?? 0;
              if (pageNum * 100 >= totalCount) break;
            } else {
              break;
            }
          } catch (_) {
            break;
          }
        }
      }
    }

    // 2. Try Dealer.com / Cox Automotive JSON Inventory Widget API if still empty
    if (byVin.isEmpty) {
      final ddcCategories = <String>[
        if (wantsNew && !wantsUsed) 'AUTO_NEW' else if (!wantsNew && wantsUsed) 'AUTO_USED' else 'AUTO_ALL',
      ];
      for (final cat in ddcCategories) {
        final qp = <String, String>{
          'pageSize': '100',
          if (primaryMake.isNotEmpty) 'make': primaryMake,
          if (primaryModel.isNotEmpty) 'model': primaryModel,
        };
        final ddcUri = Uri.parse(
          '${norm.baseOrigin}/apis/widget/INVENTORY_LISTING_DEFAULT_$cat:inventory-data-bus1/getInventory',
        ).replace(queryParameters: qp);
        final ddcText = await _fetchUrlText(ddcUri.toString());
        if (ddcText != null && ddcText.trim().startsWith('{')) {
          try {
            final data = jsonDecode(ddcText);
            if (data is Map && data['inventory'] is List) {
              for (final rawItem in (data['inventory'] as List)) {
                if (rawItem is Map) {
                  final parsed = _parseDealerDotComVehicle(
                    Map<String, dynamic>.from(rawItem),
                    baseOrigin: norm.baseOrigin,
                    fallbackDealerName: detectedDealerName.isNotEmpty
                        ? detectedDealerName
                        : norm.fallbackDealerName,
                  );
                  if (parsed != null) mergeVehicles([parsed]);
                }
              }
            }
          } catch (_) {}
        }
      }
    }

    // 3. Try common DealerInspire / CDK inventory paths if bare domain was entered and still empty
    if (byVin.isEmpty && !entryHasCustomPath) {
      final altPaths = <String>[
        if (wantsNew) '${norm.baseOrigin}/new-vehicles/',
        if (wantsNew) '${norm.baseOrigin}/new-inventory/index.htm',
        if (wantsUsed) '${norm.baseOrigin}/used-vehicles/',
        if (wantsUsed) '${norm.baseOrigin}/used-inventory/index.htm',
      ];
      final altHtmls = await Future.wait(
        altPaths.take(2).map((u) => _fetchUrlText(u)),
      );
      for (final html in altHtmls) {
        if (html == null || html.isEmpty) continue;
        if (detectedDealerName.isEmpty) {
          detectedDealerName = _extractDealerNameFromHtml(html);
        }
        mergeVehicles(
          _extractStructuredAndHtmlVehicles(
            html,
            baseOrigin: norm.baseOrigin,
            dealerName: detectedDealerName.isNotEmpty
                ? detectedDealerName
                : norm.fallbackDealerName,
          ),
        );
      }
    }

    // 4. Gemini Live Web Search Grounding (`site:<domain>`) fallback when direct scraping is blocked by SPA/CORS
    if (byVin.isEmpty && geminiApiKey.trim().isNotEmpty) {
      final grounded = await _searchDealershipViaGeminiGrounding(
        host: norm.host,
        baseOrigin: norm.baseOrigin,
        fallbackDealerName: detectedDealerName.isNotEmpty
            ? detectedDealerName
            : norm.fallbackDealerName,
        guest: guest,
        apiKey: geminiApiKey.trim(),
        model: geminiModel.trim().isEmpty ? 'gemini-2.5-flash' : geminiModel.trim(),
      );
      if (grounded.dealershipName.isNotEmpty && detectedDealerName.isEmpty) {
        detectedDealerName = grounded.dealershipName;
      }
      mergeVehicles(grounded.vehicles);
    }

    final finalDealerName = detectedDealerName.trim().isNotEmpty
        ? detectedDealerName.trim()
        : norm.fallbackDealerName;

    final allVehicles = byVin.values.toList();
    await _enrichThirdPartyLincolnVehiclesFromVdp(allVehicles);

    return (
      websiteUrl: norm.entryUri.toString(),
      dealershipName: finalDealerName,
      vehicles: allVehicles,
    );
  }

  /// Searches an external dealership's website specifically for a VIN or Stock Number,
  /// probing DealerOn (`Vin`, `Stock`, `q`), Dealer.com (`search`), HTML search pages,
  /// full SRP pagination, and Gemini Web Grounding (`site:<domain> "<query>"`).
  static Future<
      ({
        String websiteUrl,
        String dealershipName,
        int totalScanned,
        String resolvedQueryType,
        List<Map<String, dynamic>> vehicles,
      })> lookupVehiclesByVinOrStock({
    required String rawWebsiteUrl,
    required String rawQuery,
    String geminiApiKey = '',
    String geminiModel = 'gemini-2.5-flash',
  }) async {
    final norm = normalizeDealershipWebsiteUrl(rawWebsiteUrl);
    final q = InventoryQueryHelper.normalizeQuery(rawQuery);
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final syntheticGuest = GuestProfile(
      id: 'inventory-lookup',
      name: 'Inventory Search',
      createdAt: nowIso,
      condition: 'Any',
    );

    List<Map<String, dynamic>> filterStrictMatches(
      Iterable<Map<String, dynamic>> items,
      void Function(String) onMatchType,
    ) {
      final matched = <Map<String, dynamic>>[];
      final seenKeys = <String>{};
      for (final rawItem in items) {
        final item =
            NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle(
          rawItem,
        );
        final vin = (item['vin']?.toString() ?? '').trim();
        final stock = (item['stockNumber']?.toString() ?? '').trim();
        final mType = InventoryQueryHelper.matchTypeForVehicle(
          vin: vin,
          stockNumber: stock,
          cleanAlnum: q.cleanAlnum,
        );
        if (mType == null) continue;
        onMatchType(mType);
        final dedupKey = vin.isNotEmpty
            ? vin.toUpperCase()
            : '${stock.toUpperCase()}|${item['title'] ?? ''}';
        if (seenKeys.add(dedupKey)) {
          matched.add(item);
        }
      }
      return matched;
    }

    String resolvedType = q.queryType == 'vin' ? 'vin' : 'stock';
    void recordType(String mt) {
      resolvedType = mt;
    }

    if (mockInventoryFetcher != null) {
      final mocked =
          await mockInventoryFetcher!(norm.entryUri.toString(), syntheticGuest);
      final dealerName = mocked.dealershipName.trim().isNotEmpty
          ? mocked.dealershipName.trim()
          : norm.fallbackDealerName;
      final matched = filterStrictMatches(mocked.vehicles, recordType);
      await _enrichThirdPartyLincolnVehiclesFromVdp(matched);
      return (
        websiteUrl: norm.entryUri.toString(),
        dealershipName: dealerName,
        totalScanned: mocked.vehicles.length,
        resolvedQueryType: resolvedType,
        vehicles: matched,
      );
    }

    final collected = <String, Map<String, dynamic>>{};
    String detectedDealerName = '';
    int scannedCount = 0;

    void mergeCandidate(Map<String, dynamic> rawItem) {
      final item =
          NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle(
        rawItem,
      );
      final vin = (item['vin']?.toString() ?? '').trim().toUpperCase();
      final stock =
          (item['stockNumber']?.toString() ?? '').trim().toUpperCase();
      final key = vin.isNotEmpty
          ? vin
          : (stock.isNotEmpty
              ? 'STK:$stock'
              : (item['listingUrl']?.toString() ?? ''));
      if (key.isEmpty) return;
      scannedCount++;
      final existing = collected[key];
      if (existing == null ||
          (existing['price'] == null && item['price'] != null) ||
          ((existing['stockNumber']?.toString() ?? '').isEmpty &&
              stock.isNotEmpty)) {
        collected[key] = item;
      }
      if (detectedDealerName.isEmpty) {
        final loc = (item['location']?.toString() ?? '').trim();
        if (loc.isNotEmpty && loc != norm.fallbackDealerName) {
          detectedDealerName = loc;
        }
      }
    }

    // 1. Probe entry & DealerOn / HTML SRP endpoints to detect platform & dealer name
    final entryHasCustomPath =
        norm.entryUri.path.isNotEmpty && norm.entryUri.path != '/';
    final probeUrls = <String>[
      if (entryHasCustomPath) norm.entryUri.toString(),
      '${norm.baseOrigin}/searchnew.aspx',
      '${norm.baseOrigin}/searchused.aspx',
      if (!entryHasCustomPath) norm.baseOrigin,
    ];
    final probedHtmls = await Future.wait(
      probeUrls.take(3).map((u) => _fetchUrlText(u)),
    );

    final dealerOnPages =
        <({int dealerId, int pageId, String type, String dealerName})>[];
    for (final html in probedHtmls) {
      if (html == null || html.isEmpty) continue;
      if (detectedDealerName.isEmpty) {
        detectedDealerName = _extractDealerNameFromHtml(html);
      }
      final srpCfg = _extractDealerOnConfig(html);
      if (srpCfg != null) {
        final exists = dealerOnPages.any(
          (p) => p.dealerId == srpCfg.dealerId && p.pageId == srpCfg.pageId,
        );
        if (!exists) dealerOnPages.add(srpCfg);
        if (srpCfg.dealerName.isNotEmpty && detectedDealerName.isEmpty) {
          detectedDealerName = srpCfg.dealerName;
        }
      }
      for (final v in _extractStructuredAndHtmlVehicles(
        html,
        baseOrigin: norm.baseOrigin,
        dealerName: detectedDealerName.isNotEmpty
            ? detectedDealerName
            : norm.fallbackDealerName,
      )) {
        mergeCandidate(v);
      }
    }

    // 2. Targeted DealerOn Cosmos SRP lookup by `Vin`, `Stock`, and `q`
    if (dealerOnPages.isNotEmpty) {
      final paramSets = <Map<String, String>>[
        if (q.queryType == 'vin') {'Vin': q.cleanAlnum},
        {'Stock': q.cleanQuery},
        {'q': q.cleanQuery},
      ];
      final queryFutures = <Future<String?>>[];
      for (final cfg in dealerOnPages) {
        for (final extra in paramSets) {
          final qp = <String, String>{
            'host': norm.host,
            'displayCardsShown': '48',
            'pn': '1',
            ...extra,
          };
          final cosmosUrl = Uri.parse(
            '${norm.baseOrigin}/api/vhcliaa/vehicle-pages/cosmos/srp/vehicles/${cfg.dealerId}/${cfg.pageId}',
          ).replace(queryParameters: qp);
          queryFutures.add(_fetchUrlText(cosmosUrl.toString()));
        }
      }
      final responses = await Future.wait(queryFutures);
      for (final body in responses) {
        if (body == null || body.isEmpty) continue;
        try {
          final decoded = jsonDecode(body);
          if (decoded is Map && decoded['DisplayCards'] is List) {
            for (final item in (decoded['DisplayCards'] as List)) {
              final vc = (item as Map?)?['VehicleCard'];
              if (vc is Map) {
                final parsed = _parseDealerOnVehicleCard(
                  Map<String, dynamic>.from(vc),
                  baseOrigin: norm.baseOrigin,
                  fallbackDealerName: detectedDealerName.isNotEmpty
                      ? detectedDealerName
                      : norm.fallbackDealerName,
                );
                if (parsed != null) mergeCandidate(parsed);
              }
            }
          }
        } catch (_) {}
      }
    }

    var matched = filterStrictMatches(collected.values, recordType);

    // 3. Targeted Dealer.com Widget API search (`?search=<query>`) if not found yet
    if (matched.isEmpty && dealerOnPages.isEmpty) {
      final ddcUri = Uri.parse(
        '${norm.baseOrigin}/apis/widget/INVENTORY_LISTING_DEFAULT_AUTO_ALL:inventory-data-bus1/getInventory',
      ).replace(queryParameters: {
        'search': q.cleanQuery,
        'pageSize': '100',
      });
      final ddcText = await _fetchUrlText(ddcUri.toString());
      if (ddcText != null && ddcText.trim().startsWith('{')) {
        try {
          final data = jsonDecode(ddcText);
          if (data is Map && data['inventory'] is List) {
            for (final rawItem in (data['inventory'] as List)) {
              if (rawItem is Map) {
                final parsed = _parseDealerDotComVehicle(
                  Map<String, dynamic>.from(rawItem),
                  baseOrigin: norm.baseOrigin,
                  fallbackDealerName: detectedDealerName.isNotEmpty
                      ? detectedDealerName
                      : norm.fallbackDealerName,
                );
                if (parsed != null) mergeCandidate(parsed);
              }
            }
          }
        } catch (_) {}
      }
      matched = filterStrictMatches(collected.values, recordType);
    }

    // 4. Targeted HTML search endpoints (`?search=` / `?s=`) for DealerInspire / CDK / Algolia sites
    if (matched.isEmpty && dealerOnPages.isEmpty) {
      final enc = Uri.encodeQueryComponent(q.cleanQuery);
      final searchHtmlUrls = <String>[
        '${norm.baseOrigin}/new-inventory/index.htm?search=$enc',
        '${norm.baseOrigin}/used-inventory/index.htm?search=$enc',
        '${norm.baseOrigin}/?s=$enc',
      ];
      final searchHtmls = await Future.wait(
        searchHtmlUrls.map((u) => _fetchUrlText(u)),
      );
      for (final html in searchHtmls) {
        if (html == null || html.isEmpty) continue;
        if (detectedDealerName.isEmpty) {
          detectedDealerName = _extractDealerNameFromHtml(html);
        }
        for (final v in _extractStructuredAndHtmlVehicles(
          html,
          baseOrigin: norm.baseOrigin,
          dealerName: detectedDealerName.isNotEmpty
              ? detectedDealerName
              : norm.fallbackDealerName,
        )) {
          mergeCandidate(v);
        }
      }
      matched = filterStrictMatches(collected.values, recordType);
    }

    // 5. Broad dealership inventory scan fallback (scans paginated SRP pages)
    if (matched.isEmpty) {
      final broad = await fetchDealershipInventory(
        rawWebsiteUrl: rawWebsiteUrl,
        guest: syntheticGuest,
      );
      if (broad.dealershipName.isNotEmpty && detectedDealerName.isEmpty) {
        detectedDealerName = broad.dealershipName;
      }
      for (final v in broad.vehicles) {
        mergeCandidate(v);
      }
      matched = filterStrictMatches(collected.values, recordType);
    }

    // 6. Gemini Google Search Grounding fallback specifically for this VIN / Stock Number
    if (matched.isEmpty && geminiApiKey.trim().isNotEmpty) {
      final grounded = await _lookupSpecificVehicleViaGeminiGrounding(
        host: norm.host,
        baseOrigin: norm.baseOrigin,
        fallbackDealerName: detectedDealerName.isNotEmpty
            ? detectedDealerName
            : norm.fallbackDealerName,
        cleanQuery: q.cleanQuery,
        apiKey: geminiApiKey.trim(),
        model: geminiModel.trim().isEmpty
            ? 'gemini-2.5-flash'
            : geminiModel.trim(),
      );
      if (grounded.dealershipName.isNotEmpty && detectedDealerName.isEmpty) {
        detectedDealerName = grounded.dealershipName;
      }
      for (final v in grounded.vehicles) {
        mergeCandidate(v);
      }
      matched = filterStrictMatches(collected.values, recordType);
    }

    await _enrichThirdPartyLincolnVehiclesFromVdp(matched);

    final finalDealerName = detectedDealerName.trim().isNotEmpty
        ? detectedDealerName.trim()
        : norm.fallbackDealerName;

    return (
      websiteUrl: norm.entryUri.toString(),
      dealershipName: finalDealerName,
      totalScanned: collected.length > scannedCount
          ? collected.length
          : scannedCount,
      resolvedQueryType: resolvedType,
      vehicles: matched,
    );
  }

  static Future<
      ({
        String dealershipName,
        List<Map<String, dynamic>> vehicles,
      })> _lookupSpecificVehicleViaGeminiGrounding({
    required String host,
    required String baseOrigin,
    required String fallbackDealerName,
    required String cleanQuery,
    required String apiKey,
    required String model,
  }) async {
    final cleanDomain = host.startsWith('www.') ? host.substring(4) : host;
    final prompt = '''
Search live in-stock vehicle inventory strictly on the dealership website `$cleanDomain` (`$baseOrigin`) for the specific vehicle with VIN or Stock Number `$cleanQuery`.

Return ONLY valid JSON (no markdown fences) with this exact structure:
{
  "dealershipName": "Official Dealership Name",
  "vehicles": [
    {
      "vin": "17-character VIN",
      "stockNumber": "Stock # listed on the page",
      "title": "Year Make Model Trim",
      "year": 2025,
      "make": "Make",
      "model": "Model",
      "trim": "Trim",
      "condition": "New or Pre-Owned",
      "price": 45995,
      "mileage": 12,
      "drivetrain": "4WD / AWD / FWD / RWD",
      "transmission": "Automatic or Manual",
      "exteriorColor": "Exterior Color",
      "location": "Dealership Name & City, State",
      "listingUrl": "Direct VDP URL on $cleanDomain",
      "photoUrl": "Direct vehicle photo URL if available",
      "highlights": ["Feature 1", "Feature 2"]
    }
  ]
}
Only include a real vehicle currently listed on `$cleanDomain` whose VIN or Stock Number matches `$cleanQuery`. If not found on `$cleanDomain`, return `{"dealershipName": "$fallbackDealerName", "vehicles": []}`.
''';

    try {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$apiKey',
      );
      final res = await http
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'tools': [
                {'google_search': <String, dynamic>{}},
              ],
              'contents': [
                {
                  'role': 'user',
                  'parts': [
                    {'text': prompt},
                  ],
                },
              ],
              'generationConfig': {
                'temperature': 0.1,
              },
            }),
          )
          .timeout(const Duration(seconds: 25));
      if (res.statusCode != 200) {
        return (
          dealershipName: fallbackDealerName,
          vehicles: const <Map<String, dynamic>>[],
        );
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final parts = (((data['candidates'] as List?)?.firstOrNull as Map?)?[
              'content'] as Map?)?['parts'] as List? ??
          const [];
      final textBuf = StringBuffer();
      for (final p in parts) {
        if (p is Map && p['text'] != null) {
          textBuf.write(p['text'].toString());
        }
      }
      final rawText = textBuf.toString().trim();
      final jsonStart = rawText.indexOf('{');
      final jsonEnd = rawText.lastIndexOf('}');
      if (jsonStart == -1 || jsonEnd <= jsonStart) {
        return (
          dealershipName: fallbackDealerName,
          vehicles: const <Map<String, dynamic>>[],
        );
      }
      final parsed =
          jsonDecode(rawText.substring(jsonStart, jsonEnd + 1)) as Map;
      final dName =
          (parsed['dealershipName']?.toString() ?? fallbackDealerName).trim();
      final list = <Map<String, dynamic>>[];
      for (final rawV in (parsed['vehicles'] as List? ?? const [])) {
        if (rawV is! Map) continue;
        final vin = (rawV['vin']?.toString() ?? '').trim().toUpperCase();
        final stock = (rawV['stockNumber']?.toString() ?? '').trim();
        final title = (rawV['title']?.toString() ?? '').trim();
        if (vin.isEmpty && stock.isEmpty && title.isEmpty) continue;
        list.add({
          'vin': vin,
          'stockNumber': stock,
          'title': title,
          'year': _asInt(rawV['year']) ?? _extractYearFromTitle(title),
          'make': (rawV['make']?.toString() ?? '').trim(),
          'model': (rawV['model']?.toString() ?? '').trim(),
          'trim': (rawV['trim']?.toString() ?? '').trim(),
          'condition': (rawV['condition']?.toString() ?? 'New').trim(),
          'price': _asDouble(rawV['price']),
          'mileage': _asInt(rawV['mileage']) ?? 0,
          'drivetrain': _normalizeDrivetrainString(
            (rawV['drivetrain']?.toString() ?? title).toUpperCase(),
          ),
          'transmission': (rawV['transmission']?.toString() ?? '').trim(),
          'exteriorColor': (rawV['exteriorColor']?.toString() ?? '').trim(),
          'location': (rawV['location']?.toString() ?? dName).trim(),
          'listingUrl': _resolveRelativeUrl(
            rawV['listingUrl']?.toString() ?? baseOrigin,
            baseOrigin,
          ),
          'photoUrl': _resolveRelativeUrl(
            rawV['photoUrl']?.toString() ?? '',
            baseOrigin,
          ),
          'highlights': (rawV['highlights'] as List? ?? const [])
              .map((e) => e.toString())
              .toList(),
          'commentsSummary': title,
          'fullCommentsSearchText': title,
        });
      }
      return (dealershipName: dName, vehicles: list);
    } catch (_) {
      return (
        dealershipName: fallbackDealerName,
        vehicles: const <Map<String, dynamic>>[],
      );
    }
  }


  static Future<void> _enrichThirdPartyLincolnVehiclesFromVdp(
    List<Map<String, dynamic>> vehicles,
  ) async {
    final pending = <int>[];
    for (var i = 0; i < vehicles.length && pending.length < 16; i++) {
      final v = vehicles[i];
      if (!NaturalLanguageVehicleParser.isLincolnContext(
        make: v['make']?.toString() ?? '',
        model: v['model']?.toString() ?? '',
        title: v['title']?.toString() ?? '',
        trim: v['trim']?.toString() ?? '',
      )) {
        continue;
      }
      final parsed = NaturalLanguageVehicleParser.parseLincolnTrimDescriptor(
        v['trim']?.toString() ?? '',
        lincolnContext: true,
      );
      if (parsed != null &&
          (parsed.level != null || parsed.family == 'Black Label')) {
        continue;
      }
      final url = (v['listingUrl']?.toString() ?? '').trim();
      if (!url.startsWith('http')) continue;
      pending.add(i);
    }
    if (pending.isEmpty) return;

    const batchSize = 4;
    for (var offset = 0; offset < pending.length; offset += batchSize) {
      final slice = pending.sublist(
        offset,
        offset + batchSize < pending.length
            ? offset + batchSize
            : pending.length,
      );
      await Future.wait(
        slice.map((idx) async {
          final v = vehicles[idx];
          final url = (v['listingUrl']?.toString() ?? '').trim();
          final html = await _fetchUrlText(url);
          if (html == null || html.isEmpty) return;
          final labels =
              NaturalLanguageVehicleParser.extractLincolnVdpPackageLabelsFromHtml(
            html,
          );
          if (labels.isEmpty) return;
          vehicles[idx] =
              NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle(
            v,
            extraText: labels.join(' | '),
          );
        }),
      );
    }
  }

  static Future<String?> _fetchUrlText(String url) async {
    const headers = <String, String>{
      'Accept':
          'application/json, text/html, application/xhtml+xml, */*;q=0.8',
    };

    if (!kIsWeb) {
      try {
        final res = await http.get(
          Uri.parse(url),
          headers: {
            ...headers,
            'User-Agent':
                'Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36',
          },
        ).timeout(const Duration(seconds: 12));
        if (res.statusCode >= 200 &&
            res.statusCode < 300 &&
            res.body.trim().isNotEmpty) {
          return res.body;
        }
      } catch (_) {}
      return null;
    }

    // Browser mode: try direct CORS fetch first, then public CORS relays
    final webCandidates = <String>[
      url,
      'https://api.allorigins.win/raw?url=${Uri.encodeComponent(url)}',
      'https://api.codetabs.com/v1/proxy?quest=${Uri.encodeComponent(url)}',
    ];
    for (final candidate in webCandidates) {
      try {
        final res = await http
            .get(Uri.parse(candidate), headers: headers)
            .timeout(const Duration(seconds: 9));
        if (res.statusCode >= 200 &&
            res.statusCode < 300 &&
            res.body.trim().isNotEmpty) {
          return res.body;
        }
      } catch (_) {}
    }
    return null;
  }

  static ({int dealerId, int pageId, String type, String dealerName})?
      _extractDealerOnConfig(String html) {
    final m = RegExp(
      r'''id=["']dlron-srp-model["'][^>]*>([\s\S]*?)<\/script>''',
      caseSensitive: false,
    ).firstMatch(html);
    if (m == null) return null;
    try {
      final decoded = jsonDecode(m.group(1)!.trim());
      if (decoded is Map) {
        final did = _asInt(decoded['DealerId']);
        final pid = _asInt(decoded['PageId']);
        if (did != null && pid != null && did > 0 && pid > 0) {
          return (
            dealerId: did,
            pageId: pid,
            type: (decoded['InventoryType']?.toString() ?? '').toLowerCase(),
            dealerName: (decoded['DealerName']?.toString() ?? '').trim(),
          );
        }
      }
    } catch (_) {}
    return null;
  }

  static String _extractDealerNameFromHtml(String html) {
    final ogSite = RegExp(
      r'''<meta[^>]+property=["']og:site_name["'][^>]+content=["']([^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(html);
    if (ogSite != null) {
      final v = _cleanHtmlEntities(ogSite.group(1) ?? '').trim();
      if (v.isNotEmpty && v.length <= 70) return v;
    }
    final titleMatch = RegExp(
      r'<title[^>]*>([\s\S]*?)<\/title>',
      caseSensitive: false,
    ).firstMatch(html);
    if (titleMatch != null) {
      final rawTitle = _cleanHtmlEntities(titleMatch.group(1) ?? '').trim();
      if (rawTitle.isNotEmpty) {
        final parts = rawTitle
            .split(RegExp(r'\s*[\|\-–—•]\s*'))
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        if (parts.length >= 2) {
          final last = parts.last;
          if (!last.toLowerCase().contains('inventory') && last.length <= 65) {
            return last;
          }
          return parts.first;
        }
        if (rawTitle.length <= 65) return rawTitle;
      }
    }
    return '';
  }

  static Map<String, dynamic>? _parseDealerOnVehicleCard(
    Map<String, dynamic> vc, {
    required String baseOrigin,
    required String fallbackDealerName,
  }) {
    final vin = (vc['VehicleVin']?.toString() ?? '').trim().toUpperCase();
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
    final comments = _cleanHtmlEntities(
      (vc['VehicleComments']?.toString() ?? '')
          .replaceAll(RegExp(r'<[^>]+>'), ' '),
    ).replaceAll(RegExp(r'\s+'), ' ').trim();

    final bodyStyle =
        (vc['VehicleBodyStyle'] ?? vc['VehicleBodyType'] ?? '').toString();
    final bedLength = NaturalLanguageVehicleParser.extractBedLengthFromVehicle(
      vc,
      fullCommentsClean: comments,
    );
    final cabStyle = NaturalLanguageVehicleParser.extractCabStyleFromText(
      '$bodyStyle ${vc['VehicleName'] ?? ''} $comments',
    );
    final doors = NaturalLanguageVehicleParser.extractDoorsFromVehicle(
      vc,
      fullCommentsClean: comments,
    );

    final rawDt =
        '${vc['VehicleDriveTrain'] ?? ''} ${rawHighlights.join(' ')} $comments'
            .toUpperCase();
    final drivetrain = _normalizeDrivetrainString(rawDt);

    final imgModel = vc['VehicleImageModel'] as Map?;
    final carousel = imgModel?['VehicleImageCarouselModel'] as Map?;
    final photoList = carousel?['PhotoList'] as List?;
    final rawPhoto = (photoList != null && photoList.isNotEmpty)
        ? photoList.first.toString()
        : (imgModel?['VehiclePhotoSrc']?.toString() ?? '');
    final photoUrl = _resolveRelativeUrl(rawPhoto, baseOrigin);
    final rawDetail = imgModel?['VehicleDetailUrl']?.toString() ?? baseOrigin;
    final listingUrl = _resolveRelativeUrl(rawDetail, baseOrigin);

    final isCpo = vc['VehicleCpo'] == true ||
        vc['VehicleCpo']?.toString().toLowerCase() == 'true';
    final condition = isCpo
        ? 'Certified Pre-Owned'
        : (vc['VehicleCondition']?.toString() ??
            (vc['VehicleType'] == 'new' ? 'New' : 'Pre-Owned'));

    final parsedYear = _asInt(vc['VehicleYear']);
    final fallbackTitle = [
      parsedYear,
      vc['VehicleMake'],
      vc['VehicleModel'],
      vc['VehicleTrim'],
    ]
        .where((x) => x != null && x.toString().trim().isNotEmpty)
        .join(' ')
        .trim();
    final rawTitle = (vc['VehicleName']?.toString() ?? '').trim();

    final branch = (vc['VehicleLocationLabel'] ??
            vc['VehicleLocation'] ??
            vc['DealerName'] ??
            fallbackDealerName)
        .toString()
        .trim();
    final city = (vc['DealerLocatedAtCity']?.toString() ?? '').trim();
    final state = (vc['DealerLocatedAtState']?.toString() ?? '').trim();
    final cityState = [city, state].where((s) => s.isNotEmpty).join(', ');
    final location = cityState.isNotEmpty &&
            !branch.toLowerCase().contains(city.toLowerCase())
        ? '$branch ($cityState)'
        : (branch.isNotEmpty ? branch : fallbackDealerName);

    return {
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
      'bodyType': (vc['VehicleBodyType'] ?? '').toString(),
      'doors': doors,
      'bedLength': bedLength,
      'cabStyle': cabStyle,
      'vehicleLength': _asDouble(vc['Length']),
      'condition': condition,
      'price': finalPrice,
      'msrp': msrp,
      'dealerFee': dealerFee,
      'location': location,
      'dealerCity': city,
      'dealerState': state,
      'mileage': _asInt(vc['VehicleMileage']) ?? 0,
      'drivetrain': drivetrain,
      'transmission':
          (vc['VehicleTransmission'] ?? vc['VehicleTrans'] ?? '')
              .toString()
              .trim(),
      'engine': vc['VehicleEngine']?.toString() ?? '',
      'fuelType': vc['VehicleFuelType']?.toString() ?? '',
      'exteriorColor': vc['ExteriorColorLabel']?.toString() ?? '',
      'interiorColor': vc['InteriorColorLabel']?.toString() ?? '',
      'photoUrl': photoUrl,
      'listingUrl': listingUrl.isNotEmpty ? listingUrl : baseOrigin,
      'highlights': rawHighlights,
      'commentsSummary':
          comments.length > 900 ? comments.substring(0, 900) : comments,
      'fullCommentsSearchText':
          comments.length > 3500 ? comments.substring(0, 3500) : comments,
    };
  }

  static Map<String, dynamic>? _parseDealerDotComVehicle(
    Map<String, dynamic> item, {
    required String baseOrigin,
    required String fallbackDealerName,
  }) {
    final vin = (item['vin']?.toString() ?? '').trim().toUpperCase();
    if (vin.isEmpty) return null;

    final year = _asInt(item['year']);
    final make = (item['make']?.toString() ?? '').trim();
    final model = (item['model']?.toString() ?? '').trim();
    final trim = (item['trim']?.toString() ?? '').trim();
    final rawTitle = (item['title'] is List
            ? (item['title'] as List).join(' ')
            : (item['title']?.toString() ?? ''))
        .trim();
    final title = rawTitle.isNotEmpty
        ? rawTitle
        : [year, make, model, trim]
            .where((x) => x != null && x.toString().trim().isNotEmpty)
            .join(' ');

    double? price;
    double? msrp;
    final pricing = item['pricing'];
    if (pricing is Map) {
      msrp = _asDouble(pricing['msrp']) ?? _asDouble(pricing['retailPrice']);
      final dprice = pricing['dprice'];
      if (dprice is List) {
        for (final dp in dprice) {
          if (dp is Map) {
            final v = _asDouble(dp['value']);
            if (v != null && v > 0) {
              if (dp['isFinalPrice'] == true || price == null || v < price) {
                price = v;
              }
            }
          }
        }
      }
      price ??= _asDouble(pricing['internetPrice']) ??
          _asDouble(pricing['salePrice']) ??
          msrp;
    }

    String photoUrl = '';
    final images = item['images'];
    if (images is List && images.isNotEmpty) {
      final firstImg = images.first;
      if (firstImg is Map) {
        photoUrl =
            _resolveRelativeUrl(firstImg['uri']?.toString() ?? '', baseOrigin);
      } else if (firstImg != null) {
        photoUrl = _resolveRelativeUrl(firstImg.toString(), baseOrigin);
      }
    }

    final rawLink = item['link']?.toString() ?? baseOrigin;
    final listingUrl = _resolveRelativeUrl(rawLink, baseOrigin);
    final rawType = (item['type'] ?? item['inventoryType'] ?? '')
        .toString()
        .toLowerCase();
    final condition = rawType.contains('cert')
        ? 'Certified Pre-Owned'
        : (rawType.contains('new') ? 'New' : 'Pre-Owned');

    final bodyStyle = (item['bodyStyle']?.toString() ?? '').trim();
    final pkgText = <String>[
      if (item['packages'] is List)
        ...(item['packages'] as List).map((e) => e is Map ? e.values.join(' ') : e.toString()),
      if (item['highlightedAttributes'] is List)
        ...(item['highlightedAttributes'] as List)
            .map((e) => e is Map ? e.values.join(' ') : e.toString()),
      if (item['callout'] != null) item['callout'].toString(),
      if (item['description'] != null) item['description'].toString(),
    ].join(' ');
    final comments = [
      title,
      trim,
      bodyStyle,
      item['driveLine'] ?? '',
      item['transmission'] ?? '',
      item['engine'] ?? '',
      item['doors'] ?? '',
      pkgText,
    ]
        .map((e) => e.toString().replaceAll(RegExp(r'<[^>]+>'), ' '))
        .join(' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    return NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle({
      'vin': vin,
      'stockNumber': (item['stockNumber']?.toString() ?? '').trim(),
      'title': title,
      'year': year,
      'make': make,
      'model': model,
      'trim': trim,
      'bodyStyle': bodyStyle,
      'doors': NaturalLanguageVehicleParser.extractDoorsFromVehicle(
        {'VehicleBodyStyle': bodyStyle, 'VehicleName': title},
        fullCommentsClean: comments,
      ),
      'bedLength': NaturalLanguageVehicleParser.extractBedLengthFromVehicle(
        {'VehicleBodyStyle': bodyStyle, 'VehicleName': title},
        fullCommentsClean: comments,
      ),
      'cabStyle': NaturalLanguageVehicleParser.extractCabStyleFromText(comments),
      'condition': condition,
      'price': price,
      'msrp': msrp,
      'location': (item['accountName']?.toString() ?? '').trim().isNotEmpty
          ? item['accountName'].toString().trim()
          : fallbackDealerName,
      'mileage': _asInt(item['odometer']) ?? 0,
      'drivetrain': _normalizeDrivetrainString(
        '${item['driveLine'] ?? ''} $title'.toUpperCase(),
      ),
      'transmission': (item['transmission']?.toString() ?? '').trim(),
      'engine': (item['engine']?.toString() ?? '').trim(),
      'exteriorColor': (item['exteriorColor']?.toString() ?? '').trim(),
      'interiorColor': (item['interiorColor']?.toString() ?? '').trim(),
      'photoUrl': photoUrl,
      'listingUrl': listingUrl.isNotEmpty ? listingUrl : baseOrigin,
      'highlights': <String>[
        if ((item['driveLine']?.toString() ?? '').trim().isNotEmpty)
          item['driveLine'].toString().trim(),
        if ((item['exteriorColor']?.toString() ?? '').trim().isNotEmpty)
          item['exteriorColor'].toString().trim(),
      ],
      'commentsSummary':
          comments.length > 900 ? comments.substring(0, 900) : comments,
      'fullCommentsSearchText':
          comments.length > 3500 ? comments.substring(0, 3500) : comments,
    });
  }

  static List<Map<String, dynamic>> _extractStructuredAndHtmlVehicles(
    String html, {
    required String baseOrigin,
    required String dealerName,
  }) {
    final results = <Map<String, dynamic>>[];
    final seenVins = <String>{};

    // A. Extract Schema.org JSON-LD (`Vehicle`, `Car`, `Product`, `ItemList`)
    final ldMatches = RegExp(
      r'''<script[^>]+type=["']application/ld\+json["'][^>]*>([\s\S]*?)<\/script>''',
      caseSensitive: false,
    ).allMatches(html);
    for (final m in ldMatches) {
      final rawJson = (m.group(1) ?? '').trim();
      if (rawJson.isEmpty) continue;
      try {
        final decoded = jsonDecode(rawJson);
        _walkJsonForVehicles(
          decoded,
          baseOrigin: baseOrigin,
          dealerName: dealerName,
          seenVins: seenVins,
          out: results,
        );
      } catch (_) {}
    }

    // B. Extract `__NEXT_DATA__` or embedded Algolia / SPA state JSON
    final nextMatch = RegExp(
      r'''<script[^>]+id=["']__NEXT_DATA__["'][^>]*>([\s\S]*?)<\/script>''',
      caseSensitive: false,
    ).firstMatch(html);
    if (nextMatch != null) {
      try {
        final decoded = jsonDecode(nextMatch.group(1)!.trim());
        _walkJsonForVehicles(
          decoded,
          baseOrigin: baseOrigin,
          dealerName: dealerName,
          seenVins: seenVins,
          out: results,
        );
      } catch (_) {}
    }

    // C. Extract HTML SRP cards containing 17-character VINs (`data-vin` or visible VIN text)
    final vinRegex = RegExp(r'\b([A-HJ-NPR-Z0-9]{17})\b');
    for (final vm in vinRegex.allMatches(html)) {
      final vin = vm.group(1)!.toUpperCase();
      if (seenVins.contains(vin)) continue;
      // Ignore non-VIN hex/hash strings without digits & letters
      if (!RegExp(r'[0-9]').hasMatch(vin) || !RegExp(r'[A-Z]').hasMatch(vin)) {
        continue;
      }

      final start = (vm.start - 1400).clamp(0, html.length);
      final end = (vm.end + 1400).clamp(0, html.length);
      final windowHtml = html.substring(start, end);
      final cleanText = _cleanHtmlEntities(
        windowHtml.replaceAll(RegExp(r'<[^>]+>'), ' '),
      ).replaceAll(RegExp(r'\s+'), ' ').trim();

      final yearTitleMatch = RegExp(
        r'\b(20[0-2][0-9]|199[0-9])\s+([A-Z][a-zA-Z\-]+)\s+([A-Za-z0-9\-]+(?:\s+[A-Za-z0-9\-\.]+){0,3})',
      ).firstMatch(cleanText);
      if (yearTitleMatch == null) continue;

      final year = int.tryParse(yearTitleMatch.group(1) ?? '');
      final make = (yearTitleMatch.group(2) ?? '').trim();
      final restTitle = (yearTitleMatch.group(3) ?? '').trim();
      final modelParts = restTitle.split(RegExp(r'\s+'));
      final model = modelParts.isNotEmpty ? modelParts.first : '';
      final trim =
          modelParts.length > 1 ? modelParts.sublist(1).join(' ') : '';
      final title = '$year $make $restTitle'.trim();

      double? price;
      final priceMatch = RegExp(r'\$([1-9][0-9]{1,2}(?:,[0-9]{3})+)').firstMatch(
        cleanText,
      );
      if (priceMatch != null) {
        price = double.tryParse((priceMatch.group(1) ?? '').replaceAll(',', ''));
      }

      final linkMatch = RegExp(
        r'''href=["']([^"']*(?:inventory|vehicle|new|used|detail|vdp)[^"']*)["']''',
        caseSensitive: false,
      ).firstMatch(windowHtml);
      final imgMatch = RegExp(
        r'''<img[^>]+(?:src|data-src)=["']([^"']+\.(?:jpg|jpeg|png|webp)[^"']*)["']''',
        caseSensitive: false,
      ).firstMatch(windowHtml);

      final condition = cleanText.toLowerCase().contains('certified')
          ? 'Certified Pre-Owned'
          : (cleanText.toLowerCase().contains('pre-owned') ||
                  cleanText.toLowerCase().contains('used')
              ? 'Pre-Owned'
              : 'New');

      final stockMatch = RegExp(
        r'\b(?:Stock|Stk)\s*(?:#|No\.?|Number)?\s*[:\-]?\s*([A-Za-z0-9\-]{3,16})\b',
        caseSensitive: false,
      ).firstMatch(cleanText);
      final extractedStock = (stockMatch?.group(1) ?? '').trim();

      seenVins.add(vin);
      results.add({
        'vin': vin,
        'stockNumber': extractedStock,
        'title': title,
        'year': year,
        'make': make,
        'model': model,
        'trim': trim,
        'condition': condition,
        'price': price,
        'location': dealerName,
        'mileage': 0,
        'drivetrain': _normalizeDrivetrainString(cleanText.toUpperCase()),
        'transmission':
            NaturalLanguageVehicleParser.extractTransmissionFromText(cleanText),
        'doors': NaturalLanguageVehicleParser.extractDoorsFromVehicle(
          {'VehicleName': title},
          fullCommentsClean: cleanText,
        ),
        'bedLength': NaturalLanguageVehicleParser.extractBedLengthFromVehicle(
          {'VehicleName': title},
          fullCommentsClean: cleanText,
        ),
        'cabStyle':
            NaturalLanguageVehicleParser.extractCabStyleFromText(cleanText),
        'exteriorColor': '',
        'interiorColor': '',
        'photoUrl': imgMatch != null
            ? _resolveRelativeUrl(imgMatch.group(1) ?? '', baseOrigin)
            : '',
        'listingUrl': linkMatch != null
            ? _resolveRelativeUrl(linkMatch.group(1) ?? '', baseOrigin)
            : baseOrigin,
        'highlights': const <String>[],
        'commentsSummary':
            cleanText.length > 500 ? cleanText.substring(0, 500) : cleanText,
        'fullCommentsSearchText': cleanText,
      });
    }

    return results;
  }

  static void _walkJsonForVehicles(
    Object? node, {
    required String baseOrigin,
    required String dealerName,
    required Set<String> seenVins,
    required List<Map<String, dynamic>> out,
  }) {
    if (node is List) {
      for (final item in node) {
        _walkJsonForVehicles(
          item,
          baseOrigin: baseOrigin,
          dealerName: dealerName,
          seenVins: seenVins,
          out: out,
        );
      }
      return;
    }
    if (node is! Map) return;

    final rawVin = (node['vehicleIdentificationNumber'] ??
            node['vin'] ??
            node['VIN'] ??
            node['VehicleVin'] ??
            '')
        .toString()
        .trim()
        .toUpperCase();
    final isValidVin = RegExp(r'^[A-HJ-NPR-Z0-9]{17}$').hasMatch(rawVin);

    if (isValidVin && !seenVins.contains(rawVin)) {
      final rawName =
          (node['name'] ?? node['title'] ?? node['VehicleName'] ?? '')
              .toString()
              .trim();
      final year = _asInt(
            node['vehicleModelDate'] ??
                node['year'] ??
                node['modelDate'] ??
                node['VehicleYear'],
          ) ??
          _extractYearFromTitle(rawName);
      final brandObj = node['brand'] ?? node['manufacturer'];
      final make = (brandObj is Map
              ? (brandObj['name'] ?? '')
              : (brandObj ?? node['make'] ?? node['VehicleMake'] ?? ''))
          .toString()
          .trim();
      final model =
          (node['model'] ?? node['VehicleModel'] ?? '').toString().trim();
      final trim = (node['vehicleConfiguration'] ??
              node['trim'] ??
              node['VehicleTrim'] ??
              '')
          .toString()
          .trim();

      final title = rawName.isNotEmpty
          ? rawName
          : [year, make, model, trim]
              .where((x) => x != null && x.toString().trim().isNotEmpty)
              .join(' ');

      if (title.isNotEmpty) {
        double? price;
        final offers = node['offers'];
        if (offers is Map) {
          price = _asDouble(offers['price']) ?? _asDouble(offers['lowPrice']);
        } else if (offers is List && offers.isNotEmpty && offers.first is Map) {
          price = _asDouble((offers.first as Map)['price']);
        }
        price ??= _asDouble(node['price']) ??
            _asDouble(node['our_price']) ??
            _asDouble(node['internetPrice']);

        int mileage = 0;
        final odo = node['mileageFromOdometer'] ?? node['mileage'] ?? node['miles'];
        if (odo is Map) {
          mileage = _asInt(odo['value']) ?? 0;
        } else {
          mileage = _asInt(odo) ?? 0;
        }

        String photoUrl = '';
        final img = node['image'] ?? node['thumbnail'] ?? node['photoUrl'];
        if (img is String) {
          photoUrl = _resolveRelativeUrl(img, baseOrigin);
        } else if (img is List && img.isNotEmpty) {
          final first = img.first;
          if (first is String) {
            photoUrl = _resolveRelativeUrl(first, baseOrigin);
          } else if (first is Map) {
            photoUrl = _resolveRelativeUrl(
              (first['url'] ?? first['contentUrl'] ?? '').toString(),
              baseOrigin,
            );
          }
        } else if (img is Map) {
          photoUrl = _resolveRelativeUrl(
            (img['url'] ?? img['contentUrl'] ?? '').toString(),
            baseOrigin,
          );
        }

        final rawUrl = (node['url'] ??
                node['link'] ??
                (offers is Map ? offers['url'] : null) ??
                baseOrigin)
            .toString();
        final listingUrl = _resolveRelativeUrl(rawUrl, baseOrigin);

        final itemCond = (node['itemCondition'] ?? node['condition'] ?? '')
            .toString()
            .toLowerCase();
        final condition = itemCond.contains('used') ||
                itemCond.contains('pre-owned') ||
                mileage > 1000
            ? 'Pre-Owned'
            : 'New';

        final seller = node['seller'];
        final loc = (seller is Map ? seller['name']?.toString() : null) ??
            node['dealer_name']?.toString() ??
            node['location']?.toString() ??
            dealerName;

        final extColor =
            (node['color'] ?? node['exteriorColor'] ?? node['ext_color'] ?? '')
                .toString()
                .trim();
        final dtRaw = (node['driveWheelConfiguration'] ??
                node['drivetrain'] ??
                title)
            .toString()
            .toUpperCase();
        final transRaw = (node['vehicleTransmission'] ??
                node['transmission'] ??
                node['VehicleTransmission'] ??
                '')
            .toString()
            .trim();
        final desc =
            '$title ${node['description'] ?? ''} ${node['bodyType'] ?? ''}';

        seenVins.add(rawVin);
        out.add({
          'vin': rawVin,
          'stockNumber':
              (node['sku'] ?? node['stockNumber'] ?? node['stock'] ?? '')
                  .toString()
                  .trim(),
          'title': title,
          'year': year,
          'make': make,
          'model': model,
          'trim': trim,
          'bodyStyle': (node['bodyType'] ?? '').toString(),
          'doors': NaturalLanguageVehicleParser.extractDoorsFromVehicle(
            {'VehicleName': title},
            fullCommentsClean: desc,
          ),
          'bedLength': NaturalLanguageVehicleParser.extractBedLengthFromVehicle(
            {'VehicleName': title},
            fullCommentsClean: desc,
          ),
          'cabStyle': NaturalLanguageVehicleParser.extractCabStyleFromText(desc),
          'condition': condition,
          'price': price,
          'location': loc.trim().isNotEmpty ? loc.trim() : dealerName,
          'mileage': mileage,
          'drivetrain': _normalizeDrivetrainString(dtRaw),
          'transmission': transRaw,
          'engine': (node['vehicleEngine'] is Map
                  ? (node['vehicleEngine'] as Map)['name']
                  : (node['engine'] ?? ''))
              .toString(),
          'exteriorColor': extColor,
          'interiorColor': (node['vehicleInteriorColor'] ??
                  node['interiorColor'] ??
                  '')
              .toString(),
          'photoUrl': photoUrl,
          'listingUrl': listingUrl.isNotEmpty ? listingUrl : baseOrigin,
          'highlights': <String>[
            if (extColor.isNotEmpty) extColor,
          ],
          'commentsSummary': desc.length > 600 ? desc.substring(0, 600) : desc,
          'fullCommentsSearchText': desc,
        });
      }
    }

    for (final v in node.values) {
      if (v is Map || v is List) {
        _walkJsonForVehicles(
          v,
          baseOrigin: baseOrigin,
          dealerName: dealerName,
          seenVins: seenVins,
          out: out,
        );
      }
    }
  }

  static Future<
      ({
        String dealershipName,
        List<Map<String, dynamic>> vehicles,
      })> _searchDealershipViaGeminiGrounding({
    required String host,
    required String baseOrigin,
    required String fallbackDealerName,
    required GuestProfile guest,
    required String apiKey,
    required String model,
  }) async {
    final cleanDomain = host.startsWith('www.') ? host.substring(4) : host;
    final targetDescriptions =
        guest.effectiveTargets.map((t) => '- ${t.label}').join('\n');

    final prompt = '''
Search live in-stock vehicle inventory strictly on the dealership website `$cleanDomain` (`$baseOrigin`) for vehicles matching any of these guest search criteria:
$targetDescriptions

Return ONLY valid JSON (no markdown fences) with this exact structure:
{
  "dealershipName": "Official Dealership Name",
  "vehicles": [
    {
      "vin": "17-character VIN",
      "stockNumber": "Stock # if listed",
      "title": "Year Make Model Trim",
      "year": 2025,
      "make": "Make",
      "model": "Model",
      "trim": "Trim",
      "condition": "New or Pre-Owned",
      "price": 45995,
      "mileage": 12,
      "drivetrain": "4WD / AWD / FWD / RWD",
      "transmission": "Automatic or Manual",
      "exteriorColor": "Exterior Color",
      "doors": "2-Door or 4-Door if known",
      "bedLength": "5.5 / 6.5 / 8.0 if pickup",
      "location": "Dealership Name & City, State",
      "listingUrl": "Direct VDP URL on $cleanDomain",
      "photoUrl": "Direct vehicle photo URL if available",
      "highlights": ["Feature 1", "Feature 2"]
    }
  ]
}
Only include real vehicles currently listed on `$cleanDomain`. If none are found, return `{"dealershipName": "$fallbackDealerName", "vehicles": []}`.
''';

    try {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$apiKey',
      );
      final res = await http
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'tools': [
                {'google_search': <String, dynamic>{}},
              ],
              'contents': [
                {
                  'role': 'user',
                  'parts': [
                    {'text': prompt},
                  ],
                },
              ],
              'generationConfig': {
                'temperature': 0.1,
              },
            }),
          )
          .timeout(const Duration(seconds: 25));

      if (res.statusCode != 200) {
        return (
          dealershipName: fallbackDealerName,
          vehicles: const <Map<String, dynamic>>[],
        );
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final parts = (((data['candidates'] as List?)?.firstOrNull as Map?)?[
              'content'] as Map?)?['parts'] as List? ??
          const [];
      final textBuf = StringBuffer();
      for (final p in parts) {
        if (p is Map && p['text'] != null) {
          textBuf.write(p['text'].toString());
        }
      }
      final rawText = textBuf.toString().trim();
      final jsonStart = rawText.indexOf('{');
      final jsonEnd = rawText.lastIndexOf('}');
      if (jsonStart == -1 || jsonEnd <= jsonStart) {
        return (
          dealershipName: fallbackDealerName,
          vehicles: const <Map<String, dynamic>>[],
        );
      }
      final parsed =
          jsonDecode(rawText.substring(jsonStart, jsonEnd + 1)) as Map;
      final dName =
          (parsed['dealershipName']?.toString() ?? fallbackDealerName).trim();
      final list = <Map<String, dynamic>>[];
      for (final rawV in (parsed['vehicles'] as List? ?? const [])) {
        if (rawV is! Map) continue;
        final vin = (rawV['vin']?.toString() ?? '').trim().toUpperCase();
        final title = (rawV['title']?.toString() ?? '').trim();
        if (vin.isEmpty && title.isEmpty) continue;
        list.add({
          'vin': vin.isNotEmpty
              ? vin
              : 'EXT-${title.hashCode.abs().toString().padLeft(10, '0')}',
          'stockNumber': (rawV['stockNumber']?.toString() ?? '').trim(),
          'title': title,
          'year': _asInt(rawV['year']) ?? _extractYearFromTitle(title),
          'make': (rawV['make']?.toString() ?? '').trim(),
          'model': (rawV['model']?.toString() ?? '').trim(),
          'trim': (rawV['trim']?.toString() ?? '').trim(),
          'condition': (rawV['condition']?.toString() ?? 'New').trim(),
          'price': _asDouble(rawV['price']),
          'mileage': _asInt(rawV['mileage']) ?? 0,
          'drivetrain': _normalizeDrivetrainString(
            (rawV['drivetrain']?.toString() ?? title).toUpperCase(),
          ),
          'transmission': (rawV['transmission']?.toString() ?? '').trim(),
          'exteriorColor': (rawV['exteriorColor']?.toString() ?? '').trim(),
          'doors': (rawV['doors']?.toString() ?? '').trim(),
          'bedLength': (rawV['bedLength']?.toString() ?? '').trim(),
          'location': (rawV['location']?.toString() ?? dName).trim(),
          'listingUrl': _resolveRelativeUrl(
            rawV['listingUrl']?.toString() ?? baseOrigin,
            baseOrigin,
          ),
          'photoUrl': _resolveRelativeUrl(
            rawV['photoUrl']?.toString() ?? '',
            baseOrigin,
          ),
          'highlights': (rawV['highlights'] as List? ?? const [])
              .map((e) => e.toString())
              .toList(),
          'commentsSummary': title,
          'fullCommentsSearchText':
              '$title ${(rawV['highlights'] as List? ?? const []).join(' ')}',
        });
      }
      return (dealershipName: dName, vehicles: list);
    } catch (_) {
      return (
        dealershipName: fallbackDealerName,
        vehicles: const <Map<String, dynamic>>[],
      );
    }
  }

  static String _resolveRelativeUrl(String raw, String baseOrigin) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('//')) {
      return 'https:$trimmed';
    }
    if (trimmed.startsWith('/')) {
      return '$baseOrigin$trimmed';
    }
    return '$baseOrigin/$trimmed';
  }

  static String _normalizeDrivetrainString(String rawUpper) {
    if (rawUpper.contains('4X4') || rawUpper.contains('FOUR WHEEL DRIVE')) {
      return '4WD';
    }
    if (rawUpper.contains('ALL WHEEL DRIVE') || rawUpper.contains('ALL-WHEEL')) {
      return 'AWD';
    }
    if (rawUpper.contains('4WD/AWD')) return 'AWD / 4WD';
    if (rawUpper.contains('4WD')) return '4WD';
    if (rawUpper.contains('AWD')) return 'AWD';
    if (rawUpper.contains('RWD') || rawUpper.contains('REAR WHEEL DRIVE')) {
      return 'RWD';
    }
    if (rawUpper.contains('FWD') || rawUpper.contains('FRONT WHEEL DRIVE')) {
      return 'FWD';
    }
    return '';
  }

  static String _cleanHtmlEntities(String input) {
    return input
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&nbsp;', ' ');
  }

  static int? _extractYearFromTitle(String title) {
    final m = RegExp(r'\b(20[0-3][0-9]|199[0-9])\b').firstMatch(title);
    return m != null ? int.tryParse(m.group(1)!) : null;
  }

  static int? _asInt(Object? v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    final cleaned = v.toString().replaceAll(RegExp(r'[^0-9\-]'), '');
    return int.tryParse(cleaned);
  }

  static double? _asDouble(Object? v) {
    if (v == null) return null;
    if (v is double) return v;
    if (v is num) return v.toDouble();
    final cleaned = v.toString().replaceAll(RegExp(r'[^0-9\.\-]'), '');
    return double.tryParse(cleaned);
  }
}
