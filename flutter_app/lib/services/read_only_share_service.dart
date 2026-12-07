import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import '../models/models.dart';

class ReadOnlySharedVehicle {
  final String vin;
  final String stockNumber;
  final String title;
  final int? year;
  final String make;
  final String model;
  final String trim;
  final String condition;
  final double? price;
  final double? msrp;
  final String location;
  final int mileage;
  final String drivetrain;
  final String transmission;
  final String exteriorColor;
  final String interiorColor;
  final String doors;
  final String bedLength;
  final String photoUrl;
  final String listingUrl;
  final bool isSelectedCandidate;
  final bool isThirdPartyCandidate;
  final String sourceWebsite;
  final int matchScore;
  final List<String> highlights;

  const ReadOnlySharedVehicle({
    required this.vin,
    this.stockNumber = '',
    required this.title,
    this.year,
    this.make = '',
    this.model = '',
    this.trim = '',
    this.condition = '',
    this.price,
    this.msrp,
    required this.location,
    this.mileage = 0,
    this.drivetrain = '',
    this.transmission = '',
    this.exteriorColor = '',
    this.interiorColor = '',
    this.doors = '',
    this.bedLength = '',
    this.photoUrl = '',
    this.listingUrl = '',
    this.isSelectedCandidate = false,
    this.isThirdPartyCandidate = false,
    this.sourceWebsite = '',
    this.matchScore = 85,
    this.highlights = const [],
  });

  static const String _prestonOrigin = 'https://www.prestonmotor.com';

  factory ReadOnlySharedVehicle.fromVehicleMatch(
    VehicleMatch m, {
    bool includePhotoAndHighlights = true,
  }) {
    return ReadOnlySharedVehicle(
      vin: m.vin.trim(),
      stockNumber: m.stockNumber.trim(),
      title: m.title.trim(),
      year: m.year,
      make: m.make.trim(),
      model: m.model.trim(),
      trim: m.trim.trim(),
      condition: m.condition.trim(),
      price: m.price,
      msrp: m.msrp,
      location: m.location.trim(),
      mileage: m.mileage,
      drivetrain: m.drivetrain.trim(),
      transmission: m.transmission.trim(),
      exteriorColor: m.exteriorColor.trim(),
      interiorColor: m.interiorColor.trim(),
      doors: m.doors.trim(),
      bedLength: m.bedLength.trim(),
      photoUrl: includePhotoAndHighlights || m.isThirdPartyCandidate
          ? m.photoUrl.trim()
          : '',
      listingUrl: m.listingUrl.trim(),
      isSelectedCandidate: m.isSelectedCandidate,
      isThirdPartyCandidate: m.isThirdPartyCandidate,
      sourceWebsite: m.sourceWebsite.trim(),
      matchScore: m.matchScore,
      highlights: includePhotoAndHighlights
          ? m.allHighlights.take(4).toList()
          : const [],
    );
  }

  ReadOnlySharedVehicle enrichFromCatalogMap(Map<String, dynamic> cat) {
    final catPhoto = (cat['photoUrl']?.toString() ?? '').trim();
    final catIntColor = (cat['interiorColor']?.toString() ?? '').trim();
    final catHighlights = (cat['highlights'] as List<dynamic>? ?? const [])
        .map((e) => e.toString().trim())
        .where((s) => s.isNotEmpty)
        .take(5)
        .toList();
    return ReadOnlySharedVehicle(
      vin: vin,
      stockNumber: stockNumber.isNotEmpty
          ? stockNumber
          : (cat['stockNumber']?.toString() ?? '').trim(),
      title: title.isNotEmpty
          ? title
          : (cat['title']?.toString() ?? '').trim(),
      year: year,
      make: make,
      model: model,
      trim: trim,
      condition: condition,
      price: price,
      msrp: msrp,
      location: location,
      mileage: mileage,
      drivetrain: drivetrain,
      transmission: transmission.isNotEmpty
          ? transmission
          : (cat['transmission']?.toString() ?? '').trim(),
      exteriorColor: exteriorColor,
      interiorColor: interiorColor.isNotEmpty ? interiorColor : catIntColor,
      doors: doors,
      bedLength: bedLength,
      photoUrl: photoUrl.isNotEmpty ? photoUrl : catPhoto,
      listingUrl: listingUrl.isNotEmpty
          ? listingUrl
          : (cat['listingUrl']?.toString() ?? '').trim(),
      isSelectedCandidate: isSelectedCandidate,
      isThirdPartyCandidate: isThirdPartyCandidate,
      sourceWebsite: sourceWebsite,
      matchScore: matchScore,
      highlights: highlights.isNotEmpty ? highlights : catHighlights,
    );
  }

  String get sourceHostLabel {
    final candidate =
        sourceWebsite.trim().isNotEmpty ? sourceWebsite.trim() : listingUrl.trim();
    if (candidate.isEmpty) return 'prestonmotor.com';
    final uri = Uri.tryParse(candidate);
    final host = (uri?.host ?? '').trim().toLowerCase();
    if (host.isEmpty) return 'prestonmotor.com';
    return host.startsWith('www.') ? host.substring(4) : host;
  }

  Map<String, dynamic> toCompactMap() {
    var compactUrl = listingUrl.trim();
    if (compactUrl.startsWith(_prestonOrigin)) {
      compactUrl = compactUrl.substring(_prestonOrigin.length);
    }
    return <String, dynamic>{
      if (vin.isNotEmpty) 'v': vin,
      if (stockNumber.isNotEmpty) 's': stockNumber,
      if (title.isNotEmpty) 't': title,
      if (year != null) 'y': year,
      if (make.isNotEmpty) 'mk': make,
      if (model.isNotEmpty) 'md': model,
      if (trim.isNotEmpty) 'tm': trim,
      if (condition.isNotEmpty) 'c': condition,
      if (price != null) 'p': price!.round(),
      if (msrp != null) 'ms': msrp!.round(),
      if (location.isNotEmpty) 'l': location,
      if (mileage > 0) 'mi': mileage,
      if (drivetrain.isNotEmpty) 'dt': drivetrain,
      if (transmission.isNotEmpty) 'tr': transmission,
      if (exteriorColor.isNotEmpty) 'ec': exteriorColor,
      if (interiorColor.isNotEmpty) 'ic': interiorColor,
      if (doors.isNotEmpty) 'dr': doors,
      if (bedLength.isNotEmpty) 'bl': bedLength,
      if (photoUrl.isNotEmpty) 'ph': photoUrl,
      if (compactUrl.isNotEmpty) 'u': compactUrl,
      if (isSelectedCandidate) 'sel': 1,
      if (isThirdPartyCandidate) 'tp': 1,
      if (sourceWebsite.isNotEmpty && isThirdPartyCandidate) 'sw': sourceWebsite,
      if (matchScore != 85) 'sc': matchScore,
      if (highlights.isNotEmpty) 'hl': highlights,
    };
  }

  factory ReadOnlySharedVehicle.fromCompactMap(Map<String, dynamic> m) {
    var resolvedUrl = (m['u']?.toString() ?? '').trim();
    if (resolvedUrl.startsWith('/')) {
      resolvedUrl = '$_prestonOrigin$resolvedUrl';
    }
    return ReadOnlySharedVehicle(
      vin: (m['v']?.toString() ?? '').trim(),
      stockNumber: (m['s']?.toString() ?? '').trim(),
      title: (m['t']?.toString() ?? '').trim(),
      year: (m['y'] as num?)?.toInt(),
      make: (m['mk']?.toString() ?? '').trim(),
      model: (m['md']?.toString() ?? '').trim(),
      trim: (m['tm']?.toString() ?? '').trim(),
      condition: (m['c']?.toString() ?? '').trim(),
      price: (m['p'] as num?)?.toDouble(),
      msrp: (m['ms'] as num?)?.toDouble(),
      location: (m['l']?.toString() ?? 'Preston Automotive Group').trim(),
      mileage: (m['mi'] as num?)?.toInt() ?? 0,
      drivetrain: (m['dt']?.toString() ?? '').trim(),
      transmission: (m['tr']?.toString() ?? '').trim(),
      exteriorColor: (m['ec']?.toString() ?? '').trim(),
      interiorColor: (m['ic']?.toString() ?? '').trim(),
      doors: (m['dr']?.toString() ?? '').trim(),
      bedLength: (m['bl']?.toString() ?? '').trim(),
      photoUrl: (m['ph']?.toString() ?? '').trim(),
      listingUrl: resolvedUrl,
      isSelectedCandidate: m['sel'] == 1 || m['sel'] == true,
      isThirdPartyCandidate: m['tp'] == 1 || m['tp'] == true,
      sourceWebsite: (m['sw']?.toString() ?? '').trim(),
      matchScore: (m['sc'] as num?)?.toInt() ?? 85,
      highlights: (m['hl'] as List<dynamic>? ?? const [])
          .map((e) => e.toString().trim())
          .where((s) => s.isNotEmpty)
          .toList(),
    );
  }
}

class ReadOnlySharedNote {
  final String text;
  final String createdAt;

  const ReadOnlySharedNote({
    required this.text,
    required this.createdAt,
  });

  Map<String, dynamic> toCompactMap() => <String, dynamic>{
        'tx': text,
        if (createdAt.isNotEmpty) 'at': createdAt,
      };

  factory ReadOnlySharedNote.fromCompactMap(Map<String, dynamic> m) {
    return ReadOnlySharedNote(
      text: (m['tx']?.toString() ?? '').trim(),
      createdAt: (m['at']?.toString() ?? '').trim(),
    );
  }
}

class ReadOnlySharedTarget {
  final String label;
  final String condition;
  final String vehicleType;
  final String drivetrain;
  final String transmission;
  final double? minPrice;
  final double? maxPrice;
  final int? maxMileage;
  final String exteriorColor;
  final String doors;
  final String bedLength;
  final List<String> features;
  final String notes;

  const ReadOnlySharedTarget({
    required this.label,
    this.condition = 'Any',
    this.vehicleType = 'Any',
    this.drivetrain = 'Any',
    this.transmission = 'Any',
    this.minPrice,
    this.maxPrice,
    this.maxMileage,
    this.exteriorColor = '',
    this.doors = '',
    this.bedLength = '',
    this.features = const [],
    this.notes = '',
  });

  factory ReadOnlySharedTarget.fromVehicleTarget(
    VehicleSearchTarget t, {
    required bool includeNotes,
  }) {
    return ReadOnlySharedTarget(
      label: t.label,
      condition: t.condition,
      vehicleType: t.vehicleType,
      drivetrain: t.drivetrain,
      transmission: t.transmission,
      minPrice: t.minPrice,
      maxPrice: t.maxPrice,
      maxMileage: t.maxMileage,
      exteriorColor: t.exteriorColor,
      doors: t.doors,
      bedLength: t.bedLength,
      features: t.features.take(8).toList(),
      notes: includeNotes ? t.notes.trim() : '',
    );
  }

  Map<String, dynamic> toCompactMap() => <String, dynamic>{
        'lb': label,
        if (condition != 'Any' && condition.isNotEmpty) 'c': condition,
        if (vehicleType != 'Any' && vehicleType.isNotEmpty) 'vt': vehicleType,
        if (drivetrain != 'Any' && drivetrain.isNotEmpty) 'dt': drivetrain,
        if (transmission != 'Any' && transmission.isNotEmpty)
          'tr': transmission,
        if (minPrice != null) 'mnp': minPrice!.round(),
        if (maxPrice != null) 'mp': maxPrice!.round(),
        if (maxMileage != null) 'mm': maxMileage,
        if (exteriorColor.isNotEmpty) 'ec': exteriorColor,
        if (doors.isNotEmpty) 'dr': doors,
        if (bedLength.isNotEmpty) 'bl': bedLength,
        if (features.isNotEmpty) 'ft': features,
        if (notes.isNotEmpty) 'nt': notes,
      };

  factory ReadOnlySharedTarget.fromCompactMap(Map<String, dynamic> m) {
    return ReadOnlySharedTarget(
      label: (m['lb']?.toString() ?? 'Any Vehicle').trim(),
      condition: (m['c']?.toString() ?? 'Any').trim(),
      vehicleType: (m['vt']?.toString() ?? 'Any').trim(),
      drivetrain: (m['dt']?.toString() ?? 'Any').trim(),
      transmission: (m['tr']?.toString() ?? 'Any').trim(),
      minPrice: (m['mnp'] as num?)?.toDouble(),
      maxPrice: (m['mp'] as num?)?.toDouble(),
      maxMileage: (m['mm'] as num?)?.toInt(),
      exteriorColor: (m['ec']?.toString() ?? '').trim(),
      doors: (m['dr']?.toString() ?? '').trim(),
      bedLength: (m['bl']?.toString() ?? '').trim(),
      features: (m['ft'] as List<dynamic>? ?? const [])
          .map((e) => e.toString().trim())
          .where((s) => s.isNotEmpty)
          .toList(),
      notes: (m['nt']?.toString() ?? '').trim(),
    );
  }
}

class ReadOnlySharedGuest {
  final String id;
  final String name;
  final String phone;
  final String email;
  final List<ReadOnlySharedTarget> targets;
  final List<ReadOnlySharedNote> notes;
  final int totalMatchCount;
  final int selectedCandidateCount;
  final String? lastSearchedAt;
  final List<ReadOnlySharedVehicle> vehicles;

  const ReadOnlySharedGuest({
    required this.id,
    required this.name,
    this.phone = '',
    this.email = '',
    this.targets = const [],
    this.notes = const [],
    this.totalMatchCount = 0,
    this.selectedCandidateCount = 0,
    this.lastSearchedAt,
    this.vehicles = const [],
  });

  String get initials {
    final words =
        name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '?';
    if (words.length == 1) return words.first.substring(0, 1).toUpperCase();
    return '${words.first[0]}${words.last[0]}'.toUpperCase();
  }

  String get targetSummaryLabel {
    if (targets.isEmpty) return 'Any Vehicle';
    if (targets.length == 1) return targets.first.label;
    if (targets.length == 2) {
      return '${targets[0].label}  +  ${targets[1].label}';
    }
    return '${targets[0].label}  +  ${targets[1].label}  (+${targets.length - 2} more)';
  }

  String get searchableText {
    final buf = StringBuffer(name)
      ..write(' ')
      ..write(phone)
      ..write(' ')
      ..write(email);
    for (final t in targets) {
      buf
        ..write(' ')
        ..write(t.label)
        ..write(' ')
        ..write(t.condition)
        ..write(' ')
        ..write(t.vehicleType != 'Any' ? t.vehicleType : '')
        ..write(' ')
        ..write(t.drivetrain)
        ..write(' ')
        ..write(t.transmission)
        ..write(' ')
        ..write(t.exteriorColor)
        ..write(' ')
        ..write(t.notes)
        ..write(' ')
        ..write(t.features.join(' '));
    }
    for (final n in notes) {
      buf
        ..write(' ')
        ..write(n.text);
    }
    for (final v in vehicles) {
      buf
        ..write(' ')
        ..write(v.title)
        ..write(' ')
        ..write(v.vin)
        ..write(' ')
        ..write(v.stockNumber)
        ..write(' ')
        ..write(v.location);
    }
    return buf.toString().toLowerCase();
  }

  Map<String, dynamic> toCompactMap() => <String, dynamic>{
        'id': id,
        'nm': name,
        if (phone.isNotEmpty) 'ph': phone,
        if (email.isNotEmpty) 'em': email,
        'tg': targets.map((t) => t.toCompactMap()).toList(),
        if (notes.isNotEmpty) 'nt': notes.map((n) => n.toCompactMap()).toList(),
        'mc': totalMatchCount,
        if (selectedCandidateCount > 0) 'sc': selectedCandidateCount,
        if (lastSearchedAt != null && lastSearchedAt!.isNotEmpty)
          'ls': lastSearchedAt,
        if (vehicles.isNotEmpty)
          'vh': vehicles.map((v) => v.toCompactMap()).toList(),
      };

  factory ReadOnlySharedGuest.fromCompactMap(Map<String, dynamic> m) {
    final rawTargets = m['tg'] as List<dynamic>? ?? const [];
    final rawNotes = m['nt'] as List<dynamic>? ?? const [];
    final rawVehicles = m['vh'] as List<dynamic>? ?? const [];
    final vehicles = rawVehicles
        .whereType<Map>()
        .map((e) => ReadOnlySharedVehicle.fromCompactMap(
              Map<String, dynamic>.from(e),
            ))
        .toList();
    return ReadOnlySharedGuest(
      id: (m['id']?.toString() ?? '').trim(),
      name: (m['nm']?.toString() ?? 'Guest').trim(),
      phone: (m['ph']?.toString() ?? '').trim(),
      email: (m['em']?.toString() ?? '').trim(),
      targets: rawTargets
          .whereType<Map>()
          .map((e) => ReadOnlySharedTarget.fromCompactMap(
                Map<String, dynamic>.from(e),
              ))
          .toList(),
      notes: rawNotes
          .whereType<Map>()
          .map((e) => ReadOnlySharedNote.fromCompactMap(
                Map<String, dynamic>.from(e),
              ))
          .toList(),
      totalMatchCount: (m['mc'] as num?)?.toInt() ?? vehicles.length,
      selectedCandidateCount: (m['sc'] as num?)?.toInt() ??
          vehicles.where((v) => v.isSelectedCandidate).length,
      lastSearchedAt: m['ls']?.toString(),
      vehicles: vehicles,
    );
  }
}

class ReadOnlySharedListPayload {
  final int version;
  final String mode; // 'guest_list' | 'single_guest'
  final String title;
  final String sharedAt;
  final bool includeContactInfo;
  final bool includeNotes;
  final bool markedOnly;
  final List<ReadOnlySharedGuest> guests;

  const ReadOnlySharedListPayload({
    this.version = 1,
    required this.mode,
    required this.title,
    required this.sharedAt,
    required this.includeContactInfo,
    required this.includeNotes,
    this.markedOnly = false,
    required this.guests,
  });

  bool get isSingleGuest => mode == 'single_guest' && guests.isNotEmpty;

  int get totalVehiclesCount =>
      guests.fold<int>(0, (sum, g) => sum + g.vehicles.length);

  Map<String, dynamic> toCompactMap() => <String, dynamic>{
        'v': version,
        'm': mode,
        'ti': title,
        'at': sharedAt,
        if (includeContactInfo) 'ic': 1,
        if (includeNotes) 'in': 1,
        if (markedOnly) 'mo': 1,
        'g': guests.map((g) => g.toCompactMap()).toList(),
      };

  factory ReadOnlySharedListPayload.fromCompactMap(Map<String, dynamic> m) {
    final rawGuests = m['g'] as List<dynamic>? ?? const [];
    return ReadOnlySharedListPayload(
      version: (m['v'] as num?)?.toInt() ?? 1,
      mode: (m['m']?.toString() ?? 'guest_list').trim(),
      title: (m['ti']?.toString() ?? 'Shared Guest List').trim(),
      sharedAt: (m['at']?.toString() ?? '').trim(),
      includeContactInfo: m['ic'] == 1 || m['ic'] == true,
      includeNotes: m['in'] == 1 || m['in'] == true,
      markedOnly: m['mo'] == 1 || m['mo'] == true,
      guests: rawGuests
          .whereType<Map>()
          .map((e) => ReadOnlySharedGuest.fromCompactMap(
                Map<String, dynamic>.from(e),
              ))
          .toList(),
    );
  }
}

class ReadOnlyShareService {
  ReadOnlyShareService._();

  static const String publicWebAppBaseUrl =
      'https://sending2obi-888.github.io/preston-guest-scout/';
  static const String _tokenPrefix = 'z1_';

  @visibleForTesting
  static String? testInitialReadOnlyUrlOrToken;

  static void resetForTest() {
    testInitialReadOnlyUrlOrToken = null;
  }

  /// Builds a read-only payload for the Monitored Guests list (and their matched vehicles).
  static ReadOnlySharedListPayload buildGuestListPayload({
    required List<({GuestProfile guest, List<VehicleMatch> matches})> items,
    required bool includeContactInfo,
    required bool includeNotes,
    String? customTitle,
  }) {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final totalRawMatches =
        items.fold<int>(0, (sum, it) => sum + it.matches.length);
    final includePhotosInline = totalRawMatches <= 16;

    // Keep per-guest embedded vehicles concise so multi-guest links stay compact
    final maxPerGuest = items.length <= 3
        ? 30
        : (items.length <= 10 ? 15 : 8);

    final sharedGuests = items.map((entry) {
      final g = entry.guest;
      final sortedMatches = [...entry.matches]..sort((a, b) {
          if (a.isSelectedCandidate != b.isSelectedCandidate) {
            return b.isSelectedCandidate ? 1 : -1;
          }
          final cmp = b.matchScore.compareTo(a.matchScore);
          if (cmp != 0) return cmp;
          return (a.price ?? double.maxFinite)
              .compareTo(b.price ?? double.maxFinite);
        });

      final cappedVehicles = sortedMatches
          .take(maxPerGuest)
          .map(
            (m) => ReadOnlySharedVehicle.fromVehicleMatch(
              m,
              includePhotoAndHighlights: includePhotosInline,
            ),
          )
          .toList();

      return ReadOnlySharedGuest(
        id: g.id,
        name: g.name.trim(),
        phone: includeContactInfo ? g.phone.trim() : '',
        email: includeContactInfo ? g.email.trim() : '',
        targets: g.effectiveTargets
            .map(
              (t) => ReadOnlySharedTarget.fromVehicleTarget(
                t,
                includeNotes: includeNotes,
              ),
            )
            .toList(),
        notes: includeNotes
            ? g.clientNotes
                .take(10)
                .map(
                  (n) => ReadOnlySharedNote(
                    text: n.text.trim(),
                    createdAt: n.createdAt,
                  ),
                )
                .toList()
            : const [],
        totalMatchCount: sortedMatches.length,
        selectedCandidateCount:
            sortedMatches.where((m) => m.isSelectedCandidate).length,
        lastSearchedAt: g.lastSearchedAt,
        vehicles: cappedVehicles,
      );
    }).toList();

    return ReadOnlySharedListPayload(
      mode: 'guest_list',
      title: customTitle?.trim().isNotEmpty == true
          ? customTitle!.trim()
          : 'Preston Motor • Monitored Guests List (${sharedGuests.length})',
      sharedAt: nowIso,
      includeContactInfo: includeContactInfo,
      includeNotes: includeNotes,
      markedOnly: false,
      guests: sharedGuests,
    );
  }

  /// Builds a read-only payload for a single guest's Vehicle Matches or Marked Vehicles list.
  static ReadOnlySharedListPayload buildSingleGuestPayload({
    required GuestProfile guest,
    required List<VehicleMatch> matches,
    required bool includeContactInfo,
    required bool includeNotes,
    bool markedOnly = false,
  }) {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final sourceMatches = markedOnly
        ? matches.where((m) => m.isSelectedCandidate).toList()
        : [...matches];

    sourceMatches.sort((a, b) {
      if (a.isSelectedCandidate != b.isSelectedCandidate) {
        return b.isSelectedCandidate ? 1 : -1;
      }
      final cmp = b.matchScore.compareTo(a.matchScore);
      if (cmp != 0) return cmp;
      return (a.price ?? double.maxFinite)
          .compareTo(b.price ?? double.maxFinite);
    });

    final includePhotosInline = sourceMatches.length <= 16;
    final capped = sourceMatches
        .take(60)
        .map(
          (m) => ReadOnlySharedVehicle.fromVehicleMatch(
            m,
            includePhotoAndHighlights: includePhotosInline,
          ),
        )
        .toList();

    final sharedGuest = ReadOnlySharedGuest(
      id: guest.id,
      name: guest.name.trim(),
      phone: includeContactInfo ? guest.phone.trim() : '',
      email: includeContactInfo ? guest.email.trim() : '',
      targets: guest.effectiveTargets
          .map(
            (t) => ReadOnlySharedTarget.fromVehicleTarget(
              t,
              includeNotes: includeNotes,
            ),
          )
          .toList(),
      notes: includeNotes
          ? guest.clientNotes
              .take(15)
              .map(
                (n) => ReadOnlySharedNote(
                  text: n.text.trim(),
                  createdAt: n.createdAt,
                ),
              )
              .toList()
          : const [],
      totalMatchCount: sourceMatches.length,
      selectedCandidateCount:
          sourceMatches.where((m) => m.isSelectedCandidate).length,
      lastSearchedAt: guest.lastSearchedAt,
      vehicles: capped,
    );

    final listKind = markedOnly ? 'Marked Vehicles' : 'Vehicle Matches';
    return ReadOnlySharedListPayload(
      mode: 'single_guest',
      title: '${guest.name.trim()} • $listKind',
      sharedAt: nowIso,
      includeContactInfo: includeContactInfo,
      includeNotes: includeNotes,
      markedOnly: markedOnly,
      guests: [sharedGuest],
    );
  }

  /// Compresses and Base64URL-encodes [payload] into a URL-safe token (`[A-Za-z0-9_-]`).
  static String encodePayloadToToken(ReadOnlySharedListPayload payload) {
    final jsonStr = jsonEncode(payload.toCompactMap());
    final utf8Bytes = utf8.encode(jsonStr);
    final compressed = const ZLibEncoder().encode(utf8Bytes);
    final b64 = base64UrlEncode(compressed).replaceAll('=', '');
    return '$_tokenPrefix$b64';
  }

  /// Decodes a `z1_...` token (or full URL containing `?readonly=` / `#readonly=`) back into a [ReadOnlySharedListPayload].
  static ReadOnlySharedListPayload? decodeTokenToPayload(String rawInput) {
    var trimmed = rawInput.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.contains('readonly=')) {
      final parsedUri = Uri.tryParse(trimmed);
      if (parsedUri != null) {
        final extracted = extractReadOnlyTokenFromUri(parsedUri);
        if (extracted != null && extracted.isNotEmpty) {
          trimmed = extracted;
        }
      }
    }

    if (!trimmed.startsWith(_tokenPrefix)) return null;
    final rawB64 = trimmed.substring(_tokenPrefix.length).trim();
    if (rawB64.isEmpty) return null;

    try {
      final paddedLen = ((rawB64.length + 3) ~/ 4) * 4;
      final padded = rawB64.padRight(paddedLen, '=');
      final compressed = base64Url.decode(padded);
      final decompressed = const ZLibDecoder().decodeBytes(compressed);
      final jsonStr = utf8.decode(decompressed);
      final decoded = jsonDecode(jsonStr);
      if (decoded is! Map) return null;
      return ReadOnlySharedListPayload.fromCompactMap(
        Map<String, dynamic>.from(decoded),
      );
    } catch (_) {
      return null;
    }
  }

  /// Builds a universal public HTTPS read-only URL that opens without any login.
  static String buildPublicReadOnlyUrl(
    ReadOnlySharedListPayload payload, {
    String? baseWebUrl,
  }) {
    final token = encodePayloadToToken(payload);
    String effectiveBase = (baseWebUrl ?? '').trim();
    if (effectiveBase.isEmpty) {
      if (kIsWeb) {
        final host = Uri.base.host.toLowerCase();
        final isPublicWeb = (Uri.base.scheme == 'https' ||
                Uri.base.scheme == 'http') &&
            host.isNotEmpty &&
            host != 'localhost' &&
            host != '127.0.0.1' &&
            !host.startsWith('192.168.') &&
            !host.startsWith('10.');
        if (isPublicWeb) {
          final cleanPath = Uri.base.path.endsWith('/')
              ? Uri.base.path
              : '${Uri.base.path}/';
          effectiveBase = '${Uri.base.origin}$cleanPath';
        }
      }
      if (effectiveBase.isEmpty) {
        effectiveBase = publicWebAppBaseUrl;
      }
    }
    if (!effectiveBase.endsWith('/')) {
      effectiveBase = '$effectiveBase/';
    }

    // Use `?readonly=` for standard sizes (100% auto-linkified by SMS & email apps)
    // and `#readonly=` for very large payloads so CDNs never return HTTP 414.
    if (token.length <= 5500) {
      return '$effectiveBase?readonly=$token';
    }
    return '$effectiveBase#readonly=$token';
  }

  /// Extracts a `readonly` token from either `?readonly=...` or `#readonly=...` on [uri].
  static String? extractReadOnlyTokenFromUri(Uri uri) {
    final qp = uri.queryParameters['readonly']?.trim() ?? '';
    if (qp.isNotEmpty) return qp;

    final frag = uri.fragment.trim();
    if (frag.isEmpty) return null;

    final match = RegExp(r'(?:^|[?&#/])readonly=([A-Za-z0-9_\-]+)')
        .firstMatch(frag);
    if (match != null) {
      return match.group(1);
    }
    return null;
  }

  /// Resolves any active read-only payload when the app opens via a shared link.
  static ReadOnlySharedListPayload? resolveInitialPayload() {
    if (testInitialReadOnlyUrlOrToken != null &&
        testInitialReadOnlyUrlOrToken!.trim().isNotEmpty) {
      return decodeTokenToPayload(testInitialReadOnlyUrlOrToken!);
    }
    try {
      final token = extractReadOnlyTokenFromUri(Uri.base);
      if (token == null || token.isEmpty) return null;
      return decodeTokenToPayload(token);
    } catch (_) {
      return null;
    }
  }
}
