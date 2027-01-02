import 'dart:math' as math;
import 'package:flutter/foundation.dart';

/// Statutory + user-editable motor-vehicle sales / excise / highway-use tax configuration for a US jurisdiction.
class UsStateVehicleTax {
  final String code;
  final String name;
  final double vehicleTaxRatePercent;
  final double defaultVehicleTaxRatePercent;
  final String taxDescription;
  final bool isCustomRate;

  const UsStateVehicleTax({
    required this.code,
    required this.name,
    required this.vehicleTaxRatePercent,
    double? defaultVehicleTaxRatePercent,
    required this.taxDescription,
    this.isCustomRate = false,
  }) : defaultVehicleTaxRatePercent =
            defaultVehicleTaxRatePercent ?? vehicleTaxRatePercent;

  static String formatRatePercent(double rate) {
    final rounded2 = (rate * 100).roundToDouble() / 100.0;
    if ((rate - rounded2).abs() < 0.0001) {
      return '${rate.toStringAsFixed(2)}%';
    }
    return '${rate.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '')}%';
  }

  static String formatRateInputString(double rate) {
    final rounded2 = (rate * 100).roundToDouble() / 100.0;
    if ((rate - rounded2).abs() < 0.0001) {
      return rate.toStringAsFixed(2);
    }
    return rate
        .toStringAsFixed(3)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }

  String get formattedRate => formatRatePercent(vehicleTaxRatePercent);

  String get formattedDefaultRate =>
      formatRatePercent(defaultVehicleTaxRatePercent);

  String get editableRateText => formatRateInputString(vehicleTaxRatePercent);

  String get dropdownLabel => isCustomRate
      ? '$name ($code) — $formattedRate (Edited)'
      : '$name ($code) — $formattedRate';
}

/// Complete monthly vehicle payment, fees, & state tax amortization result.
class MonthlyPaymentCalculation {
  final double vehiclePrice;
  final double dealerProcessingFee;
  final double taxablePurchasePrice;
  final UsStateVehicleTax stateTax;
  final double effectiveTaxRatePercent;
  final double taxAmount;
  final double tagAndTitleFee;
  final double totalVehicleWithTax;
  final double downPayment;
  final double amountFinanced;
  final double aprPercent;
  final int termMonths;
  final double monthlyPayment;
  final double totalLoanPayments;
  final double totalInterest;
  final double totalOutOfPocket;

  const MonthlyPaymentCalculation({
    required this.vehiclePrice,
    required this.dealerProcessingFee,
    required this.taxablePurchasePrice,
    required this.stateTax,
    required this.effectiveTaxRatePercent,
    required this.taxAmount,
    required this.tagAndTitleFee,
    required this.totalVehicleWithTax,
    required this.downPayment,
    required this.amountFinanced,
    required this.aprPercent,
    required this.termMonths,
    required this.monthlyPayment,
    required this.totalLoanPayments,
    required this.totalInterest,
    required this.totalOutOfPocket,
  });
}

/// US state vehicle tax directory (supporting user-edited per-state tax rates) & monthly auto loan calculator.
class PaymentCalculatorService {
  /// Standard $800.00 dealer processing fee included in all calculations (taxable).
  static const double defaultDealerProcessingFee = 800.0;

  /// Standard $750.00 tag & title fee included in all calculations (non-taxable government fee).
  static const double defaultTagAndTitleFee = 750.0;

  static const List<int> commonTermsMonths = [24, 36, 48, 60, 72, 84];

  static const List<String> midAtlanticQuickStateCodes = [
    'MD',
    'DE',
    'PA',
    'VA',
    'NJ',
    'DC',
  ];

  /// Notifies UI listeners whenever one or more state tax rates are edited, reset, or hydrated.
  static final ValueNotifier<int> taxRatesRevision = ValueNotifier<int>(0);

  static final Map<String, double> _customStateTaxRates = <String, double>{};

  /// Statutory default vehicle tax rates for all 50 US states + Washington, D.C.
  static const List<UsStateVehicleTax> defaultUsStates = [
    UsStateVehicleTax(
      code: 'AL',
      name: 'Alabama',
      vehicleTaxRatePercent: 2.00,
      taxDescription: 'Alabama State Automotive Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'AK',
      name: 'Alaska',
      vehicleTaxRatePercent: 0.00,
      taxDescription: 'No State Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'AZ',
      name: 'Arizona',
      vehicleTaxRatePercent: 5.60,
      taxDescription: 'Arizona State Transaction Privilege Tax',
    ),
    UsStateVehicleTax(
      code: 'AR',
      name: 'Arkansas',
      vehicleTaxRatePercent: 6.50,
      taxDescription: 'Arkansas State Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'CA',
      name: 'California',
      vehicleTaxRatePercent: 7.25,
      taxDescription: 'California Base State Vehicle Sales & Use Tax',
    ),
    UsStateVehicleTax(
      code: 'CO',
      name: 'Colorado',
      vehicleTaxRatePercent: 2.90,
      taxDescription: 'Colorado State Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'CT',
      name: 'Connecticut',
      vehicleTaxRatePercent: 6.35,
      taxDescription: 'Connecticut State Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'DE',
      name: 'Delaware',
      vehicleTaxRatePercent: 4.25,
      taxDescription: 'Delaware Motor Vehicle Document Fee',
    ),
    UsStateVehicleTax(
      code: 'DC',
      name: 'District of Columbia',
      vehicleTaxRatePercent: 6.00,
      taxDescription: 'DC Motor Vehicle Excise Tax',
    ),
    UsStateVehicleTax(
      code: 'FL',
      name: 'Florida',
      vehicleTaxRatePercent: 6.00,
      taxDescription: 'Florida State Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'GA',
      name: 'Georgia',
      vehicleTaxRatePercent: 7.00,
      taxDescription: 'Georgia Title Ad Valorem Tax (TAVT)',
    ),
    UsStateVehicleTax(
      code: 'HI',
      name: 'Hawaii',
      vehicleTaxRatePercent: 4.00,
      taxDescription: 'Hawaii State General Excise Tax',
    ),
    UsStateVehicleTax(
      code: 'ID',
      name: 'Idaho',
      vehicleTaxRatePercent: 6.00,
      taxDescription: 'Idaho State Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'IL',
      name: 'Illinois',
      vehicleTaxRatePercent: 6.25,
      taxDescription: 'Illinois State Vehicle Use / Retailers Tax',
    ),
    UsStateVehicleTax(
      code: 'IN',
      name: 'Indiana',
      vehicleTaxRatePercent: 7.00,
      taxDescription: 'Indiana State Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'IA',
      name: 'Iowa',
      vehicleTaxRatePercent: 5.00,
      taxDescription: 'Iowa Fee for New Vehicle Registration',
    ),
    UsStateVehicleTax(
      code: 'KS',
      name: 'Kansas',
      vehicleTaxRatePercent: 6.50,
      taxDescription: 'Kansas State Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'KY',
      name: 'Kentucky',
      vehicleTaxRatePercent: 6.00,
      taxDescription: 'Kentucky Motor Vehicle Usage Tax',
    ),
    UsStateVehicleTax(
      code: 'LA',
      name: 'Louisiana',
      vehicleTaxRatePercent: 5.00,
      taxDescription: 'Louisiana State Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'ME',
      name: 'Maine',
      vehicleTaxRatePercent: 5.50,
      taxDescription: 'Maine State Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'MD',
      name: 'Maryland',
      vehicleTaxRatePercent: 6.00,
      taxDescription: 'Maryland Motor Vehicle Excise Tax',
    ),
    UsStateVehicleTax(
      code: 'MA',
      name: 'Massachusetts',
      vehicleTaxRatePercent: 6.25,
      taxDescription: 'Massachusetts Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'MI',
      name: 'Michigan',
      vehicleTaxRatePercent: 6.00,
      taxDescription: 'Michigan State Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'MN',
      name: 'Minnesota',
      vehicleTaxRatePercent: 6.875,
      taxDescription: 'Minnesota Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'MS',
      name: 'Mississippi',
      vehicleTaxRatePercent: 5.00,
      taxDescription: 'Mississippi Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'MO',
      name: 'Missouri',
      vehicleTaxRatePercent: 4.225,
      taxDescription: 'Missouri State Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'MT',
      name: 'Montana',
      vehicleTaxRatePercent: 0.00,
      taxDescription: 'No State Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'NE',
      name: 'Nebraska',
      vehicleTaxRatePercent: 5.50,
      taxDescription: 'Nebraska State Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'NV',
      name: 'Nevada',
      vehicleTaxRatePercent: 6.85,
      taxDescription: 'Nevada Base State Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'NH',
      name: 'New Hampshire',
      vehicleTaxRatePercent: 0.00,
      taxDescription: 'No State Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'NJ',
      name: 'New Jersey',
      vehicleTaxRatePercent: 6.625,
      taxDescription: 'New Jersey State Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'NM',
      name: 'New Mexico',
      vehicleTaxRatePercent: 4.00,
      taxDescription: 'New Mexico Motor Vehicle Excise Tax',
    ),
    UsStateVehicleTax(
      code: 'NY',
      name: 'New York',
      vehicleTaxRatePercent: 4.00,
      taxDescription: 'New York Base State Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'NC',
      name: 'North Carolina',
      vehicleTaxRatePercent: 3.00,
      taxDescription: 'North Carolina Highway Use Tax',
    ),
    UsStateVehicleTax(
      code: 'ND',
      name: 'North Dakota',
      vehicleTaxRatePercent: 5.00,
      taxDescription: 'North Dakota Motor Vehicle Excise Tax',
    ),
    UsStateVehicleTax(
      code: 'OH',
      name: 'Ohio',
      vehicleTaxRatePercent: 5.75,
      taxDescription: 'Ohio State Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'OK',
      name: 'Oklahoma',
      vehicleTaxRatePercent: 4.50,
      taxDescription: 'Oklahoma Motor Vehicle Excise & Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'OR',
      name: 'Oregon',
      vehicleTaxRatePercent: 0.50,
      taxDescription: 'Oregon Vehicle Privilege Tax (No Retail Sales Tax)',
    ),
    UsStateVehicleTax(
      code: 'PA',
      name: 'Pennsylvania',
      vehicleTaxRatePercent: 6.00,
      taxDescription: 'Pennsylvania State Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'RI',
      name: 'Rhode Island',
      vehicleTaxRatePercent: 7.00,
      taxDescription: 'Rhode Island State Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'SC',
      name: 'South Carolina',
      vehicleTaxRatePercent: 5.00,
      taxDescription: 'South Carolina Infrastructure Maintenance Fee',
    ),
    UsStateVehicleTax(
      code: 'SD',
      name: 'South Dakota',
      vehicleTaxRatePercent: 4.00,
      taxDescription: 'South Dakota Motor Vehicle Excise Tax',
    ),
    UsStateVehicleTax(
      code: 'TN',
      name: 'Tennessee',
      vehicleTaxRatePercent: 7.00,
      taxDescription: 'Tennessee State Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'TX',
      name: 'Texas',
      vehicleTaxRatePercent: 6.25,
      taxDescription: 'Texas Motor Vehicle Sales & Use Tax',
    ),
    UsStateVehicleTax(
      code: 'UT',
      name: 'Utah',
      vehicleTaxRatePercent: 6.85,
      taxDescription: 'Utah Motor Vehicle Sales & Use Tax',
    ),
    UsStateVehicleTax(
      code: 'VT',
      name: 'Vermont',
      vehicleTaxRatePercent: 6.00,
      taxDescription: 'Vermont Motor Vehicle Purchase & Use Tax',
    ),
    UsStateVehicleTax(
      code: 'VA',
      name: 'Virginia',
      vehicleTaxRatePercent: 4.15,
      taxDescription: 'Virginia Motor Vehicle Sales & Use Tax',
    ),
    UsStateVehicleTax(
      code: 'WA',
      name: 'Washington',
      vehicleTaxRatePercent: 6.80,
      taxDescription: 'Washington State + 0.3% Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'WV',
      name: 'West Virginia',
      vehicleTaxRatePercent: 6.00,
      taxDescription: 'West Virginia Motor Vehicle Privilege Tax',
    ),
    UsStateVehicleTax(
      code: 'WI',
      name: 'Wisconsin',
      vehicleTaxRatePercent: 5.00,
      taxDescription: 'Wisconsin State Motor Vehicle Sales Tax',
    ),
    UsStateVehicleTax(
      code: 'WY',
      name: 'Wyoming',
      vehicleTaxRatePercent: 4.00,
      taxDescription: 'Wyoming State Motor Vehicle Sales Tax',
    ),
  ];

  static UsStateVehicleTax _applyOverride(UsStateVehicleTax base) {
    final override = _customStateTaxRates[base.code];
    if (override == null ||
        (override - base.defaultVehicleTaxRatePercent).abs() < 0.0001) {
      return base;
    }
    return UsStateVehicleTax(
      code: base.code,
      name: base.name,
      vehicleTaxRatePercent: override,
      defaultVehicleTaxRatePercent: base.defaultVehicleTaxRatePercent,
      taxDescription: base.taxDescription,
      isCustomRate: true,
    );
  }

  /// Returns all 50 US states + DC with any user-edited tax rates applied.
  static List<UsStateVehicleTax> get usStates =>
      defaultUsStates.map(_applyOverride).toList(growable: false);

  static UsStateVehicleTax defaultStateByCode(String code) {
    final normalized = code.trim().toUpperCase();
    for (final state in defaultUsStates) {
      if (state.code == normalized) return state;
    }
    return defaultUsStates.firstWhere((s) => s.code == 'MD');
  }

  static UsStateVehicleTax stateByCode(String code) =>
      _applyOverride(defaultStateByCode(code));

  static double sanitizeTaxRatePercent(double rate) {
    if (rate.isNaN || rate.isInfinite || rate < 0) return 0.0;
    final clamped = rate.clamp(0.0, 25.0);
    return (clamped * 10000).roundToDouble() / 10000.0;
  }

  static void setStateTaxRate(String stateCode, double newRatePercent) {
    final def = defaultStateByCode(stateCode);
    final cleanRate = sanitizeTaxRatePercent(newRatePercent);
    if ((cleanRate - def.defaultVehicleTaxRatePercent).abs() < 0.0001) {
      if (_customStateTaxRates.remove(def.code) != null) {
        taxRatesRevision.value++;
      }
      return;
    }
    final prev = _customStateTaxRates[def.code];
    if (prev == null || (prev - cleanRate).abs() >= 0.0001) {
      _customStateTaxRates[def.code] = cleanRate;
      taxRatesRevision.value++;
    }
  }

  static void resetStateTaxRate(String stateCode) {
    final def = defaultStateByCode(stateCode);
    if (_customStateTaxRates.remove(def.code) != null) {
      taxRatesRevision.value++;
    }
  }

  static void resetAllStateTaxRates() {
    if (_customStateTaxRates.isNotEmpty) {
      _customStateTaxRates.clear();
      taxRatesRevision.value++;
    }
  }

  static Map<String, double> exportCustomStateTaxRates() =>
      Map<String, double>.from(_customStateTaxRates);

  static void hydrateCustomStateTaxRates(Object? raw) {
    final next = <String, double>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        final code = entry.key.toString().trim().toUpperCase();
        final validState = defaultUsStates.any((s) => s.code == code);
        if (!validState) continue;
        final def = defaultStateByCode(code);
        double? parsed;
        if (entry.value is num) {
          parsed = (entry.value as num).toDouble();
        } else if (entry.value != null) {
          parsed = double.tryParse(entry.value.toString().trim());
        }
        if (parsed == null || parsed.isNaN || parsed.isInfinite) continue;
        final clean = sanitizeTaxRatePercent(parsed);
        if ((clean - def.defaultVehicleTaxRatePercent).abs() >= 0.0001) {
          next[code] = clean;
        }
      }
    }
    if (!mapEquals(_customStateTaxRates, next)) {
      _customStateTaxRates
        ..clear()
        ..addAll(next);
      taxRatesRevision.value++;
    }
  }

  static void resetForTest() {
    _customStateTaxRates.clear();
    taxRatesRevision.value = 0;
  }

  static double parseNumberInput(String raw, {double fallback = 0.0}) {
    final cleaned = raw.replaceAll(RegExp(r'[^0-9.\-]'), '').trim();
    if (cleaned.isEmpty) return fallback;
    final parsed = double.tryParse(cleaned);
    if (parsed == null || parsed.isNaN || parsed.isInfinite) return fallback;
    return math.max(0.0, parsed);
  }

  static int parseTermMonthsInput(String raw, {int fallback = 60}) {
    final cleaned = raw.replaceAll(RegExp(r'[^0-9]'), '').trim();
    if (cleaned.isEmpty) return fallback;
    final parsed = int.tryParse(cleaned);
    if (parsed == null || parsed < 1) return fallback;
    return parsed.clamp(1, 180);
  }

  /// Calculates state vehicle tax (on vehicle price + $800 dealer processing fee),
  /// adds $750 tag & title fee, subtracts down payment, and computes monthly amortized payment.
  static MonthlyPaymentCalculation calculate({
    required double vehiclePrice,
    required String stateCode,
    required double aprPercent,
    required int termMonths,
    required double downPayment,
    double? customTaxRateOverridePercent,
    double dealerProcessingFee = defaultDealerProcessingFee,
    double tagAndTitleFee = defaultTagAndTitleFee,
  }) {
    final safePrice =
        vehiclePrice.isNaN || vehiclePrice.isInfinite || vehiclePrice < 0
            ? 0.0
            : vehiclePrice;
    final safeProcFee = dealerProcessingFee.isNaN ||
            dealerProcessingFee.isInfinite ||
            dealerProcessingFee < 0
        ? 0.0
        : dealerProcessingFee;
    final safeTagTitleFee = tagAndTitleFee.isNaN ||
            tagAndTitleFee.isInfinite ||
            tagAndTitleFee < 0
        ? 0.0
        : tagAndTitleFee;
    final safeDown =
        downPayment.isNaN || downPayment.isInfinite || downPayment < 0
            ? 0.0
            : downPayment;
    final safeApr =
        aprPercent.isNaN || aprPercent.isInfinite || aprPercent < 0
            ? 0.0
            : aprPercent;
    final safeTerm = termMonths.clamp(1, 180);

    final stateTax = stateByCode(stateCode);
    final effectiveRate = customTaxRateOverridePercent != null &&
            !customTaxRateOverridePercent.isNaN &&
            customTaxRateOverridePercent >= 0
        ? sanitizeTaxRatePercent(customTaxRateOverridePercent)
        : stateTax.vehicleTaxRatePercent;

    final taxablePurchasePrice = safePrice + safeProcFee;
    final taxAmount = taxablePurchasePrice * (effectiveRate / 100.0);
    final totalVehicleWithTax =
        taxablePurchasePrice + taxAmount + safeTagTitleFee;
    final amountFinanced = math.max(0.0, totalVehicleWithTax - safeDown);

    double monthlyPayment = 0.0;
    double totalLoanPayments = 0.0;
    double totalInterest = 0.0;

    if (amountFinanced > 0) {
      final monthlyRate = (safeApr / 100.0) / 12.0;
      if (monthlyRate <= 0) {
        monthlyPayment = amountFinanced / safeTerm;
        totalLoanPayments = amountFinanced;
        totalInterest = 0.0;
      } else {
        final factor = math.pow(1.0 + monthlyRate, safeTerm).toDouble();
        monthlyPayment =
            amountFinanced * ((monthlyRate * factor) / (factor - 1.0));
        totalLoanPayments = monthlyPayment * safeTerm;
        totalInterest = math.max(0.0, totalLoanPayments - amountFinanced);
      }
    }

    final cappedDown = math.min(safeDown, totalVehicleWithTax);
    final totalOutOfPocket = cappedDown + totalLoanPayments;

    return MonthlyPaymentCalculation(
      vehiclePrice: safePrice,
      dealerProcessingFee: safeProcFee,
      taxablePurchasePrice: taxablePurchasePrice,
      stateTax: stateTax,
      effectiveTaxRatePercent: effectiveRate,
      taxAmount: taxAmount,
      tagAndTitleFee: safeTagTitleFee,
      totalVehicleWithTax: totalVehicleWithTax,
      downPayment: safeDown,
      amountFinanced: amountFinanced,
      aprPercent: safeApr,
      termMonths: safeTerm,
      monthlyPayment: monthlyPayment,
      totalLoanPayments: totalLoanPayments,
      totalInterest: totalInterest,
      totalOutOfPocket: totalOutOfPocket,
    );
  }
}
