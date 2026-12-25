import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/api_service.dart';
import '../services/local_engine.dart';
import '../services/read_only_share_service.dart';
import '../theme/app_theme.dart';
import '../widgets/copyable_identifier_badge.dart';

class ReadOnlySharedListScreen extends StatefulWidget {
  final ReadOnlySharedListPayload payload;
  final ThemeMode themeMode;
  final VoidCallback? onToggleTheme;
  final bool isLocalPreview;

  const ReadOnlySharedListScreen({
    super.key,
    required this.payload,
    this.themeMode = ThemeMode.light,
    this.onToggleTheme,
    this.isLocalPreview = false,
  });

  @override
  State<ReadOnlySharedListScreen> createState() =>
      _ReadOnlySharedListScreenState();
}

class _ReadOnlySharedListScreenState extends State<ReadOnlySharedListScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  String _sortBy = 'score';
  bool _filterMarkedOnly = false;
  late Set<String> _expandedGuestIds;
  Map<String, Map<String, dynamic>> _catalogByVin = const {};

  final NumberFormat _currencyFmt = NumberFormat.currency(
    symbol: r'$',
    decimalDigits: 0,
  );
  final NumberFormat _numberFmt = NumberFormat.decimalPattern();

  @override
  void initState() {
    super.initState();
    final guests = widget.payload.guests;
    _expandedGuestIds = guests.length <= 3
        ? guests.map((g) => g.id).toSet()
        : (guests.isNotEmpty ? {guests.first.id} : <String>{});
    unawaited(_hydrateCatalogPhotosIfNeeded());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _hydrateCatalogPhotosIfNeeded() async {
    final needsHydration = widget.payload.guests.any(
      (g) => g.vehicles.any(
        (v) => !v.isThirdPartyCandidate && v.photoUrl.isEmpty && v.vin.isNotEmpty,
      ),
    );
    if (!needsHydration) return;
    try {
      final catalog = await LocalScoutEngine.fetchEntirePrestonCatalog();
      if (!mounted || catalog.isEmpty) return;
      final byVin = <String, Map<String, dynamic>>{};
      for (final item in catalog) {
        final vin = (item['vin']?.toString() ?? '').trim().toUpperCase();
        if (vin.isNotEmpty) byVin[vin] = item;
      }
      setState(() {
        _catalogByVin = byVin;
      });
    } catch (_) {}
  }

  ReadOnlySharedVehicle _resolveVehicle(ReadOnlySharedVehicle raw) {
    if (raw.isThirdPartyCandidate || raw.vin.isEmpty) return raw;
    final cat = _catalogByVin[raw.vin.toUpperCase()];
    if (cat == null) return raw;
    return raw.enrichFromCatalogMap(cat);
  }

  String _formatTimestamp(String? iso) {
    if (iso == null || iso.trim().isEmpty) return '';
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return iso;
    return DateFormat('MMM d, yyyy • h:mm a').format(dt);
  }

  Future<void> _openExternalUrl(String rawUrl) async {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isSingleGuest = widget.payload.isSingleGuest;

    return SkyMistBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          automaticallyImplyLeading: widget.isLocalPreview,
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.asset(
                  'assets/images/app_icon.png',
                  width: 32,
                  height: 32,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.directions_car_filled_rounded,
                      color: scheme.onPrimary,
                      size: 18,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  widget.payload.title,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
              child: Container(
                key: const ValueKey('readonly_no_login_badge'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: scheme.outlineVariant,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.visibility_outlined,
                      size: 15,
                      color: scheme.onSecondaryContainer,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Read-Only',
                      style: textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.onToggleTheme != null)
              IconButton(
                tooltip: widget.themeMode == ThemeMode.light
                    ? 'Switch to Dark Mode'
                    : 'Switch to Light Mode',
                onPressed: widget.onToggleTheme,
                icon: Icon(
                  widget.themeMode == ThemeMode.light
                      ? Icons.dark_mode_outlined
                      : Icons.light_mode_outlined,
                ),
              ),
            const SizedBox(width: 6),
          ],
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1040),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildReadOnlyTopBanner(scheme, textTheme),
                  const SizedBox(height: 16),
                  if (isSingleGuest)
                    _buildSingleGuestView(
                      widget.payload.guests.single,
                      scheme,
                      textTheme,
                    )
                  else
                    _buildGuestListView(scheme, textTheme),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReadOnlyTopBanner(ColorScheme scheme, TextTheme textTheme) {
    final sharedFormatted = _formatTimestamp(widget.payload.sharedAt);
    final totalGuests = widget.payload.guests.length;
    final totalVehicles = widget.payload.totalVehiclesCount;

    return Container(
      key: const ValueKey('readonly_shared_screen_banner'),
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.iridescentHeroDecoration(
        context,
        borderRadius: 22,
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: scheme.primary,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.lock_open_rounded,
                  size: 16,
                  color: scheme.onPrimary,
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Read-Only Shared List • No Login Required',
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (sharedFormatted.isNotEmpty)
                          'Shared $sharedFormatted',
                        if (!widget.payload.isSingleGuest)
                          '$totalGuests guest${totalGuests == 1 ? '' : 's'}',
                        '$totalVehicles vehicle${totalVehicles == 1 ? '' : 's'}',
                      ].join(' • '),
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (kIsWeb && !widget.isLocalPreview)
            Text(
              'Preston Motor Guest Scout',
              style: textTheme.labelMedium?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w800,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildGuestListView(ColorScheme scheme, TextTheme textTheme) {
    final q = _query.trim().toLowerCase();
    final filtered = widget.payload.guests.where((g) {
      if (q.isEmpty) return true;
      return g.searchableText.contains(q);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('readonly_search_input'),
          controller: _searchCtrl,
          onChanged: (v) => setState(() => _query = v),
          decoration: InputDecoration(
            hintText:
                'Search shared guests by name, make/model, trim, VIN, or stock #...',
            prefixIcon: const Icon(Icons.search_rounded),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            suffixIcon: _query.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear_rounded),
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() => _query = '');
                    },
                  )
                : null,
          ),
        ),
        const SizedBox(height: 14),
        if (filtered.isEmpty)
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: scheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Center(
                child: Text(
                  'No shared guests match "$_query".',
                  style: textTheme.bodyLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          )
        else
          ...filtered.map((guest) {
            final isExpanded = _expandedGuestIds.contains(guest.id);
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _buildReadOnlyGuestCard(
                guest: guest,
                isExpanded: isExpanded,
                onToggleExpand: () {
                  setState(() {
                    if (isExpanded) {
                      _expandedGuestIds.remove(guest.id);
                    } else {
                      _expandedGuestIds.add(guest.id);
                    }
                  });
                },
                scheme: scheme,
                textTheme: textTheme,
              ),
            );
          }),
      ],
    );
  }

  Widget _buildReadOnlyGuestCard({
    required ReadOnlySharedGuest guest,
    required bool isExpanded,
    required VoidCallback onToggleExpand,
    required ColorScheme scheme,
    required TextTheme textTheme,
  }) {
    final hasVehicles = guest.vehicles.isNotEmpty;

    return Card(
      key: ValueKey('readonly_guest_card_${guest.id}'),
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: hasVehicles ? onToggleExpand : null,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CircleAvatar(
                        radius: 21,
                        backgroundColor: scheme.primaryContainer,
                        child: Text(
                          guest.initials,
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              guest.name,
                              style: textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              guest.targetSummaryLabel,
                              style: textTheme.bodyMedium?.copyWith(
                                color: scheme.primary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (widget.payload.includeContactInfo &&
                                (guest.phone.isNotEmpty ||
                                    guest.email.isNotEmpty)) ...[
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 12,
                                runSpacing: 4,
                                children: [
                                  if (guest.phone.isNotEmpty)
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.phone_outlined,
                                          size: 14,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          guest.phone,
                                          style: textTheme.bodySmall?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  if (guest.email.isNotEmpty)
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.email_outlined,
                                          size: 14,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          guest.email,
                                          style: textTheme.bodySmall?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: guest.totalMatchCount > 0
                                  ? const Color(0xFFE6F4EA)
                                  : scheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              '${guest.totalMatchCount} Match${guest.totalMatchCount == 1 ? '' : 'es'}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: guest.totalMatchCount > 0
                                    ? const Color(0xFF137333)
                                    : scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          if (guest.selectedCandidateCount > 0) ...[
                            const SizedBox(height: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.tertiaryContainer,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Text(
                                '${guest.selectedCandidateCount} Marked',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: scheme.onTertiaryContainer,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (hasVehicles) ...[
                        const SizedBox(width: 6),
                        Icon(
                          isExpanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  _buildTargetSpecChips(guest.targets, scheme, textTheme),
                  if (widget.payload.includeNotes &&
                      guest.notes.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    _buildNotesBox(guest.notes, scheme, textTheme),
                  ],
                ],
              ),
            ),
          ),
          if (isExpanded && hasVehicles) ...[
            Divider(height: 1, color: scheme.outlineVariant),
            Container(
              color: scheme.surfaceContainerLowest,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      guest.vehicles.length < guest.totalMatchCount
                          ? 'Showing top ${guest.vehicles.length} of ${guest.totalMatchCount} matched vehicles'
                          : 'Matched Vehicles (${guest.vehicles.length})',
                      style: textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  ...guest.vehicles.map(
                    (rawV) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _buildReadOnlyVehicleCard(
                        _resolveVehicle(rawV),
                        scheme,
                        textTheme,
                        compact: true,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSingleGuestView(
    ReadOnlySharedGuest guest,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    final allVehicles = guest.vehicles.map(_resolveVehicle).toList();
    final markedCount =
        allVehicles.where((v) => v.isSelectedCandidate).length;

    final q = _query.trim().toLowerCase();
    final visible = allVehicles.where((v) {
      if (_filterMarkedOnly && !v.isSelectedCandidate) return false;
      if (q.isEmpty) return true;
      final hay =
          '${v.title} ${v.make} ${v.model} ${v.trim} ${v.vin} ${v.stockNumber} ${v.location} ${v.exteriorColor}'
              .toLowerCase();
      return hay.contains(q);
    }).toList();

    int compareByDateFound(
      ReadOnlySharedVehicle a,
      ReadOnlySharedVehicle b, {
      required bool newestFirst,
    }) {
      final aMs = a.foundAt.trim().isNotEmpty
          ? DateTime.tryParse(a.foundAt.trim())?.toUtc().millisecondsSinceEpoch
          : null;
      final bMs = b.foundAt.trim().isNotEmpty
          ? DateTime.tryParse(b.foundAt.trim())?.toUtc().millisecondsSinceEpoch
          : null;
      if (aMs != null && bMs != null) {
        final cmp = newestFirst ? bMs.compareTo(aMs) : aMs.compareTo(bMs);
        if (cmp != 0) return cmp;
      } else if (aMs != null && bMs == null) {
        return -1;
      } else if (aMs == null && bMs != null) {
        return 1;
      }
      final scoreCmp = b.matchScore.compareTo(a.matchScore);
      if (scoreCmp != 0) return scoreCmp;
      return (a.price ?? double.maxFinite)
          .compareTo(b.price ?? double.maxFinite);
    }

    switch (_sortBy) {
      case 'date_found_desc':
        visible.sort((a, b) => compareByDateFound(a, b, newestFirst: true));
        break;
      case 'date_found_asc':
        visible.sort((a, b) => compareByDateFound(a, b, newestFirst: false));
        break;
      case 'price_asc':
        visible.sort(
          (a, b) => (a.price ?? double.maxFinite)
              .compareTo(b.price ?? double.maxFinite),
        );
        break;
      case 'price_desc':
        visible.sort((a, b) => (b.price ?? 0).compareTo(a.price ?? 0));
        break;
      default:
        visible.sort((a, b) {
          if (a.isSelectedCandidate != b.isSelectedCandidate) {
            return b.isSelectedCandidate ? 1 : -1;
          }
          final cmp = b.matchScore.compareTo(a.matchScore);
          if (cmp != 0) return cmp;
          return (a.price ?? double.maxFinite)
              .compareTo(b.price ?? double.maxFinite);
        });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: scheme.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: scheme.primaryContainer,
                      child: Text(
                        guest.initials,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            guest.name,
                            style: textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            guest.targetSummaryLabel,
                            style: textTheme.bodyMedium?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (widget.payload.includeContactInfo &&
                    (guest.phone.isNotEmpty || guest.email.isNotEmpty)) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    children: [
                      if (guest.phone.isNotEmpty)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.phone_outlined,
                              size: 16,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              guest.phone,
                              style: textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      if (guest.email.isNotEmpty)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.email_outlined,
                              size: 16,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              guest.email,
                              style: textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                _buildTargetSpecChips(guest.targets, scheme, textTheme),
                if (widget.payload.includeNotes && guest.notes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _buildNotesBox(guest.notes, scheme, textTheme),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 340,
              child: TextField(
                key: const ValueKey('readonly_search_input'),
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Filter vehicles by trim, color, location, VIN...',
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                ),
              ),
            ),
            if (!widget.payload.markedOnly &&
                markedCount > 0 &&
                markedCount < allVehicles.length)
              FilterChip(
                selected: _filterMarkedOnly,
                onSelected: (v) => setState(() => _filterMarkedOnly = v),
                avatar: const Icon(Icons.star_rounded, size: 17),
                label: Text('Marked Vehicles ($markedCount)'),
              ),
            ChoiceChip(
              selected: _sortBy == 'score',
              onSelected: (_) => setState(() => _sortBy = 'score'),
              label: const Text('Best Match'),
            ),
            ChoiceChip(
              key: const ValueKey('readonly_sort_date_found_desc'),
              selected: _sortBy == 'date_found_desc',
              onSelected: (_) => setState(() => _sortBy = 'date_found_desc'),
              label: const Text('Date Found: Newest'),
            ),
            ChoiceChip(
              key: const ValueKey('readonly_sort_date_found_asc'),
              selected: _sortBy == 'date_found_asc',
              onSelected: (_) => setState(() => _sortBy = 'date_found_asc'),
              label: const Text('Date Found: Oldest'),
            ),
            ChoiceChip(
              selected: _sortBy == 'price_asc',
              onSelected: (_) => setState(() => _sortBy = 'price_asc'),
              label: const Text('Price: Low to High'),
            ),
            ChoiceChip(
              selected: _sortBy == 'price_desc',
              onSelected: (_) => setState(() => _sortBy = 'price_desc'),
              label: const Text('Price: High to Low'),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (visible.isEmpty)
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: scheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Center(
                child: Text(
                  allVehicles.isEmpty
                      ? 'No vehicles are currently listed in this shared view.'
                      : 'No shared vehicles match your filter.',
                  style: textTheme.bodyLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          )
        else
          ...visible.map(
            (v) => Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: _buildReadOnlyVehicleCard(v, scheme, textTheme),
            ),
          ),
      ],
    );
  }

  Widget _buildTargetSpecChips(
    List<ReadOnlySharedTarget> targets,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    final chips = <String>[];
    for (final t in targets) {
      if (t.condition != 'Any' && t.condition.isNotEmpty) {
        chips.add(t.condition);
      }
      if (t.vehicleType != 'Any' && t.vehicleType.isNotEmpty) {
        chips.add(t.vehicleType);
      }
      if (t.drivetrain != 'Any' && t.drivetrain.isNotEmpty) {
        chips.add(t.drivetrain);
      }
      if (t.transmission != 'Any' && t.transmission.isNotEmpty) {
        chips.add('${t.transmission} Trans.');
      }
      if (t.minPrice != null &&
          t.minPrice! > 0 &&
          t.maxPrice != null &&
          t.maxPrice! > 0) {
        chips.add(
          '${_currencyFmt.format(t.minPrice)}–${_currencyFmt.format(t.maxPrice)}',
        );
      } else if (t.minPrice != null && t.minPrice! > 0) {
        chips.add('From ${_currencyFmt.format(t.minPrice)}');
      } else if (t.maxPrice != null && t.maxPrice! > 0) {
        chips.add('Up to ${_currencyFmt.format(t.maxPrice)}');
      }
      if (t.maxMileage != null && t.maxMileage! > 0) {
        chips.add('Under ${_numberFmt.format(t.maxMileage)} mi');
      }
      if (t.exteriorColor.isNotEmpty) chips.add(t.exteriorColor);
      if (t.doors.isNotEmpty) chips.add(t.doors);
      if (t.bedLength.isNotEmpty) chips.add('${t.bedLength} Bed');
      chips.addAll(t.features.take(4));
      if (widget.payload.includeNotes && t.notes.isNotEmpty) {
        chips.add('Note: ${t.notes}');
      }
    }
    if (chips.isEmpty) return const SizedBox.shrink();

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: chips.toSet().take(12).map((label) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            style: textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildNotesBox(
    List<ReadOnlySharedNote> notes,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.sticky_note_2_outlined,
                size: 16,
                color: scheme.primary,
              ),
              const SizedBox(width: 6),
              Text(
                'Client Notes (${notes.length})',
                style: textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ...notes.map((n) {
            final stamp = _formatTimestamp(n.createdAt);
            return Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                stamp.isNotEmpty ? '• ${n.text} ($stamp)' : '• ${n.text}',
                style: textTheme.bodySmall,
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildReadOnlyVehicleCard(
    ReadOnlySharedVehicle v,
    ColorScheme scheme,
    TextTheme textTheme, {
    bool compact = false,
  }) {
    final keyId = v.vin.isNotEmpty ? v.vin : v.stockNumber;
    final resolvedPhoto = ApiService.resolveVehiclePhotoUrl(v.photoUrl);
    final specs = <String>[
      if (v.trim.isNotEmpty) 'Trim: ${v.trim}',
      if (v.mileage > 0) '${_numberFmt.format(v.mileage)} mi',
      if (v.drivetrain.isNotEmpty) v.drivetrain,
      if (v.transmission.isNotEmpty) v.transmission,
      if (v.exteriorColor.isNotEmpty) 'Ext: ${v.exteriorColor}',
      if (v.interiorColor.isNotEmpty) 'Int: ${v.interiorColor}',
      if (v.doors.isNotEmpty) v.doors,
      if (v.bedLength.isNotEmpty) '${v.bedLength} Bed',
    ];

    return Card(
      key: ValueKey('readonly_vehicle_card_$keyId'),
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: v.isSelectedCandidate
              ? scheme.primary.withValues(alpha: 0.65)
              : scheme.outlineVariant,
          width: v.isSelectedCandidate ? 1.5 : 1,
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 660;
          final photoBox = Stack(
            children: [
              Container(
                height: compact ? 165 : (wide ? 210 : 190),
                width: double.infinity,
                color: scheme.surfaceContainerHighest,
                child: resolvedPhoto.isNotEmpty
                    ? Image.network(
                        resolvedPhoto,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Center(
                          child: Icon(
                            Icons.directions_car_filled_rounded,
                            size: 46,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : Center(
                        child: Icon(
                          Icons.directions_car_filled_rounded,
                          size: 46,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
              ),
              if (v.condition.isNotEmpty)
                Positioned(
                  top: 8,
                  left: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3.5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      v.condition,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              if (v.isSelectedCandidate)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3.5,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.star_rounded,
                          size: 13,
                          color: scheme.onPrimary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Marked',
                          style: TextStyle(
                            color: scheme.onPrimary,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );

          final detailsBox = Padding(
            padding: EdgeInsets.all(compact ? 13 : 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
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
                          const SizedBox(height: 3),
                          Text(
                            v.isThirdPartyCandidate
                                ? '${v.location} • ${v.sourceHostLabel}'
                                : v.location,
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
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
                          style: textTheme.titleMedium?.copyWith(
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
                        if (v.foundAt.trim().isNotEmpty)
                          Text(
                            'Found ${_formatTimestamp(v.foundAt)}',
                            style: textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (v.vin.isNotEmpty)
                      CopyableIdentifierBadge.vin(v.vin, compact: true),
                    if (v.stockNumber.isNotEmpty)
                      CopyableIdentifierBadge.stock(
                        v.stockNumber,
                        compact: true,
                      ),
                  ],
                ),
                if (specs.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: specs.map((pill) {
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3.5,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(color: scheme.outlineVariant),
                        ),
                        child: Text(
                          pill,
                          style: textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
                if (v.listingUrl.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: () => _openExternalUrl(v.listingUrl),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('Open Vehicle Listing'),
                  ),
                ],
              ],
            ),
          );

          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: compact ? 220 : 260, child: photoBox),
                Expanded(child: detailsBox),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              photoBox,
              detailsBox,
            ],
          );
        },
      ),
    );
  }
}
