import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import 'copyable_identifier_badge.dart';

class ThirdPartyMatchesOverlayDialog extends StatefulWidget {
  final GuestProfile guest;
  final ThirdPartySearchResult searchResult;
  final void Function(GuestProfile updatedGuest, List<VehicleMatch> updatedMatches)
      onCandidatesUpdated;

  const ThirdPartyMatchesOverlayDialog({
    super.key,
    required this.guest,
    required this.searchResult,
    required this.onCandidatesUpdated,
  });

  @override
  State<ThirdPartyMatchesOverlayDialog> createState() =>
      _ThirdPartyMatchesOverlayDialogState();
}

class _ThirdPartyMatchesOverlayDialogState
    extends State<ThirdPartyMatchesOverlayDialog> {
  late List<VehicleMatch> _items;
  late final Set<String> _preExistingSelectedKeys;
  final Set<String> _newlyAddedSessionKeys = <String>{};
  final Set<String> _busyKeys = <String>{};
  bool _canceling = false;

  @override
  void initState() {
    super.initState();
    _items = List<VehicleMatch>.from(widget.searchResult.matches);
    _preExistingSelectedKeys = _items
        .where((m) => m.isSelectedCandidate)
        .map(_candidateKey)
        .toSet();
  }

  String _candidateKey(VehicleMatch m) =>
      m.vin.trim().isNotEmpty ? m.vin.trim() : m.id.trim();

  int _selectedCount() => _items.where((m) => m.isSelectedCandidate).length;

  Future<void> _toggleOverlayCandidate(VehicleMatch match) async {
    final key = _candidateKey(match);
    if (key.isEmpty || _busyKeys.contains(key) || _canceling) return;

    final nextSelected = !match.isSelectedCandidate;
    setState(() {
      _busyKeys.add(key);
    });

    try {
      if (nextSelected) {
        final res = await ApiService.selectThirdPartyCandidate(
          guestId: widget.guest.id,
          candidate: match,
        );
        if (!_preExistingSelectedKeys.contains(key)) {
          _newlyAddedSessionKeys.add(key);
        }
        widget.onCandidatesUpdated(res.guest, res.matches);
        if (!mounted) return;
        setState(() {
          _items = _items.map((m) {
            if (_candidateKey(m) != key) return m;
            return res.match;
          }).toList();
        });
      } else {
        final res = await ApiService.setMatchSelectedCandidate(
          guestId: widget.guest.id,
          vin: key,
          selected: false,
        );
        _newlyAddedSessionKeys.remove(key);
        widget.onCandidatesUpdated(res.guest, res.matches);
        if (!mounted) return;
        setState(() {
          _items = _items.map((m) {
            if (_candidateKey(m) != key) return m;
            return m.copyWith(
              isSelectedCandidate: false,
              clearSelectedAt: true,
              selectedUpdatedAt: DateTime.now().toUtc().toIso8601String(),
            );
          }).toList();
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update candidate: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _busyKeys.remove(key));
      }
    }
  }

  Future<void> _handleCancelExtraSearch() async {
    if (_canceling) return;
    setState(() => _canceling = true);
    try {
      if (_newlyAddedSessionKeys.isNotEmpty) {
        final res = await ApiService.cancelThirdPartyCandidatesSession(
          guestId: widget.guest.id,
          addedVins: _newlyAddedSessionKeys.toList(),
        );
        widget.onCandidatesUpdated(res.guest, res.matches);
      }
      if (!mounted) return;
      Navigator.of(context).pop(
        (canceled: true, selectedCount: 0),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _canceling = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not cancel search: $e')),
      );
    }
  }

  void _handleDone() {
    if (_canceling) return;
    Navigator.of(context).pop(
      (canceled: false, selectedCount: _selectedCount()),
    );
  }

  Future<void> _openExternalListing(String rawUrl) async {
    if (rawUrl.trim().isEmpty) return;
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final currencyFmt = NumberFormat.currency(symbol: '\$', decimalDigits: 0);
    final numberFmt = NumberFormat.decimalPattern();
    final selectedTotal = _selectedCount();
    final res = widget.searchResult;

    return Dialog(
      key: const ValueKey('third_party_matches_overlay'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880, maxHeight: 740),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Overlay Header
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 14, 14),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                border: Border(
                  bottom: BorderSide(color: scheme.outlineVariant),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Icons.travel_explore_rounded,
                          color: scheme.onPrimaryContainer,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${res.dealershipName} • Extra Location Results',
                              style: textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${_items.length} Matching Vehicle${_items.length == 1 ? '' : 's'} Found (scanned ${numberFmt.format(res.totalInventoryScanned)} vehicles on ${res.websiteUrl})',
                              style: textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Cancel Extra Search',
                        onPressed:
                            _canceling ? null : _handleCancelExtraSearch,
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 16,
                          color: scheme.onSecondaryContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Third-party matches are NOT added to Found Matches unless you select them as a candidate below.',
                            style: textTheme.labelMedium?.copyWith(
                              color: scheme.onSecondaryContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Overlay Match Cards List
            Expanded(
              child: _items.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.search_off_rounded,
                              size: 46,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'No Matching Vehicles Found at ${res.dealershipName}',
                              textAlign: TextAlign.center,
                              style: textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              res.summary,
                              textAlign: TextAlign.center,
                              style: textTheme.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView.separated(
                      scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                      padding: const EdgeInsets.all(16),
                      itemCount: _items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, idx) {
                        final m = _items[idx];
                        return _buildOverlayMatchCard(
                          m,
                          scheme,
                          textTheme,
                          currencyFmt,
                          numberFmt,
                        );
                      },
                    ),
            ),

            // Sticky Overlay Footer Actions
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                border: Border(
                  top: BorderSide(color: scheme.outlineVariant),
                ),
              ),
              child: Wrap(
                spacing: 12,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('cancel_third_party_search_button'),
                    onPressed: _canceling ? null : _handleCancelExtraSearch,
                    icon: _canceling
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.cancel_outlined, size: 18),
                    label: const Text('Cancel Extra Search'),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('done_third_party_search_button'),
                    onPressed: _canceling ? null : _handleDone,
                    icon: Icon(
                      selectedTotal > 0
                          ? Icons.check_circle_rounded
                          : Icons.check_rounded,
                      size: 18,
                    ),
                    label: Text(
                      selectedTotal > 0
                          ? 'Done ($selectedTotal Candidate${selectedTotal == 1 ? '' : 's'} Selected)'
                          : 'Done',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOverlayMatchCard(
    VehicleMatch m,
    ColorScheme scheme,
    TextTheme textTheme,
    NumberFormat currencyFmt,
    NumberFormat numberFmt,
  ) {
    final key = _candidateKey(m);
    final isBusy = _busyKeys.contains(key);
    final photoUrl = ApiService.resolveVehiclePhotoUrl(m.photoUrl);

    return Card(
      key: ValueKey('overlay_match_card_$key'),
      elevation: m.isSelectedCandidate ? 2 : 0,
      color: m.isSelectedCandidate
          ? scheme.primaryContainer.withValues(alpha: 0.22)
          : scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: m.isSelectedCandidate
              ? const Color(0xFFD99B00)
              : scheme.outlineVariant,
          width: m.isSelectedCandidate ? 1.8 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth > 560;
            final photoBox = ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: wide ? 175 : double.infinity,
                height: wide ? 122 : 160,
                color: scheme.surfaceContainerHighest,
                child: photoUrl.isNotEmpty
                    ? Image.network(
                        photoUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Icon(
                          Icons.directions_car,
                          size: 40,
                          color: scheme.onSurfaceVariant,
                        ),
                      )
                    : Icon(
                        Icons.directions_car,
                        size: 40,
                        color: scheme.onSurfaceVariant,
                      ),
              ),
            );

            final detailsColumn = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (m.isSelectedCandidate ||
                    m.trim.trim().isNotEmpty ||
                    m.targetLabel.isNotEmpty) ...[
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (m.isSelectedCandidate)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF0C2),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFD99B00)),
                          ),
                          child: Text(
                            'SELECTED CANDIDATE • ADDED TO MATCHES',
                            style: textTheme.labelSmall?.copyWith(
                              color: const Color(0xFF7A5200),
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      if (m.trim.trim().isNotEmpty)
                        Container(
                          key: ValueKey('overlay_trim_badge_$key'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.workspace_premium_outlined,
                                size: 12,
                                color: scheme.onPrimaryContainer,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Trim: ${m.trim.trim()}',
                                style: textTheme.labelSmall?.copyWith(
                                  color: scheme.onPrimaryContainer,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (m.targetLabel.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Matches: ${m.targetLabel}',
                            style: textTheme.labelSmall?.copyWith(
                              color: scheme.onSecondaryContainer,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            m.title,
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            [
                              m.location,
                              if (m.trim.trim().isNotEmpty) m.trim.trim(),
                              if (m.mileage > 0)
                                '${numberFmt.format(m.mileage)} mi',
                              if (m.condition.isNotEmpty) m.condition,
                              if (m.exteriorColor.isNotEmpty) m.exteriorColor,
                            ].join(' • '),
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      m.price != null
                          ? currencyFmt.format(m.price)
                          : 'Call for Price',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: scheme.primary,
                      ),
                    ),
                  ],
                ),
                if (m.matchedFeatures.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 5,
                    children: m.matchedFeatures.take(4).map((feat) {
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFC4EED0),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Text(
                          feat,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF0F5223),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (m.vin.trim().isNotEmpty)
                          CopyableIdentifierBadge.vin(
                            m.vin,
                            compact: true,
                          ),
                        if (m.stockNumber.trim().isNotEmpty)
                          CopyableIdentifierBadge.stock(
                            m.stockNumber,
                            compact: true,
                          ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (m.listingUrl.trim().isNotEmpty)
                          TextButton.icon(
                            onPressed: () => _openExternalListing(m.listingUrl),
                            icon: const Icon(Icons.open_in_new, size: 15),
                            label: const Text('View Listing'),
                          ),
                        m.isSelectedCandidate
                            ? FilledButton.tonalIcon(
                                key: ValueKey('overlay_select_candidate_$key'),
                                onPressed: isBusy
                                    ? null
                                    : () => _toggleOverlayCandidate(m),
                                icon: isBusy
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.star_rounded,
                                        size: 17,
                                        color: Color(0xFFB37A00),
                                      ),
                                label: const Text('Selected Candidate'),
                              )
                            : FilledButton.icon(
                                key: ValueKey('overlay_select_candidate_$key'),
                                onPressed: isBusy
                                    ? null
                                    : () => _toggleOverlayCandidate(m),
                                icon: isBusy
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.star_border_rounded,
                                        size: 17,
                                      ),
                                label: const Text('Select Candidate'),
                              ),
                      ],
                    ),
                  ],
                ),
              ],
            );

            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  photoBox,
                  const SizedBox(width: 14),
                  Expanded(child: detailsColumn),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                photoBox,
                const SizedBox(height: 10),
                detailsColumn,
              ],
            );
          },
        ),
      ),
    );
  }
}
