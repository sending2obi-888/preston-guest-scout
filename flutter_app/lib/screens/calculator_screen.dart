import 'dart:async';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import '../services/local_engine.dart';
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
  late final TextEditingController _stateTaxRateController;
  final FocusNode _stateTaxRateFocusNode = FocusNode();

  late String _selectedStateCode;

  @override
  void initState() {
    super.initState();
    final startPrice = widget.initialVehiclePrice ?? 38500.0;
    final initialState =
        PaymentCalculatorService.stateByCode(widget.initialStateCode);
    _selectedStateCode = initialState.code;
    _priceController = TextEditingController(
      text: startPrice.toStringAsFixed(0),
    );
    _downPaymentController = TextEditingController(text: '3000');
    _aprController = TextEditingController(text: '5.99');
    _termController = TextEditingController(text: '60');
    _stateTaxRateController = TextEditingController(
      text: initialState.editableRateText,
    );

    _priceController.addListener(_onInputChanged);
    _downPaymentController.addListener(_onInputChanged);
    _aprController.addListener(_onInputChanged);
    _termController.addListener(_onInputChanged);
    _stateTaxRateFocusNode.addListener(_onTaxFocusChanged);
    PaymentCalculatorService.taxRatesRevision
        .addListener(_onExternalTaxRatesChanged);

    unawaited(_ensureStoreHydrated());
  }

  Future<void> _ensureStoreHydrated() async {
    await LocalScoutEngine.ensureInitialized();
    if (!mounted) return;
    _syncTaxControllerFromSelectedState(forceIfUnfocused: true);
    setState(() {});
  }

  @override
  void dispose() {
    PaymentCalculatorService.taxRatesRevision
        .removeListener(_onExternalTaxRatesChanged);
    _stateTaxRateFocusNode.removeListener(_onTaxFocusChanged);
    _stateTaxRateFocusNode.dispose();
    _priceController.removeListener(_onInputChanged);
    _downPaymentController.removeListener(_onInputChanged);
    _aprController.removeListener(_onInputChanged);
    _termController.removeListener(_onInputChanged);
    _priceController.dispose();
    _downPaymentController.dispose();
    _aprController.dispose();
    _termController.dispose();
    _stateTaxRateController.dispose();
    super.dispose();
  }

  void _onInputChanged() {
    if (mounted) setState(() {});
  }

  void _onTaxFocusChanged() {
    if (!_stateTaxRateFocusNode.hasFocus && mounted) {
      // Normalize the inline input text cleanly once the user leaves the field
      _syncTaxControllerFromSelectedState(forceIfUnfocused: true);
      setState(() {});
    }
  }

  void _onExternalTaxRatesChanged() {
    if (!mounted) return;
    if (!_stateTaxRateFocusNode.hasFocus) {
      _syncTaxControllerFromSelectedState(forceIfUnfocused: true);
    }
    setState(() {});
  }

  void _syncTaxControllerFromSelectedState({bool forceIfUnfocused = false}) {
    if (!forceIfUnfocused && _stateTaxRateFocusNode.hasFocus) return;
    final st = PaymentCalculatorService.stateByCode(_selectedStateCode);
    final desired = st.editableRateText;
    if (_stateTaxRateController.text != desired) {
      _setControllerText(_stateTaxRateController, desired);
    }
  }

  void _selectState(String code) {
    final st = PaymentCalculatorService.stateByCode(code);
    setState(() {
      _selectedStateCode = st.code;
      _setControllerText(_stateTaxRateController, st.editableRateText);
    });
  }

  void _onInlineTaxRateEdited(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      setState(() {});
      return;
    }
    final parsed = double.tryParse(trimmed);
    if (parsed == null || parsed.isNaN || parsed.isInfinite) return;
    final clamped = PaymentCalculatorService.sanitizeTaxRatePercent(parsed);
    PaymentCalculatorService.setStateTaxRate(_selectedStateCode, clamped);
    unawaited(
      LocalScoutEngine.saveStateTaxRateOverride(_selectedStateCode, clamped),
    );
    setState(() {});
  }

  Future<void> _resetSelectedStateTaxRate() async {
    PaymentCalculatorService.resetStateTaxRate(_selectedStateCode);
    final restored = PaymentCalculatorService.stateByCode(_selectedStateCode);
    _setControllerText(_stateTaxRateController, restored.editableRateText);
    setState(() {});
    await LocalScoutEngine.resetStateTaxRateOverride(_selectedStateCode);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          'Restored ${restored.name} (${restored.code}) default vehicle tax rate (${restored.formattedDefaultRate}).',
        ),
      ),
    );
  }

  Future<void> _openEditStateTaxDialog() async {
    final current = PaymentCalculatorService.stateByCode(_selectedStateCode);
    final savedCode = await showDialog<String>(
      context: context,
      builder: (_) => _EditStateTaxRateDialog(
        initialStateCode: current.code,
      ),
    );
    if (!mounted || savedCode == null) return;
    final updated = PaymentCalculatorService.stateByCode(savedCode);
    setState(() {
      _selectedStateCode = updated.code;
      _setControllerText(_stateTaxRateController, updated.editableRateText);
    });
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
    final rawInlineTax = _stateTaxRateController.text.trim();
    final double? liveInlineOverride =
        (_stateTaxRateFocusNode.hasFocus && rawInlineTax.isEmpty)
            ? 0.0
            : null;
    return PaymentCalculatorService.calculate(
      vehiclePrice: price,
      stateCode: _selectedStateCode,
      aprPercent: apr,
      termMonths: term,
      downPayment: down,
      customTaxRateOverridePercent: liveInlineOverride,
    );
  }

  void _setControllerText(TextEditingController ctrl, String value) {
    ctrl.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  void _resetDefaults() {
    final md = PaymentCalculatorService.stateByCode('MD');
    setState(() {
      _selectedStateCode = 'MD';
      _setControllerText(_priceController, '38500');
      _setControllerText(_downPaymentController, '3000');
      _setControllerText(_aprController, '5.99');
      _setControllerText(_termController, '60');
      _setControllerText(_stateTaxRateController, md.editableRateText);
    });
  }

  Future<void> _copySummaryToClipboard(MonthlyPaymentCalculation calc) async {
    final rateLabel =
        UsStateVehicleTax.formatRatePercent(calc.effectiveTaxRatePercent);
    final summary = [
      'Preston Automotive Group — Monthly Payment Estimate',
      'Vehicle Price: ${_currencyExact.format(calc.vehiclePrice)}',
      'Dealer Processing Fee: ${_currencyExact.format(calc.dealerProcessingFee)}',
      'State Vehicle Tax (${calc.stateTax.name} ${calc.stateTax.code} • $rateLabel): ${_currencyExact.format(calc.taxAmount)}',
      'Tag & Title Fee: ${_currencyExact.format(calc.tagAndTitleFee)}',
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
                        'Includes \$800 dealer processing fee and \$750 tag & title fee automatically. Select or edit a US state tax rate, APR, term length, and down payment.',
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
    final effectiveRateFormatted =
        UsStateVehicleTax.formatRatePercent(calc.effectiveTaxRatePercent);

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
            const SizedBox(height: 12),
            Container(
              key: const ValueKey('calculator_included_fees_banner'),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: isDark
                    ? scheme.surfaceContainerLow
                    : AppTheme.porcelainField,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.receipt_long_outlined,
                              size: 17,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'Dealer Processing Fee (Included)',
                                style: TextStyle(
                                  fontSize: 12.75,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '+${_currencyExact.format(calc.dealerProcessingFee)}',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: scheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.badge_outlined,
                              size: 17,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'Tag & Title Fee (Included)',
                                style: TextStyle(
                                  fontSize: 12.75,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '+${_currencyExact.format(calc.tagAndTitleFee)}',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: scheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // 2. US State for Vehicle Tax Amount + Editable State Tax Rate
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _buildFieldLabel(
                  context,
                  'US State (Vehicle Sales / Excise Tax)',
                ),
                TextButton.icon(
                  key: const ValueKey('calculator_edit_state_tax_button'),
                  onPressed: _openEditStateTaxDialog,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                  ),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('Edit State Tax Rate'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            InputDecorator(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.location_on_outlined),
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  key: const ValueKey('calculator_state_dropdown'),
                  value: _selectedStateCode,
                  isExpanded: true,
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
                    _selectState(nextCode);
                  },
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children:
                  PaymentCalculatorService.midAtlanticQuickStateCodes.map((cd) {
                final st = PaymentCalculatorService.stateByCode(cd);
                final selected = _selectedStateCode == cd;
                final suffix = st.isCustomRate ? '*' : '';
                return ChoiceChip(
                  key: ValueKey('calculator_quick_state_$cd'),
                  label: Text('${st.code} (${st.formattedRate}$suffix)'),
                  selected: selected,
                  onSelected: (_) => _selectState(cd),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),

            // Direct inline editable State Tax Rate (%) field
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    key: const ValueKey('calculator_state_tax_rate_input'),
                    controller: _stateTaxRateController,
                    focusNode: _stateTaxRateFocusNode,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                    ],
                    onChanged: _onInlineTaxRateEdited,
                    decoration: InputDecoration(
                      labelText: '${calc.stateTax.name} (${calc.stateTax.code}) Tax Rate (%)',
                      prefixIcon: const Icon(Icons.percent_rounded),
                      suffixText: '%',
                      helperText: calc.stateTax.isCustomRate
                          ? 'Custom rate saved for ${calc.stateTax.code} (Default: ${calc.stateTax.formattedDefaultRate})'
                          : 'Edit to customize ${calc.stateTax.name}\'s vehicle tax rate',
                    ),
                  ),
                ),
                if (calc.stateTax.isCustomRate) ...[
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: OutlinedButton.icon(
                      key: const ValueKey('calculator_reset_state_tax_button'),
                      onPressed: _resetSelectedStateTaxRate,
                      icon: const Icon(Icons.restore_rounded, size: 17),
                      label: Text(
                        'Default (${calc.stateTax.formattedDefaultRate})',
                      ),
                    ),
                  ),
                ],
              ],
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
                      calc.stateTax.isCustomRate
                          ? '${calc.stateTax.name} Custom Vehicle Tax ($effectiveRateFormatted)'
                          : '${calc.stateTax.taxDescription} ($effectiveRateFormatted)',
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
    final totalFees = calc.dealerProcessingFee + calc.tagAndTitleFee;
    final principalNetOfTaxAndFees =
        (calc.amountFinanced - calc.taxAmount - totalFees)
            .clamp(0.0, double.infinity);
    final downFlex = ((calc.downPayment.clamp(0.0, calc.totalVehicleWithTax) /
                totalOut) *
            1000)
        .round()
        .clamp(0, 1000);
    final principalFlex =
        ((principalNetOfTaxAndFees / totalOut) * 1000).round().clamp(0, 1000);
    final feesFlex = ((totalFees / totalOut) * 1000).round().clamp(0, 1000);
    final taxFlex = ((calc.taxAmount / totalOut) * 1000).round().clamp(0, 1000);
    final interestFlex =
        ((calc.totalInterest / totalOut) * 1000).round().clamp(0, 1000);
    final rateLabel =
        UsStateVehicleTax.formatRatePercent(calc.effectiveTaxRatePercent);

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
                    '${calc.stateTax.code} ($rateLabel) • ${calc.termMonths} MOS • ${calc.aprPercent.toStringAsFixed(2)}% APR',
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
                    if (feesFlex > 0)
                      Expanded(
                        flex: feesFlex,
                        child: Container(color: const Color(0xFF8B5CF6)),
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
                _buildLegendDot(context, scheme.primary, 'Vehicle'),
                _buildLegendDot(
                  context,
                  const Color(0xFF8B5CF6),
                  'Fees',
                ),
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
            label: 'Dealer Processing Fee',
            value: '+${_currencyExact.format(calc.dealerProcessingFee)}',
            valueKey: const ValueKey('calculator_processing_fee_value'),
          ),
          const SizedBox(height: 8),
          _buildSummaryRow(
            context,
            label: '${calc.stateTax.name} Vehicle Tax ($rateLabel)',
            value: '+${_currencyExact.format(calc.taxAmount)}',
            valueKey: const ValueKey('calculator_tax_amount_value'),
          ),
          const SizedBox(height: 8),
          _buildSummaryRow(
            context,
            label: 'Tag & Title Fee',
            value: '+${_currencyExact.format(calc.tagAndTitleFee)}',
            valueKey: const ValueKey('calculator_tag_title_fee_value'),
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
                customTaxRateOverridePercent: current.effectiveTaxRatePercent,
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
        Flexible(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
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

class _EditStateTaxRateDialog extends StatefulWidget {
  final String initialStateCode;

  const _EditStateTaxRateDialog({
    required this.initialStateCode,
  });

  @override
  State<_EditStateTaxRateDialog> createState() =>
      _EditStateTaxRateDialogState();
}

class _EditStateTaxRateDialogState extends State<_EditStateTaxRateDialog> {
  late String _stateCode;
  late final TextEditingController _rateController;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final st = PaymentCalculatorService.stateByCode(widget.initialStateCode);
    _stateCode = st.code;
    _rateController = TextEditingController(text: st.editableRateText);
  }

  @override
  void dispose() {
    _rateController.dispose();
    super.dispose();
  }

  void _onStatePicked(String? code) {
    if (code == null) return;
    final st = PaymentCalculatorService.stateByCode(code);
    setState(() {
      _stateCode = st.code;
      _errorText = null;
      _rateController.value = TextEditingValue(
        text: st.editableRateText,
        selection: TextSelection.collapsed(offset: st.editableRateText.length),
      );
    });
  }

  Future<void> _handleSave() async {
    final raw = _rateController.text.trim();
    final parsed = double.tryParse(raw);
    if (parsed == null || parsed.isNaN || parsed < 0 || parsed > 25) {
      setState(() {
        _errorText = 'Enter a valid tax rate between 0% and 25%.';
      });
      return;
    }
    await LocalScoutEngine.saveStateTaxRateOverride(_stateCode, parsed);
    if (!mounted) return;
    Navigator.of(context).pop(_stateCode);
  }

  Future<void> _handleRestoreDefault() async {
    await LocalScoutEngine.resetStateTaxRateOverride(_stateCode);
    if (!mounted) return;
    Navigator.of(context).pop(_stateCode);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final current = PaymentCalculatorService.stateByCode(_stateCode);

    return AlertDialog(
      key: const ValueKey('edit_state_tax_dialog'),
      title: Row(
        children: [
          Icon(Icons.edit_location_alt_outlined, color: scheme.primary),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Edit State Tax Rate',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Choose a US state and set the vehicle sales/excise tax percentage used by the Monthly Payment Calculator.',
                style: TextStyle(
                  fontSize: 13.5,
                  color: scheme.onSurfaceVariant,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 16),
              InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'US State',
                  prefixIcon: Icon(Icons.location_on_outlined),
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    key: const ValueKey('edit_state_tax_dialog_dropdown'),
                    value: _stateCode,
                    isExpanded: true,
                    items: PaymentCalculatorService.usStates
                        .map(
                          (st) => DropdownMenuItem<String>(
                            key: ValueKey('dialog_state_item_${st.code}'),
                            value: st.code,
                            child: Text(
                              st.dropdownLabel,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: _onStatePicked,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              TextFormField(
                key: const ValueKey('edit_state_tax_rate_input'),
                controller: _rateController,
                autofocus: true,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                ],
                onChanged: (_) {
                  if (_errorText != null) setState(() => _errorText = null);
                },
                onFieldSubmitted: (_) => _handleSave(),
                decoration: InputDecoration(
                  labelText: '${current.name} (${current.code}) Vehicle Tax Rate',
                  prefixIcon: const Icon(Icons.percent_rounded),
                  suffixText: '%',
                  errorText: _errorText,
                  helperText:
                      'Statutory default for ${current.code}: ${current.formattedDefaultRate}',
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (current.isCustomRate)
          TextButton.icon(
            key: const ValueKey('restore_default_state_tax_button'),
            onPressed: _handleRestoreDefault,
            icon: const Icon(Icons.restore_rounded, size: 18),
            label: Text('Reset Default (${current.formattedDefaultRate})'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          key: const ValueKey('save_state_tax_rate_button'),
          onPressed: _handleSave,
          icon: const Icon(Icons.check_rounded, size: 18),
          label: const Text('Save Tax Rate'),
        ),
      ],
    );
  }
}
