import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import '../services/payment_calculator_service.dart';
import '../theme/app_theme.dart';

class CalculatorScreen extends StatefulWidget {
  final double? initialVehiclePrice;
  final String initialStateCode;

  const CalculatorScreen({
    super.key,
    this.initialVehiclePrice,
    this.initialStateCode = 'MD',
  });

  @override
  State<CalculatorScreen> createState() => _CalculatorScreenState();
}

class _CalculatorScreenState extends State<CalculatorScreen> {
  static final NumberFormat _currencyExact =
      NumberFormat.currency(locale: 'en_US', symbol: '\$', decimalDigits: 2);
  static final NumberFormat _currencyWhole =
      NumberFormat.currency(locale: 'en_US', symbol: '\$', decimalDigits: 0);

  late final TextEditingController _priceController;
  late final TextEditingController _downPaymentController;
  late final TextEditingController _aprController;
  late final TextEditingController _termController;

  late String _selectedStateCode;

  @override
  void initState() {
    super.initState();
    final startPrice = widget.initialVehiclePrice ?? 38500.0;
    _selectedStateCode =
        PaymentCalculatorService.stateByCode(widget.initialStateCode).code;
    _priceController = TextEditingController(
      text: startPrice.toStringAsFixed(0),
    );
    _downPaymentController = TextEditingController(text: '3000');
    _aprController = TextEditingController(text: '5.99');
    _termController = TextEditingController(text: '60');

    _priceController.addListener(_onInputChanged);
    _downPaymentController.addListener(_onInputChanged);
    _aprController.addListener(_onInputChanged);
    _termController.addListener(_onInputChanged);
  }

  @override
  void dispose() {
    _priceController.removeListener(_onInputChanged);
    _downPaymentController.removeListener(_onInputChanged);
    _aprController.removeListener(_onInputChanged);
    _termController.removeListener(_onInputChanged);
    _priceController.dispose();
    _downPaymentController.dispose();
    _aprController.dispose();
    _termController.dispose();
    super.dispose();
  }

  void _onInputChanged() {
    if (mounted) setState(() {});
  }

  MonthlyPaymentCalculation get _currentCalculation {
    final price = PaymentCalculatorService.parseNumberInput(
      _priceController.text,
      fallback: 0.0,
    );
    final down = PaymentCalculatorService.parseNumberInput(
      _downPaymentController.text,
      fallback: 0.0,
    );
    final apr = PaymentCalculatorService.parseNumberInput(
      _aprController.text,
      fallback: 0.0,
    );
    final term = PaymentCalculatorService.parseTermMonthsInput(
      _termController.text,
      fallback: 60,
    );
    return PaymentCalculatorService.calculate(
      vehiclePrice: price,
      stateCode: _selectedStateCode,
      aprPercent: apr,
      termMonths: term,
      downPayment: down,
    );
  }

  void _setControllerText(TextEditingController ctrl, String value) {
    ctrl.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  void _resetDefaults() {
    setState(() {
      _selectedStateCode = 'MD';
      _setControllerText(_priceController, '38500');
      _setControllerText(_downPaymentController, '3000');
      _setControllerText(_aprController, '5.99');
      _setControllerText(_termController, '60');
    });
  }

  Future<void> _copySummaryToClipboard(MonthlyPaymentCalculation calc) async {
    final summary = [
      'Preston Automotive Group — Monthly Payment Estimate',
      'Vehicle Price: ${_currencyExact.format(calc.vehiclePrice)}',
      'State Vehicle Tax (${calc.stateTax.name} ${calc.stateTax.code} • ${calc.stateTax.formattedRate}): ${_currencyExact.format(calc.taxAmount)}',
      'Down Payment: ${_currencyExact.format(calc.downPayment)}',
      'Amount Financed: ${_currencyExact.format(calc.amountFinanced)}',
      'APR & Term: ${calc.aprPercent.toStringAsFixed(2)}% APR for ${calc.termMonths} months',
      'Estimated Monthly Payment: ${_currencyExact.format(calc.monthlyPayment)}/mo',
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: summary));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text('Copied monthly payment estimate to clipboard.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final calc = _currentCalculation;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isTwoColumn = constraints.maxWidth >= 940;
        final horizontalPadding = constraints.maxWidth < 520 ? 14.0 : 22.0;

        return SingleChildScrollView(
          key: const ValueKey('calculator_scroll_view'),
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            16,
            horizontalPadding,
            32,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1220),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildPageHeader(context, scheme, calc),
                  const SizedBox(height: 16),
                  if (isTwoColumn)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 6,
                          child: _buildInputsCard(context, scheme, calc),
                        ),
                        const SizedBox(width: 18),
                        Expanded(
                          flex: 5,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildMonthlyPaymentHeroCard(
                                context,
                                scheme,
                                calc,
                              ),
                              const SizedBox(height: 16),
                              _buildTermComparisonCard(context, scheme, calc),
                            ],
                          ),
                        ),
                      ],
                    )
                  else ...[
                    _buildMonthlyPaymentHeroCard(context, scheme, calc),
                    const SizedBox(height: 16),
                    _buildInputsCard(context, scheme, calc),
                    const SizedBox(height: 16),
                    _buildTermComparisonCard(context, scheme, calc),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPageHeader(
    BuildContext context,
    ColorScheme scheme,
    MonthlyPaymentCalculation calc,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: AppTheme.iridescentHeroDecoration(context, borderRadius: 24),
      child: Wrap(
        spacing: 16,
        runSpacing: 12,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(
                    Icons.calculate_rounded,
                    color: scheme.onPrimary,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Monthly Payment Calculator',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.4,
                            ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Select a US state for automatic vehicle tax calculation, enter APR, term length, and down payment to estimate monthly payments.',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                              height: 1.35,
                            ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('calculator_reset_button'),
                onPressed: _resetDefaults,
                style: OutlinedButton.styleFrom(
                  backgroundColor: isDark
                      ? scheme.surfaceContainerLow
                      : Colors.white.withValues(alpha: 0.9),
                ),
                icon: const Icon(Icons.restart_alt_rounded, size: 18),
                label: const Text('Reset'),
              ),
              FilledButton.icon(
                key: const ValueKey('calculator_copy_summary_button'),
                onPressed: () => _copySummaryToClipboard(calc),
                icon: const Icon(Icons.copy_rounded, size: 17),
                label: const Text('Copy Quote'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInputsCard(
    BuildContext context,
    ColorScheme scheme,
    MonthlyPaymentCalculation calc,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeTerm = calc.termMonths;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.tune_rounded,
                  size: 20,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Deal & Financing Parameters',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),

            // 1. Vehicle Price
            _buildFieldLabel(context, 'Vehicle Price'),
            const SizedBox(height: 6),
            TextFormField(
              key: const ValueKey('calculator_vehicle_price_input'),
              controller: _priceController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              ],
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.attach_money_rounded),
                hintText: '38500',
                helperText: 'Selling price before state vehicle tax',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [25000, 35000, 45000, 55000, 65000].map((preset) {
                final isMatch = (calc.vehiclePrice - preset).abs() < 0.5;
                return ChoiceChip(
                  label: Text(_currencyWhole.format(preset)),
                  selected: isMatch,
                  onSelected: (_) =>
                      _setControllerText(_priceController, '$preset'),
                );
              }).toList(),
            ),
            const SizedBox(height: 20),

            // 2. US State for Vehicle Tax Amount
            _buildFieldLabel(context, 'US State (Vehicle Sales / Excise Tax)'),
            const SizedBox(height: 6),
            DropdownButtonFormField<String>(
              key: const ValueKey('calculator_state_dropdown'),
              initialValue: _selectedStateCode,
              isExpanded: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.location_on_outlined),
              ),
              items: PaymentCalculatorService.usStates
                  .map(
                    (st) => DropdownMenuItem<String>(
                      key: ValueKey('calculator_state_item_${st.code}'),
                      value: st.code,
                      child: Text(
                        st.dropdownLabel,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (nextCode) {
                if (nextCode == null) return;
                setState(() => _selectedStateCode = nextCode);
              },
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children:
                  PaymentCalculatorService.midAtlanticQuickStateCodes.map((cd) {
                final st = PaymentCalculatorService.stateByCode(cd);
                final selected = _selectedStateCode == cd;
                return ChoiceChip(
                  key: ValueKey('calculator_quick_state_$cd'),
                  label: Text('${st.code} (${st.formattedRate})'),
                  selected: selected,
                  onSelected: (_) => setState(() => _selectedStateCode = cd),
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
            Container(
              key: const ValueKey('calculator_state_tax_banner'),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: isDark
                    ? scheme.surfaceContainerLow
                    : AppTheme.porcelainField,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.account_balance_outlined,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '${calc.stateTax.taxDescription} (${calc.stateTax.formattedRate})',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _currencyExact.format(calc.taxAmount),
                    key: const ValueKey('calculator_inline_tax_amount'),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: scheme.onSurface,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // 3. Down Payment Amount
            _buildFieldLabel(context, 'Down Payment Amount'),
            const SizedBox(height: 6),
            TextFormField(
              key: const ValueKey('calculator_down_payment_input'),
              controller: _downPaymentController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              ],
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.savings_outlined),
                hintText: '3000',
                helperText: 'Cash down or net trade-in equity applied upfront',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [0, 10, 15, 20].map((pct) {
                final targetDown = (calc.vehiclePrice * (pct / 100.0)).round();
                final isSelected =
                    (calc.downPayment - targetDown).abs() < 1.0 &&
                        (pct == 0 || calc.vehiclePrice > 0);
                return ChoiceChip(
                  key: ValueKey('calculator_down_pct_$pct'),
                  label: Text(
                    pct == 0
                        ? '\$0 Down'
                        : '$pct% (${_currencyWhole.format(targetDown)})',
                  ),
                  selected: isSelected,
                  onSelected: (_) =>
                      _setControllerText(_downPaymentController, '$targetDown'),
                );
              }).toList(),
            ),
            const SizedBox(height: 20),

            // 4. APR (%)
            _buildFieldLabel(context, 'Annual Percentage Rate (APR %)'),
            const SizedBox(height: 6),
            TextFormField(
              key: const ValueKey('calculator_apr_input'),
              controller: _aprController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
              ],
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.percent_rounded),
                suffixText: '% APR',
                hintText: '5.99',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [0.0, 2.9, 4.9, 5.99, 6.99, 7.99].map((rate) {
                final label = rate == 0.0
                    ? '0% Promo'
                    : '${rate.toStringAsFixed(rate == rate.roundToDouble() ? 1 : 2).replaceFirst(RegExp(r'0$'), '')}%';
                final isSelected = (calc.aprPercent - rate).abs() < 0.005;
                return ChoiceChip(
                  key: ValueKey('calculator_apr_chip_$rate'),
                  label: Text(label),
                  selected: isSelected,
                  onSelected: (_) => _setControllerText(
                    _aprController,
                    rate == 0.0 ? '0' : '$rate',
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 20),

            // 5. Term Length (Months)
            _buildFieldLabel(context, 'Term Length (Months)'),
            const SizedBox(height: 6),
            TextFormField(
              key: const ValueKey('calculator_term_input'),
              controller: _termController,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
              ],
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.calendar_month_outlined),
                suffixText: 'months',
                hintText: '60',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children:
                  PaymentCalculatorService.commonTermsMonths.map((months) {
                return ChoiceChip(
                  key: ValueKey('calculator_term_chip_$months'),
                  label: Text('$months mos'),
                  selected: activeTerm == months,
                  onSelected: (_) =>
                      _setControllerText(_termController, '$months'),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMonthlyPaymentHeroCard(
    BuildContext context,
    ColorScheme scheme,
    MonthlyPaymentCalculation calc,
  ) {
    final totalOut = calc.totalOutOfPocket > 0 ? calc.totalOutOfPocket : 1.0;
    final principalNetOfTax =
        (calc.amountFinanced - calc.taxAmount).clamp(0.0, double.infinity);
    final downFlex = ((calc.downPayment.clamp(0.0, calc.totalVehicleWithTax) /
                totalOut) *
            1000)
        .round()
        .clamp(0, 1000);
    final principalFlex =
        ((principalNetOfTax / totalOut) * 1000).round().clamp(0, 1000);
    final taxFlex = ((calc.taxAmount / totalOut) * 1000).round().clamp(0, 1000);
    final interestFlex =
        ((calc.totalInterest / totalOut) * 1000).round().clamp(0, 1000);

    return Container(
      key: const ValueKey('calculator_payment_summary_card'),
      padding: const EdgeInsets.all(22),
      decoration: AppTheme.iridescentHeroDecoration(context, borderRadius: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${calc.stateTax.code} • ${calc.termMonths} MOS • ${calc.aprPercent.toStringAsFixed(2)}% APR',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: scheme.onPrimary,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            'Estimated Monthly Payment',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  _currencyExact.format(calc.monthlyPayment),
                  key: const ValueKey('calculator_monthly_payment_value'),
                  style: TextStyle(
                    fontSize: 42,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -1.1,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '/ month',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Visual stacked breakdown bar
          if (calc.totalOutOfPocket > 0) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: SizedBox(
                height: 10,
                child: Row(
                  children: [
                    if (principalFlex > 0)
                      Expanded(
                        flex: principalFlex,
                        child: Container(color: scheme.primary),
                      ),
                    if (taxFlex > 0)
                      Expanded(
                        flex: taxFlex,
                        child: Container(color: const Color(0xFF3B82F6)),
                      ),
                    if (interestFlex > 0)
                      Expanded(
                        flex: interestFlex,
                        child: Container(color: const Color(0xFFF59E0B)),
                      ),
                    if (downFlex > 0)
                      Expanded(
                        flex: downFlex,
                        child: Container(color: AppTheme.verifiedGreen),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                _buildLegendDot(context, scheme.primary, 'Principal'),
                _buildLegendDot(
                  context,
                  const Color(0xFF3B82F6),
                  '${calc.stateTax.code} Tax',
                ),
                _buildLegendDot(
                  context,
                  const Color(0xFFF59E0B),
                  'Interest',
                ),
                if (calc.downPayment > 0)
                  _buildLegendDot(
                    context,
                    AppTheme.verifiedGreen,
                    'Down Payment',
                  ),
              ],
            ),
            const SizedBox(height: 16),
          ],

          Divider(color: scheme.outlineVariant),
          const SizedBox(height: 10),
          _buildSummaryRow(
            context,
            label: 'Vehicle Price',
            value: _currencyExact.format(calc.vehiclePrice),
            valueKey: const ValueKey('calculator_summary_vehicle_price'),
          ),
          const SizedBox(height: 8),
          _buildSummaryRow(
            context,
            label:
                '${calc.stateTax.name} Vehicle Tax (${calc.stateTax.formattedRate})',
            value: '+${_currencyExact.format(calc.taxAmount)}',
            valueKey: const ValueKey('calculator_tax_amount_value'),
          ),
          const SizedBox(height: 8),
          _buildSummaryRow(
            context,
            label: 'Down Payment',
            value: '-${_currencyExact.format(calc.downPayment)}',
            valueKey: const ValueKey('calculator_summary_down_payment'),
            valueColor: calc.downPayment > 0 ? AppTheme.verifiedGreen : null,
          ),
          const SizedBox(height: 10),
          Divider(color: scheme.outlineVariant),
          const SizedBox(height: 10),
          _buildSummaryRow(
            context,
            label: 'Total Amount Financed',
            value: _currencyExact.format(calc.amountFinanced),
            valueKey: const ValueKey('calculator_amount_financed_value'),
            bold: true,
          ),
          const SizedBox(height: 8),
          _buildSummaryRow(
            context,
            label:
                'Estimated Total Interest (${calc.aprPercent.toStringAsFixed(2)}%)',
            value: _currencyExact.format(calc.totalInterest),
            valueKey: const ValueKey('calculator_total_interest_value'),
          ),
          const SizedBox(height: 8),
          _buildSummaryRow(
            context,
            label: 'Total of ${calc.termMonths} Monthly Payments',
            value: _currencyExact.format(calc.totalLoanPayments),
            valueKey: const ValueKey('calculator_total_loan_payments_value'),
          ),
          const SizedBox(height: 8),
          _buildSummaryRow(
            context,
            label: 'Total Out-of-Pocket (Payments + Down)',
            value: _currencyExact.format(calc.totalOutOfPocket),
            valueKey: const ValueKey('calculator_total_out_of_pocket_value'),
            bold: true,
          ),
        ],
      ),
    );
  }

  Widget _buildTermComparisonCard(
    BuildContext context,
    ColorScheme scheme,
    MonthlyPaymentCalculation current,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.compare_arrows_rounded,
                  size: 19,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Term Length Comparison (${current.stateTax.code} Tax • ${current.aprPercent.toStringAsFixed(2)}% APR)',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...PaymentCalculatorService.commonTermsMonths.map((term) {
              final rowCalc = PaymentCalculatorService.calculate(
                vehiclePrice: current.vehiclePrice,
                stateCode: current.stateTax.code,
                aprPercent: current.aprPercent,
                termMonths: term,
                downPayment: current.downPayment,
              );
              final isSelected = current.termMonths == term;
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: InkWell(
                  key: ValueKey('calculator_comparison_row_$term'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => _setControllerText(_termController, '$term'),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? (isDark
                              ? scheme.primaryContainer
                              : const Color(0xFFEAF2FA))
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isSelected
                            ? scheme.primary
                            : scheme.outlineVariant.withValues(alpha: 0.6),
                        width: isSelected ? 1.3 : 1.0,
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$term Months',
                                style: TextStyle(
                                  fontWeight: isSelected
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  color: scheme.onSurface,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Interest: ${_currencyWhole.format(rowCalc.totalInterest)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.0,
                                  fontWeight: FontWeight.w500,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          '${_currencyExact.format(rowCalc.monthlyPayment)}/mo',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: scheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildFieldLabel(BuildContext context, String label) {
    return Text(
      label,
      style: TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w700,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    );
  }

  Widget _buildLegendDot(BuildContext context, Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryRow(
    BuildContext context, {
    required String label,
    required String value,
    Key? valueKey,
    bool bold = false,
    Color? valueColor,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              fontSize: bold ? 14 : 13.25,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: bold ? scheme.onSurface : scheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Text(
          value,
          key: valueKey,
          style: TextStyle(
            fontSize: bold ? 15 : 13.75,
            fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
            color: valueColor ?? scheme.onSurface,
          ),
        ),
      ],
    );
  }
}
