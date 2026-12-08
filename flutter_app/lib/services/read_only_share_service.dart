import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/models.dart';

class _CompactPoolBuilder {
  final Map<String, int> _counts = <String, int>{};
  List<String> _pool = const <String>[];
  final Map<String, int> _indexByStr = <String, int>{};

  void countStr(String? raw) {
    if (raw == null) return;
    final s = raw.trim();
    if (s.length < 3) return;
    _counts[s] = (_counts[s] ?? 0) + 1;
  }

  void countStrList(List<String> list) {
    for (final s in list) {
      countStr(s);
    }
  }

  List<String> finalizePool() {
    final repeated = _counts.entries
        .where((e) => e.value >= 2)
        .toList()
      ..sort((a, b) {
        final savingsA = (a.value - 1) * (a.key.length + 2);
        final savingsB = (b.value - 1) * (b.key.length + 2);
        final cmp = savingsB.compareTo(savingsA);
        return cmp != 0 ? cmp : a.key.compareTo(b.key);
      });
    _pool = repeated.map((e) => e.key).toList(growable: false);
    _indexByStr.clear();
    for (var i = 0; i < _pool.length; i++) {
      _indexByStr[_pool[i]] = i;
    }
    return _pool;
  }

  Object? encodeStr(String? raw) {
    if (raw == null) return null;
    final s = raw.trim();
    if (s.isEmpty) return null;
    final idx = _indexByStr[s];
    return idx ?? s;
  }

  List<Object?>? encodeStrList(List<String> list) {
    final cleaned =
        list.map((e) => e.trim()).where((s) => s.isNotEmpty).toList();
    if (cleaned.isEmpty) return null;
    return cleaned.map(encodeStr).toList(growable: false);
  }
}

String _decodePooledStr(
  Object? raw,
  List<String> pool, [
  String fallback = '',
]) {
  if (raw == null) return fallback;
  if (raw is int) {
    return (raw >= 0 && raw < pool.length) ? pool[raw] : fallback;
  }
  final s = raw.toString().trim();
  return s.isEmpty ? fallback : s;
}

List<String> _decodePooledStrList(Object? raw, List<String> pool) {
  if (raw is! List) return const <String>[];
  return raw
      .map((e) => _decodePooledStr(e, pool))
      .where((s) => s.isNotEmpty)
      .toList(growable: false);
}

List<Object?> _trimTrailingNulls(List<Object?> items) {
  var end = items.length;
  while (end > 0 && items[end - 1] == null) {
    end--;
  }
  return end == items.length ? items : items.sublist(0, end);
}

Object? _encodeCompactTimestamp(String? rawIso) {
  if (rawIso == null) return null;
  final s = rawIso.trim();
  if (s.isEmpty) return null;
  final dt = DateTime.tryParse(s);
  if (dt != null) {
    return dt.toUtc().millisecondsSinceEpoch ~/ 1000;
  }
  return s;
}

String _decodeCompactTimestamp(Object? raw) {
  if (raw == null) return '';
  if (raw is num) {
    return DateTime.fromMillisecondsSinceEpoch(
      raw.toInt() * 1000,
      isUtc: true,
    ).toIso8601String().replaceFirst('.000Z', 'Z');
  }
  return raw.toString().trim();
}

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
  final String foundAt;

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
    this.foundAt = '',
  });

  static const String _prestonOrigin = 'https://www.prestonmotor.com';

  factory ReadOnlySharedVehicle.fromVehicleMatch(
    VehicleMatch m, {
    bool includePhotoAndHighlights = false,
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
      // Omit bulky Preston CDN photo URLs from the share URL because ReadOnlySharedListScreen
      // hydrates live photos & highlights automatically from the Preston inventory feed by VIN.
      photoUrl: (includePhotoAndHighlights || m.isThirdPartyCandidate)
          ? m.photoUrl.trim()
          : '',
      listingUrl: m.listingUrl.trim(),
      isSelectedCandidate: m.isSelectedCandidate,
      isThirdPartyCandidate: m.isThirdPartyCandidate,
      sourceWebsite: m.sourceWebsite.trim(),
      matchScore: m.matchScore,
      highlights: includePhotoAndHighlights
          ? m.allHighlights.take(3).toList()
          : const [],
      foundAt: m.foundAt.trim(),
    );
  }

  ReadOnlySharedVehicle enrichFromCatalogMap(Map<String, dynamic> cat) {
    final catPhoto = (cat['photoUrl']?.toString() ?? '').trim();
    final catIntColor = (cat['interiorColor']?.toString() ?? '').trim();
    final catExtColor = (cat['exteriorColor']?.toString() ?? '').trim();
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
      year: year ?? (cat['year'] as num?)?.toInt(),
      make: make.isNotEmpty ? make : (cat['make']?.toString() ?? '').trim(),
      model: model.isNotEmpty ? model : (cat['model']?.toString() ?? '').trim(),
      trim: trim.isNotEmpty ? trim : (cat['trim']?.toString() ?? '').trim(),
      condition: condition.isNotEmpty
          ? condition
          : (cat['condition']?.toString() ?? '').trim(),
      price: price ?? (cat['price'] as num?)?.toDouble(),
      msrp: msrp ?? (cat['msrp'] as num?)?.toDouble(),
      location: location.isNotEmpty
          ? location
          : (cat['location']?.toString() ?? '').trim(),
      mileage: mileage > 0
          ? mileage
          : ((cat['mileage'] as num?)?.toInt() ?? 0),
      drivetrain: drivetrain.isNotEmpty
          ? drivetrain
          : (cat['drivetrain']?.toString() ?? '').trim(),
      transmission: transmission.isNotEmpty
          ? transmission
          : (cat['transmission']?.toString() ?? '').trim(),
      exteriorColor: exteriorColor.isNotEmpty ? exteriorColor : catExtColor,
      interiorColor: interiorColor.isNotEmpty ? interiorColor : catIntColor,
      doors: doors.isNotEmpty ? doors : (cat['doors']?.toString() ?? '').trim(),
      bedLength: bedLength.isNotEmpty
          ? bedLength
          : (cat['bedLength']?.toString() ?? '').trim(),
      photoUrl: photoUrl.isNotEmpty ? photoUrl : catPhoto,
      listingUrl: listingUrl.isNotEmpty
          ? listingUrl
          : (cat['listingUrl']?.toString() ?? '').trim(),
      isSelectedCandidate: isSelectedCandidate,
      isThirdPartyCandidate: isThirdPartyCandidate,
      sourceWebsite: sourceWebsite,
      matchScore: matchScore,
      highlights: highlights.isNotEmpty ? highlights : catHighlights,
      foundAt: foundAt,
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

  static String _synthesizeStandardTitle({
    required int? year,
    required String make,
    required String model,
    required String trim,
  }) {
    return [
      if (year != null) '$year',
      if (make.trim().isNotEmpty) make.trim(),
      if (model.trim().isNotEmpty) model.trim(),
      if (trim.trim().isNotEmpty) trim.trim(),
    ].join(' ').trim();
  }

  String _compactListingUrlForWire() {
    var u = listingUrl.trim();
    if (u.isEmpty) return '';
    if (u.startsWith(_prestonOrigin)) {
      u = u.substring(_prestonOrigin.length);
    }
    if (vin.isNotEmpty && !u.contains('~') && u.contains(vin)) {
      u = u.replaceAll(vin, '~');
    }
    return u;
  }

  static String _expandListingUrlFromWire(String wireUrl, String vin) {
    var u = wireUrl.trim();
    if (u.isEmpty) return '';
    if (vin.isNotEmpty && u.contains('~')) {
      u = u.replaceAll('~', vin);
    }
    if (u.startsWith('/')) {
      u = '$_prestonOrigin$u';
    }
    return u;
  }

  void _registerStrings(_CompactPoolBuilder pool) {
    final synth = _synthesizeStandardTitle(
      year: year,
      make: make,
      model: model,
      trim: trim,
    );
    final customTitle = title.trim() == synth ? '' : title.trim();
    pool
      ..countStr(vin)
      ..countStr(stockNumber)
      ..countStr(make)
      ..countStr(model)
      ..countStr(trim)
      ..countStr(customTitle)
      ..countStr(condition)
      ..countStr(location)
      ..countStr(drivetrain)
      ..countStr(transmission)
      ..countStr(exteriorColor)
      ..countStr(_compactListingUrlForWire())
      ..countStr(interiorColor)
      ..countStr(doors)
      ..countStr(bedLength)
      ..countStr(photoUrl);
    if (isThirdPartyCandidate && sourceWebsite.isNotEmpty) {
      pool.countStr(sourceWebsite);
    }
    pool.countStrList(highlights);
  }

  List<Object?> _toTuple(_CompactPoolBuilder pool) {
    final synth = _synthesizeStandardTitle(
      year: year,
      make: make,
      model: model,
      trim: trim,
    );
    final customTitle = title.trim() == synth ? '' : title.trim();
    return _trimTrailingNulls(<Object?>[
      pool.encodeStr(vin),
      pool.encodeStr(stockNumber),
      year,
      pool.encodeStr(make),
      pool.encodeStr(model),
      pool.encodeStr(trim),
      pool.encodeStr(customTitle),
      pool.encodeStr(condition),
      price?.round(),
      pool.encodeStr(location),
      mileage > 0 ? mileage : null,
      pool.encodeStr(drivetrain),
      pool.encodeStr(transmission),
      pool.encodeStr(exteriorColor),
      pool.encodeStr(_compactListingUrlForWire()),
      isSelectedCandidate ? 1 : null,
      msrp?.round(),
      matchScore != 85 ? matchScore : null,
      pool.encodeStr(interiorColor),
      pool.encodeStr(doors),
      pool.encodeStr(bedLength),
      pool.encodeStr(photoUrl),
      isThirdPartyCandidate ? 1 : null,
      (isThirdPartyCandidate && sourceWebsite.isNotEmpty)
          ? pool.encodeStr(sourceWebsite)
          : null,
      pool.encodeStrList(highlights),
      _encodeCompactTimestamp(foundAt),
    ]);
  }

  factory ReadOnlySharedVehicle._fromTuple(
    List<dynamic> t,
    List<String> pool,
  ) {
    Object? at(int i) => i < t.length ? t[i] : null;
    final vin = _decodePooledStr(at(0), pool);
    final year = (at(2) as num?)?.toInt();
    final make = _decodePooledStr(at(3), pool);
    final model = _decodePooledStr(at(4), pool);
    final trim = _decodePooledStr(at(5), pool);
    final customTitle = _decodePooledStr(at(6), pool);
    final resolvedTitle = customTitle.isNotEmpty
        ? customTitle
        : _synthesizeStandardTitle(
            year: year,
            make: make,
            model: model,
            trim: trim,
          );
    final wireUrl = _decodePooledStr(at(14), pool);

    return ReadOnlySharedVehicle(
      vin: vin,
      stockNumber: _decodePooledStr(at(1), pool),
      title: resolvedTitle,
      year: year,
      make: make,
      model: model,
      trim: trim,
      condition: _decodePooledStr(at(7), pool),
      price: (at(8) as num?)?.toDouble(),
      location: _decodePooledStr(at(9), pool, 'Preston Automotive Group'),
      mileage: (at(10) as num?)?.toInt() ?? 0,
      drivetrain: _decodePooledStr(at(11), pool),
      transmission: _decodePooledStr(at(12), pool),
      exteriorColor: _decodePooledStr(at(13), pool),
      listingUrl: _expandListingUrlFromWire(wireUrl, vin),
      isSelectedCandidate: at(15) == 1 || at(15) == true,
      msrp: (at(16) as num?)?.toDouble(),
      matchScore: (at(17) as num?)?.toInt() ?? 85,
      interiorColor: _decodePooledStr(at(18), pool),
      doors: _decodePooledStr(at(19), pool),
      bedLength: _decodePooledStr(at(20), pool),
      photoUrl: _decodePooledStr(at(21), pool),
      isThirdPartyCandidate: at(22) == 1 || at(22) == true,
      sourceWebsite: _decodePooledStr(at(23), pool),
      highlights: _decodePooledStrList(at(24), pool),
      foundAt: _decodeCompactTimestamp(at(25)),
    );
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
      if (foundAt.isNotEmpty) 'fa': foundAt,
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
      foundAt: (m['fa']?.toString() ?? '').trim(),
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

  void _registerStrings(_CompactPoolBuilder pool) {
    pool.countStr(text);
  }

  List<Object?> _toTuple(_CompactPoolBuilder pool) =>
      _trimTrailingNulls(<Object?>[
        pool.encodeStr(text),
        _encodeCompactTimestamp(createdAt),
      ]);

  factory ReadOnlySharedNote._fromTuple(
    List<dynamic> t,
    List<String> pool,
  ) {
    return ReadOnlySharedNote(
      text: _decodePooledStr(t.isNotEmpty ? t[0] : null, pool),
      createdAt: _decodeCompactTimestamp(t.length > 1 ? t[1] : null),
    );
  }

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

  void _registerStrings(_CompactPoolBuilder pool) {
    pool.countStr(label);
    if (condition != 'Any' && condition.isNotEmpty) pool.countStr(condition);
    if (vehicleType != 'Any' && vehicleType.isNotEmpty) {
      pool.countStr(vehicleType);
    }
    if (drivetrain != 'Any' && drivetrain.isNotEmpty) pool.countStr(drivetrain);
    if (transmission != 'Any' && transmission.isNotEmpty) {
      pool.countStr(transmission);
    }
    pool
      ..countStr(exteriorColor)
      ..countStr(doors)
      ..countStr(bedLength)
      ..countStrList(features)
      ..countStr(notes);
  }

  List<Object?> _toTuple(_CompactPoolBuilder pool) =>
      _trimTrailingNulls(<Object?>[
        pool.encodeStr(label),
        (condition != 'Any' && condition.isNotEmpty)
            ? pool.encodeStr(condition)
            : null,
        (drivetrain != 'Any' && drivetrain.isNotEmpty)
            ? pool.encodeStr(drivetrain)
            : null,
        (transmission != 'Any' && transmission.isNotEmpty)
            ? pool.encodeStr(transmission)
            : null,
        minPrice?.round(),
        maxPrice?.round(),
        maxMileage,
        pool.encodeStr(exteriorColor),
        pool.encodeStr(doors),
        pool.encodeStr(bedLength),
        pool.encodeStrList(features),
        pool.encodeStr(notes),
        (vehicleType != 'Any' && vehicleType.isNotEmpty)
            ? pool.encodeStr(vehicleType)
            : null,
      ]);

  factory ReadOnlySharedTarget._fromTuple(
    List<dynamic> t,
    List<String> pool,
  ) {
    Object? at(int i) => i < t.length ? t[i] : null;
    return ReadOnlySharedTarget(
      label: _decodePooledStr(at(0), pool, 'Any Vehicle'),
      condition: _decodePooledStr(at(1), pool, 'Any'),
      drivetrain: _decodePooledStr(at(2), pool, 'Any'),
      transmission: _decodePooledStr(at(3), pool, 'Any'),
      minPrice: (at(4) as num?)?.toDouble(),
      maxPrice: (at(5) as num?)?.toDouble(),
      maxMileage: (at(6) as num?)?.toInt(),
      exteriorColor: _decodePooledStr(at(7), pool),
      doors: _decodePooledStr(at(8), pool),
      bedLength: _decodePooledStr(at(9), pool),
      features: _decodePooledStrList(at(10), pool),
      notes: _decodePooledStr(at(11), pool),
      vehicleType: _decodePooledStr(at(12), pool, 'Any'),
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

  void _registerStrings(_CompactPoolBuilder pool) {
    pool
      ..countStr(name)
      ..countStr(phone)
      ..countStr(email);
    for (final t in targets) {
      t._registerStrings(pool);
    }
    for (final n in notes) {
      n._registerStrings(pool);
    }
    for (final v in vehicles) {
      v._registerStrings(pool);
    }
  }

  List<Object?> _toTuple(_CompactPoolBuilder pool) {
    final derivedSelected =
        vehicles.where((v) => v.isSelectedCandidate).length;
    return _trimTrailingNulls(<Object?>[
      pool.encodeStr(name),
      targets.map((t) => t._toTuple(pool)).toList(growable: false),
      vehicles.isEmpty
          ? null
          : vehicles.map((v) => v._toTuple(pool)).toList(growable: false),
      totalMatchCount != vehicles.length ? totalMatchCount : null,
      selectedCandidateCount != derivedSelected ? selectedCandidateCount : null,
      pool.encodeStr(phone),
      pool.encodeStr(email),
      notes.isEmpty
          ? null
          : notes.map((n) => n._toTuple(pool)).toList(growable: false),
      _encodeCompactTimestamp(lastSearchedAt),
    ]);
  }

  factory ReadOnlySharedGuest._fromTuple(
    List<dynamic> t,
    List<String> pool,
    int index,
  ) {
    Object? at(int i) => i < t.length ? t[i] : null;
    final rawTargets = at(1) as List<dynamic>? ?? const [];
    final rawVehicles = at(2) as List<dynamic>? ?? const [];
    final rawNotes = at(7) as List<dynamic>? ?? const [];

    final vehicles = rawVehicles
        .whereType<List>()
        .map((e) => ReadOnlySharedVehicle._fromTuple(e, pool))
        .toList(growable: false);
    final ls = _decodeCompactTimestamp(at(8));

    return ReadOnlySharedGuest(
      id: 'g$index',
      name: _decodePooledStr(at(0), pool, 'Guest'),
      targets: rawTargets
          .whereType<List>()
          .map((e) => ReadOnlySharedTarget._fromTuple(e, pool))
          .toList(growable: false),
      vehicles: vehicles,
      totalMatchCount: (at(3) as num?)?.toInt() ?? vehicles.length,
      selectedCandidateCount: (at(4) as num?)?.toInt() ??
          vehicles.where((v) => v.isSelectedCandidate).length,
      phone: _decodePooledStr(at(5), pool),
      email: _decodePooledStr(at(6), pool),
      notes: rawNotes
          .whereType<List>()
          .map((e) => ReadOnlySharedNote._fromTuple(e, pool))
          .toList(growable: false),
      lastSearchedAt: ls.isEmpty ? null : ls,
    );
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
    this.version = 2,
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

  static String _defaultTitleFor({
    required String mode,
    required bool markedOnly,
    required List<ReadOnlySharedGuest> guests,
  }) {
    if (mode == 'single_guest' && guests.isNotEmpty) {
      final listKind = markedOnly ? 'Marked Vehicles' : 'Vehicle Matches';
      return '${guests.first.name} • $listKind';
    }
    return 'Preston Motor • Monitored Guests List (${guests.length})';
  }

  List<Object?> toCompactV2Array() {
    final poolBuilder = _CompactPoolBuilder();
    for (final g in guests) {
      g._registerStrings(poolBuilder);
    }
    final defaultTitle = _defaultTitleFor(
      mode: mode,
      markedOnly: markedOnly,
      guests: guests,
    );
    final customTitle = title.trim() == defaultTitle ? '' : title.trim();
    poolBuilder.countStr(customTitle);

    final pool = poolBuilder.finalizePool();
    final flags = (mode == 'single_guest' ? 1 : 0) |
        (includeContactInfo ? 2 : 0) |
        (includeNotes ? 4 : 0) |
        (markedOnly ? 8 : 0);

    return _trimTrailingNulls(<Object?>[
      2,
      flags,
      _encodeCompactTimestamp(sharedAt),
      pool.isEmpty ? null : pool,
      guests.map((g) => g._toTuple(poolBuilder)).toList(growable: false),
      poolBuilder.encodeStr(customTitle),
    ]);
  }

  factory ReadOnlySharedListPayload.fromCompactV2Array(List<dynamic> arr) {
    Object? at(int i) => i < arr.length ? arr[i] : null;
    final flags = (at(1) as num?)?.toInt() ?? 0;
    final mode = (flags & 1) != 0 ? 'single_guest' : 'guest_list';
    final includeContactInfo = (flags & 2) != 0;
    final includeNotes = (flags & 4) != 0;
    final markedOnly = (flags & 8) != 0;
    final sharedAt = _decodeCompactTimestamp(at(2));
    final pool = (at(3) as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList(growable: false);

    final rawGuests = at(4) as List<dynamic>? ?? const [];
    final guests = <ReadOnlySharedGuest>[];
    var idx = 0;
    for (final item in rawGuests) {
      if (item is List) {
        guests.add(ReadOnlySharedGuest._fromTuple(item, pool, idx));
        idx++;
      }
    }

    final customTitle = _decodePooledStr(at(5), pool);
    final resolvedTitle = customTitle.isNotEmpty
        ? customTitle
        : _defaultTitleFor(
            mode: mode,
            markedOnly: markedOnly,
            guests: guests,
          );

    return ReadOnlySharedListPayload(
      version: 2,
      mode: mode,
      title: resolvedTitle,
      sharedAt: sharedAt,
      includeContactInfo: includeContactInfo,
      includeNotes: includeNotes,
      markedOnly: markedOnly,
      guests: guests,
    );
  }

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
  static const String _legacyV1Prefix = 'z1_';
  static const String _compactV2Prefix = 'z2';

  static final Map<String, String> _shortUrlCache = <String, String>{};

  @visibleForTesting
  static String? testInitialReadOnlyUrlOrToken;

  @visibleForTesting
  static Future<String?> Function(String longUrl)? mockUrlShortenerForTest;

  static void resetForTest() {
    testInitialReadOnlyUrlOrToken = null;
    mockUrlShortenerForTest = null;
    _shortUrlCache.clear();
  }

  /// Returns an already-shortened URL for [longUrl] if cached in memory.
  static String? getCachedShortUrl(String longUrl) {
    return _shortUrlCache[longUrl.trim()];
  }

  /// Shortens a full read-only share URL into an ultra-short link (~20 chars, e.g. `https://is.gd/xxxxxx`)
  /// using CORS-enabled public URL shorteners (`is.gd` -> `v.gd` -> `tinyurl.com`),
  /// gracefully falling back to the compact `?r=z2...` self-contained URL when offline.
  static Future<String> shortenPublicReadOnlyUrl(String longUrl) async {
    final cleanLong = longUrl.trim();
    if (cleanLong.isEmpty) return cleanLong;

    final cached = _shortUrlCache[cleanLong];
    if (cached != null && cached.isNotEmpty) return cached;

    if (mockUrlShortenerForTest != null) {
      try {
        final mocked = await mockUrlShortenerForTest!(cleanLong);
        if (mocked != null &&
            mocked.trim().startsWith('http') &&
            mocked.trim().length < cleanLong.length) {
          final short = mocked.trim();
          _shortUrlCache[cleanLong] = short;
          return short;
        }
      } catch (_) {}
      return cleanLong;
    }

    // Public shorteners accept URLs up to ~5,000 characters.
    if (cleanLong.length > 4900) {
      return cleanLong;
    }

    final encoded = Uri.encodeQueryComponent(cleanLong);

    // 1. is.gd / v.gd JSON APIs (support CORS Access-Control-Allow-Origin: * on Web & Native, ~19-20 chars)
    for (final endpoint in <String>[
      'https://is.gd/create.php?format=json&url=$encoded',
      'https://v.gd/create.php?format=json&url=$encoded',
    ]) {
      try {
        final res = await http
            .get(Uri.parse(endpoint))
            .timeout(const Duration(milliseconds: 2800));
        if (res.statusCode == 200) {
          final decoded = jsonDecode(res.body);
          if (decoded is Map) {
            final short = (decoded['shorturl']?.toString() ?? '').trim();
            if (short.startsWith('https://') &&
                short.length < cleanLong.length) {
              _shortUrlCache[cleanLong] = short;
              return short;
            }
          }
        }
      } catch (_) {}
    }

    // 2. TinyURL plain-text fallback on native Android / Chromebook / Desktop
    if (!kIsWeb) {
      try {
        final res = await http
            .get(
              Uri.parse('https://tinyurl.com/api-create.php?url=$encoded'),
            )
            .timeout(const Duration(milliseconds: 2800));
        if (res.statusCode == 200) {
          final short = res.body.trim();
          if (short.startsWith('https://') &&
              !short.contains(' ') &&
              short.length < cleanLong.length) {
            _shortUrlCache[cleanLong] = short;
            return short;
          }
        }
      } catch (_) {}
    }

    return cleanLong;
  }

  /// Builds a read-only payload for the Monitored Guests list (and their matched vehicles).
  static ReadOnlySharedListPayload buildGuestListPayload({
    required List<({GuestProfile guest, List<VehicleMatch> matches})> items,
    required bool includeContactInfo,
    required bool includeNotes,
    String? customTitle,
  }) {
    final nowIso = DateTime.now().toUtc().toIso8601String();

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
              includePhotoAndHighlights: false,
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

    final capped = sourceMatches
        .take(60)
        .map(
          (m) => ReadOnlySharedVehicle.fromVehicleMatch(
            m,
            includePhotoAndHighlights: false,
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

  /// Legacy v1 Zlib+JSON-Map encoder preserved for benchmark comparison & backwards-compatibility tests.
  @visibleForTesting
  static String encodePayloadToLegacyV1Token(ReadOnlySharedListPayload payload) {
    final jsonStr = jsonEncode(payload.toCompactMap());
    final utf8Bytes = utf8.encode(jsonStr);
    final compressed = const ZLibEncoder().encode(utf8Bytes);
    final b64 = base64UrlEncode(compressed).replaceAll('=', '');
    return '$_legacyV1Prefix$b64';
  }

  /// Compresses and Base64URL-encodes [payload] into an ultra-compact `z2...` token
  /// using positional tuples, repeated-string pooling, and level-9 raw RFC 1951 Deflate.
  static String encodePayloadToToken(ReadOnlySharedListPayload payload) {
    final jsonStr = jsonEncode(payload.toCompactV2Array());
    final utf8Bytes = utf8.encode(jsonStr);
    final compressed =
        Deflate(utf8Bytes, level: Deflate.BEST_COMPRESSION).getBytes();
    final b64 = base64UrlEncode(compressed).replaceAll('=', '');
    return '$_compactV2Prefix$b64';
  }

  /// Decodes either a compact `z2...` token or a legacy `z1_...` token (or full URL containing
  /// `?r=`, `#r=`, `?readonly=`, or `#readonly=`) back into a [ReadOnlySharedListPayload].
  static ReadOnlySharedListPayload? decodeTokenToPayload(String rawInput) {
    var trimmed = rawInput.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.contains('readonly=') ||
        trimmed.contains('?r=') ||
        trimmed.contains('&r=') ||
        trimmed.contains('#r=')) {
      final parsedUri = Uri.tryParse(trimmed);
      if (parsedUri != null) {
        final extracted = extractReadOnlyTokenFromUri(parsedUri);
        if (extracted != null && extracted.isNotEmpty) {
          trimmed = extracted;
        }
      }
    }

    if (trimmed.startsWith(_compactV2Prefix) &&
        !trimmed.startsWith(_legacyV1Prefix)) {
      final rawB64 = trimmed.substring(_compactV2Prefix.length).trim();
      if (rawB64.isEmpty) return null;
      try {
        final paddedLen = ((rawB64.length + 3) ~/ 4) * 4;
        final padded = rawB64.padRight(paddedLen, '=');
        final compressed = base64Url.decode(padded);
        final decompressed = Inflate(compressed).getBytes();
        final jsonStr = utf8.decode(decompressed);
        final decoded = jsonDecode(jsonStr);
        if (decoded is List) {
          return ReadOnlySharedListPayload.fromCompactV2Array(decoded);
        }
      } catch (_) {
        return null;
      }
    }

    if (!trimmed.startsWith(_legacyV1Prefix)) return null;
    final rawB64 = trimmed.substring(_legacyV1Prefix.length).trim();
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

    // Use compact `?r=` for standard sizes (100% auto-linkified by SMS & email apps
    // and eligible for 20-char shortener services) and `#r=` for oversized payloads.
    if (token.length <= 4800) {
      return '$effectiveBase?r=$token';
    }
    return '$effectiveBase#r=$token';
  }

  /// Extracts a read-only token from `?r=`, `#r=`, `?readonly=`, or `#readonly=` on [uri].
  static String? extractReadOnlyTokenFromUri(Uri uri) {
    final shortQp = uri.queryParameters['r']?.trim() ?? '';
    if (shortQp.isNotEmpty) return shortQp;

    final qp = uri.queryParameters['readonly']?.trim() ?? '';
    if (qp.isNotEmpty) return qp;

    final frag = uri.fragment.trim();
    if (frag.isEmpty) return null;

    final match =
        RegExp(r'(?:^|[?&#/])(?:r|readonly)=([A-Za-z0-9_\-]+)').firstMatch(frag);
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
