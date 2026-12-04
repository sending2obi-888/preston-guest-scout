import 'dart:async';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/models.dart';
import '../screens/read_only_shared_list_screen.dart';
import '../services/read_only_share_service.dart';

class ShareReadOnlyLinkDialog extends StatefulWidget {
  final bool isSingleGuestMode;
  final GuestProfile? singleGuest;
  final List<VehicleMatch> singleGuestMatches;
  final bool initialMarkedOnly;
  final List<({GuestProfile guest, List<VehicleMatch> matches})> allGuestItems;
  final Set<String>? filteredGuestIds;

  const ShareReadOnlyLinkDialog._({
    super.key,
    required this.isSingleGuestMode,
    this.singleGuest,
    this.singleGuestMatches = const [],
    this.initialMarkedOnly = false,
    this.allGuestItems = const [],
    this.filteredGuestIds,
  });

  factory ShareReadOnlyLinkDialog.forGuestList({
    Key? key,
    required List<({GuestProfile guest, List<VehicleMatch> matches})> items,
    Set<String>? filteredGuestIds,
  }) {
    return ShareReadOnlyLinkDialog._(
      key: key,
      isSingleGuestMode: false,
      allGuestItems: items,
      filteredGuestIds: filteredGuestIds,
    );
  }

  factory ShareReadOnlyLinkDialog.forSingleGuest({
    Key? key,
    required GuestProfile guest,
    required List<VehicleMatch> matches,
    bool initialMarkedOnly = false,
  }) {
    return ShareReadOnlyLinkDialog._(
      key: key,
      isSingleGuestMode: true,
      singleGuest: guest,
      singleGuestMatches: matches,
      initialMarkedOnly: initialMarkedOnly,
    );
  }

  @override
  State<ShareReadOnlyLinkDialog> createState() =>
      _ShareReadOnlyLinkDialogState();
}

class _ShareReadOnlyLinkDialogState extends State<ShareReadOnlyLinkDialog> {
  bool _includeContactInfo = false;
  bool _includeNotes = false;
  late bool _markedOnly;
  bool _onlyFilteredGuests = false;
  bool _copied = false;
  Timer? _copiedResetTimer;

  @override
  void initState() {
    super.initState();
    final hasMarked =
        widget.singleGuestMatches.any((m) => m.isSelectedCandidate);
    _markedOnly = widget.initialMarkedOnly && hasMarked;
    final hasFilterSubset = widget.filteredGuestIds != null &&
        widget.filteredGuestIds!.isNotEmpty &&
        widget.filteredGuestIds!.length < widget.allGuestItems.length;
    _onlyFilteredGuests = hasFilterSubset;
  }

  @override
  void dispose() {
    _copiedResetTimer?.cancel();
    super.dispose();
  }

  ReadOnlySharedListPayload _buildCurrentPayload() {
    if (widget.isSingleGuestMode && widget.singleGuest != null) {
      return ReadOnlyShareService.buildSingleGuestPayload(
        guest: widget.singleGuest!,
        matches: widget.singleGuestMatches,
        includeContactInfo: _includeContactInfo,
        includeNotes: _includeNotes,
        markedOnly: _markedOnly,
      );
    }

    final items = _onlyFilteredGuests && widget.filteredGuestIds != null
        ? widget.allGuestItems
            .where((it) => widget.filteredGuestIds!.contains(it.guest.id))
            .toList()
        : widget.allGuestItems;

    return ReadOnlyShareService.buildGuestListPayload(
      items: items,
      includeContactInfo: _includeContactInfo,
      includeNotes: _includeNotes,
    );
  }

  Future<void> _copyLink(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    _copiedResetTimer?.cancel();
    setState(() => _copied = true);
    _copiedResetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 2),
        content: Text('Copied read-only link to clipboard (no login required).'),
      ),
    );
  }

  Future<void> _sendViaEmail(
    ReadOnlySharedListPayload payload,
    String url,
  ) async {
    final subject = Uri.encodeComponent(payload.title);
    final body = Uri.encodeComponent(
      'Here is the read-only link to view ${payload.title} (no login required):\n\n$url',
    );
    final uri = Uri.parse('mailto:?subject=$subject&body=$body');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _sendViaSms(
    ReadOnlySharedListPayload payload,
    String url,
  ) async {
    final body = Uri.encodeComponent('${payload.title} (Read-Only): $url');
    final uri = Uri.parse('sms:?body=$body');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  void _openLocalPreview(ReadOnlySharedListPayload payload) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) => ReadOnlySharedListScreen(
          payload: payload,
          isLocalPreview: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final payload = _buildCurrentPayload();
    final shareUrl = ReadOnlyShareService.buildPublicReadOnlyUrl(payload);

    final markedMatchesCount = widget.singleGuestMatches
        .where((m) => m.isSelectedCandidate)
        .length;
    final hasFilterSubset = widget.filteredGuestIds != null &&
        widget.filteredGuestIds!.isNotEmpty &&
        widget.filteredGuestIds!.length < widget.allGuestItems.length;

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.share_outlined, color: scheme.primary),
          const SizedBox(width: 10),
          const Expanded(
            child: Text('Share Read-Only Link'),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.lock_open_rounded,
                      size: 18,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Anyone with this link can open a read-only view in their browser — no Google login or account required.',
                        style: textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              if (widget.isSingleGuestMode && markedMatchesCount > 0) ...[
                const SizedBox(height: 14),
                Text(
                  'Vehicles to Include',
                  style: textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      key: const ValueKey('share_scope_all_matches'),
                      selected: !_markedOnly,
                      onSelected: (_) => setState(() => _markedOnly = false),
                      label: Text(
                        'All Found Matches (${widget.singleGuestMatches.length})',
                      ),
                    ),
                    ChoiceChip(
                      key: const ValueKey('share_scope_marked_only'),
                      selected: _markedOnly,
                      onSelected: (_) => setState(() => _markedOnly = true),
                      label: Text(
                        'Marked Vehicles Only ($markedMatchesCount)',
                      ),
                    ),
                  ],
                ),
              ],

              if (!widget.isSingleGuestMode && hasFilterSubset) ...[
                const SizedBox(height: 14),
                Text(
                  'Guests to Include',
                  style: textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      key: const ValueKey('share_scope_all_guests'),
                      selected: !_onlyFilteredGuests,
                      onSelected: (_) =>
                          setState(() => _onlyFilteredGuests = false),
                      label: Text(
                        'All Monitored Guests (${widget.allGuestItems.length})',
                      ),
                    ),
                    ChoiceChip(
                      key: const ValueKey('share_scope_filtered_guests'),
                      selected: _onlyFilteredGuests,
                      onSelected: (_) =>
                          setState(() => _onlyFilteredGuests = true),
                      label: Text(
                        'Filtered Guests Only (${widget.filteredGuestIds!.length})',
                      ),
                    ),
                  ],
                ),
              ],

              const SizedBox(height: 14),
              Text(
                'Privacy Options',
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Material(
                color: scheme.surfaceContainerLow,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: scheme.outlineVariant),
                ),
                child: Column(
                  children: [
                    SwitchListTile(
                      key: const ValueKey('share_toggle_include_contact'),
                      dense: true,
                      title: const Text(
                        'Include guest contact info (phone & email)',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        _includeContactInfo
                            ? 'Phone numbers and emails will be visible on the shared link.'
                            : 'Hidden — only guest name and vehicle matches are shown.',
                        style: textTheme.bodySmall,
                      ),
                      value: _includeContactInfo,
                      onChanged: (v) => setState(() => _includeContactInfo = v),
                    ),
                    Divider(height: 1, color: scheme.outlineVariant),
                    SwitchListTile(
                      key: const ValueKey('share_toggle_include_notes'),
                      dense: true,
                      title: const Text(
                        'Include client notes',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        _includeNotes
                            ? 'Client notes will be visible on the shared link.'
                            : 'Hidden — internal notes are excluded from the shared link.',
                        style: textTheme.bodySmall,
                      ),
                      value: _includeNotes,
                      onChanged: (v) => setState(() => _includeNotes = v),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 14),
              Text(
                'Read-Only Share Link',
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Text(
                  shareUrl,
                  key: const ValueKey('readonly_generated_link_text'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                  ),
                ),
              ),
              const SizedBox(height: 12),

              FilledButton.icon(
                key: const ValueKey('copy_readonly_link_button'),
                onPressed: () => _copyLink(shareUrl),
                icon: Icon(
                  _copied ? Icons.check_rounded : Icons.link_rounded,
                ),
                label: Text(
                  _copied ? 'Copied Read-Only Link!' : 'Copy Read-Only Link',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('send_readonly_email_button'),
                    onPressed: () => _sendViaEmail(payload, shareUrl),
                    icon: const Icon(Icons.email_outlined, size: 18),
                    label: const Text('Send via Email'),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('send_readonly_sms_button'),
                    onPressed: () => _sendViaSms(payload, shareUrl),
                    icon: const Icon(Icons.sms_outlined, size: 18),
                    label: const Text('Send via Text'),
                  ),
                  TextButton.icon(
                    key: const ValueKey('preview_readonly_view_button'),
                    onPressed: () => _openLocalPreview(payload),
                    icon: const Icon(Icons.visibility_outlined, size: 18),
                    label: const Text('Preview Read-Only View'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
