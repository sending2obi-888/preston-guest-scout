import '../services/natural_language_parser.dart';

class VehicleSearchTarget {
  final String id;
  final String condition;
  final String vehicleType;
  final int? minYear;
  final int? maxYear;
  final String make;
  final String model;
  final String trim;
  final String doors;
  final String bedLength;
  final String cabStyle;
  final String engineSpec;
  final double? minPrice;
  final double? maxPrice;
  final int? maxMileage;
  final String drivetrain;
  final String transmission;
  final String exteriorColor;
  final List<String> features;
  final String notes;
  final String specificVinOrStock;
  final String createdAt;
  final String? criteriaUpdatedAt;
  final String? lastSearchedAt;

  const VehicleSearchTarget({
    required this.id,
    this.condition = 'Any',
    this.vehicleType = 'Any',
    this.minYear,
    this.maxYear,
    this.make = '',
    this.model = '',
    this.trim = '',
    this.doors = '',
    this.bedLength = '',
    this.cabStyle = '',
    this.engineSpec = '',
    this.minPrice,
    this.maxPrice,
    this.maxMileage,
    this.drivetrain = 'Any',
    this.transmission = 'Any',
    this.exteriorColor = '',
    this.features = const [],
    this.notes = '',
    this.specificVinOrStock = '',
    this.createdAt = '',
    this.criteriaUpdatedAt,
    this.lastSearchedAt,
  });

  factory VehicleSearchTarget.fromJson(Map<String, dynamic> json) {
    final norm = NaturalLanguageVehicleParser.parseCriteriaMap(json);
    final rawCriteriaUpd = json['criteriaUpdatedAt']?.toString().trim() ?? '';
    final rawLastSearched = json['lastSearchedAt']?.toString().trim() ?? '';
    final cleanSpecific = InventoryQueryHelper.cleanOptionalVinOrStock(
      json['specificVinOrStock']?.toString() ?? '',
    );
    return VehicleSearchTarget(
      id: json['id']?.toString() ?? '',
      condition: norm['condition']?.toString() ?? 'Any',
      vehicleType: norm['vehicleType']?.toString() ?? 'Any',
      minYear: (norm['minYear'] as num?)?.toInt(),
      maxYear: (norm['maxYear'] as num?)?.toInt(),
      make: norm['make']?.toString() ?? '',
      model: norm['model']?.toString() ?? '',
      trim: norm['trim']?.toString() ?? '',
      doors: norm['doors']?.toString() ?? '',
      bedLength: norm['bedLength']?.toString() ?? '',
      cabStyle: norm['cabStyle']?.toString() ?? '',
      engineSpec: norm['engineSpec']?.toString() ?? '',
      minPrice: (norm['minPrice'] as num?)?.toDouble(),
      maxPrice: (norm['maxPrice'] as num?)?.toDouble(),
      maxMileage: (norm['maxMileage'] as num?)?.toInt(),
      drivetrain: norm['drivetrain']?.toString() ?? 'Any',
      transmission: norm['transmission']?.toString() ?? 'Any',
      exteriorColor: norm['exteriorColor']?.toString() ?? '',
      features: (norm['features'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      notes: norm['notes']?.toString() ?? '',
      specificVinOrStock: cleanSpecific,
      createdAt: json['createdAt']?.toString() ?? '',
      criteriaUpdatedAt: rawCriteriaUpd.isEmpty ? null : rawCriteriaUpd,
      lastSearchedAt: rawLastSearched.isEmpty ? null : rawLastSearched,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'condition': condition,
        'vehicleType': vehicleType,
        'minYear': minYear,
        'maxYear': maxYear,
        'make': make,
        'model': model,
        'trim': trim,
        'doors': doors,
        'bedLength': bedLength,
        'cabStyle': cabStyle,
        'engineSpec': engineSpec,
        'minPrice': minPrice,
        'maxPrice': maxPrice,
        'maxMileage': maxMileage,
        'drivetrain': drivetrain,
        'transmission': transmission,
        'exteriorColor': exteriorColor,
        'features': features,
        'notes': notes,
        if (specificVinOrStock.trim().isNotEmpty)
          'specificVinOrStock': specificVinOrStock.trim(),
        'createdAt': createdAt,
        if (criteriaUpdatedAt != null) 'criteriaUpdatedAt': criteriaUpdatedAt,
        if (lastSearchedAt != null) 'lastSearchedAt': lastSearchedAt,
      };

  String get label {
    final specificLabel = specificVinOrStock.trim().isNotEmpty
        ? InventoryQueryHelper.formatSpecificVinOrStockLabel(specificVinOrStock)
        : '';

    final parts = <String>[];
    if (condition != 'Any' && condition.isNotEmpty) parts.add(condition);
    if (minYear != null && maxYear != null) {
      parts.add(minYear == maxYear ? '$minYear' : '$minYear–$maxYear');
    } else if (minYear != null) {
      parts.add('$minYear+');
    } else if (maxYear != null) {
      parts.add('Up to $maxYear');
    }
    if (make.isNotEmpty) parts.add(make);
    if (model.isNotEmpty) parts.add(model);
    if (model.isEmpty && vehicleType != 'Any' && vehicleType.isNotEmpty) {
      parts.add(vehicleType);
    }
    if (trim.isNotEmpty) parts.add(trim);

    final qualifiers = <String>[];
    if (model.isNotEmpty && vehicleType != 'Any' && vehicleType.isNotEmpty) {
      qualifiers.add(vehicleType);
    }
    if (doors.isNotEmpty) {
      qualifiers.add(NaturalLanguageVehicleParser.formatDoorsLabel(doors));
    }
    if (cabStyle.isNotEmpty) qualifiers.add(cabStyle);
    if (bedLength.isNotEmpty) {
      qualifiers.add(NaturalLanguageVehicleParser.formatBedLengthLabel(bedLength));
    }
    if (transmission != 'Any' && transmission.isNotEmpty) {
      qualifiers.add(transmission);
    }
    if (specificLabel.isNotEmpty && (parts.isNotEmpty || qualifiers.isNotEmpty)) {
      qualifiers.add(specificLabel);
    }

    if (parts.isEmpty && qualifiers.isEmpty) {
      if (specificLabel.isNotEmpty) {
        return specificLabel;
      }
      if (minPrice != null && maxPrice != null) {
        return 'Vehicles \$${minPrice!.toStringAsFixed(0)}–\$${maxPrice!.toStringAsFixed(0)}';
      }
      if (maxPrice != null) {
        return 'Vehicles under \$${maxPrice!.toStringAsFixed(0)}';
      }
      if (minPrice != null) {
        return 'Vehicles \$${minPrice!.toStringAsFixed(0)}+';
      }
      if (notes.trim().isNotEmpty) {
        final trimmed = notes.trim();
        return trimmed.length > 42 ? '${trimmed.substring(0, 42)}…' : trimmed;
      }
      return 'Custom Vehicle Requirements';
    }

    final base = parts.join(' ');
    if (qualifiers.isEmpty) return base;
    if (base.isEmpty) return qualifiers.join(' • ');
    return '$base • ${qualifiers.join(' • ')}';
  }
}

class GuestNote {
  final String id;
  final String text;
  final String createdAt;

  const GuestNote({
    required this.id,
    required this.text,
    required this.createdAt,
  });

  factory GuestNote.fromJson(Map<String, dynamic> json) {
    return GuestNote(
      id: json['id']?.toString() ?? '',
      text: json['text']?.toString() ?? '',
      createdAt: json['createdAt']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'createdAt': createdAt,
      };
}

class GuestProfile {
  final String id;
  final String name;
  final String phone;
  final String email;
  final String condition;
  final String vehicleType;
  final int? minYear;
  final int? maxYear;
  final String make;
  final String model;
  final String trim;
  final String doors;
  final String bedLength;
  final String cabStyle;
  final String engineSpec;
  final double? minPrice;
  final double? maxPrice;
  final int? maxMileage;
  final String drivetrain;
  final String transmission;
  final String exteriorColor;
  final List<String> features;
  final String notes;
  final String specificVinOrStock;
  final List<VehicleSearchTarget> vehicleTargets;
  final List<GuestNote> clientNotes;
  final bool initialSearchCompleted;
  final List<String> seenMatchVins;
  final List<String> scheduledCallVins;
  final bool active;
  final String? lastSearchedAt;
  final String? lastFullScanAt;
  final String lastSearchSummary;
  final String createdAt;
  final String? criteriaUpdatedAt;
  final int matchCount;
  final int selectedCandidateCount;
  final double? lowestMatchPrice;

  const GuestProfile({
    required this.id,
    required this.name,
    this.phone = '',
    this.email = '',
    this.condition = 'Any',
    this.vehicleType = 'Any',
    this.minYear,
    this.maxYear,
    this.make = '',
    this.model = '',
    this.trim = '',
    this.doors = '',
    this.bedLength = '',
    this.cabStyle = '',
    this.engineSpec = '',
    this.minPrice,
    this.maxPrice,
    this.maxMileage,
    this.drivetrain = 'Any',
    this.transmission = 'Any',
    this.exteriorColor = '',
    this.features = const [],
    this.notes = '',
    this.specificVinOrStock = '',
    this.vehicleTargets = const [],
    this.clientNotes = const [],
    this.initialSearchCompleted = false,
    this.seenMatchVins = const [],
    this.scheduledCallVins = const [],
    this.active = true,
    this.lastSearchedAt,
    this.lastFullScanAt,
    this.lastSearchSummary = '',
    required this.createdAt,
    this.criteriaUpdatedAt,
    this.matchCount = 0,
    this.selectedCandidateCount = 0,
    this.lowestMatchPrice,
  });

  factory GuestProfile.fromJson(Map<String, dynamic> json) {
    final guestId = json['id']?.toString() ?? '';
    final createdAtStr = json['createdAt']?.toString() ?? '';
    final rawCriteriaUpd = json['criteriaUpdatedAt']?.toString().trim() ?? '';
    final rawLastFullScan = json['lastFullScanAt']?.toString().trim() ?? '';
    final primaryFeatures = (json['features'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        const <String>[];

    final rawTargets = json['vehicleTargets'];
    final parsedTargets = <VehicleSearchTarget>[];
    if (rawTargets is List) {
      for (var i = 0; i < rawTargets.length; i++) {
        final item = rawTargets[i];
        if (item is Map) {
          final map = Map<String, dynamic>.from(item);
          if ((map['id']?.toString() ?? '').isEmpty) {
            map['id'] = '$guestId-vt-${i + 1}';
          }
          if ((map['createdAt']?.toString() ?? '').isEmpty) {
            map['createdAt'] = createdAtStr;
          }
          parsedTargets.add(VehicleSearchTarget.fromJson(map));
        }
      }
    }

    if (parsedTargets.isEmpty) {
      parsedTargets.add(
        VehicleSearchTarget.fromJson(<String, dynamic>{
          'id': guestId.isNotEmpty ? '$guestId-primary' : 'primary',
          'condition': json['condition']?.toString() ?? 'Any',
          'vehicleType': json['vehicleType']?.toString() ?? 'Any',
          'minYear': json['minYear'],
          'maxYear': json['maxYear'],
          'make': json['make']?.toString() ?? '',
          'model': json['model']?.toString() ?? '',
          'trim': json['trim']?.toString() ?? '',
          'doors': json['doors']?.toString() ?? '',
          'bedLength': json['bedLength']?.toString() ?? '',
          'cabStyle': json['cabStyle']?.toString() ?? '',
          'engineSpec': json['engineSpec']?.toString() ?? '',
          'minPrice': json['minPrice'],
          'maxPrice': json['maxPrice'],
          'maxMileage': json['maxMileage'],
          'drivetrain': json['drivetrain']?.toString() ?? 'Any',
          'transmission': json['transmission']?.toString() ?? 'Any',
          'exteriorColor': json['exteriorColor']?.toString() ?? '',
          'features': primaryFeatures,
          'notes': json['notes']?.toString() ?? '',
          'specificVinOrStock': json['specificVinOrStock']?.toString() ?? '',
          'createdAt': createdAtStr,
          if (rawCriteriaUpd.isNotEmpty) 'criteriaUpdatedAt': rawCriteriaUpd,
          if (rawLastFullScan.isNotEmpty) 'lastSearchedAt': rawLastFullScan,
        }),
      );
    }

    final deletedNoteIds = (json['deletedNoteIds'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toSet() ??
        const <String>{};

    final rawClientNotes = json['clientNotes'];
    final parsedNotes = <GuestNote>[];
    if (rawClientNotes is List) {
      for (var i = 0; i < rawClientNotes.length; i++) {
        final item = rawClientNotes[i];
        if (item is Map) {
          final map = Map<String, dynamic>.from(item);
          final text = (map['text']?.toString() ?? '').trim();
          if (text.isEmpty) continue;
          final noteId = (map['id']?.toString() ?? '').isNotEmpty
              ? map['id'].toString()
              : '$guestId-note-${i + 1}';
          if (deletedNoteIds.contains(noteId)) continue;
          parsedNotes.add(
            GuestNote(
              id: noteId,
              text: text,
              createdAt: (map['createdAt']?.toString() ?? '').isNotEmpty
                  ? map['createdAt'].toString()
                  : createdAtStr,
            ),
          );
        }
      }
    }
    parsedNotes.sort((a, b) => b.createdAt.compareTo(a.createdAt));

    final seenVins = (json['seenMatchVins'] as List<dynamic>?)
            ?.map((e) => e.toString().trim())
            .where((s) => s.isNotEmpty)
            .toSet()
            .toList() ??
        const <String>[];

    final scheduledVins = (json['scheduledCallVins'] as List<dynamic>?)
            ?.map((e) => e.toString().trim())
            .where((s) => s.isNotEmpty)
            .toSet()
            .toList() ??
        const <String>[];

    final lastSearchedStr = json['lastSearchedAt']?.toString();
    final hasCompletedInitial = json['initialSearchCompleted'] == true ||
        (lastSearchedStr != null && lastSearchedStr.isNotEmpty);

    final first = parsedTargets.first;

    return GuestProfile(
      id: guestId,
      name: json['name']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      condition: first.condition,
      vehicleType: first.vehicleType,
      minYear: first.minYear,
      maxYear: first.maxYear,
      make: first.make,
      model: first.model,
      trim: first.trim,
      doors: first.doors,
      bedLength: first.bedLength,
      cabStyle: first.cabStyle,
      engineSpec: first.engineSpec,
      minPrice: first.minPrice,
      maxPrice: first.maxPrice,
      maxMileage: first.maxMileage,
      drivetrain: first.drivetrain,
      transmission: first.transmission,
      exteriorColor: first.exteriorColor,
      features: first.features,
      notes: first.notes,
      specificVinOrStock: first.specificVinOrStock,
      vehicleTargets: parsedTargets,
      clientNotes: parsedNotes,
      initialSearchCompleted: hasCompletedInitial,
      seenMatchVins: seenVins,
      scheduledCallVins: scheduledVins,
      active: json['active'] != false,
      lastSearchedAt: lastSearchedStr,
      lastFullScanAt: rawLastFullScan.isEmpty ? null : rawLastFullScan,
      lastSearchSummary: json['lastSearchSummary']?.toString() ?? '',
      createdAt: createdAtStr,
      criteriaUpdatedAt: rawCriteriaUpd.isEmpty ? null : rawCriteriaUpd,
      matchCount: (json['matchCount'] as num?)?.toInt() ?? 0,
      selectedCandidateCount:
          (json['selectedCandidateCount'] as num?)?.toInt() ?? 0,
      lowestMatchPrice: (json['lowestMatchPrice'] as num?)?.toDouble(),
    );
  }

  GuestNote? get latestClientNote =>
      clientNotes.isNotEmpty ? clientNotes.first : null;

  List<VehicleSearchTarget> get effectiveTargets {
    if (vehicleTargets.isNotEmpty) return vehicleTargets;
    return [
      VehicleSearchTarget.fromJson(<String, dynamic>{
        'id': id.isNotEmpty ? '$id-primary' : 'primary',
        'condition': condition,
        'vehicleType': vehicleType,
        'minYear': minYear,
        'maxYear': maxYear,
        'make': make,
        'model': model,
        'trim': trim,
        'doors': doors,
        'bedLength': bedLength,
        'cabStyle': cabStyle,
        'engineSpec': engineSpec,
        'minPrice': minPrice,
        'maxPrice': maxPrice,
        'maxMileage': maxMileage,
        'drivetrain': drivetrain,
        'transmission': transmission,
        'exteriorColor': exteriorColor,
        'features': features,
        'notes': notes,
        'specificVinOrStock': specificVinOrStock,
        'createdAt': createdAt,
        if (criteriaUpdatedAt != null) 'criteriaUpdatedAt': criteriaUpdatedAt,
        if (lastFullScanAt != null) 'lastSearchedAt': lastFullScanAt,
      }),
    ];
  }

  String get targetVehicleLabel {
    final targets = effectiveTargets;
    if (targets.length == 1) {
      return targets.first.label;
    }
    if (targets.length == 2) {
      return '${targets[0].label}  +  ${targets[1].label}';
    }
    return '${targets[0].label}  +  ${targets[1].label}  (+${targets.length - 2} more)';
  }

  String get allSearchableSpecsText {
    final buf = StringBuffer(name)
      ..write(' ')
      ..write(phone)
      ..write(' ')
      ..write(email);
    for (final t in effectiveTargets) {
      buf
        ..write(' ')
        ..write(t.condition)
        ..write(' ')
        ..write(t.vehicleType != 'Any' ? t.vehicleType : '')
        ..write(' ')
        ..write(t.make)
        ..write(' ')
        ..write(t.model)
        ..write(' ')
        ..write(t.trim)
        ..write(' ')
        ..write(t.doors.isNotEmpty ? '${t.doors} doors' : '')
        ..write(' ')
        ..write(t.bedLength)
        ..write(' ')
        ..write(t.cabStyle)
        ..write(' ')
        ..write(t.drivetrain)
        ..write(' ')
        ..write(t.transmission != 'Any' ? '${t.transmission} transmission' : '')
        ..write(' ')
        ..write(t.exteriorColor)
        ..write(' ')
        ..write(t.notes)
        ..write(' ')
        ..write(t.specificVinOrStock)
        ..write(' ')
        ..write(t.features.join(' '));
    }
    for (final n in clientNotes) {
      buf
        ..write(' ')
        ..write(n.text);
    }
    return buf.toString().toLowerCase();
  }

  String get initials {
    final words =
        name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '?';
    if (words.length == 1) return words.first.substring(0, 1).toUpperCase();
    return '${words.first[0]}${words.last[0]}'.toUpperCase();
  }
}

class VehicleMatch {
  final String id;
  final String guestId;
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
  final double? dealerFee;
  final String location;
  final int mileage;
  final String drivetrain;
  final String transmission;
  final String engine;
  final String doors;
  final String bedLength;
  final String bodyStyle;
  final String commentsSummary;
  final String exteriorColor;
  final String interiorColor;
  final String photoUrl;
  final String listingUrl;
  final List<String> matchedFeatures;
  final List<String> allHighlights;
  final String agentSummary;
  final int matchScore;
  final String foundAt;
  final String searchSlot;
  final String lastSeenAt;
  final String targetId;
  final String targetLabel;
  final bool isSelectedCandidate;
  final String? selectedAt;
  final String? selectedUpdatedAt;
  final bool isOnRecallWatch;
  final String? recallWatchAddedAt;
  final String? recallWatchUpdatedAt;
  final String recallWatchStatus;
  final String recallWatchSummary;
  final List<String> recallWatchCampaigns;
  final String? recallWatchLastCheckedAt;
  final String? recallWatchFixNotifiedAt;
  final bool isThirdPartyCandidate;
  final String sourceWebsite;
  final bool isManuallyLinked;

  const VehicleMatch({
    required this.id,
    required this.guestId,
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
    this.dealerFee,
    required this.location,
    this.mileage = 0,
    this.drivetrain = '',
    this.transmission = '',
    this.engine = '',
    this.doors = '',
    this.bedLength = '',
    this.bodyStyle = '',
    this.commentsSummary = '',
    this.exteriorColor = '',
    this.interiorColor = '',
    this.photoUrl = '',
    this.listingUrl = '',
    this.matchedFeatures = const [],
    this.allHighlights = const [],
    this.agentSummary = '',
    this.matchScore = 85,
    required this.foundAt,
    this.searchSlot = 'Scheduled Search',
    required this.lastSeenAt,
    this.targetId = '',
    this.targetLabel = '',
    this.isSelectedCandidate = false,
    this.selectedAt,
    this.selectedUpdatedAt,
    this.isOnRecallWatch = false,
    this.recallWatchAddedAt,
    this.recallWatchUpdatedAt,
    this.recallWatchStatus = '',
    this.recallWatchSummary = '',
    this.recallWatchCampaigns = const [],
    this.recallWatchLastCheckedAt,
    this.recallWatchFixNotifiedAt,
    this.isThirdPartyCandidate = false,
    this.sourceWebsite = '',
    this.isManuallyLinked = false,
  });

  String get sourceHostLabel {
    final candidateUrl =
        sourceWebsite.trim().isNotEmpty ? sourceWebsite.trim() : listingUrl.trim();
    if (candidateUrl.isEmpty) return 'prestonmotor.com';
    final uri = Uri.tryParse(candidateUrl);
    final host = (uri?.host ?? '').trim().toLowerCase();
    if (host.isEmpty) return 'prestonmotor.com';
    return host.startsWith('www.') ? host.substring(4) : host;
  }

  VehicleMatch copyWith({
    bool? isSelectedCandidate,
    String? selectedAt,
    bool clearSelectedAt = false,
    String? selectedUpdatedAt,
    bool? isOnRecallWatch,
    String? recallWatchAddedAt,
    String? recallWatchUpdatedAt,
    String? recallWatchStatus,
    String? recallWatchSummary,
    List<String>? recallWatchCampaigns,
    String? recallWatchLastCheckedAt,
    String? recallWatchFixNotifiedAt,
    bool clearRecallWatch = false,
    bool? isThirdPartyCandidate,
    String? sourceWebsite,
    bool? isManuallyLinked,
  }) {
    return VehicleMatch(
      id: id,
      guestId: guestId,
      vin: vin,
      stockNumber: stockNumber,
      title: title,
      year: year,
      make: make,
      model: model,
      trim: trim,
      condition: condition,
      price: price,
      msrp: msrp,
      dealerFee: dealerFee,
      location: location,
      mileage: mileage,
      drivetrain: drivetrain,
      transmission: transmission,
      engine: engine,
      doors: doors,
      bedLength: bedLength,
      bodyStyle: bodyStyle,
      commentsSummary: commentsSummary,
      exteriorColor: exteriorColor,
      interiorColor: interiorColor,
      photoUrl: photoUrl,
      listingUrl: listingUrl,
      matchedFeatures: matchedFeatures,
      allHighlights: allHighlights,
      agentSummary: agentSummary,
      matchScore: matchScore,
      foundAt: foundAt,
      searchSlot: searchSlot,
      lastSeenAt: lastSeenAt,
      targetId: targetId,
      targetLabel: targetLabel,
      isSelectedCandidate: isSelectedCandidate ?? this.isSelectedCandidate,
      selectedAt: clearSelectedAt ? null : (selectedAt ?? this.selectedAt),
      selectedUpdatedAt: selectedUpdatedAt ?? this.selectedUpdatedAt,
      isOnRecallWatch:
          clearRecallWatch ? false : (isOnRecallWatch ?? this.isOnRecallWatch),
      recallWatchAddedAt: clearRecallWatch
          ? null
          : (recallWatchAddedAt ?? this.recallWatchAddedAt),
      recallWatchUpdatedAt:
          recallWatchUpdatedAt ?? this.recallWatchUpdatedAt,
      recallWatchStatus: clearRecallWatch
          ? ''
          : (recallWatchStatus ?? this.recallWatchStatus),
      recallWatchSummary: clearRecallWatch
          ? ''
          : (recallWatchSummary ?? this.recallWatchSummary),
      recallWatchCampaigns: clearRecallWatch
          ? const []
          : (recallWatchCampaigns ?? this.recallWatchCampaigns),
      recallWatchLastCheckedAt: clearRecallWatch
          ? null
          : (recallWatchLastCheckedAt ?? this.recallWatchLastCheckedAt),
      recallWatchFixNotifiedAt: clearRecallWatch
          ? null
          : (recallWatchFixNotifiedAt ?? this.recallWatchFixNotifiedAt),
      isThirdPartyCandidate:
          isThirdPartyCandidate ?? this.isThirdPartyCandidate,
      sourceWebsite: sourceWebsite ?? this.sourceWebsite,
      isManuallyLinked: isManuallyLinked ?? this.isManuallyLinked,
    );
  }

  factory VehicleMatch.fromJson(Map<String, dynamic> json) {
    final rawSelAt = json['selectedAt']?.toString().trim() ?? '';
    final rawSelUpd = json['selectedUpdatedAt']?.toString().trim() ?? '';
    final rawRwAdded = json['recallWatchAddedAt']?.toString().trim() ?? '';
    final rawRwUpd = json['recallWatchUpdatedAt']?.toString().trim() ?? '';
    final rawRwChecked =
        json['recallWatchLastCheckedAt']?.toString().trim() ?? '';
    final rawRwNotified =
        json['recallWatchFixNotifiedAt']?.toString().trim() ?? '';
    final rawSourceWeb = json['sourceWebsite']?.toString().trim() ?? '';
    final isExternalSourceWeb = rawSourceWeb.isNotEmpty &&
        !rawSourceWeb.toLowerCase().contains('prestonmotor.com');
    final rawMake = json['make']?.toString() ?? '';
    final rawModel = json['model']?.toString() ?? '';
    var resolvedTrim = json['trim']?.toString() ?? '';
    var resolvedTitle = json['title']?.toString() ?? '';
    if (NaturalLanguageVehicleParser.isLincolnContext(
      make: rawMake,
      model: rawModel,
      title: resolvedTitle,
      trim: resolvedTrim,
    )) {
      final gran = NaturalLanguageVehicleParser.extractLincolnGranularTrim(json);
      if (gran.isNotEmpty) {
        resolvedTrim = gran;
        resolvedTitle =
            NaturalLanguageVehicleParser.upgradeLincolnTitleWithGranularTrim(
          resolvedTitle,
          gran,
        );
      }
    }
    return VehicleMatch(
      id: json['id']?.toString() ?? '',
      guestId: json['guestId']?.toString() ?? '',
      vin: json['vin']?.toString() ?? '',
      stockNumber: json['stockNumber']?.toString() ?? '',
      title: resolvedTitle,
      year: (json['year'] as num?)?.toInt(),
      make: rawMake,
      model: rawModel,
      trim: resolvedTrim,
      condition: json['condition']?.toString() ?? '',
      price: (json['price'] as num?)?.toDouble(),
      msrp: (json['msrp'] as num?)?.toDouble(),
      dealerFee: (json['dealerFee'] as num?)?.toDouble(),
      location: json['location']?.toString() ?? 'Preston Automotive Group',
      mileage: (json['mileage'] as num?)?.toInt() ?? 0,
      drivetrain: json['drivetrain']?.toString() ?? '',
      transmission: (json['transmission'] ?? json['VehicleTransmission'] ?? '')
          .toString()
          .trim(),
      engine: json['engine']?.toString() ?? '',
      doors: json['doors']?.toString() ?? '',
      bedLength: json['bedLength']?.toString() ?? '',
      bodyStyle: json['bodyStyle']?.toString() ?? '',
      commentsSummary: json['commentsSummary']?.toString() ?? '',
      exteriorColor: json['exteriorColor']?.toString() ?? '',
      interiorColor: json['interiorColor']?.toString() ?? '',
      photoUrl: json['photoUrl']?.toString() ?? '',
      listingUrl: json['listingUrl']?.toString() ?? '',
      matchedFeatures: (json['matchedFeatures'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      allHighlights: (json['allHighlights'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      agentSummary: json['agentSummary']?.toString() ?? '',
      matchScore: (json['matchScore'] as num?)?.toInt() ?? 85,
      foundAt: json['foundAt']?.toString() ?? '',
      searchSlot: json['searchSlot']?.toString() ?? 'Scheduled Search',
      lastSeenAt: json['lastSeenAt']?.toString() ?? '',
      targetId: json['targetId']?.toString() ?? '',
      targetLabel: json['targetLabel']?.toString() ?? '',
      isSelectedCandidate: json['isSelectedCandidate'] == true ||
          json['isSelectedCandidate'] == 1,
      selectedAt: rawSelAt.isEmpty ? null : rawSelAt,
      selectedUpdatedAt: rawSelUpd.isEmpty ? null : rawSelUpd,
      isOnRecallWatch:
          json['isOnRecallWatch'] == true || json['isOnRecallWatch'] == 1,
      recallWatchAddedAt: rawRwAdded.isEmpty ? null : rawRwAdded,
      recallWatchUpdatedAt: rawRwUpd.isEmpty ? null : rawRwUpd,
      recallWatchStatus: json['recallWatchStatus']?.toString().trim() ?? '',
      recallWatchSummary: json['recallWatchSummary']?.toString().trim() ?? '',
      recallWatchCampaigns: (json['recallWatchCampaigns'] as List<dynamic>?)
              ?.map((e) => e.toString().trim())
              .where((s) => s.isNotEmpty)
              .toList() ??
          const [],
      recallWatchLastCheckedAt: rawRwChecked.isEmpty ? null : rawRwChecked,
      recallWatchFixNotifiedAt: rawRwNotified.isEmpty ? null : rawRwNotified,
      isThirdPartyCandidate: json['isThirdPartyCandidate'] == true ||
          json['isThirdPartyCandidate'] == 1 ||
          isExternalSourceWeb,
      sourceWebsite: isExternalSourceWeb ? rawSourceWeb : '',
      isManuallyLinked:
          json['isManuallyLinked'] == true || json['isManuallyLinked'] == 1,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'guestId': guestId,
        'vin': vin,
        'stockNumber': stockNumber,
        'title': title,
        'year': year,
        'make': make,
        'model': model,
        'trim': trim,
        'condition': condition,
        'price': price,
        'msrp': msrp,
        'dealerFee': dealerFee,
        'location': location,
        'mileage': mileage,
        'drivetrain': drivetrain,
        if (transmission.isNotEmpty) 'transmission': transmission,
        'engine': engine,
        if (doors.isNotEmpty) 'doors': doors,
        if (bedLength.isNotEmpty) 'bedLength': bedLength,
        if (bodyStyle.isNotEmpty) 'bodyStyle': bodyStyle,
        if (commentsSummary.isNotEmpty) 'commentsSummary': commentsSummary,
        'exteriorColor': exteriorColor,
        'interiorColor': interiorColor,
        'photoUrl': photoUrl,
        'listingUrl': listingUrl,
        'matchedFeatures': matchedFeatures,
        'allHighlights': allHighlights,
        'agentSummary': agentSummary,
        'matchScore': matchScore,
        'foundAt': foundAt,
        'searchSlot': searchSlot,
        'lastSeenAt': lastSeenAt,
        'targetId': targetId,
        'targetLabel': targetLabel,
        'isSelectedCandidate': isSelectedCandidate,
        'selectedAt': selectedAt,
        'selectedUpdatedAt': selectedUpdatedAt,
        'isOnRecallWatch': isOnRecallWatch,
        if (recallWatchAddedAt != null) 'recallWatchAddedAt': recallWatchAddedAt,
        if (recallWatchUpdatedAt != null)
          'recallWatchUpdatedAt': recallWatchUpdatedAt,
        if (recallWatchStatus.isNotEmpty) 'recallWatchStatus': recallWatchStatus,
        if (recallWatchSummary.isNotEmpty)
          'recallWatchSummary': recallWatchSummary,
        if (recallWatchCampaigns.isNotEmpty)
          'recallWatchCampaigns': recallWatchCampaigns,
        if (recallWatchLastCheckedAt != null)
          'recallWatchLastCheckedAt': recallWatchLastCheckedAt,
        if (recallWatchFixNotifiedAt != null)
          'recallWatchFixNotifiedAt': recallWatchFixNotifiedAt,
        if (isThirdPartyCandidate) 'isThirdPartyCandidate': true,
        if (sourceWebsite.isNotEmpty) 'sourceWebsite': sourceWebsite,
        if (isManuallyLinked) 'isManuallyLinked': true,
      };
}

class WidgetGuestEntry {
  final String id;
  final String name;
  final String targetSummary;
  final int matchCount;
  final String createdAt;

  const WidgetGuestEntry({
    required this.id,
    required this.name,
    required this.targetSummary,
    required this.matchCount,
    required this.createdAt,
  });

  factory WidgetGuestEntry.fromJson(Map<String, dynamic> json) {
    return WidgetGuestEntry(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      targetSummary: json['targetSummary']?.toString() ?? '',
      matchCount: (json['matchCount'] as num?)?.toInt() ?? 0,
      createdAt: json['createdAt']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'targetSummary': targetSummary,
        'matchCount': matchCount,
        'createdAt': createdAt,
      };
}

class SystemStatus {
  final int totalGuests;
  final int totalMatches;
  final String nextScheduledRunLabel;
  final String timeZone;
  final bool isRunning;
  final bool geminiConfigured;
  final String geminiModel;

  const SystemStatus({
    this.totalGuests = 0,
    this.totalMatches = 0,
    this.nextScheduledRunLabel = 'Today at 2:00 PM',
    this.timeZone = 'America/New_York',
    this.isRunning = false,
    this.geminiConfigured = false,
    this.geminiModel = 'gemini-2.5-flash',
  });

  factory SystemStatus.fromJson(Map<String, dynamic> json) {
    return SystemStatus(
      totalGuests: (json['totalGuests'] as num?)?.toInt() ?? 0,
      totalMatches: (json['totalMatches'] as num?)?.toInt() ?? 0,
      nextScheduledRunLabel:
          json['nextScheduledRunLabel']?.toString() ?? '7:30 AM & 2:00 PM Daily',
      timeZone: json['timeZone']?.toString() ?? 'America/New_York',
      isRunning: json['isRunning'] == true,
      geminiConfigured: json['geminiConfigured'] == true,
      geminiModel: json['geminiModel']?.toString() ?? 'gemini-2.5-flash',
    );
  }
}

class MatchAlertNotification {
  final String id;
  final String guestId;
  final String guestName;
  final String guestPhone;
  final String vin;
  final String vehicleModel;
  final String vehicleTitle;
  final String message;
  final String alertType;
  final String subtitle;
  final String location;
  final double? price;
  final String createdAt;
  final bool read;

  const MatchAlertNotification({
    required this.id,
    required this.guestId,
    required this.guestName,
    this.guestPhone = '',
    required this.vin,
    required this.vehicleModel,
    this.vehicleTitle = '',
    required this.message,
    this.alertType = 'match_found',
    this.subtitle = '',
    this.location = '',
    this.price,
    required this.createdAt,
    this.read = false,
  });

  bool get isRecallFixAlert => alertType == 'recall_fix_available';

  /// Extracts a clean model label (e.g., "Ford F-250", "Lincoln Nautilus", "Ford Mustang")
  /// for the OS notification text: `"Client Name - Match Found - <Model>"`.
  static String extractVehicleModelLabel({
    String make = '',
    String model = '',
    String title = '',
  }) {
    final cleanMake = make.trim();
    final cleanModel = model.trim();
    if (cleanMake.isNotEmpty && cleanModel.isNotEmpty) {
      if (cleanModel.toLowerCase().startsWith(cleanMake.toLowerCase())) {
        return cleanModel;
      }
      return '$cleanMake $cleanModel';
    }
    if (cleanModel.isNotEmpty) return cleanModel;

    final cleanTitle = title.trim();
    if (cleanTitle.isNotEmpty) {
      final stripped = cleanTitle
          .replaceFirst(
            RegExp(
              r'^(?:new|used|pre-owned|certified(?:\s+pre-owned)?|cpo)\s+',
              caseSensitive: false,
            ),
            '',
          )
          .replaceFirst(RegExp(r'^\d{4}\s+'), '')
          .trim();
      if (stripped.isNotEmpty) return stripped;
      return cleanTitle;
    }

    if (cleanMake.isNotEmpty) return cleanMake;
    return 'Vehicle';
  }

  /// Formats the exact post-initial-search notification string:
  /// `"Client Name - Match Found - <Model of vehicle>"`
  static String formatMessage({
    required String clientName,
    String make = '',
    String model = '',
    String title = '',
  }) {
    final cleanClient =
        clientName.trim().isNotEmpty ? clientName.trim() : 'Client';
    final modelLabel = extractVehicleModelLabel(
      make: make,
      model: model,
      title: title,
    );
    return '$cleanClient - Match Found - $modelLabel';
  }

  /// Formats the Recall Watch fix-available notification string:
  /// `"Client Name - Recall Fix Available - <Model of vehicle>"`
  static String formatRecallFixMessage({
    required String clientName,
    String make = '',
    String model = '',
    String title = '',
  }) {
    final cleanClient =
        clientName.trim().isNotEmpty ? clientName.trim() : 'Client';
    final modelLabel = extractVehicleModelLabel(
      make: make,
      model: model,
      title: title,
    );
    return '$cleanClient - Recall Fix Available - $modelLabel';
  }

  factory MatchAlertNotification.fromJson(Map<String, dynamic> json) {
    final gName = json['guestName']?.toString() ?? 'Client';
    final vModel = json['vehicleModel']?.toString() ?? 'Vehicle';
    final rawMsg = (json['message']?.toString() ?? '').trim();
    final rawType = (json['alertType']?.toString() ?? '').trim();
    final inferredRecall = rawType == 'recall_fix_available' ||
        rawMsg.toLowerCase().contains('recall fix');
    return MatchAlertNotification(
      id: json['id']?.toString() ?? '',
      guestId: json['guestId']?.toString() ?? '',
      guestName: gName,
      guestPhone: json['guestPhone']?.toString() ?? '',
      vin: json['vin']?.toString() ?? '',
      vehicleModel: vModel,
      vehicleTitle: json['vehicleTitle']?.toString() ?? '',
      message: rawMsg.isNotEmpty
          ? rawMsg
          : (inferredRecall
              ? '$gName - Recall Fix Available - $vModel'
              : '$gName - Match Found - $vModel'),
      alertType: inferredRecall
          ? 'recall_fix_available'
          : (rawType.isNotEmpty ? rawType : 'match_found'),
      subtitle: json['subtitle']?.toString().trim() ?? '',
      location: json['location']?.toString() ?? '',
      price: (json['price'] as num?)?.toDouble(),
      createdAt: json['createdAt']?.toString() ?? '',
      read: json['read'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'guestId': guestId,
        'guestName': guestName,
        'guestPhone': guestPhone,
        'vin': vin,
        'vehicleModel': vehicleModel,
        'vehicleTitle': vehicleTitle,
        'message': message,
        'alertType': alertType,
        if (subtitle.isNotEmpty) 'subtitle': subtitle,
        'location': location,
        'price': price,
        'createdAt': createdAt,
        'read': read,
      };

  MatchAlertNotification copyWith({bool? read}) {
    return MatchAlertNotification(
      id: id,
      guestId: guestId,
      guestName: guestName,
      guestPhone: guestPhone,
      vin: vin,
      vehicleModel: vehicleModel,
      vehicleTitle: vehicleTitle,
      message: message,
      alertType: alertType,
      subtitle: subtitle,
      location: location,
      price: price,
      createdAt: createdAt,
      read: read ?? this.read,
    );
  }
}

class CalendarCallEvent {
  final String id;
  final String guestId;
  final String guestName;
  final String guestPhone;
  final String eventDate;
  final String startAt;
  final String endAt;
  final String title;
  final String description;
  final String location;
  final String vehicleSummary;
  final String externalEventId;
  final String calendarLink;
  final String provider;
  final String createdAt;

  const CalendarCallEvent({
    required this.id,
    required this.guestId,
    required this.guestName,
    this.guestPhone = '',
    required this.eventDate,
    required this.startAt,
    required this.endAt,
    required this.title,
    this.description = '',
    this.location = '',
    this.vehicleSummary = '',
    this.externalEventId = '',
    this.calendarLink = '',
    this.provider = 'local',
    required this.createdAt,
  });

  /// Computes a same-day `"Call Guest"` slot strictly on [now]'s calendar day:
  /// - Early morning (`< 9:30 AM`, e.g. `7:30 AM` scan): `10:00 AM – 10:30 AM` today
  /// - Business hours (`9:30 AM – 5:00 PM`, e.g. `2:00 PM` scan): `now + 30 min` rounded up to 15 min
  /// - Evening (`5:00 PM – 11:15 PM`): `now + 15 min` rounded up to 5 min
  /// - Late night (`11:15 PM – 11:59 PM`): clamped strictly before `23:58` on the same day
  static ({String eventDate, DateTime startLocal, DateTime endLocal})
      computeSameDaySlot(DateTime now) {
    final local = now.toLocal();
    final dateStr =
        '${local.year.toString().padLeft(4, '0')}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
    final nowMin = local.hour * 60 + local.minute;

    int startMin;
    int durationMin = 30;
    if (nowMin < 9 * 60 + 30) {
      startMin = 10 * 60; // 10:00 AM same day
    } else if (nowMin <= 17 * 60) {
      final plus30 = nowMin + 30;
      startMin = ((plus30 + 14) ~/ 15) * 15;
    } else if (nowMin <= 23 * 60 + 15) {
      final plus15 = nowMin + 15;
      startMin = ((plus15 + 4) ~/ 5) * 5;
    } else {
      startMin = nowMin + 1 <= 23 * 60 + 45 ? nowMin + 1 : 23 * 60 + 45;
      final remaining = (23 * 60 + 58) - startMin;
      durationMin = remaining >= 10 ? remaining : 10;
    }

    final startLocal = DateTime(
      local.year,
      local.month,
      local.day,
      startMin ~/ 60,
      startMin % 60,
    );
    final rawEnd = startLocal.add(Duration(minutes: durationMin));
    final maxSameDayEnd = DateTime(local.year, local.month, local.day, 23, 58);
    final endLocal =
        rawEnd.isAfter(maxSameDayEnd) ? maxSameDayEnd : rawEnd;

    return (
      eventDate: dateStr,
      startLocal: startLocal,
      endLocal: endLocal,
    );
  }

  static String buildCallTitle({
    required String clientName,
    required List<Map<String, dynamic>> matchedVehicles,
  }) {
    final cleanName =
        clientName.trim().isNotEmpty ? clientName.trim() : 'Client';
    final first =
        matchedVehicles.isNotEmpty ? matchedVehicles.first : const <String, dynamic>{};
    final primaryModel = MatchAlertNotification.extractVehicleModelLabel(
      make: first['make']?.toString() ?? '',
      model: first['model']?.toString() ?? '',
      title: first['title']?.toString() ?? '',
    );
    if (matchedVehicles.length > 1) {
      return 'Call $cleanName — ${matchedVehicles.length} Vehicle Matches Found ($primaryModel)';
    }
    return 'Call $cleanName — Match Found: $primaryModel';
  }

  static String buildRecallFixCallTitle({
    required String clientName,
    String make = '',
    String model = '',
    String title = '',
  }) {
    final cleanName =
        clientName.trim().isNotEmpty ? clientName.trim() : 'Client';
    final primaryModel = MatchAlertNotification.extractVehicleModelLabel(
      make: make,
      model: model,
      title: title,
    );
    return 'Call $cleanName — Recall Fix Available: $primaryModel';
  }

  static String buildRecallFixCallDescription({
    required GuestProfile guest,
    required Map<String, dynamic> vehicle,
    List<NhtsaRecallCampaign> recallCampaigns = const [],
    String recallSummary = '',
  }) {
    final p = (vehicle['price'] as num?)?.toDouble();
    final priceStr =
        p != null && p > 0 ? '\$${p.toStringAsFixed(0)}' : 'Call for Price';
    final loc = (vehicle['location']?.toString() ?? '').trim().isNotEmpty
        ? vehicle['location'].toString().trim()
        : 'Preston Automotive Group';
    final titleStr = (vehicle['title']?.toString() ?? '').trim().isNotEmpty
        ? vehicle['title'].toString().trim()
        : MatchAlertNotification.extractVehicleModelLabel(
            make: vehicle['make']?.toString() ?? '',
            model: vehicle['model']?.toString() ?? '',
          );
    final vinStr = (vehicle['vin']?.toString() ?? '').trim();
    final stockStr = (vehicle['stockNumber']?.toString() ?? '').trim();
    final urlStr = (vehicle['listingUrl']?.toString() ?? '').trim();

    final lines = <String>[
      'Recall Fix follow-up call scheduled automatically by Preston Motor Guest Scout (Recall Watch).',
      '',
      'Client: ${guest.name}',
      if (guest.phone.trim().isNotEmpty) 'Phone: ${guest.phone.trim()}',
      if (guest.email.trim().isNotEmpty) 'Email: ${guest.email.trim()}',
      if (guest.latestClientNote != null)
        'Latest Client Note: ${guest.latestClientNote!.text}',
      '',
      'Watched Vehicle Now Ready for Recall Fix / Delivery:',
      '• $titleStr — $priceStr at $loc',
      if (vinStr.isNotEmpty) '  VIN: $vinStr',
      if (stockStr.isNotEmpty) '  Stock #: $stockStr',
      if (urlStr.isNotEmpty) '  $urlStr',
      if (recallSummary.trim().isNotEmpty) ...[
        '',
        'Recall Watch Update: ${recallSummary.trim()}',
      ],
      if (recallCampaigns.isNotEmpty) ...[
        '',
        'Recall Campaign Details:',
        for (final c in recallCampaigns.take(5))
          '• NHTSA #${c.campaignNumber}${c.oemRecallNumber.isNotEmpty ? ' (OEM #${c.oemRecallNumber})' : ''} — ${c.component}${c.remedy.trim().isNotEmpty ? '\n  Remedy: ${c.remedy.trim()}' : ''}',
      ],
    ];
    return lines.join('\n');
  }

  static String buildCallDescription({
    required GuestProfile guest,
    required List<Map<String, dynamic>> matchedVehicles,
  }) {
    final lines = <String>[
      'Same-day follow-up call scheduled automatically by Preston Motor Guest Scout.',
      '',
      'Client: ${guest.name}',
      if (guest.phone.trim().isNotEmpty) 'Phone: ${guest.phone.trim()}',
      if (guest.email.trim().isNotEmpty) 'Email: ${guest.email.trim()}',
      if (guest.latestClientNote != null)
        'Latest Client Note: ${guest.latestClientNote!.text}',
      '',
      'Matched Vehicle(s) Found Today (${matchedVehicles.length}):',
    ];
    for (final v in matchedVehicles.take(8)) {
      final p = (v['price'] as num?)?.toDouble();
      final priceStr =
          p != null && p > 0 ? '\$${p.toStringAsFixed(0)}' : 'Call for Price';
      final loc = (v['location']?.toString() ?? '').trim().isNotEmpty
          ? v['location'].toString().trim()
          : 'Preston Automotive Group';
      final titleStr = (v['title']?.toString() ?? '').trim().isNotEmpty
          ? v['title'].toString().trim()
          : MatchAlertNotification.extractVehicleModelLabel(
              make: v['make']?.toString() ?? '',
              model: v['model']?.toString() ?? '',
            );
      lines.add('• $titleStr — $priceStr at $loc');
      final url = (v['listingUrl']?.toString() ?? '').trim();
      if (url.isNotEmpty) {
        lines.add('  $url');
      }
    }
    return lines.join('\n');
  }

  factory CalendarCallEvent.fromJson(Map<String, dynamic> json) {
    return CalendarCallEvent(
      id: json['id']?.toString() ?? '',
      guestId: json['guestId']?.toString() ?? '',
      guestName: json['guestName']?.toString() ?? 'Client',
      guestPhone: json['guestPhone']?.toString() ?? '',
      eventDate: json['eventDate']?.toString() ?? '',
      startAt: json['startAt']?.toString() ?? '',
      endAt: json['endAt']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Call Guest — Vehicle Match Found',
      description: json['description']?.toString() ?? '',
      location: json['location']?.toString() ?? '',
      vehicleSummary: json['vehicleSummary']?.toString() ?? '',
      externalEventId: json['externalEventId']?.toString() ?? '',
      calendarLink: json['calendarLink']?.toString() ?? '',
      provider: json['provider']?.toString() ?? 'local',
      createdAt: json['createdAt']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'guestId': guestId,
        'guestName': guestName,
        'guestPhone': guestPhone,
        'eventDate': eventDate,
        'startAt': startAt,
        'endAt': endAt,
        'title': title,
        'description': description,
        'location': location,
        'vehicleSummary': vehicleSummary,
        'externalEventId': externalEventId,
        'calendarLink': calendarLink,
        'provider': provider,
        'createdAt': createdAt,
      };

  CalendarCallEvent copyWith({
    String? title,
    String? description,
    String? location,
    String? vehicleSummary,
  }) {
    return CalendarCallEvent(
      id: id,
      guestId: guestId,
      guestName: guestName,
      guestPhone: guestPhone,
      eventDate: eventDate,
      startAt: startAt,
      endAt: endAt,
      title: title ?? this.title,
      description: description ?? this.description,
      location: location ?? this.location,
      vehicleSummary: vehicleSummary ?? this.vehicleSummary,
      externalEventId: externalEventId,
      calendarLink: calendarLink,
      provider: provider,
      createdAt: createdAt,
    );
  }
}

enum BackupConflictResolution {
  overwrite,
  duplicate;

  String get wireValue => name;

  static BackupConflictResolution? fromWire(String? raw) {
    final lower = (raw ?? '').trim().toLowerCase();
    if (lower == 'overwrite') return BackupConflictResolution.overwrite;
    if (lower == 'duplicate') return BackupConflictResolution.duplicate;
    return null;
  }
}

class BackupGuestPreview {
  final String id;
  final String name;
  final String phone;
  final String email;
  final String targetSummary;
  final int noteCount;
  final int matchCount;

  const BackupGuestPreview({
    required this.id,
    required this.name,
    this.phone = '',
    this.email = '',
    this.targetSummary = '',
    this.noteCount = 0,
    this.matchCount = 0,
  });

  factory BackupGuestPreview.fromJson(Map<String, dynamic> json) {
    return BackupGuestPreview(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Guest',
      phone: json['phone']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      targetSummary: json['targetSummary']?.toString() ?? '',
      noteCount: (json['noteCount'] as num?)?.toInt() ?? 0,
      matchCount: (json['matchCount'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'email': email,
        'targetSummary': targetSummary,
        'noteCount': noteCount,
        'matchCount': matchCount,
      };
}

class BackupEntry {
  final String id;
  final String createdAt;
  final String label;
  final String deviceLabel;
  final int guestCount;
  final int matchCount;
  final List<BackupGuestPreview> guestsPreview;

  const BackupEntry({
    required this.id,
    required this.createdAt,
    required this.label,
    this.deviceLabel = '',
    this.guestCount = 0,
    this.matchCount = 0,
    this.guestsPreview = const [],
  });

  factory BackupEntry.fromJson(Map<String, dynamic> json) {
    return BackupEntry(
      id: json['id']?.toString() ?? '',
      createdAt: json['createdAt']?.toString() ?? '',
      label: json['label']?.toString() ?? 'Data Backup',
      deviceLabel: json['deviceLabel']?.toString() ?? '',
      guestCount: (json['guestCount'] as num?)?.toInt() ?? 0,
      matchCount: (json['matchCount'] as num?)?.toInt() ?? 0,
      guestsPreview: (json['guestsPreview'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map((e) => BackupGuestPreview.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'createdAt': createdAt,
        'label': label,
        'deviceLabel': deviceLabel,
        'guestCount': guestCount,
        'matchCount': matchCount,
        'guestsPreview': guestsPreview.map((g) => g.toJson()).toList(),
      };
}

class BackupConflictPreview {
  final BackupEntry backup;
  final bool hasConflicts;
  final List<String> conflictingGuestNames;
  final List<String> modifiedConflictNames;
  final List<String> nonConflictingGuestNames;

  const BackupConflictPreview({
    required this.backup,
    required this.hasConflicts,
    this.conflictingGuestNames = const [],
    this.modifiedConflictNames = const [],
    this.nonConflictingGuestNames = const [],
  });

  factory BackupConflictPreview.fromJson(Map<String, dynamic> json) {
    return BackupConflictPreview(
      backup: BackupEntry.fromJson(
        Map<String, dynamic>.from(json['backup'] as Map? ?? const {}),
      ),
      hasConflicts: json['hasConflicts'] == true,
      conflictingGuestNames:
          (json['conflictingGuestNames'] as List<dynamic>? ?? [])
              .map((e) => e.toString())
              .where((s) => s.isNotEmpty)
              .toList(),
      modifiedConflictNames:
          (json['modifiedConflictNames'] as List<dynamic>? ?? [])
              .map((e) => e.toString())
              .where((s) => s.isNotEmpty)
              .toList(),
      nonConflictingGuestNames:
          (json['nonConflictingGuestNames'] as List<dynamic>? ?? [])
              .map((e) => e.toString())
              .where((s) => s.isNotEmpty)
              .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'backup': backup.toJson(),
        'hasConflicts': hasConflicts,
        'conflictingGuestNames': conflictingGuestNames,
        'modifiedConflictNames': modifiedConflictNames,
        'nonConflictingGuestNames': nonConflictingGuestNames,
      };
}

class BackupRestoreResult {
  final String backupId;
  final String resolution;
  final int restoredGuests;
  final int overwrittenGuests;
  final int duplicatedGuests;
  final int totalGuests;
  final int totalMatches;
  final String summary;

  const BackupRestoreResult({
    required this.backupId,
    required this.resolution,
    this.restoredGuests = 0,
    this.overwrittenGuests = 0,
    this.duplicatedGuests = 0,
    this.totalGuests = 0,
    this.totalMatches = 0,
    this.summary = '',
  });

  factory BackupRestoreResult.fromJson(Map<String, dynamic> json) {
    return BackupRestoreResult(
      backupId: json['backupId']?.toString() ?? '',
      resolution: json['resolution']?.toString() ?? 'none',
      restoredGuests: (json['restoredGuests'] as num?)?.toInt() ?? 0,
      overwrittenGuests: (json['overwrittenGuests'] as num?)?.toInt() ?? 0,
      duplicatedGuests: (json['duplicatedGuests'] as num?)?.toInt() ?? 0,
      totalGuests: (json['totalGuests'] as num?)?.toInt() ?? 0,
      totalMatches: (json['totalMatches'] as num?)?.toInt() ?? 0,
      summary: json['summary']?.toString() ?? 'Backup loaded.',
    );
  }

  Map<String, dynamic> toJson() => {
        'backupId': backupId,
        'resolution': resolution,
        'restoredGuests': restoredGuests,
        'overwrittenGuests': overwrittenGuests,
        'duplicatedGuests': duplicatedGuests,
        'totalGuests': totalGuests,
        'totalMatches': totalMatches,
        'summary': summary,
      };
}

class DecodedVinVehicle {
  final String vin;
  final int? year;
  final String make;
  final String model;
  final String trim;
  final String series;
  final String bodyClass;
  final String driveType;
  final String engine;
  final String displacementL;
  final String cylinders;
  final String fuelType;
  final String doors;
  final String plant;
  final String manufacturer;

  const DecodedVinVehicle({
    required this.vin,
    this.year,
    this.make = '',
    this.model = '',
    this.trim = '',
    this.series = '',
    this.bodyClass = '',
    this.driveType = '',
    this.engine = '',
    this.displacementL = '',
    this.cylinders = '',
    this.fuelType = '',
    this.doors = '',
    this.plant = '',
    this.manufacturer = '',
  });

  factory DecodedVinVehicle.fromJson(Map<String, dynamic> json) {
    return DecodedVinVehicle(
      vin: json['vin']?.toString() ?? '',
      year: (json['year'] as num?)?.toInt(),
      make: json['make']?.toString() ?? '',
      model: json['model']?.toString() ?? '',
      trim: json['trim']?.toString() ?? '',
      series: json['series']?.toString() ?? '',
      bodyClass: json['bodyClass']?.toString() ?? '',
      driveType: json['driveType']?.toString() ?? '',
      engine: json['engine']?.toString() ?? '',
      displacementL: json['displacementL']?.toString() ?? '',
      cylinders: json['cylinders']?.toString() ?? '',
      fuelType: json['fuelType']?.toString() ?? '',
      doors: json['doors']?.toString() ?? '',
      plant: json['plant']?.toString() ?? '',
      manufacturer: json['manufacturer']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'vin': vin,
        'year': year,
        'make': make,
        'model': model,
        'trim': trim,
        'series': series,
        'bodyClass': bodyClass,
        'driveType': driveType,
        'engine': engine,
        'displacementL': displacementL,
        'cylinders': cylinders,
        'fuelType': fuelType,
        'doors': doors,
        'plant': plant,
        'manufacturer': manufacturer,
      };
}

class NhtsaRecallCampaign {
  final String campaignNumber;
  final String oemRecallNumber;
  final String manufacturer;
  final String component;
  final String reportDate;
  final String reportIsoDate;
  final String summary;
  final String consequence;
  final String remedy;
  final String notes;
  final bool parkIt;
  final bool parkOutSide;
  final bool overTheAirUpdate;
  final String nhtsaModelMatched;
  final String applicability;
  final String geminiNote;
  final String completionStatus;
  final String completionSource;
  final bool remedyAvailable;
  final String vinStatusNote;

  const NhtsaRecallCampaign({
    required this.campaignNumber,
    this.oemRecallNumber = '',
    this.manufacturer = '',
    this.component = 'Vehicle Safety System',
    this.reportDate = '',
    this.reportIsoDate = '',
    this.summary = '',
    this.consequence = '',
    this.remedy = '',
    this.notes = '',
    this.parkIt = false,
    this.parkOutSide = false,
    this.overTheAirUpdate = false,
    this.nhtsaModelMatched = '',
    this.applicability = 'Matches Decoded Vehicle',
    this.geminiNote = '',
    this.completionStatus = 'incomplete',
    this.completionSource = 'vin_live_lookup',
    this.remedyAvailable = true,
    this.vinStatusNote = '',
  });

  bool get isOtherVariant =>
      completionStatus == 'not_applicable' ||
      RegExp(r'other\s+(?:engine|powertrain)', caseSensitive: false)
          .hasMatch(applicability);

  bool get isComplete => completionStatus == 'complete';

  bool get isIncomplete =>
      !isComplete &&
      !isOtherVariant &&
      (completionStatus == 'incomplete' ||
          completionStatus == 'incomplete_no_remedy' ||
          completionStatus == 'unverified');

  bool get isRemedyUnavailable =>
      completionStatus == 'incomplete_no_remedy' || !remedyAvailable;

  bool get isManualOverride => completionSource == 'dealer_override';

  String get completionBadgeLabel {
    if (isComplete) return 'COMPLETE • CLOSED ON VIN';
    if (isOtherVariant) return 'OTHER POWERTRAIN VARIANT';
    if (completionStatus == 'incomplete_no_remedy') {
      return 'INCOMPLETE • REMEDY NOT AVAILABLE';
    }
    if (completionStatus == 'unverified') {
      return 'INCOMPLETE • VERIFY ON VIN';
    }
    return 'INCOMPLETE • OPEN RECALL';
  }

  NhtsaRecallCampaign copyWith({
    String? oemRecallNumber,
    String? applicability,
    String? geminiNote,
    String? completionStatus,
    String? completionSource,
    bool? remedyAvailable,
    String? vinStatusNote,
  }) {
    return NhtsaRecallCampaign(
      campaignNumber: campaignNumber,
      oemRecallNumber: oemRecallNumber ?? this.oemRecallNumber,
      manufacturer: manufacturer,
      component: component,
      reportDate: reportDate,
      reportIsoDate: reportIsoDate,
      summary: summary,
      consequence: consequence,
      remedy: remedy,
      notes: notes,
      parkIt: parkIt,
      parkOutSide: parkOutSide,
      overTheAirUpdate: overTheAirUpdate,
      nhtsaModelMatched: nhtsaModelMatched,
      applicability: applicability ?? this.applicability,
      geminiNote: geminiNote ?? this.geminiNote,
      completionStatus: completionStatus ?? this.completionStatus,
      completionSource: completionSource ?? this.completionSource,
      remedyAvailable: remedyAvailable ?? this.remedyAvailable,
      vinStatusNote: vinStatusNote ?? this.vinStatusNote,
    );
  }

  factory NhtsaRecallCampaign.fromJson(Map<String, dynamic> json) {
    final applicabilityStr =
        json['applicability']?.toString() ?? 'Matches Decoded Vehicle';
    final isOther = RegExp(
      r'other\s+(?:engine|powertrain)',
      caseSensitive: false,
    ).hasMatch(applicabilityStr);
    final rawStatus = (json['completionStatus']?.toString() ?? '').trim();
    final resolvedStatus = rawStatus.isNotEmpty
        ? rawStatus
        : (isOther ? 'not_applicable' : 'incomplete');

    return NhtsaRecallCampaign(
      campaignNumber: json['campaignNumber']?.toString() ?? '',
      oemRecallNumber: json['oemRecallNumber']?.toString() ?? '',
      manufacturer: json['manufacturer']?.toString() ?? '',
      component: json['component']?.toString() ?? 'Vehicle Safety System',
      reportDate: json['reportDate']?.toString() ?? '',
      reportIsoDate: json['reportIsoDate']?.toString() ?? '',
      summary: json['summary']?.toString() ?? '',
      consequence: json['consequence']?.toString() ?? '',
      remedy: json['remedy']?.toString() ?? '',
      notes: json['notes']?.toString() ?? '',
      parkIt: json['parkIt'] == true,
      parkOutSide: json['parkOutSide'] == true,
      overTheAirUpdate: json['overTheAirUpdate'] == true,
      nhtsaModelMatched: json['nhtsaModelMatched']?.toString() ?? '',
      applicability: applicabilityStr,
      geminiNote: json['geminiNote']?.toString() ?? '',
      completionStatus: resolvedStatus,
      completionSource:
          json['completionSource']?.toString() ?? 'vin_live_lookup',
      remedyAvailable: json['remedyAvailable'] != false,
      vinStatusNote: json['vinStatusNote']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'campaignNumber': campaignNumber,
        'oemRecallNumber': oemRecallNumber,
        'manufacturer': manufacturer,
        'component': component,
        'reportDate': reportDate,
        'reportIsoDate': reportIsoDate,
        'summary': summary,
        'consequence': consequence,
        'remedy': remedy,
        'notes': notes,
        'parkIt': parkIt,
        'parkOutSide': parkOutSide,
        'overTheAirUpdate': overTheAirUpdate,
        'nhtsaModelMatched': nhtsaModelMatched,
        'applicability': applicability,
        'geminiNote': geminiNote,
        'completionStatus': completionStatus,
        'completionSource': completionSource,
        'remedyAvailable': remedyAvailable,
        'vinStatusNote': vinStatusNote,
      };
}

class VinRecallCheckResult {
  final String id;
  final String vin;
  final String nhtsaUrl;
  final bool nhtsaSiteReachable;
  final bool vinCompletionVerified;
  final String checkedAt;
  final String agentMode;
  final String vehicleTitle;
  final DecodedVinVehicle vehicle;
  final List<String> queriedModels;
  final bool hasRecalls;
  final int recallCount;
  final int incompleteCount;
  final int completeCount;
  final int totalModelRecalls;
  final bool parkItUrgent;
  final bool parkOutsideWarning;
  final String verdictHeadline;
  final String geminiSummary;
  final String recommendedAction;
  final List<NhtsaRecallCampaign> recalls;

  VinRecallCheckResult({
    required this.id,
    required this.vin,
    required this.nhtsaUrl,
    this.nhtsaSiteReachable = true,
    this.vinCompletionVerified = true,
    required this.checkedAt,
    this.agentMode = 'gemini',
    required this.vehicleTitle,
    required this.vehicle,
    this.queriedModels = const [],
    required this.hasRecalls,
    required this.recallCount,
    int? incompleteCount,
    int? completeCount,
    this.totalModelRecalls = 0,
    this.parkItUrgent = false,
    this.parkOutsideWarning = false,
    required this.verdictHeadline,
    required this.geminiSummary,
    required this.recommendedAction,
    this.recalls = const [],
  })  : incompleteCount = incompleteCount ??
            (recalls.isNotEmpty
                ? recalls.where((r) => r.isIncomplete).length
                : (hasRecalls ? recallCount : 0)),
        completeCount = completeCount ??
            recalls.where((r) => r.isComplete).length;

  factory VinRecallCheckResult.fromJson(Map<String, dynamic> json) {
    final recallsRaw = (json['recalls'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => NhtsaRecallCampaign.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final vinStr = json['vin']?.toString() ?? '';
    final computedInc = recallsRaw.where((r) => r.isIncomplete).length;
    final computedComp = recallsRaw.where((r) => r.isComplete).length;
    final incCount = (json['incompleteCount'] as num?)?.toInt() ??
        (recallsRaw.isNotEmpty
            ? computedInc
            : ((json['hasRecalls'] == true)
                ? ((json['recallCount'] as num?)?.toInt() ?? 0)
                : 0));
    final compCount = (json['completeCount'] as num?)?.toInt() ?? computedComp;
    final openRecalls = recallsRaw.where((r) => r.isIncomplete).toList();

    return VinRecallCheckResult(
      id: json['id']?.toString() ?? '',
      vin: vinStr,
      nhtsaUrl: json['nhtsaUrl']?.toString() ??
          'https://www.nhtsa.gov/recalls?vin=${Uri.encodeComponent(vinStr)}',
      nhtsaSiteReachable: json['nhtsaSiteReachable'] != false,
      vinCompletionVerified: json['vinCompletionVerified'] != false,
      checkedAt: json['checkedAt']?.toString() ?? '',
      agentMode: json['agentMode']?.toString() ?? 'gemini',
      vehicleTitle: json['vehicleTitle']?.toString() ?? vinStr,
      vehicle: DecodedVinVehicle.fromJson(
        Map<String, dynamic>.from(json['vehicle'] as Map? ?? {'vin': vinStr}),
      ),
      queriedModels: (json['queriedModels'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .where((s) => s.isNotEmpty)
          .toList(),
      hasRecalls: json['hasRecalls'] != null
          ? json['hasRecalls'] == true
          : incCount > 0,
      recallCount: (json['recallCount'] as num?)?.toInt() ?? incCount,
      incompleteCount: incCount,
      completeCount: compCount,
      totalModelRecalls:
          (json['totalModelRecalls'] as num?)?.toInt() ?? recallsRaw.length,
      parkItUrgent: json['parkItUrgent'] == true ||
          openRecalls.any((r) => r.parkIt),
      parkOutsideWarning: json['parkOutsideWarning'] == true ||
          openRecalls.any((r) => r.parkOutSide),
      verdictHeadline: json['verdictHeadline']?.toString() ?? '',
      geminiSummary: json['geminiSummary']?.toString() ?? '',
      recommendedAction: json['recommendedAction']?.toString() ?? '',
      recalls: recallsRaw,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'vin': vin,
        'nhtsaUrl': nhtsaUrl,
        'nhtsaSiteReachable': nhtsaSiteReachable,
        'vinCompletionVerified': vinCompletionVerified,
        'checkedAt': checkedAt,
        'agentMode': agentMode,
        'vehicleTitle': vehicleTitle,
        'vehicle': vehicle.toJson(),
        'queriedModels': queriedModels,
        'hasRecalls': hasRecalls,
        'recallCount': recallCount,
        'incompleteCount': incompleteCount,
        'completeCount': completeCount,
        'totalModelRecalls': totalModelRecalls,
        'parkItUrgent': parkItUrgent,
        'parkOutsideWarning': parkOutsideWarning,
        'verdictHeadline': verdictHeadline,
        'geminiSummary': geminiSummary,
        'recommendedAction': recommendedAction,
        'recalls': recalls.map((r) => r.toJson()).toList(),
      };
}

class RecentVinRecallEntry {
  final String vin;
  final String vehicleTitle;
  final bool hasRecalls;
  final int recallCount;
  final int incompleteCount;
  final int completeCount;
  final String verdictHeadline;
  final String checkedAt;

  const RecentVinRecallEntry({
    required this.vin,
    required this.vehicleTitle,
    required this.hasRecalls,
    required this.recallCount,
    int? incompleteCount,
    this.completeCount = 0,
    this.verdictHeadline = '',
    required this.checkedAt,
  }) : incompleteCount = incompleteCount ?? (hasRecalls ? recallCount : 0);

  factory RecentVinRecallEntry.fromJson(Map<String, dynamic> json) {
    final vinStr = json['vin']?.toString() ?? '';
    final hasRec = json['hasRecalls'] == true;
    final recCount = (json['recallCount'] as num?)?.toInt() ?? 0;
    return RecentVinRecallEntry(
      vin: vinStr,
      vehicleTitle: json['vehicleTitle']?.toString() ?? vinStr,
      hasRecalls: hasRec,
      recallCount: recCount,
      incompleteCount:
          (json['incompleteCount'] as num?)?.toInt() ?? (hasRec ? recCount : 0),
      completeCount: (json['completeCount'] as num?)?.toInt() ?? 0,
      verdictHeadline: json['verdictHeadline']?.toString() ?? '',
      checkedAt: json['checkedAt']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'vin': vin,
        'vehicleTitle': vehicleTitle,
        'hasRecalls': hasRecalls,
        'recallCount': recallCount,
        'incompleteCount': incompleteCount,
        'completeCount': completeCount,
        'verdictHeadline': verdictHeadline,
        'checkedAt': checkedAt,
      };
}

class ExcludedNautilusHybridSummary {
  final String vin;
  final String stockNumber;
  final String title;
  final String trim;
  final int incompleteCount;
  final List<String> activeCampaigns;

  const ExcludedNautilusHybridSummary({
    required this.vin,
    this.stockNumber = '',
    this.title = '2026 Lincoln Nautilus Hybrid',
    this.trim = '',
    this.incompleteCount = 1,
    this.activeCampaigns = const [],
  });

  factory ExcludedNautilusHybridSummary.fromJson(Map<String, dynamic> json) {
    return ExcludedNautilusHybridSummary(
      vin: json['vin']?.toString() ?? '',
      stockNumber: json['stockNumber']?.toString() ?? '',
      title: json['title']?.toString() ?? '2026 Lincoln Nautilus Hybrid',
      trim: json['trim']?.toString() ?? '',
      incompleteCount: (json['incompleteCount'] as num?)?.toInt() ?? 1,
      activeCampaigns: (json['activeCampaigns'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .where((s) => s.isNotEmpty)
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'vin': vin,
        'stockNumber': stockNumber,
        'title': title,
        'trim': trim,
        'incompleteCount': incompleteCount,
        'activeCampaigns': activeCampaigns,
      };
}

class RecallFreeNautilusHybridVehicle {
  final String vin;
  final String stockNumber;
  final String title;
  final int year;
  final String make;
  final String model;
  final String trim;
  final String condition;
  final double? price;
  final double? msrp;
  final String location;
  final int mileage;
  final String drivetrain;
  final String engine;
  final String fuelType;
  final String exteriorColor;
  final String interiorColor;
  final String photoUrl;
  final String listingUrl;
  final String nhtsaUrl;
  final int incompleteCount;
  final int completeCount;
  final bool vinCompletionVerified;
  final String geminiVerificationNote;

  const RecallFreeNautilusHybridVehicle({
    required this.vin,
    this.stockNumber = '',
    required this.title,
    this.year = 2026,
    this.make = 'Lincoln',
    this.model = 'Nautilus',
    this.trim = '',
    this.condition = 'New',
    this.price,
    this.msrp,
    this.location = 'Preston Automotive Group',
    this.mileage = 0,
    this.drivetrain = 'AWD',
    this.engine = '2.0L Turbo Hybrid (FHEV)',
    this.fuelType = 'Gas/Electric Hybrid',
    this.exteriorColor = '',
    this.interiorColor = '',
    this.photoUrl = '',
    this.listingUrl = 'https://www.prestonmotor.com',
    this.nhtsaUrl = 'https://www.nhtsa.gov/recalls',
    this.incompleteCount = 0,
    this.completeCount = 0,
    this.vinCompletionVerified = true,
    this.geminiVerificationNote = '',
  });

  factory RecallFreeNautilusHybridVehicle.fromJson(Map<String, dynamic> json) {
    final vinStr = json['vin']?.toString() ?? '';
    return RecallFreeNautilusHybridVehicle(
      vin: vinStr,
      stockNumber: json['stockNumber']?.toString() ?? '',
      title: json['title']?.toString() ?? '2026 Lincoln Nautilus Hybrid',
      year: (json['year'] as num?)?.toInt() ?? 2026,
      make: json['make']?.toString() ?? 'Lincoln',
      model: json['model']?.toString() ?? 'Nautilus',
      trim: json['trim']?.toString() ?? '',
      condition: json['condition']?.toString() ?? 'New',
      price: (json['price'] as num?)?.toDouble(),
      msrp: (json['msrp'] as num?)?.toDouble(),
      location: json['location']?.toString() ?? 'Preston Automotive Group',
      mileage: (json['mileage'] as num?)?.toInt() ?? 0,
      drivetrain: json['drivetrain']?.toString() ?? 'AWD',
      engine: json['engine']?.toString() ?? '2.0L Turbo Hybrid (FHEV)',
      fuelType: json['fuelType']?.toString() ?? 'Gas/Electric Hybrid',
      exteriorColor: json['exteriorColor']?.toString() ?? '',
      interiorColor: json['interiorColor']?.toString() ?? '',
      photoUrl: json['photoUrl']?.toString() ?? '',
      listingUrl:
          json['listingUrl']?.toString() ?? 'https://www.prestonmotor.com',
      nhtsaUrl: json['nhtsaUrl']?.toString() ??
          'https://www.nhtsa.gov/recalls?vin=${Uri.encodeComponent(vinStr)}',
      incompleteCount: (json['incompleteCount'] as num?)?.toInt() ?? 0,
      completeCount: (json['completeCount'] as num?)?.toInt() ?? 0,
      vinCompletionVerified: json['vinCompletionVerified'] != false,
      geminiVerificationNote:
          json['geminiVerificationNote']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'vin': vin,
        'stockNumber': stockNumber,
        'title': title,
        'year': year,
        'make': make,
        'model': model,
        'trim': trim,
        'condition': condition,
        'price': price,
        'msrp': msrp,
        'location': location,
        'mileage': mileage,
        'drivetrain': drivetrain,
        'engine': engine,
        'fuelType': fuelType,
        'exteriorColor': exteriorColor,
        'interiorColor': interiorColor,
        'photoUrl': photoUrl,
        'listingUrl': listingUrl,
        'nhtsaUrl': nhtsaUrl,
        'incompleteCount': incompleteCount,
        'completeCount': completeCount,
        'vinCompletionVerified': vinCompletionVerified,
        'geminiVerificationNote': geminiVerificationNote,
      };
}

class NautilusHybridRecallScanResult {
  final String checkedAt;
  final String agentMode;
  final String nhtsaReferenceUrl;
  final int total2026NautilusInStock;
  final int totalHybridsInStock;
  final int recallFreeCount;
  final int excludedActiveRecallCount;
  final String geminiSummary;
  final List<RecallFreeNautilusHybridVehicle> recallFreeVehicles;
  final List<ExcludedNautilusHybridSummary> excludedActiveRecallVins;

  const NautilusHybridRecallScanResult({
    required this.checkedAt,
    this.agentMode = 'gemini',
    this.nhtsaReferenceUrl = 'https://www.nhtsa.gov/recalls',
    this.total2026NautilusInStock = 0,
    this.totalHybridsInStock = 0,
    this.recallFreeCount = 0,
    this.excludedActiveRecallCount = 0,
    this.geminiSummary = '',
    this.recallFreeVehicles = const [],
    this.excludedActiveRecallVins = const [],
  });

  factory NautilusHybridRecallScanResult.fromJson(Map<String, dynamic> json) {
    final cleanList = (json['recallFreeVehicles'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map(
          (e) => RecallFreeNautilusHybridVehicle.fromJson(
            Map<String, dynamic>.from(e),
          ),
        )
        .toList();
    final excludedList =
        (json['excludedActiveRecallVins'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map(
              (e) => ExcludedNautilusHybridSummary.fromJson(
                Map<String, dynamic>.from(e),
              ),
            )
            .toList();
    return NautilusHybridRecallScanResult(
      checkedAt: json['checkedAt']?.toString() ?? '',
      agentMode: json['agentMode']?.toString() ?? 'gemini',
      nhtsaReferenceUrl:
          json['nhtsaReferenceUrl']?.toString() ?? 'https://www.nhtsa.gov/recalls',
      total2026NautilusInStock:
          (json['total2026NautilusInStock'] as num?)?.toInt() ?? 0,
      totalHybridsInStock:
          (json['totalHybridsInStock'] as num?)?.toInt() ??
              (cleanList.length + excludedList.length),
      recallFreeCount:
          (json['recallFreeCount'] as num?)?.toInt() ?? cleanList.length,
      excludedActiveRecallCount:
          (json['excludedActiveRecallCount'] as num?)?.toInt() ??
              excludedList.length,
      geminiSummary: json['geminiSummary']?.toString() ?? '',
      recallFreeVehicles: cleanList,
      excludedActiveRecallVins: excludedList,
    );
  }

  Map<String, dynamic> toJson() => {
        'checkedAt': checkedAt,
        'agentMode': agentMode,
        'nhtsaReferenceUrl': nhtsaReferenceUrl,
        'total2026NautilusInStock': total2026NautilusInStock,
        'totalHybridsInStock': totalHybridsInStock,
        'recallFreeCount': recallFreeCount,
        'excludedActiveRecallCount': excludedActiveRecallCount,
        'geminiSummary': geminiSummary,
        'recallFreeVehicles':
            recallFreeVehicles.map((v) => v.toJson()).toList(),
        'excludedActiveRecallVins':
            excludedActiveRecallVins.map((e) => e.toJson()).toList(),
      };
}

class DealerRecallFreeVehicle {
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
  final String engine;
  final String fuelType;
  final String exteriorColor;
  final String interiorColor;
  final String photoUrl;
  final String listingUrl;
  final String nhtsaUrl;
  final int incompleteCount;
  final int completeCount;
  final bool vinCompletionVerified;
  final String verificationNote;

  const DealerRecallFreeVehicle({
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
    this.location = '',
    this.mileage = 0,
    this.drivetrain = '',
    this.engine = '',
    this.fuelType = '',
    this.exteriorColor = '',
    this.interiorColor = '',
    this.photoUrl = '',
    this.listingUrl = '',
    this.nhtsaUrl = '',
    this.incompleteCount = 0,
    this.completeCount = 0,
    this.vinCompletionVerified = true,
    this.verificationNote = '',
  });

  factory DealerRecallFreeVehicle.fromJson(Map<String, dynamic> json) {
    final upgraded = NaturalLanguageVehicleParser.upgradeLincolnVehicleTrimAndTitle(
      Map<String, dynamic>.from(json),
    );
    final vinStr = (upgraded['vin']?.toString() ?? '').trim().toUpperCase();
    return DealerRecallFreeVehicle(
      vin: vinStr,
      stockNumber: (upgraded['stockNumber']?.toString() ?? '').trim(),
      title: (upgraded['title']?.toString() ?? vinStr).trim(),
      year: (upgraded['year'] as num?)?.toInt() ??
          int.tryParse(upgraded['year']?.toString() ?? ''),
      make: (upgraded['make']?.toString() ?? '').trim(),
      model: (upgraded['model']?.toString() ?? '').trim(),
      trim: (upgraded['trim']?.toString() ?? '').trim(),
      condition: (upgraded['condition']?.toString() ?? '').trim(),
      price: (upgraded['price'] as num?)?.toDouble(),
      msrp: (upgraded['msrp'] as num?)?.toDouble(),
      location: (upgraded['location']?.toString() ?? '').trim(),
      mileage: (upgraded['mileage'] as num?)?.toInt() ?? 0,
      drivetrain: (upgraded['drivetrain']?.toString() ?? '').trim(),
      engine: (upgraded['engine']?.toString() ?? '').trim(),
      fuelType: (upgraded['fuelType']?.toString() ?? '').trim(),
      exteriorColor: (upgraded['exteriorColor']?.toString() ?? '').trim(),
      interiorColor: (upgraded['interiorColor']?.toString() ?? '').trim(),
      photoUrl: (upgraded['photoUrl']?.toString() ?? '').trim(),
      listingUrl: (upgraded['listingUrl']?.toString() ?? '').trim(),
      nhtsaUrl: (upgraded['nhtsaUrl']?.toString() ?? '').trim().isNotEmpty
          ? upgraded['nhtsaUrl'].toString().trim()
          : 'https://www.nhtsa.gov/recalls?vin=${Uri.encodeComponent(vinStr)}',
      incompleteCount: (upgraded['incompleteCount'] as num?)?.toInt() ?? 0,
      completeCount: (upgraded['completeCount'] as num?)?.toInt() ?? 0,
      vinCompletionVerified: upgraded['vinCompletionVerified'] != false,
      verificationNote: (upgraded['verificationNote']?.toString() ??
              upgraded['geminiVerificationNote']?.toString() ??
              '')
          .trim(),
    );
  }

  Map<String, dynamic> toJson() => {
        'vin': vin,
        'stockNumber': stockNumber,
        'title': title,
        'year': year,
        'make': make,
        'model': model,
        'trim': trim,
        'condition': condition,
        'price': price,
        'msrp': msrp,
        'location': location,
        'mileage': mileage,
        'drivetrain': drivetrain,
        'engine': engine,
        'fuelType': fuelType,
        'exteriorColor': exteriorColor,
        'interiorColor': interiorColor,
        'photoUrl': photoUrl,
        'listingUrl': listingUrl,
        'nhtsaUrl': nhtsaUrl,
        'incompleteCount': incompleteCount,
        'completeCount': completeCount,
        'vinCompletionVerified': vinCompletionVerified,
        'verificationNote': verificationNote,
      };
}

class DealerInventoryRecallScanResult {
  final String checkedAt;
  final String agentMode;
  final String dealershipName;
  final String websiteUrl;
  final String requestedMake;
  final String requestedModel;
  final String requestedTrim;
  final int totalDealerInventoryScanned;
  final int matchingVehiclesFound;
  final int recallFreeCount;
  final int excludedRecallCount;
  final String summary;
  final List<DealerRecallFreeVehicle> recallFreeVehicles;
  final List<ExcludedNautilusHybridSummary> excludedVehicles;

  const DealerInventoryRecallScanResult({
    required this.checkedAt,
    this.agentMode = 'nhtsa.gov/recalls + vin-live-status',
    required this.dealershipName,
    required this.websiteUrl,
    this.requestedMake = '',
    this.requestedModel = '',
    this.requestedTrim = '',
    this.totalDealerInventoryScanned = 0,
    this.matchingVehiclesFound = 0,
    this.recallFreeCount = 0,
    this.excludedRecallCount = 0,
    this.summary = '',
    this.recallFreeVehicles = const [],
    this.excludedVehicles = const [],
  });

  String get targetCriteriaLabel {
    final parts = <String>[
      if (requestedMake.trim().isNotEmpty) requestedMake.trim(),
      if (requestedModel.trim().isNotEmpty) requestedModel.trim(),
      if (requestedTrim.trim().isNotEmpty) requestedTrim.trim(),
    ];
    return parts.isEmpty ? 'Requested Vehicle' : parts.join(' ');
  }

  factory DealerInventoryRecallScanResult.fromJson(Map<String, dynamic> json) {
    final cleanList = (json['recallFreeVehicles'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((e) => DealerRecallFreeVehicle.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final excludedList = ((json['excludedVehicles'] ??
                json['excludedActiveRecallVins']) as List<dynamic>? ??
            const [])
        .whereType<Map>()
        .map(
          (e) => ExcludedNautilusHybridSummary.fromJson(
            Map<String, dynamic>.from(e),
          ),
        )
        .toList();
    return DealerInventoryRecallScanResult(
      checkedAt: json['checkedAt']?.toString() ?? '',
      agentMode: json['agentMode']?.toString() ??
          'nhtsa.gov/recalls + vin-live-status',
      dealershipName: json['dealershipName']?.toString() ?? '',
      websiteUrl: json['websiteUrl']?.toString() ?? '',
      requestedMake: json['requestedMake']?.toString() ?? '',
      requestedModel: json['requestedModel']?.toString() ?? '',
      requestedTrim: json['requestedTrim']?.toString() ?? '',
      totalDealerInventoryScanned:
          (json['totalDealerInventoryScanned'] as num?)?.toInt() ?? 0,
      matchingVehiclesFound: (json['matchingVehiclesFound'] as num?)?.toInt() ??
          (cleanList.length + excludedList.length),
      recallFreeCount:
          (json['recallFreeCount'] as num?)?.toInt() ?? cleanList.length,
      excludedRecallCount:
          (json['excludedRecallCount'] as num?)?.toInt() ?? excludedList.length,
      summary: json['summary']?.toString() ??
          json['geminiSummary']?.toString() ??
          '',
      recallFreeVehicles: cleanList,
      excludedVehicles: excludedList,
    );
  }

  Map<String, dynamic> toJson() => {
        'checkedAt': checkedAt,
        'agentMode': agentMode,
        'dealershipName': dealershipName,
        'websiteUrl': websiteUrl,
        'requestedMake': requestedMake,
        'requestedModel': requestedModel,
        'requestedTrim': requestedTrim,
        'totalDealerInventoryScanned': totalDealerInventoryScanned,
        'matchingVehiclesFound': matchingVehiclesFound,
        'recallFreeCount': recallFreeCount,
        'excludedRecallCount': excludedRecallCount,
        'summary': summary,
        'recallFreeVehicles': recallFreeVehicles.map((v) => v.toJson()).toList(),
        'excludedVehicles': excludedVehicles.map((e) => e.toJson()).toList(),
      };
}

class DocumentExtractedVehicleProfile {
  final String condition;
  final int? year;
  final int? minYear;
  final int? maxYear;
  final String make;
  final String model;
  final String trim;
  final String bodyCategory;
  final String doors;
  final String cabStyle;
  final String bedLength;
  final String drivetrain;
  final String powertrain;
  final String engineSpec;
  final double? targetPrice;
  final int? maxMileage;
  final String exteriorColor;
  final String interiorColor;
  final List<String> keyFeatures;
  final List<Map<String, String>> equivalentPrestonModels;

  const DocumentExtractedVehicleProfile({
    this.condition = 'Any',
    this.year,
    this.minYear,
    this.maxYear,
    this.make = '',
    this.model = '',
    this.trim = '',
    this.bodyCategory = 'SUV / Crossover',
    this.doors = '',
    this.cabStyle = '',
    this.bedLength = '',
    this.drivetrain = 'Any',
    this.powertrain = 'Any',
    this.engineSpec = '',
    this.targetPrice,
    this.maxMileage,
    this.exteriorColor = '',
    this.interiorColor = '',
    this.keyFeatures = const [],
    this.equivalentPrestonModels = const [],
  });

  factory DocumentExtractedVehicleProfile.fromJson(Map<String, dynamic> json) {
    final equivRaw = json['equivalentPrestonModels'] as List<dynamic>? ?? const [];
    final equivParsed = <Map<String, String>>[];
    for (final item in equivRaw) {
      if (item is Map) {
        final mk = (item['make']?.toString() ?? '').trim();
        final md = (item['model']?.toString() ?? '').trim();
        if (mk.isNotEmpty || md.isNotEmpty) {
          equivParsed.add({'make': mk, 'model': md});
        }
      }
    }
    return DocumentExtractedVehicleProfile(
      condition: json['condition']?.toString() ?? 'Any',
      year: (json['year'] as num?)?.toInt(),
      minYear: (json['minYear'] as num?)?.toInt(),
      maxYear: (json['maxYear'] as num?)?.toInt(),
      make: json['make']?.toString() ?? '',
      model: json['model']?.toString() ?? '',
      trim: json['trim']?.toString() ?? '',
      bodyCategory: json['bodyCategory']?.toString() ?? 'SUV / Crossover',
      doors: json['doors']?.toString() ?? '',
      cabStyle: json['cabStyle']?.toString() ?? '',
      bedLength: json['bedLength']?.toString() ?? '',
      drivetrain: json['drivetrain']?.toString() ?? 'Any',
      powertrain: json['powertrain']?.toString() ?? 'Any',
      engineSpec: json['engineSpec']?.toString() ?? '',
      targetPrice: (json['targetPrice'] as num?)?.toDouble(),
      maxMileage: (json['maxMileage'] as num?)?.toInt(),
      exteriorColor: json['exteriorColor']?.toString() ?? '',
      interiorColor: json['interiorColor']?.toString() ?? '',
      keyFeatures: (json['keyFeatures'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .where((s) => s.isNotEmpty)
          .toList(),
      equivalentPrestonModels: equivParsed,
    );
  }

  Map<String, dynamic> toJson() => {
        'condition': condition,
        'year': year,
        'minYear': minYear,
        'maxYear': maxYear,
        'make': make,
        'model': model,
        'trim': trim,
        'bodyCategory': bodyCategory,
        'doors': doors,
        'cabStyle': cabStyle,
        'bedLength': bedLength,
        'drivetrain': drivetrain,
        'powertrain': powertrain,
        'engineSpec': engineSpec,
        'targetPrice': targetPrice,
        'maxMileage': maxMileage,
        'exteriorColor': exteriorColor,
        'interiorColor': interiorColor,
        'keyFeatures': keyFeatures,
        'equivalentPrestonModels': equivalentPrestonModels,
      };
}

class EquivalentVehicleMatch {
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
  final String engine;
  final String fuelType;
  final String exteriorColor;
  final String interiorColor;
  final String photoUrl;
  final String listingUrl;
  final int similarityScore;
  final String matchTier;
  final String whyEquivalent;
  final List<String> matchingHighlights;
  final List<String> keyDifferences;

  const EquivalentVehicleMatch({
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
    this.location = 'Preston Automotive Group',
    this.mileage = 0,
    this.drivetrain = '',
    this.engine = '',
    this.fuelType = '',
    this.exteriorColor = '',
    this.interiorColor = '',
    this.photoUrl = '',
    this.listingUrl = 'https://www.prestonmotor.com',
    this.similarityScore = 88,
    this.matchTier = 'Closest Equivalent',
    this.whyEquivalent = '',
    this.matchingHighlights = const [],
    this.keyDifferences = const [],
  });

  factory EquivalentVehicleMatch.fromJson(Map<String, dynamic> json) {
    return EquivalentVehicleMatch(
      vin: json['vin']?.toString() ?? '',
      stockNumber: json['stockNumber']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      year: (json['year'] as num?)?.toInt(),
      make: json['make']?.toString() ?? '',
      model: json['model']?.toString() ?? '',
      trim: json['trim']?.toString() ?? '',
      condition: json['condition']?.toString() ?? '',
      price: (json['price'] as num?)?.toDouble(),
      msrp: (json['msrp'] as num?)?.toDouble(),
      location: json['location']?.toString() ?? 'Preston Automotive Group',
      mileage: (json['mileage'] as num?)?.toInt() ?? 0,
      drivetrain: json['drivetrain']?.toString() ?? '',
      engine: json['engine']?.toString() ?? '',
      fuelType: json['fuelType']?.toString() ?? '',
      exteriorColor: json['exteriorColor']?.toString() ?? '',
      interiorColor: json['interiorColor']?.toString() ?? '',
      photoUrl: json['photoUrl']?.toString() ?? '',
      listingUrl:
          json['listingUrl']?.toString() ?? 'https://www.prestonmotor.com',
      similarityScore: (json['similarityScore'] as num?)?.toInt() ?? 88,
      matchTier: json['matchTier']?.toString() ?? 'Closest Equivalent',
      whyEquivalent: json['whyEquivalent']?.toString() ?? '',
      matchingHighlights:
          (json['matchingHighlights'] as List<dynamic>? ?? const [])
              .map((e) => e.toString())
              .where((s) => s.isNotEmpty)
              .toList(),
      keyDifferences: (json['keyDifferences'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .where((s) => s.isNotEmpty)
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'vin': vin,
        'stockNumber': stockNumber,
        'title': title,
        'year': year,
        'make': make,
        'model': model,
        'trim': trim,
        'condition': condition,
        'price': price,
        'msrp': msrp,
        'location': location,
        'mileage': mileage,
        'drivetrain': drivetrain,
        'engine': engine,
        'fuelType': fuelType,
        'exteriorColor': exteriorColor,
        'interiorColor': interiorColor,
        'photoUrl': photoUrl,
        'listingUrl': listingUrl,
        'similarityScore': similarityScore,
        'matchTier': matchTier,
        'whyEquivalent': whyEquivalent,
        'matchingHighlights': matchingHighlights,
        'keyDifferences': keyDifferences,
      };
}

class DocumentEquivalentSearchResult {
  final String fileName;
  final String mimeType;
  final String analyzedAt;
  final String agentMode;
  final int totalInventoryScanned;
  final String documentSummary;
  final String overallSummary;
  final String extractedGuestName;
  final DocumentExtractedVehicleProfile referenceVehicle;
  final List<EquivalentVehicleMatch> equivalents;

  const DocumentEquivalentSearchResult({
    required this.fileName,
    this.mimeType = 'application/octet-stream',
    required this.analyzedAt,
    this.agentMode = 'gemini',
    this.totalInventoryScanned = 0,
    this.documentSummary = '',
    this.overallSummary = '',
    this.extractedGuestName = '',
    this.referenceVehicle = const DocumentExtractedVehicleProfile(),
    this.equivalents = const [],
  });

  factory DocumentEquivalentSearchResult.fromJson(Map<String, dynamic> json) {
    return DocumentEquivalentSearchResult(
      fileName: json['fileName']?.toString() ?? 'uploaded-document',
      mimeType: json['mimeType']?.toString() ?? 'application/octet-stream',
      analyzedAt: json['analyzedAt']?.toString() ?? '',
      agentMode: json['agentMode']?.toString() ?? 'gemini',
      totalInventoryScanned:
          (json['totalInventoryScanned'] as num?)?.toInt() ?? 0,
      documentSummary: json['documentSummary']?.toString() ?? '',
      overallSummary: json['overallSummary']?.toString() ?? '',
      extractedGuestName: json['extractedGuestName']?.toString() ?? '',
      referenceVehicle: DocumentExtractedVehicleProfile.fromJson(
        Map<String, dynamic>.from(
          json['referenceVehicle'] as Map? ?? const {},
        ),
      ),
      equivalents: (json['equivalents'] as List<dynamic>? ?? const [])
          .whereType<Map>()
          .map(
            (e) => EquivalentVehicleMatch.fromJson(
              Map<String, dynamic>.from(e),
            ),
          )
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'fileName': fileName,
        'mimeType': mimeType,
        'analyzedAt': analyzedAt,
        'agentMode': agentMode,
        'totalInventoryScanned': totalInventoryScanned,
        'documentSummary': documentSummary,
        'overallSummary': overallSummary,
        'extractedGuestName': extractedGuestName,
        'referenceVehicle': referenceVehicle.toJson(),
        'equivalents': equivalents.map((e) => e.toJson()).toList(),
      };
}

class WindowStickerOptionItem {
  final String code;
  final String description;
  final double? price;

  const WindowStickerOptionItem({
    this.code = '',
    required this.description,
    this.price,
  });

  factory WindowStickerOptionItem.fromJson(Map<String, dynamic> json) {
    return WindowStickerOptionItem(
      code: json['code']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      price: (json['price'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toJson() => {
        'code': code,
        'description': description,
        'price': price,
      };
}

class RecentWindowStickerEntry {
  final String vin;
  final int? year;
  final String make;
  final String model;
  final String trim;
  final String vehicleTitle;
  final String pulledAt;
  final String pdfUrl;
  final String ipacketViewerUrl;
  final double? totalMsrp;

  const RecentWindowStickerEntry({
    required this.vin,
    this.year,
    this.make = '',
    this.model = '',
    this.trim = '',
    this.vehicleTitle = '',
    this.pulledAt = '',
    this.pdfUrl = '',
    this.ipacketViewerUrl = '',
    this.totalMsrp,
  });

  String get displayTitle {
    if (vehicleTitle.trim().isNotEmpty) return vehicleTitle.trim();
    final parts = [
      if (year != null) '$year',
      if (make.trim().isNotEmpty) make.trim(),
      if (model.trim().isNotEmpty) model.trim(),
      if (trim.trim().isNotEmpty) trim.trim(),
    ];
    return parts.isEmpty ? vin : parts.join(' ');
  }

  factory RecentWindowStickerEntry.fromJson(Map<String, dynamic> json) {
    return RecentWindowStickerEntry(
      vin: (json['vin']?.toString() ?? '').toUpperCase().trim(),
      year: (json['year'] as num?)?.toInt(),
      make: json['make']?.toString() ?? '',
      model: json['model']?.toString() ?? '',
      trim: json['trim']?.toString() ?? '',
      vehicleTitle: json['vehicleTitle']?.toString() ?? '',
      pulledAt: json['pulledAt']?.toString() ?? '',
      pdfUrl: json['pdfUrl']?.toString() ?? '',
      ipacketViewerUrl: json['ipacketViewerUrl']?.toString() ?? '',
      totalMsrp: (json['totalMsrp'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toJson() => {
        'vin': vin,
        'year': year,
        'make': make,
        'model': model,
        'trim': trim,
        'vehicleTitle': vehicleTitle,
        'pulledAt': pulledAt,
        'pdfUrl': pdfUrl,
        'ipacketViewerUrl': ipacketViewerUrl,
        'totalMsrp': totalMsrp,
      };
}

class WindowStickerResult {
  final String vin;
  final String portalUrl;
  final String accountEmail;
  final String pulledAt;
  final int? year;
  final String make;
  final String model;
  final String trim;
  final String vehicleTitle;
  final String bodyStyle;
  final String exteriorColor;
  final String interiorColor;
  final String engine;
  final String transmission;
  final String drivetrain;
  final int? cityMpg;
  final int? highwayMpg;
  final int? combinedMpg;
  final double? baseMsrp;
  final double? optionsTotal;
  final double? destinationCharge;
  final double? totalMsrp;
  final List<WindowStickerOptionItem> packagesAndOptions;
  final List<String> standardHighlights;
  final String warrantySummary;
  final String salesSummary;
  final String pdfUrl;
  final String ipacketViewerUrl;
  final String buildDataUrl;
  final String inlineServerPdfUrl;
  final String fileName;
  final int pdfSizeBytes;
  final String pdfBase64;
  final bool geminiAnalyzed;
  final bool geminiToolInvoked;

  const WindowStickerResult({
    required this.vin,
    this.portalUrl = 'https://dpapp.autoipacket.com/stickerpull',
    this.accountEmail = 'oonyeador@prestonmotor.com',
    this.pulledAt = '',
    this.year,
    this.make = '',
    this.model = '',
    this.trim = '',
    this.vehicleTitle = '',
    this.bodyStyle = '',
    this.exteriorColor = '',
    this.interiorColor = '',
    this.engine = '',
    this.transmission = '',
    this.drivetrain = '',
    this.cityMpg,
    highwayMpg,
    this.combinedMpg,
    this.baseMsrp,
    this.optionsTotal,
    this.destinationCharge,
    this.totalMsrp,
    this.packagesAndOptions = const [],
    this.standardHighlights = const [],
    this.warrantySummary = '',
    this.salesSummary = '',
    this.pdfUrl = '',
    this.ipacketViewerUrl = '',
    this.buildDataUrl = '',
    this.inlineServerPdfUrl = '',
    this.fileName = '',
    this.pdfSizeBytes = 0,
    this.pdfBase64 = '',
    this.geminiAnalyzed = false,
    this.geminiToolInvoked = false,
  }) : highwayMpg = highwayMpg as int?;

  String get displayTitle {
    if (vehicleTitle.trim().isNotEmpty) return vehicleTitle.trim();
    final parts = [
      if (year != null) '$year',
      if (make.trim().isNotEmpty) make.trim(),
      if (model.trim().isNotEmpty) model.trim(),
      if (trim.trim().isNotEmpty) trim.trim(),
    ];
    return parts.isEmpty ? 'VIN $vin' : parts.join(' ');
  }

  bool get hasFuelEconomy =>
      cityMpg != null || highwayMpg != null || combinedMpg != null;

  bool get hasPricingBreakdown =>
      baseMsrp != null ||
      optionsTotal != null ||
      destinationCharge != null ||
      totalMsrp != null;

  factory WindowStickerResult.fromJson(Map<String, dynamic> json) {
    return WindowStickerResult(
      vin: (json['vin']?.toString() ?? '').toUpperCase().trim(),
      portalUrl: json['portalUrl']?.toString() ??
          'https://dpapp.autoipacket.com/stickerpull',
      accountEmail:
          json['accountEmail']?.toString() ?? 'oonyeador@prestonmotor.com',
      pulledAt: json['pulledAt']?.toString() ?? '',
      year: (json['year'] as num?)?.toInt(),
      make: json['make']?.toString() ?? '',
      model: json['model']?.toString() ?? '',
      trim: json['trim']?.toString() ?? '',
      vehicleTitle: json['vehicleTitle']?.toString() ?? '',
      bodyStyle: json['bodyStyle']?.toString() ?? '',
      exteriorColor: json['exteriorColor']?.toString() ?? '',
      interiorColor: json['interiorColor']?.toString() ?? '',
      engine: json['engine']?.toString() ?? '',
      transmission: json['transmission']?.toString() ?? '',
      drivetrain: json['drivetrain']?.toString() ?? '',
      cityMpg: (json['cityMpg'] as num?)?.toInt(),
      highwayMpg: (json['highwayMpg'] as num?)?.toInt(),
      combinedMpg: (json['combinedMpg'] as num?)?.toInt(),
      baseMsrp: (json['baseMsrp'] as num?)?.toDouble(),
      optionsTotal: (json['optionsTotal'] as num?)?.toDouble(),
      destinationCharge: (json['destinationCharge'] as num?)?.toDouble(),
      totalMsrp: (json['totalMsrp'] as num?)?.toDouble(),
      packagesAndOptions:
          (json['packagesAndOptions'] as List<dynamic>? ?? const [])
              .whereType<Map>()
              .map(
                (e) => WindowStickerOptionItem.fromJson(
                  Map<String, dynamic>.from(e),
                ),
              )
              .toList(),
      standardHighlights:
          (json['standardHighlights'] as List<dynamic>? ?? const [])
              .map((e) => e.toString().trim())
              .where((s) => s.isNotEmpty)
              .toList(),
      warrantySummary: json['warrantySummary']?.toString() ?? '',
      salesSummary: json['salesSummary']?.toString() ?? '',
      pdfUrl: json['pdfUrl']?.toString() ?? '',
      ipacketViewerUrl: json['ipacketViewerUrl']?.toString() ?? '',
      buildDataUrl: json['buildDataUrl']?.toString() ?? '',
      inlineServerPdfUrl: json['inlineServerPdfUrl']?.toString() ?? '',
      fileName: json['fileName']?.toString() ?? '',
      pdfSizeBytes: (json['pdfSizeBytes'] as num?)?.toInt() ?? 0,
      pdfBase64: json['pdfBase64']?.toString() ?? '',
      geminiAnalyzed: json['geminiAnalyzed'] == true,
      geminiToolInvoked: json['geminiToolInvoked'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'vin': vin,
        'portalUrl': portalUrl,
        'accountEmail': accountEmail,
        'pulledAt': pulledAt,
        'year': year,
        'make': make,
        'model': model,
        'trim': trim,
        'vehicleTitle': vehicleTitle,
        'bodyStyle': bodyStyle,
        'exteriorColor': exteriorColor,
        'interiorColor': interiorColor,
        'engine': engine,
        'transmission': transmission,
        'drivetrain': drivetrain,
        'cityMpg': cityMpg,
        'highwayMpg': highwayMpg,
        'combinedMpg': combinedMpg,
        'baseMsrp': baseMsrp,
        'optionsTotal': optionsTotal,
        'destinationCharge': destinationCharge,
        'totalMsrp': totalMsrp,
        'packagesAndOptions':
            packagesAndOptions.map((e) => e.toJson()).toList(),
        'standardHighlights': standardHighlights,
        'warrantySummary': warrantySummary,
        'salesSummary': salesSummary,
        'pdfUrl': pdfUrl,
        'ipacketViewerUrl': ipacketViewerUrl,
        'buildDataUrl': buildDataUrl,
        'inlineServerPdfUrl': inlineServerPdfUrl,
        'fileName': fileName,
        'pdfSizeBytes': pdfSizeBytes,
        'pdfBase64': pdfBase64,
        'geminiAnalyzed': geminiAnalyzed,
        'geminiToolInvoked': geminiToolInvoked,
      };
}

class ThirdPartySearchResult {
  final String websiteUrl;
  final String dealershipName;
  final int totalInventoryScanned;
  final List<VehicleMatch> matches;
  final String summary;

  const ThirdPartySearchResult({
    required this.websiteUrl,
    required this.dealershipName,
    required this.totalInventoryScanned,
    required this.matches,
    required this.summary,
  });

  factory ThirdPartySearchResult.fromJson(Map<String, dynamic> json) {
    final rawMatches = json['matches'] as List<dynamic>? ?? const [];
    return ThirdPartySearchResult(
      websiteUrl: json['websiteUrl']?.toString() ?? '',
      dealershipName: json['dealershipName']?.toString() ?? 'External Dealership',
      totalInventoryScanned:
          (json['totalInventoryScanned'] as num?)?.toInt() ?? 0,
      matches: rawMatches
          .whereType<Map>()
          .map((e) => VehicleMatch.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      summary: json['summary']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'websiteUrl': websiteUrl,
        'dealershipName': dealershipName,
        'totalInventoryScanned': totalInventoryScanned,
        'matches': matches.map((m) => m.toJson()).toList(),
        'summary': summary,
      };
}

class InventoryQueryHelper {
  InventoryQueryHelper._();

  static final RegExp _leadingLabelRegex = RegExp(
    r'^\s*(?:vin\s*(?:number|#|no\.?)?|stock\s*(?:number|#|no\.?)?|stk\s*(?:number|#|no\.?)?)\s*[:#\-]?\s*',
    caseSensitive: false,
  );
  static final RegExp _embeddedVinRegex = RegExp(r'\b([A-HJ-NPR-Z0-9]{17})\b');

  /// Normalizes a raw VIN or Stock Number input (stripping prefixes like `VIN:`,
  /// `Stock #`, `#`, spaces, and extracting an embedded 17-character VIN if pasted).
  static ({String cleanQuery, String cleanAlnum, String queryType})
      normalizeQuery(String rawQuery) {
    var trimmed = rawQuery.trim();
    if (trimmed.isEmpty) {
      throw Exception('Please enter a VIN number or Stock Number to search.');
    }

    final upperRaw = trimmed.toUpperCase();
    final embeddedVin = _embeddedVinRegex.firstMatch(upperRaw)?.group(1);
    if (embeddedVin != null &&
        RegExp(r'[A-Z]').hasMatch(embeddedVin) &&
        RegExp(r'[0-9]').hasMatch(embeddedVin)) {
      return (
        cleanQuery: embeddedVin,
        cleanAlnum: embeddedVin,
        queryType: 'vin',
      );
    }

    var stripped = trimmed.replaceFirst(_leadingLabelRegex, '').trim();
    stripped = stripped.replaceFirst(RegExp(r'^#+'), '').trim();
    final cleanQuery =
        stripped.replaceAll(RegExp(r'\s+'), '').toUpperCase();
    final cleanAlnum =
        cleanQuery.replaceAll(RegExp(r'[^A-Z0-9]'), '');

    if (cleanAlnum.length < 2) {
      throw Exception(
        'Please enter a valid VIN or Stock Number (at least 2 alphanumeric characters).',
      );
    }

    final isFullVin = cleanAlnum.length == 17 &&
        RegExp(r'^[A-HJ-NPR-Z0-9]{17}$').hasMatch(cleanAlnum) &&
        RegExp(r'[A-Z]').hasMatch(cleanAlnum) &&
        RegExp(r'[0-9]').hasMatch(cleanAlnum);

    return (
      cleanQuery: isFullVin ? cleanAlnum : cleanQuery,
      cleanAlnum: cleanAlnum,
      queryType: isFullVin ? 'vin' : 'stock_or_vin',
    );
  }

  /// Checks whether a candidate vehicle's `vin` or `stockNumber` matches [cleanAlnum].
  /// Returns `'vin'`, `'stock'`, or `null` if not a match.
  static String? matchTypeForVehicle({
    required String vin,
    required String stockNumber,
    required String cleanAlnum,
  }) {
    if (cleanAlnum.isEmpty) return null;
    final normVin =
        vin.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    final normStock =
        stockNumber.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

    if (normVin.isNotEmpty && normVin == cleanAlnum) {
      return 'vin';
    }
    if (normStock.isNotEmpty && normStock == cleanAlnum) {
      return 'stock';
    }
    // Support last-6-to-16 VIN suffix lookup (common lot shorthand: last 8 of VIN)
    if (cleanAlnum.length >= 6 &&
        cleanAlnum.length < 17 &&
        normVin.length == 17 &&
        normVin.endsWith(cleanAlnum)) {
      return 'vin';
    }
    return null;
  }

  /// Cleans an optional VIN or Stock Number input without throwing when blank.
  static String cleanOptionalVinOrStock(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    try {
      return normalizeQuery(trimmed).cleanQuery;
    } catch (_) {
      return trimmed.toUpperCase();
    }
  }

  /// Formats a human-readable label (`VIN 1FTFW1E8...` or `Stock #F260104`) for a specific target.
  static String formatSpecificVinOrStockLabel(String raw) {
    final clean = cleanOptionalVinOrStock(raw);
    if (clean.isEmpty) return '';
    final alnum = clean.replaceAll(RegExp(r'[^A-Z0-9]'), '');
    final isFullVin = alnum.length == 17 &&
        RegExp(r'^[A-HJ-NPR-Z0-9]{17}$').hasMatch(alnum) &&
        RegExp(r'[A-Z]').hasMatch(alnum) &&
        RegExp(r'[0-9]').hasMatch(alnum);
    if (isFullVin) return 'VIN $alnum';
    return 'Stock #$clean';
  }
}

class InventoryLookupResult {
  final String query;
  final String queryType;
  final String naturalLanguageQuery;
  final List<String> parsedCriteriaChips;
  final bool isExternalDealer;
  final String dealershipName;
  final String websiteUrl;
  final String searchedAt;
  final int totalInventoryScanned;
  final List<VehicleMatch> vehicles;
  final String summary;

  const InventoryLookupResult({
    required this.query,
    required this.queryType,
    this.naturalLanguageQuery = '',
    this.parsedCriteriaChips = const [],
    required this.isExternalDealer,
    required this.dealershipName,
    required this.websiteUrl,
    required this.searchedAt,
    required this.totalInventoryScanned,
    required this.vehicles,
    required this.summary,
  });

  String get websiteHostLabel {
    final uri = Uri.tryParse(websiteUrl.trim());
    final host = (uri?.host ?? '').trim().toLowerCase();
    if (host.isEmpty) {
      return isExternalDealer ? websiteUrl.trim() : 'prestonmotor.com';
    }
    return host.startsWith('www.') ? host.substring(4) : host;
  }

  factory InventoryLookupResult.fromJson(Map<String, dynamic> json) {
    final rawVehicles = (json['vehicles'] ?? json['matches']) as List<dynamic>? ?? const [];
    final rawChips = json['parsedCriteriaChips'] as List<dynamic>? ?? const [];
    return InventoryLookupResult(
      query: json['query']?.toString() ?? '',
      queryType: json['queryType']?.toString() ?? 'vin',
      naturalLanguageQuery: json['naturalLanguageQuery']?.toString() ?? '',
      parsedCriteriaChips: rawChips
          .map((c) => c.toString().trim())
          .where((c) => c.isNotEmpty)
          .toList(),
      isExternalDealer: json['isExternalDealer'] == true,
      dealershipName:
          json['dealershipName']?.toString() ?? 'Preston Automotive Group',
      websiteUrl:
          json['websiteUrl']?.toString() ?? 'https://www.prestonmotor.com',
      searchedAt: json['searchedAt']?.toString() ?? '',
      totalInventoryScanned:
          (json['totalInventoryScanned'] as num?)?.toInt() ?? 0,
      vehicles: rawVehicles
          .whereType<Map>()
          .map((e) => VehicleMatch.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      summary: json['summary']?.toString() ?? '',
    );
  }

      Map<String, dynamic> toJson() => {
        'query': query,
        'queryType': queryType,
        'naturalLanguageQuery': naturalLanguageQuery,
        'parsedCriteriaChips': parsedCriteriaChips,
        'isExternalDealer': isExternalDealer,
        'dealershipName': dealershipName,
        'websiteUrl': websiteUrl,
        'searchedAt': searchedAt,
        'totalInventoryScanned': totalInventoryScanned,
        'vehicles': vehicles.map((v) => v.toJson()).toList(),
        'summary': summary,
      };
}

class AutoCheckGlanceItem {
  final String category;
  final String status;
  final String detail;
  final bool passed;

  const AutoCheckGlanceItem({
    required this.category,
    required this.status,
    this.detail = '',
    this.passed = true,
  });

  factory AutoCheckGlanceItem.fromJson(Map<String, dynamic> json) {
    return AutoCheckGlanceItem(
      category: json['category']?.toString() ?? '',
      status: json['status']?.toString() ?? '',
      detail: json['detail']?.toString() ?? '',
      passed: json['passed'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
        'category': category,
        'status': status,
        'detail': detail,
        'passed': passed,
      };
}

class AutoCheckHistoryEvent {
  final String eventDate;
  final String location;
  final String odometer;
  final String dataSource;
  final String details;

  const AutoCheckHistoryEvent({
    this.eventDate = '',
    this.location = '',
    this.odometer = '',
    this.dataSource = '',
    this.details = '',
  });

  factory AutoCheckHistoryEvent.fromJson(Map<String, dynamic> json) {
    return AutoCheckHistoryEvent(
      eventDate: json['eventDate']?.toString() ?? '',
      location: json['location']?.toString() ?? '',
      odometer: json['odometer']?.toString() ?? '',
      dataSource: json['dataSource']?.toString() ?? '',
      details: json['details']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'eventDate': eventDate,
        'location': location,
        'odometer': odometer,
        'dataSource': dataSource,
        'details': details,
      };
}

class RecentAutoCheckEntry {
  final String vin;
  final String stockNumber;
  final String queryUsed;
  final int? year;
  final String make;
  final String model;
  final String trim;
  final String vehicleTitle;
  final String storeName;
  final int? autoCheckScore;
  final int? ownerCount;
  final String accidentStatus;
  final String pulledAt;
  final String reportUrl;

  const RecentAutoCheckEntry({
    required this.vin,
    this.stockNumber = '',
    this.queryUsed = '',
    this.year,
    this.make = '',
    this.model = '',
    this.trim = '',
    this.vehicleTitle = '',
    this.storeName = '',
    this.autoCheckScore,
    this.ownerCount,
    this.accidentStatus = '',
    this.pulledAt = '',
    this.reportUrl = '',
  });

  String get displayTitle {
    if (vehicleTitle.trim().isNotEmpty) return vehicleTitle.trim();
    final parts = [
      if (year != null) '$year',
      if (make.trim().isNotEmpty) make.trim(),
      if (model.trim().isNotEmpty) model.trim(),
      if (trim.trim().isNotEmpty) trim.trim(),
    ];
    if (parts.isNotEmpty) return parts.join(' ');
    return stockNumber.trim().isNotEmpty ? 'Stock #$stockNumber' : 'VIN $vin';
  }

  factory RecentAutoCheckEntry.fromJson(Map<String, dynamic> json) {
    return RecentAutoCheckEntry(
      vin: (json['vin']?.toString() ?? '').toUpperCase().trim(),
      stockNumber: (json['stockNumber']?.toString() ?? '').trim(),
      queryUsed: (json['queryUsed']?.toString() ?? '').trim(),
      year: (json['year'] as num?)?.toInt(),
      make: json['make']?.toString() ?? '',
      model: json['model']?.toString() ?? '',
      trim: json['trim']?.toString() ?? '',
      vehicleTitle: json['vehicleTitle']?.toString() ?? '',
      storeName: json['storeName']?.toString() ?? '',
      autoCheckScore: (json['autoCheckScore'] as num?)?.toInt(),
      ownerCount: (json['ownerCount'] as num?)?.toInt(),
      accidentStatus: json['accidentStatus']?.toString() ?? '',
      pulledAt: json['pulledAt']?.toString() ?? '',
      reportUrl: json['reportUrl']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'vin': vin,
        'stockNumber': stockNumber,
        'queryUsed': queryUsed,
        'year': year,
        'make': make,
        'model': model,
        'trim': trim,
        'vehicleTitle': vehicleTitle,
        'storeName': storeName,
        'autoCheckScore': autoCheckScore,
        'ownerCount': ownerCount,
        'accidentStatus': accidentStatus,
        'pulledAt': pulledAt,
        'reportUrl': reportUrl,
      };
}

class AutoCheckReportResult {
  final String vin;
  final String stockNumber;
  final String queryUsed;
  final String queryType;
  final int? vehicleId;
  final String portalUrl;
  final String accountEmail;
  final String pulledAt;
  final String reportRunAt;
  final int? year;
  final String make;
  final String model;
  final String trim;
  final String vehicleTitle;
  final String storeName;
  final String condition;
  final double? price;
  final int? mileage;
  final String exteriorColor;
  final String interiorColor;
  final String engine;
  final String transmission;
  final String drivetrain;
  final String vehicleClass;
  final String countryOfAssembly;
  final String estimatedInService;
  final String lastReportedOdometer;
  final String vehicleUsage;
  final int? autoCheckScore;
  final int? similarScoreMin;
  final int? similarScoreMax;
  final int? fiveYearOutlookPercent;
  final bool buybackProtectionEligible;
  final int? ownerCount;
  final String titleBrandStatus;
  final String accidentDamageStatus;
  final String openRecallStatus;
  final String odometerStatus;
  final String serviceRecordsSummary;
  final List<AutoCheckGlanceItem> atAGlanceChecks;
  final List<AutoCheckHistoryEvent> historyEvents;
  final String salesSummary;
  final String reportUrl;
  final String msrpPdfUrl;
  final String inlineServerReportUrl;
  final String fileName;
  final String reportHtml;
  final String pdfBase64;
  final int reportSizeBytes;
  final bool geminiAnalyzed;
  final bool geminiToolInvoked;

  const AutoCheckReportResult({
    required this.vin,
    this.stockNumber = '',
    this.queryUsed = '',
    this.queryType = 'vin',
    this.vehicleId,
    this.portalUrl = 'https://dpapp.autoipacket.com',
    this.accountEmail = 'oonyeador@prestonmotor.com',
    this.pulledAt = '',
    this.reportRunAt = '',
    this.year,
    this.make = '',
    this.model = '',
    this.trim = '',
    this.vehicleTitle = '',
    this.storeName = '',
    this.condition = '',
    this.price,
    this.mileage,
    this.exteriorColor = '',
    this.interiorColor = '',
    this.engine = '',
    this.transmission = '',
    this.drivetrain = '',
    this.vehicleClass = '',
    this.countryOfAssembly = '',
    this.estimatedInService = '',
    this.lastReportedOdometer = '',
    this.vehicleUsage = '',
    this.autoCheckScore,
    this.similarScoreMin,
    this.similarScoreMax,
    this.fiveYearOutlookPercent,
    this.buybackProtectionEligible = false,
    this.ownerCount,
    this.titleBrandStatus = 'Clean',
    this.accidentDamageStatus = 'No Accidents or Damage Reported',
    this.openRecallStatus = 'No Open Recalls',
    this.odometerStatus = 'No Issue',
    this.serviceRecordsSummary = '',
    this.atAGlanceChecks = const [],
    this.historyEvents = const [],
    this.salesSummary = '',
    this.reportUrl = '',
    this.msrpPdfUrl = '',
    this.inlineServerReportUrl = '',
    this.fileName = '',
    this.reportHtml = '',
    this.pdfBase64 = '',
    this.reportSizeBytes = 0,
    this.geminiAnalyzed = false,
    this.geminiToolInvoked = false,
  });

  String get displayTitle {
    if (vehicleTitle.trim().isNotEmpty) return vehicleTitle.trim();
    final parts = [
      if (year != null) '$year',
      if (make.trim().isNotEmpty) make.trim(),
      if (model.trim().isNotEmpty) model.trim(),
      if (trim.trim().isNotEmpty) trim.trim(),
    ];
    if (parts.isNotEmpty) return parts.join(' ');
    return stockNumber.trim().isNotEmpty ? 'Stock #$stockNumber' : 'VIN $vin';
  }

  bool get hasCleanAccidentHistory {
    final lower = accidentDamageStatus.toLowerCase();
    return lower.contains('no accident') ||
        lower.contains('no issue') ||
        lower.contains('no damage') ||
        lower.contains('clean');
  }

  bool get hasCleanTitle {
    final lower = titleBrandStatus.toLowerCase();
    return lower.contains('clean') ||
        lower.contains('no issue') ||
        lower.contains('no problem') ||
        lower.contains('no brand');
  }

  factory AutoCheckReportResult.fromJson(Map<String, dynamic> json) {
    return AutoCheckReportResult(
      vin: (json['vin']?.toString() ?? '').toUpperCase().trim(),
      stockNumber: (json['stockNumber']?.toString() ?? '').trim(),
      queryUsed: (json['queryUsed']?.toString() ?? '').trim(),
      queryType: json['queryType']?.toString() ?? 'vin',
      vehicleId: (json['vehicleId'] as num?)?.toInt(),
      portalUrl:
          json['portalUrl']?.toString() ?? 'https://dpapp.autoipacket.com',
      accountEmail:
          json['accountEmail']?.toString() ?? 'oonyeador@prestonmotor.com',
      pulledAt: json['pulledAt']?.toString() ?? '',
      reportRunAt: json['reportRunAt']?.toString() ?? '',
      year: (json['year'] as num?)?.toInt(),
      make: json['make']?.toString() ?? '',
      model: json['model']?.toString() ?? '',
      trim: json['trim']?.toString() ?? '',
      vehicleTitle: json['vehicleTitle']?.toString() ?? '',
      storeName: json['storeName']?.toString() ?? '',
      condition: json['condition']?.toString() ?? '',
      price: (json['price'] as num?)?.toDouble(),
      mileage: (json['mileage'] as num?)?.toInt(),
      exteriorColor: json['exteriorColor']?.toString() ?? '',
      interiorColor: json['interiorColor']?.toString() ?? '',
      engine: json['engine']?.toString() ?? '',
      transmission: json['transmission']?.toString() ?? '',
      drivetrain: json['drivetrain']?.toString() ?? '',
      vehicleClass: json['vehicleClass']?.toString() ?? '',
      countryOfAssembly: json['countryOfAssembly']?.toString() ?? '',
      estimatedInService: json['estimatedInService']?.toString() ?? '',
      lastReportedOdometer: json['lastReportedOdometer']?.toString() ?? '',
      vehicleUsage: json['vehicleUsage']?.toString() ?? '',
      autoCheckScore: (json['autoCheckScore'] as num?)?.toInt(),
      similarScoreMin: (json['similarScoreMin'] as num?)?.toInt(),
      similarScoreMax: (json['similarScoreMax'] as num?)?.toInt(),
      fiveYearOutlookPercent:
          (json['fiveYearOutlookPercent'] as num?)?.toInt(),
      buybackProtectionEligible: json['buybackProtectionEligible'] == true,
      ownerCount: (json['ownerCount'] as num?)?.toInt(),
      titleBrandStatus: json['titleBrandStatus']?.toString() ?? 'Clean',
      accidentDamageStatus: json['accidentDamageStatus']?.toString() ??
          'No Accidents or Damage Reported',
      openRecallStatus:
          json['openRecallStatus']?.toString() ?? 'No Open Recalls',
      odometerStatus: json['odometerStatus']?.toString() ?? 'No Issue',
      serviceRecordsSummary: json['serviceRecordsSummary']?.toString() ?? '',
      atAGlanceChecks:
          (json['atAGlanceChecks'] as List<dynamic>? ?? const [])
              .whereType<Map>()
              .map(
                (e) => AutoCheckGlanceItem.fromJson(
                  Map<String, dynamic>.from(e),
                ),
              )
              .toList(),
      historyEvents: (json['historyEvents'] as List<dynamic>? ?? const [])
          .whereType<Map>()
          .map(
            (e) => AutoCheckHistoryEvent.fromJson(
              Map<String, dynamic>.from(e),
            ),
          )
          .toList(),
      salesSummary: json['salesSummary']?.toString() ?? '',
      reportUrl: json['reportUrl']?.toString() ?? '',
      msrpPdfUrl: json['msrpPdfUrl']?.toString() ?? '',
      inlineServerReportUrl: json['inlineServerReportUrl']?.toString() ?? '',
      fileName: json['fileName']?.toString() ?? '',
      reportHtml: json['reportHtml']?.toString() ?? '',
      pdfBase64: json['pdfBase64']?.toString() ?? '',
      reportSizeBytes: (json['reportSizeBytes'] as num?)?.toInt() ?? 0,
      geminiAnalyzed: json['geminiAnalyzed'] == true,
      geminiToolInvoked: json['geminiToolInvoked'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'vin': vin,
        'stockNumber': stockNumber,
        'queryUsed': queryUsed,
        'queryType': queryType,
        'vehicleId': vehicleId,
        'portalUrl': portalUrl,
        'accountEmail': accountEmail,
        'pulledAt': pulledAt,
        'reportRunAt': reportRunAt,
        'year': year,
        'make': make,
        'model': model,
        'trim': trim,
        'vehicleTitle': vehicleTitle,
        'storeName': storeName,
        'condition': condition,
        'price': price,
        'mileage': mileage,
        'exteriorColor': exteriorColor,
        'interiorColor': interiorColor,
        'engine': engine,
        'transmission': transmission,
        'drivetrain': drivetrain,
        'vehicleClass': vehicleClass,
        'countryOfAssembly': countryOfAssembly,
        'estimatedInService': estimatedInService,
        'lastReportedOdometer': lastReportedOdometer,
        'vehicleUsage': vehicleUsage,
        'autoCheckScore': autoCheckScore,
        'similarScoreMin': similarScoreMin,
        'similarScoreMax': similarScoreMax,
        'fiveYearOutlookPercent': fiveYearOutlookPercent,
        'buybackProtectionEligible': buybackProtectionEligible,
        'ownerCount': ownerCount,
        'titleBrandStatus': titleBrandStatus,
        'accidentDamageStatus': accidentDamageStatus,
        'openRecallStatus': openRecallStatus,
        'odometerStatus': odometerStatus,
        'serviceRecordsSummary': serviceRecordsSummary,
        'atAGlanceChecks': atAGlanceChecks.map((e) => e.toJson()).toList(),
        'historyEvents': historyEvents.map((e) => e.toJson()).toList(),
        'salesSummary': salesSummary,
        'reportUrl': reportUrl,
        'msrpPdfUrl': msrpPdfUrl,
        'inlineServerReportUrl': inlineServerReportUrl,
        'fileName': fileName,
        'reportHtml': reportHtml,
        'pdfBase64': pdfBase64,
        'reportSizeBytes': reportSizeBytes,
        'geminiAnalyzed': geminiAnalyzed,
        'geminiToolInvoked': geminiToolInvoked,
      };
}





