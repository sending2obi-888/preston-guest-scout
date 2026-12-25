import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../services/natural_language_parser.dart';
import '../theme/app_theme.dart';
import '../widgets/copyable_identifier_badge.dart';
import 'vin_recall_screen.dart';
import 'window_sticker_screen.dart';

class _RecentInventoryLookup {
  final String displayQuery;
  final String vinOrStockQuery;
  final String naturalLanguageQuery;
  final String queryType;
  final bool isExternalDealer;
  final String dealerWebsiteUrl;
  final String dealershipName;

  const _RecentInventoryLookup({
    required this.displayQuery,
    required this.vinOrStockQuery,
    required this.naturalLanguageQuery,
    required this.queryType,
    required this.isExternalDealer,
    required this.dealerWebsiteUrl,
    required this.dealershipName,
  });
}

class InventorySearchScreen extends StatefulWidget {
  final SystemStatus status;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onDataChanged;
  final void Function(String guestId)? onOpenGuestMatches;

  const InventorySearchScreen({
    super.key,
    this.status = const SystemStatus(),
    this.onOpenSettings,
    this.onDataChanged,
    this.onOpenGuestMatches,
  });

  @override
  State<InventorySearchScreen> createState() => _InventorySearchScreenState();
}

class _InventorySearchScreenState extends State<InventorySearchScreen> {
  final TextEditingController _naturalLanguageController =
      TextEditingController();
  final TextEditingController _queryController = TextEditingController();
  final TextEditingController _dealerWebsiteController = TextEditingController();
  final FocusNode _dealerWebsiteFocusNode = FocusNode();

  bool _useOtherDealerWebsite = false;
  bool _isSearching = false;
  String? _errorMessage;
  InventoryLookupResult? _result;
  final List<_RecentInventoryLookup> _recentLookups = [];
  final Map<String, List<String>> _linkedGuestNamesByVehicleKey = {};

  final NumberFormat _currencyFmt = NumberFormat.currency(
    symbol: r'$',
    decimalDigits: 0,
  );
  final NumberFormat _mileageFmt = NumberFormat.decimalPattern();

  @override
  void initState() {
    super.initState();
    _naturalLanguageController.addListener(_onInputChanged);
    _queryController.addListener(_onInputChanged);
    _dealerWebsiteController.addListener(_onInputChanged);
  }

  @override
  void dispose() {
    _naturalLanguageController.removeListener(_onInputChanged);
    _queryController.removeListener(_onInputChanged);
    _dealerWebsiteController.removeListener(_onInputChanged);
    _naturalLanguageController.dispose();
    _queryController.dispose();
    _dealerWebsiteController.dispose();
    _dealerWebsiteFocusNode.dispose();
    super.dispose();
  }

  void _onInputChanged() {
    if (!mounted) return;
    setState(() {
      if (_errorMessage != null) _errorMessage = null;
    });
  }

  void _toggleOtherDealerModifier([bool? nextValue]) {
    final target = nextValue ?? !_useOtherDealerWebsite;
    setState(() {
      _useOtherDealerWebsite = target;
      _errorMessage = null;
    });
    if (target) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _dealerWebsiteFocusNode.requestFocus();
      });
    }
  }

  Future<void> _pasteIntoNaturalLanguage() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = (data?.text ?? '').trim();
    if (raw.isEmpty) return;
    _naturalLanguageController.value = TextEditingValue(
      text: raw,
      selection: TextSelection.collapsed(offset: raw.length),
    );
  }

  Future<void> _pasteIntoQuery() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = (data?.text ?? '').trim();
    if (raw.isEmpty) return;
    _queryController.value = TextEditingValue(
      text: raw,
      selection: TextSelection.collapsed(offset: raw.length),
    );
  }

  Future<void> _pasteIntoDealerUrl() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = (data?.text ?? '').trim();
    if (raw.isEmpty) return;
    _dealerWebsiteController.value = TextEditingValue(
      text: raw,
      selection: TextSelection.collapsed(offset: raw.length),
    );
  }

  Future<void> _runInventorySearch() async {
    final rawNlQuery = _naturalLanguageController.text.trim();
    final rawQuery = _queryController.text.trim();
    if (rawNlQuery.isEmpty && rawQuery.isEmpty) {
      setState(() {
        _errorMessage =
            'Please enter a natural-language vehicle search (for example: "honda passport") or a VIN / Stock Number.';
      });
      return;
    }

    final rawDealerUrl = _dealerWebsiteController.text.trim();
    if (_useOtherDealerWebsite && rawDealerUrl.isEmpty) {
      setState(() {
        _errorMessage =
            'Please enter a different dealership website link (for example: koonsford.com), or unselect the dealer website modifier to search Preston\'s inventory.';
      });
      _dealerWebsiteFocusNode.requestFocus();
      return;
    }

    setState(() {
      _isSearching = true;
      _errorMessage = null;
    });

    try {
      final res = await ApiService.lookupInventoryByVinOrStock(
        query: rawQuery,
        naturalLanguageQuery: rawNlQuery,
        dealerWebsiteUrl: _useOtherDealerWebsite ? rawDealerUrl : null,
      );
      if (!mounted) return;
      setState(() {
        _result = res;
        _isSearching = false;
        _recentLookups.removeWhere(
          (item) =>
              item.displayQuery.toUpperCase() == res.query.toUpperCase() &&
              item.isExternalDealer == res.isExternalDealer &&
              item.dealerWebsiteUrl.toLowerCase() ==
                  (_useOtherDealerWebsite ? rawDealerUrl.toLowerCase() : ''),
        );
        _recentLookups.insert(
          0,
          _RecentInventoryLookup(
            displayQuery: res.query,
            vinOrStockQuery: rawQuery,
            naturalLanguageQuery: rawNlQuery,
            queryType: res.queryType,
            isExternalDealer: res.isExternalDealer,
            dealerWebsiteUrl: _useOtherDealerWebsite ? rawDealerUrl : '',
            dealershipName: res.dealershipName,
          ),
        );
        if (_recentLookups.length > 8) {
          _recentLookups.removeRange(8, _recentLookups.length);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSearching = false;
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _openListingUrl(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  void _openQuickRecallCheck(String vin) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) => SkyMistBackground(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            appBar: AppBar(title: Text('VIN Recall Check • $vin')),
            body: VinRecallScreen(
              status: widget.status,
              onOpenSettings: widget.onOpenSettings,
              initialVin: vin,
              autoCheckOnInit: true,
            ),
          ),
        ),
      ),
    );
  }

  void _openQuickWindowSticker(String vin) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) => SkyMistBackground(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            appBar: AppBar(title: Text('Window Sticker • $vin')),
            body: WindowStickerScreen(
              status: widget.status,
              onOpenSettings: widget.onOpenSettings,
              initialVin: vin,
              autoPullOnInit: true,
            ),
          ),
        ),
      ),
    );
  }

  static String _vehicleKeyFor(VehicleMatch v) {
    if (v.vin.trim().isNotEmpty) return v.vin.trim().toUpperCase();
    if (v.stockNumber.trim().isNotEmpty) {
      return v.stockNumber.trim().toUpperCase();
    }
    return v.id.trim().toUpperCase();
  }

  Future<void> _openLinkToGuestDialog({
    required List<VehicleMatch> vehicles,
    VehicleMatch? initialVehicle,
    bool expandVehicleSelector = false,
  }) async {
    if (vehicles.isEmpty) return;
    final outcome = await showDialog<_LinkVehicleOutcome>(
      context: context,
      builder: (_) => _LinkVehicleToGuestDialog(
        vehicles: vehicles,
        initialVehicle: initialVehicle ?? vehicles.first,
        initiallyExpandVehicleList:
            expandVehicleSelector && vehicles.length > 1,
      ),
    );
    if (outcome == null || !mounted) return;
    widget.onDataChanged?.call();

    final vKey = _vehicleKeyFor(outcome.sourceVehicle);
    setState(() {
      final list = _linkedGuestNamesByVehicleKey.putIfAbsent(
        vKey,
        () => <String>[],
      );
      if (!list.contains(outcome.guest.name)) {
        list.add(outcome.guest.name);
      }
    });

    final vehicleLabel = outcome.sourceVehicle.title.trim().isNotEmpty
        ? outcome.sourceVehicle.title.trim()
        : '${outcome.sourceVehicle.year ?? ''} ${outcome.sourceVehicle.make} ${outcome.sourceVehicle.model}'
            .trim();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Attached $vehicleLabel to ${outcome.guest.name} as a Selected Candidate.',
        ),
        action: widget.onOpenGuestMatches != null
            ? SnackBarAction(
                label: 'View Guest',
                onPressed: () => widget.onOpenGuestMatches!(outcome.guest.id),
              )
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 36),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildSearchFormCard(scheme, textTheme),
              if (_recentLookups.isNotEmpty) ...[
                const SizedBox(height: 14),
                _buildRecentLookupsCard(scheme, textTheme),
              ],
              if (_result != null) ...[
                const SizedBox(height: 20),
                _buildResultsSection(_result!, scheme, textTheme),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchFormCard(ColorScheme scheme, TextTheme textTheme) {
    final submitLabel = _useOtherDealerWebsite
        ? 'Search Dealer Website'
        : "Search Preston's Inventory";
    final liveNlText = _naturalLanguageController.text.trim();
    final livePreviewChips = liveNlText.isNotEmpty
        ? NaturalLanguageVehicleParser.buildNaturalLanguageSearchPreviewChips(
            liveNlText,
          )
        : const <String>[];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    Icons.manage_search_rounded,
                    color: scheme.onPrimary,
                    size: 25,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Simple Inventory Search',
                        style: textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Search in plain English (like "honda passport" or "2024 Honda Passport AWD under \$35k") or enter a VIN / Stock Number to search Preston Automotive Group inventory — or select the dealer website modifier to search another dealership.',
                        style: textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            // Natural-Language Vehicle Search Input
            TextField(
              key: const ValueKey('inventory_natural_language_input'),
              controller: _naturalLanguageController,
              textCapitalization: TextCapitalization.none,
              textInputAction: _useOtherDealerWebsite
                  ? TextInputAction.next
                  : TextInputAction.search,
              onSubmitted: (_) {
                if (_useOtherDealerWebsite &&
                    _dealerWebsiteController.text.trim().isEmpty) {
                  _dealerWebsiteFocusNode.requestFocus();
                } else {
                  _runInventorySearch();
                }
              },
              decoration: InputDecoration(
                labelText: 'Natural-Language Vehicle Search',
                hintText:
                    'e.g. honda passport, 2023 Honda Passport AWD under \$35k, white F-150 XLT',
                prefixIcon: const Icon(Icons.auto_awesome_rounded),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Paste Natural-Language Search',
                      icon: const Icon(Icons.content_paste_rounded, size: 20),
                      onPressed:
                          _isSearching ? null : _pasteIntoNaturalLanguage,
                    ),
                    if (_naturalLanguageController.text.isNotEmpty)
                      IconButton(
                        tooltip: 'Clear Natural-Language Search',
                        icon: const Icon(Icons.clear_rounded, size: 20),
                        onPressed: _isSearching
                            ? null
                            : () {
                                _naturalLanguageController.clear();
                                setState(() {});
                              },
                      ),
                  ],
                ),
              ),
            ),

            if (livePreviewChips.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                key: const ValueKey('inventory_nl_preview_chips'),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: scheme.secondary.withValues(alpha: 0.28),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.check_circle_outline_rounded,
                          size: 15,
                          color: scheme.onSecondaryContainer,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Understood Search Criteria',
                          style: textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: scheme.onSecondaryContainer,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: livePreviewChips
                          .map(
                            (chip) => Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.surface,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: scheme.outlineVariant,
                                ),
                              ),
                              child: Text(
                                chip,
                                style: textTheme.labelSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),

            // VIN or Stock Number Input
            TextField(
              key: const ValueKey('inventory_search_query_input'),
              controller: _queryController,
              textCapitalization: TextCapitalization.characters,
              textInputAction: _useOtherDealerWebsite
                  ? TextInputAction.next
                  : TextInputAction.search,
              onSubmitted: (_) {
                if (_useOtherDealerWebsite &&
                    _dealerWebsiteController.text.trim().isEmpty) {
                  _dealerWebsiteFocusNode.requestFocus();
                } else {
                  _runInventorySearch();
                }
              },
              decoration: InputDecoration(
                labelText: 'VIN or Stock Number',
                hintText:
                    'e.g. KMHLL4DG3TU311479, last 8 of VIN, or Stock #H261095',
                prefixIcon: const Icon(Icons.tag_rounded),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Paste VIN or Stock Number',
                      icon: const Icon(Icons.content_paste_rounded, size: 20),
                      onPressed: _isSearching ? null : _pasteIntoQuery,
                    ),
                    if (_queryController.text.isNotEmpty)
                      IconButton(
                        tooltip: 'Clear VIN / Stock Number',
                        icon: const Icon(Icons.clear_rounded, size: 20),
                        onPressed: _isSearching
                            ? null
                            : () {
                                _queryController.clear();
                                setState(() {});
                              },
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),

            // Modifier Button Row: Preston Default vs. Different Dealer Website
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilterChip(
                  key: const ValueKey('other_dealer_modifier_button'),
                  selected: _useOtherDealerWebsite,
                  onSelected: _isSearching ? null : _toggleOtherDealerModifier,
                  showCheckmark: true,
                  avatar: Icon(
                    _useOtherDealerWebsite
                        ? Icons.public_rounded
                        : Icons.add_link_rounded,
                    size: 18,
                    color: _useOtherDealerWebsite
                        ? scheme.onSecondaryContainer
                        : scheme.primary,
                  ),
                  label: const Text(
                    'Search Different Dealer Website',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: _useOtherDealerWebsite
                        ? scheme.tertiaryContainer.withValues(alpha: 0.65)
                        : scheme.primaryContainer.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: _useOtherDealerWebsite
                          ? scheme.tertiary.withValues(alpha: 0.45)
                          : scheme.primary.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _useOtherDealerWebsite
                            ? Icons.travel_explore_rounded
                            : Icons.storefront_rounded,
                        size: 15,
                        color: _useOtherDealerWebsite
                            ? scheme.onTertiaryContainer
                            : scheme.onPrimaryContainer,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          _useOtherDealerWebsite
                              ? 'Modifier Active: External Dealership'
                              : 'Searching: Preston Inventory (prestonmotor.com)',
                          style: textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: _useOtherDealerWebsite
                                ? scheme.onTertiaryContainer
                                : scheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),

            // Expandable Different Dealer Website Input when Modifier is Selected
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: _useOtherDealerWebsite
                  ? Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: scheme.primary.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.language_rounded,
                                  size: 18,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Different Dealership Website Link',
                                    style: textTheme.labelLarge?.copyWith(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: _isSearching
                                      ? null
                                      : () => _toggleOtherDealerModifier(false),
                                  icon: const Icon(
                                    Icons.undo_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('Use Preston Instead'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              key: const ValueKey('other_dealer_website_input'),
                              controller: _dealerWebsiteController,
                              focusNode: _dealerWebsiteFocusNode,
                              keyboardType: TextInputType.url,
                              textInputAction: TextInputAction.search,
                              onSubmitted: (_) => _runInventorySearch(),
                              decoration: InputDecoration(
                                labelText: 'Dealership Website URL',
                                hintText:
                                    'e.g. https://www.koonsford.com or sheehylincoln.com',
                                prefixIcon: const Icon(Icons.link_rounded),
                                filled: true,
                                fillColor: scheme.surface,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                suffixIcon: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Paste Website Link',
                                      icon: const Icon(
                                        Icons.content_paste_rounded,
                                        size: 20,
                                      ),
                                      onPressed: _isSearching
                                          ? null
                                          : _pasteIntoDealerUrl,
                                    ),
                                    if (_dealerWebsiteController
                                        .text.isNotEmpty)
                                      IconButton(
                                        tooltip: 'Clear Website Link',
                                        icon: const Icon(
                                          Icons.clear_rounded,
                                          size: 20,
                                        ),
                                        onPressed: _isSearching
                                            ? null
                                            : () {
                                                _dealerWebsiteController
                                                    .clear();
                                                setState(() {});
                                              },
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Searches that dealership\'s live inventory for the natural-language search or VIN / Stock Number entered above.',
                              style: textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),

            if (_errorMessage != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      color: scheme.onErrorContainer,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: textTheme.bodyMedium?.copyWith(
                          color: scheme.onErrorContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('inventory_search_submit_button'),
                onPressed: _isSearching ? null : _runInventorySearch,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: _isSearching
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : Icon(
                        _useOtherDealerWebsite
                            ? Icons.travel_explore_rounded
                            : Icons.search_rounded,
                      ),
                label: Text(
                  _isSearching ? 'Searching Live Inventory...' : submitLabel,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecentLookupsCard(ColorScheme scheme, TextTheme textTheme) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Recent Inventory Searches',
              style: textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _recentLookups.map((entry) {
                final sourceTag = entry.isExternalDealer
                    ? entry.dealershipName
                    : 'Preston';
                return ActionChip(
                  avatar: Icon(
                    entry.isExternalDealer
                        ? Icons.public_rounded
                        : (entry.queryType == 'natural_language'
                            ? Icons.auto_awesome_rounded
                            : Icons.storefront_rounded),
                    size: 16,
                  ),
                  label: Text('${entry.displayQuery} • $sourceTag'),
                  onPressed: _isSearching
                      ? null
                      : () {
                          setState(() {
                            if (entry.naturalLanguageQuery.isNotEmpty) {
                              _naturalLanguageController.text =
                                  entry.naturalLanguageQuery;
                              _queryController.text = entry.vinOrStockQuery;
                            } else if (entry.queryType == 'natural_language') {
                              _naturalLanguageController.text =
                                  entry.displayQuery;
                              _queryController.clear();
                            } else {
                              _naturalLanguageController.clear();
                              _queryController.text =
                                  entry.vinOrStockQuery.isNotEmpty
                                      ? entry.vinOrStockQuery
                                      : entry.displayQuery;
                            }
                            _useOtherDealerWebsite = entry.isExternalDealer;
                            if (entry.isExternalDealer) {
                              _dealerWebsiteController.text =
                                  entry.dealerWebsiteUrl;
                            }
                          });
                          _runInventorySearch();
                        },
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResultsSection(
    InventoryLookupResult res,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    final foundCount = res.vehicles.length;
    final queryLabel = res.queryType == 'vin'
        ? 'VIN'
        : (res.queryType == 'natural_language' ? 'Search' : 'Stock #');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const ValueKey('inventory_search_summary_banner'),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: foundCount > 0
                ? const Color(0xFFE6F4EA)
                : scheme.surfaceContainerHighest.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: foundCount > 0
                  ? const Color(0xFF1E8E3E).withValues(alpha: 0.45)
                  : scheme.outlineVariant,
            ),
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    foundCount > 0
                        ? Icons.check_circle_rounded
                        : Icons.search_off_rounded,
                    color: foundCount > 0
                        ? const Color(0xFF137333)
                        : scheme.onSurfaceVariant,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          res.summary,
                          style: textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: foundCount > 0
                                ? const Color(0xFF0D652D)
                                : scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Source: ${res.dealershipName} (${res.websiteHostLabel}) • $queryLabel: ${res.query}',
                          style: textTheme.bodySmall?.copyWith(
                            color: foundCount > 0
                                ? const Color(0xFF137333)
                                : scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (res.totalInventoryScanned > 0)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        'Scanned ${_mileageFmt.format(res.totalInventoryScanned)} vehicles',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  if (foundCount > 0)
                    FilledButton.icon(
                      key: const ValueKey(
                        'inventory_section_link_to_guest_button',
                      ),
                      onPressed: () => _openLinkToGuestDialog(
                        vehicles: res.vehicles,
                        expandVehicleSelector: foundCount > 1,
                      ),
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.person_add_alt_1_rounded, size: 17),
                      label: const Text(
                        'Link to Guest',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (foundCount == 0)
          _buildEmptyResultBanner(res, scheme, textTheme)
        else
          ...res.vehicles.map(
            (v) => Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: _buildVehicleResultCard(v, res, scheme, textTheme),
            ),
          ),
      ],
    );
  }

  Widget _buildEmptyResultBanner(
    InventoryLookupResult res,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    final isNl = res.queryType == 'natural_language';
    return Card(
      key: const ValueKey('inventory_search_empty_banner'),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Icon(
              Icons.directions_car_outlined,
              size: 42,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              isNl
                  ? 'No Matching Vehicles Found for "${res.query}"'
                  : 'No Matching Vehicle Found for "${res.query}"',
              textAlign: TextAlign.center,
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              isNl
                  ? (res.isExternalDealer
                      ? 'No active vehicle listings matching "${res.query}" were found on ${res.dealershipName} (${res.websiteHostLabel}).'
                      : 'No active vehicle listings matching "${res.query}" are currently in stock at Preston Automotive Group.')
                  : (res.isExternalDealer
                      ? 'No active vehicle listing with VIN or Stock Number "${res.query}" was found on ${res.dealershipName} (${res.websiteHostLabel}).'
                      : 'No active vehicle listing with VIN or Stock Number "${res.query}" is currently in stock at Preston Automotive Group.'),
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            if (!res.isExternalDealer)
              OutlinedButton.icon(
                onPressed: () => _toggleOtherDealerModifier(true),
                icon: const Icon(Icons.add_link_rounded, size: 18),
                label: const Text('Search a Different Dealer Website Instead'),
              )
            else
              OutlinedButton.icon(
                onPressed: () {
                  setState(() => _useOtherDealerWebsite = false);
                  _runInventorySearch();
                },
                icon: const Icon(Icons.storefront_rounded, size: 18),
                label: const Text("Search Preston's Inventory Instead"),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildVehicleResultCard(
    VehicleMatch v,
    InventoryLookupResult res,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    final cardKeyId = v.vin.isNotEmpty ? v.vin : v.stockNumber;
    final resolvedPhoto = ApiService.resolveVehiclePhotoUrl(v.photoUrl);

    return Card(
      key: ValueKey('inventory_result_card_$cardKeyId'),
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wideCard = constraints.maxWidth >= 680;
          final photoWidget = _buildVehiclePhoto(
            resolvedPhoto: resolvedPhoto,
            condition: v.condition,
            isExternalDealer: res.isExternalDealer,
            hostLabel: res.websiteHostLabel,
            scheme: scheme,
            wideCard: wideCard,
          );
          final detailsWidget = _buildVehicleDetailsBody(
            v: v,
            res: res,
            scheme: scheme,
            textTheme: textTheme,
          );

          if (wideCard) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 280, child: photoWidget),
                Expanded(child: detailsWidget),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              photoWidget,
              detailsWidget,
            ],
          );
        },
      ),
    );
  }

  Widget _buildVehiclePhoto({
    required String resolvedPhoto,
    required String condition,
    required bool isExternalDealer,
    required String hostLabel,
    required ColorScheme scheme,
    required bool wideCard,
  }) {
    return Stack(
      children: [
        Container(
          height: wideCard ? 235 : 200,
          width: double.infinity,
          color: scheme.surfaceContainerHighest,
          child: resolvedPhoto.isNotEmpty
              ? Image.network(
                  resolvedPhoto,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Center(
                    child: Icon(
                      Icons.directions_car_filled_rounded,
                      size: 54,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                )
              : Center(
                  child: Icon(
                    Icons.directions_car_filled_rounded,
                    size: 54,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
        ),
        if (condition.trim().isNotEmpty)
          Positioned(
            top: 10,
            left: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.75),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                condition.trim(),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        if (isExternalDealer)
          Positioned(
            bottom: 10,
            left: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: scheme.tertiaryContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                hostLabel,
                style: TextStyle(
                  color: scheme.onTertiaryContainer,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildVehicleDetailsBody({
    required VehicleMatch v,
    required InventoryLookupResult res,
    required ColorScheme scheme,
    required TextTheme textTheme,
  }) {
    final specPills = <String>[
      if (v.trim.trim().isNotEmpty) 'Trim: ${v.trim.trim()}',
      if (v.mileage > 0) '${_mileageFmt.format(v.mileage)} mi',
      if (v.drivetrain.trim().isNotEmpty) v.drivetrain.trim(),
      if (v.transmission.trim().isNotEmpty) v.transmission.trim(),
      if (v.engine.trim().isNotEmpty) v.engine.trim(),
      if (v.exteriorColor.trim().isNotEmpty) 'Ext: ${v.exteriorColor.trim()}',
      if (v.interiorColor.trim().isNotEmpty) 'Int: ${v.interiorColor.trim()}',
      if (v.doors.trim().isNotEmpty) v.doors.trim(),
      if (v.bedLength.trim().isNotEmpty) '${v.bedLength.trim()} Bed',
    ];

    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.start,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      v.title.isNotEmpty
                          ? v.title
                          : '${v.year ?? ''} ${v.make} ${v.model} ${v.trim}'
                              .trim(),
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.location_on_outlined,
                          size: 16,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            v.location.isNotEmpty
                                ? v.location
                                : res.dealershipName,
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    v.price != null && v.price! > 0
                        ? _currencyFmt.format(v.price)
                        : 'Call for Price',
                    style: textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                      color: scheme.primary,
                    ),
                  ),
                  if (v.msrp != null &&
                      v.msrp! > 0 &&
                      (v.price == null || v.msrp! > v.price!))
                    Text(
                      'MSRP ${_currencyFmt.format(v.msrp)}',
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        decoration: TextDecoration.lineThrough,
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Copyable VIN & Stock # Badges + Linked Selected Candidate Badge
          Builder(
            builder: (context) {
              final cardKeyId = v.vin.isNotEmpty ? v.vin : v.stockNumber;
              final linkedGuests =
                  _linkedGuestNamesByVehicleKey[_vehicleKeyFor(v)] ??
                      const <String>[];
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (v.vin.trim().isNotEmpty)
                    CopyableIdentifierBadge.vin(v.vin),
                  if (v.stockNumber.trim().isNotEmpty)
                    CopyableIdentifierBadge.stock(v.stockNumber),
                  if (linkedGuests.isNotEmpty)
                    Container(
                      key: ValueKey('inventory_linked_badge_$cardKeyId'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF8E1),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: const Color(0xFFF9A825),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.star_rounded,
                            size: 16,
                            color: Color(0xFFF57F17),
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              'Selected Candidate • ${linkedGuests.join(', ')}',
                              style: textTheme.labelSmall?.copyWith(
                                color: const Color(0xFF795548),
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),

          if (specPills.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: specPills.map((pill) {
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Text(
                    pill,
                    style: textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                );
              }).toList(),
            ),
          ],

          if (v.allHighlights.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: v.allHighlights.take(6).map((feat) {
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3.5,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    feat,
                    style: textTheme.labelSmall?.copyWith(
                      color: scheme.onPrimaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                );
              }).toList(),
            ),
          ],

          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: ValueKey(
                  'inventory_link_to_guest_button_${v.vin.isNotEmpty ? v.vin : v.stockNumber}',
                ),
                onPressed: () => _openLinkToGuestDialog(
                  vehicles: res.vehicles,
                  initialVehicle: v,
                ),
                icon: const Icon(Icons.person_add_alt_1_rounded, size: 17),
                label: const Text(
                  'Link to Guest',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              if (v.listingUrl.trim().isNotEmpty)
                FilledButton.tonalIcon(
                  onPressed: () => _openListingUrl(v.listingUrl),
                  icon: const Icon(Icons.open_in_new_rounded, size: 17),
                  label: const Text('Open Vehicle Listing'),
                ),
              if (v.vin.trim().length == 17) ...[
                OutlinedButton.icon(
                  onPressed: () => _openQuickRecallCheck(v.vin.trim()),
                  icon: const Icon(Icons.verified_user_outlined, size: 17),
                  label: const Text('Check VIN Recalls'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _openQuickWindowSticker(v.vin.trim()),
                  icon: const Icon(Icons.receipt_long_outlined, size: 17),
                  label: const Text('Window Sticker'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _LinkVehicleOutcome {
  final GuestProfile guest;
  final VehicleMatch match;
  final VehicleMatch sourceVehicle;

  const _LinkVehicleOutcome({
    required this.guest,
    required this.match,
    required this.sourceVehicle,
  });
}

class _LinkVehicleToGuestDialog extends StatefulWidget {
  final List<VehicleMatch> vehicles;
  final VehicleMatch initialVehicle;
  final bool initiallyExpandVehicleList;

  const _LinkVehicleToGuestDialog({
    required this.vehicles,
    required this.initialVehicle,
    this.initiallyExpandVehicleList = false,
  });

  @override
  State<_LinkVehicleToGuestDialog> createState() =>
      _LinkVehicleToGuestDialogState();
}

class _LinkVehicleToGuestDialogState extends State<_LinkVehicleToGuestDialog> {
  late VehicleMatch _selectedVehicle;
  late bool _expandVehicleList;
  final TextEditingController _guestFilterController = TextEditingController();
  final NumberFormat _currencyFmt = NumberFormat.currency(
    symbol: r'$',
    decimalDigits: 0,
  );

  bool _loadingGuests = true;
  String? _loadError;
  String? _submittingGuestId;
  List<({GuestProfile guest, List<VehicleMatch> matches})> _guestEntries =
      const [];

  @override
  void initState() {
    super.initState();
    _selectedVehicle = widget.initialVehicle;
    _expandVehicleList = widget.initiallyExpandVehicleList;
    _guestFilterController.addListener(() {
      if (mounted) setState(() {});
    });
    _loadMonitoredGuests();
  }

  @override
  void dispose() {
    _guestFilterController.dispose();
    super.dispose();
  }

  static String _vKey(VehicleMatch v) {
    if (v.vin.trim().isNotEmpty) return v.vin.trim().toUpperCase();
    if (v.stockNumber.trim().isNotEmpty) {
      return v.stockNumber.trim().toUpperCase();
    }
    return v.id.trim().toUpperCase();
  }

  String _vehicleDisplayTitle(VehicleMatch v) {
    if (v.title.trim().isNotEmpty) return v.title.trim();
    return '${v.year ?? ''} ${v.make} ${v.model} ${v.trim}'.trim();
  }

  Future<void> _loadMonitoredGuests() async {
    setState(() {
      _loadingGuests = true;
      _loadError = null;
    });
    try {
      final entries = await ApiService.fetchAllGuestsWithMatches();
      if (!mounted) return;
      setState(() {
        _guestEntries = entries;
        _loadingGuests = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingGuests = false;
        _loadError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  bool _isAlreadySelectedForGuest(List<VehicleMatch> guestMatches) {
    final targetVin = _selectedVehicle.vin.trim().toUpperCase();
    final targetStock = _selectedVehicle.stockNumber.trim().toUpperCase();
    for (final m in guestMatches) {
      if (!m.isSelectedCandidate) continue;
      if (targetVin.isNotEmpty && m.vin.trim().toUpperCase() == targetVin) {
        return true;
      }
      if (targetVin.isEmpty &&
          targetStock.isNotEmpty &&
          m.stockNumber.trim().toUpperCase() == targetStock) {
        return true;
      }
    }
    return false;
  }

  Future<void> _attachToGuest(GuestProfile guest) async {
    if (_submittingGuestId != null) return;
    setState(() {
      _submittingGuestId = guest.id;
      _loadError = null;
    });
    try {
      final res = await ApiService.linkInventoryVehicleToGuest(
        guestId: guest.id,
        vehicle: _selectedVehicle,
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        _LinkVehicleOutcome(
          guest: res.guest,
          match: res.match,
          sourceVehicle: _selectedVehicle,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submittingGuestId = null;
        _loadError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hasMultipleVehicles = widget.vehicles.length > 1;
    final filterQuery = _guestFilterController.text.trim().toLowerCase();

    final filteredGuests = _guestEntries.where((entry) {
      if (filterQuery.isEmpty) return true;
      final g = entry.guest;
      final hay = '${g.allSearchableSpecsText} ${g.targetVehicleLabel}'
          .toLowerCase();
      return hay.contains(filterQuery);
    }).toList();

    return Dialog(
      key: const ValueKey('link_vehicle_to_guest_dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.person_add_alt_1_rounded,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Link Vehicle to Guest',
                          style: textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Select a vehicle and choose a monitored guest to attach it as a Selected Candidate.',
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _submittingGuestId != null
                        ? null
                        : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Step 1: Selected Individual Vehicle (with Switcher if multiple vehicles)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.directions_car_filled_rounded,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            hasMultipleVehicles
                                ? 'Selected Vehicle (${widget.vehicles.length} in results)'
                                : 'Selected Vehicle',
                            style: textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: scheme.primary,
                            ),
                          ),
                        ),
                        if (hasMultipleVehicles)
                          TextButton.icon(
                            key: const ValueKey(
                              'link_dialog_toggle_vehicle_list_button',
                            ),
                            onPressed: _submittingGuestId != null
                                ? null
                                : () => setState(
                                      () => _expandVehicleList =
                                          !_expandVehicleList,
                                    ),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: Icon(
                              _expandVehicleList
                                  ? Icons.expand_less_rounded
                                  : Icons.swap_horiz_rounded,
                              size: 18,
                            ),
                            label: Text(
                              _expandVehicleList
                                  ? 'Hide List'
                                  : 'Select Different Vehicle',
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _vehicleDisplayTitle(_selectedVehicle),
                                style: textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                [
                                  if (_selectedVehicle.vin.trim().isNotEmpty)
                                    'VIN: ${_selectedVehicle.vin.trim()}',
                                  if (_selectedVehicle.stockNumber
                                      .trim()
                                      .isNotEmpty)
                                    'Stock #${_selectedVehicle.stockNumber.trim()}',
                                  if (_selectedVehicle.location
                                      .trim()
                                      .isNotEmpty)
                                    _selectedVehicle.location.trim(),
                                ].join(' • '),
                                style: textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_selectedVehicle.price != null &&
                            _selectedVehicle.price! > 0)
                          Text(
                            _currencyFmt.format(_selectedVehicle.price),
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w900,
                              color: scheme.primary,
                            ),
                          ),
                      ],
                    ),
                    if (hasMultipleVehicles && _expandVehicleList) ...[
                      const SizedBox(height: 10),
                      const Divider(height: 1),
                      const SizedBox(height: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 155),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: widget.vehicles.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (ctx, idx) {
                            final item = widget.vehicles[idx];
                            final itemKey = _vKey(item);
                            final isChosen =
                                itemKey == _vKey(_selectedVehicle);
                            return InkWell(
                              key: ValueKey(
                                'link_dialog_vehicle_option_$itemKey',
                              ),
                              borderRadius: BorderRadius.circular(10),
                              onTap: _submittingGuestId != null
                                  ? null
                                  : () {
                                      setState(() {
                                        _selectedVehicle = item;
                                      });
                                    },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: isChosen
                                      ? scheme.primaryContainer
                                          .withValues(alpha: 0.55)
                                      : scheme.surface,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isChosen
                                        ? scheme.primary
                                        : scheme.outlineVariant,
                                    width: isChosen ? 1.5 : 1.0,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      isChosen
                                          ? Icons.radio_button_checked_rounded
                                          : Icons.radio_button_off_rounded,
                                      size: 18,
                                      color: isChosen
                                          ? scheme.primary
                                          : scheme.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _vehicleDisplayTitle(item),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style:
                                                textTheme.labelLarge?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          Text(
                                            [
                                              if (item.vin.trim().isNotEmpty)
                                                'VIN: ${item.vin.trim()}',
                                              if (item.stockNumber
                                                  .trim()
                                                  .isNotEmpty)
                                                'Stock #${item.stockNumber.trim()}',
                                            ].join(' • '),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style:
                                                textTheme.bodySmall?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (item.price != null && item.price! > 0)
                                      Text(
                                        _currencyFmt.format(item.price),
                                        style: textTheme.labelLarge?.copyWith(
                                          fontWeight: FontWeight.w800,
                                          color: scheme.primary,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Step 2: Current Monitored Guests Header & Filter
              Row(
                children: [
                  Icon(
                    Icons.people_alt_rounded,
                    size: 18,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Current Monitored Guests (${_guestEntries.length})',
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              if (_guestEntries.length > 1) ...[
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('link_guest_search_input'),
                  controller: _guestFilterController,
                  decoration: InputDecoration(
                    hintText: 'Filter guests by name or monitored vehicle...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    suffixIcon: _guestFilterController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear_rounded, size: 18),
                            onPressed: () => _guestFilterController.clear(),
                          )
                        : null,
                  ),
                ),
              ],
              if (_loadError != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.errorContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _loadError!,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onErrorContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),

              // Monitored Guests List
              Flexible(
                child: _loadingGuests
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    : _guestEntries.isEmpty
                        ? Container(
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: scheme.outlineVariant),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.person_off_outlined,
                                  size: 34,
                                  color: scheme.onSurfaceVariant,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'No Current Monitored Guests',
                                  style: textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Add a guest on the Guest & Vehicle Input tab first, then link vehicles directly to them here.',
                                  textAlign: TextAlign.center,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : filteredGuests.isEmpty
                            ? Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 20),
                                child: Text(
                                  'No monitored guests match "${_guestFilterController.text.trim()}".',
                                  textAlign: TextAlign.center,
                                  style: textTheme.bodyMedium?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              )
                            : ListView.separated(
                                shrinkWrap: true,
                                itemCount: filteredGuests.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 8),
                                itemBuilder: (ctx, idx) {
                                  final entry = filteredGuests[idx];
                                  final guest = entry.guest;
                                  final alreadySelected =
                                      _isAlreadySelectedForGuest(entry.matches);
                                  final isSubmittingThis =
                                      _submittingGuestId == guest.id;

                                  return Material(
                                    color: alreadySelected
                                        ? const Color(0xFFFFFDE7)
                                        : scheme.surface,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      side: BorderSide(
                                        color: alreadySelected
                                            ? const Color(0xFFF9A825)
                                            : scheme.outlineVariant,
                                      ),
                                    ),
                                    child: InkWell(
                                      key: ValueKey(
                                        'link_guest_option_${guest.id}',
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                      onTap: _submittingGuestId != null
                                          ? null
                                          : () => _attachToGuest(guest),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 10,
                                        ),
                                        child: Row(
                                          children: [
                                            CircleAvatar(
                                              radius: 19,
                                              backgroundColor:
                                                  scheme.primaryContainer,
                                              child: Text(
                                                guest.name.trim().isNotEmpty
                                                    ? guest.name
                                                        .trim()[0]
                                                        .toUpperCase()
                                                    : 'G',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w800,
                                                  color:
                                                      scheme.onPrimaryContainer,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      Flexible(
                                                        child: Text(
                                                          guest.name,
                                                          style: textTheme
                                                              .titleSmall
                                                              ?.copyWith(
                                                            fontWeight:
                                                                FontWeight.w800,
                                                          ),
                                                        ),
                                                      ),
                                                      if (!guest.active) ...[
                                                        const SizedBox(
                                                          width: 6,
                                                        ),
                                                        Container(
                                                          padding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                            horizontal: 6,
                                                            vertical: 1.5,
                                                          ),
                                                          decoration:
                                                              BoxDecoration(
                                                            color: scheme
                                                                .surfaceContainerHighest,
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                              8,
                                                            ),
                                                          ),
                                                          child: Text(
                                                            'Paused',
                                                            style: textTheme
                                                                .labelSmall,
                                                          ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    guest.targetVehicleLabel,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: textTheme.bodySmall
                                                        ?.copyWith(
                                                      color: scheme
                                                          .onSurfaceVariant,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    '${guest.matchCount} match${guest.matchCount == 1 ? '' : 'es'} • ${guest.selectedCandidateCount} Selected',
                                                    style: textTheme.labelSmall
                                                        ?.copyWith(
                                                      color: scheme.primary,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            if (isSubmittingThis)
                                              const SizedBox(
                                                width: 22,
                                                height: 22,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2.2,
                                                ),
                                              )
                                            else if (alreadySelected)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 10,
                                                  vertical: 5,
                                                ),
                                                decoration: BoxDecoration(
                                                  color:
                                                      const Color(0xFFFFF8E1),
                                                  borderRadius:
                                                      BorderRadius.circular(16),
                                                  border: Border.all(
                                                    color:
                                                        const Color(0xFFF9A825),
                                                  ),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    const Icon(
                                                      Icons.star_rounded,
                                                      size: 15,
                                                      color: Color(0xFFF57F17),
                                                    ),
                                                    const SizedBox(width: 4),
                                                    Text(
                                                      'Selected',
                                                      style: textTheme
                                                          .labelSmall
                                                          ?.copyWith(
                                                        color: const Color(
                                                          0xFF795548,
                                                        ),
                                                        fontWeight:
                                                            FontWeight.w800,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              )
                                            else
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 10,
                                                  vertical: 6,
                                                ),
                                                decoration: BoxDecoration(
                                                  color:
                                                      scheme.primaryContainer,
                                                  borderRadius:
                                                      BorderRadius.circular(16),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      Icons.star_border_rounded,
                                                      size: 16,
                                                      color: scheme
                                                          .onPrimaryContainer,
                                                    ),
                                                    const SizedBox(width: 4),
                                                    Text(
                                                      'Attach',
                                                      style: textTheme
                                                          .labelSmall
                                                          ?.copyWith(
                                                        color: scheme
                                                            .onPrimaryContainer,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

