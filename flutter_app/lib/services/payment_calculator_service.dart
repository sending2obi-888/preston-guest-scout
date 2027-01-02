import 'dart:math' as math;

/// Statutory state motor-vehicle sales / excise / highway-use tax configuration for a US jurisdiction.
class UsStateVehicleTax {
  final String code;
  final String name;
  final double vehicleTaxRatePercent;
  final String taxDescription;

  const UsStateVehicleTax({
    required this.code,
    required this.name,
    required this.vehicleTaxRatePercent,
    required this.taxDescription,
  });

  String get formattedRate =>
      vehicleTaxRatePercent == vehicleTaxRatePercent.roundToDouble()
          ? '${vehicleTaxRatePercent.toStringAsFixed(2)}%'
          : '${vehicleTaxRatePercent.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '')}%';

  String get dropdownLabel => '$name ($code) — $formattedRate';
}

/// Complete monthly vehicle payment & state tax amortization result.
class MonthlyPaymentCalculation {
  final double vehiclePrice;
  final UsStateVehicleTax stateTax;
  final double effectiveTaxRatePercent;
  final double taxAmount;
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
    required this.stateTax,
    required this.effectiveTaxRatePercent,
    required this.taxAmount,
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

/// Pure, deterministic US state vehicle tax directory & monthly auto loan calculator.
class PaymentCalculatorService {
  static const List<int> commonTermsMonths = [24, 36, 48, 60, 72, 84];

  static const List<String> midAtlanticQuickStateCodes = [
    'MD',
    'DE',
    'PA',
    'VA',
    'NJ',
    'DC',
  ];

  /// All 50 US states + Washington, D.C., sorted alphabetically by state name,
  /// using state motor-vehicle sales / excise / highway-use / TAVT tax rates.
  static const List<UsStateVehicleTax> usStates = [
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

  static UsStateVehicleTax stateByCode(String code) {
    final normalized = code.trim().toUpperCase();
    for (final state in usStates) {
      if (state.code == normalized) return state;
    }
    return usStates.firstWhere((s) => s.code == 'MD');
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

  /// Calculates state vehicle tax, amount financed, and monthly amortized payment.
  static MonthlyPaymentCalculation calculate({
    required double vehiclePrice,
    required String stateCode,
    required double aprPercent,
    required int termMonths,
    required double downPayment,
    double? customTaxRateOverridePercent,
  }) {
    final safePrice =
        vehiclePrice.isNaN || vehiclePrice.isInfinite || vehiclePrice < 0
            ? 0.0
            : vehiclePrice;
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
        ? customTaxRateOverridePercent
        : stateTax.vehicleTaxRatePercent;

    final taxAmount = safePrice * (effectiveRate / 100.0);
    final totalVehicleWithTax = safePrice + taxAmount;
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
      stateTax: stateTax,
      effectiveTaxRatePercent: effectiveRate,
      taxAmount: taxAmount,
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
