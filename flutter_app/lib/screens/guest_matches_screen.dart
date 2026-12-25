import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../services/calendar_service.dart';
import '../services/google_drive_sync_service.dart';
import '../services/local_engine.dart';
import '../services/match_notification_service.dart';
import '../services/natural_language_parser.dart';
import '../theme/app_theme.dart';
import '../widgets/add_vehicle_criteria_dialog.dart';
import '../widgets/copyable_identifier_badge.dart';
import '../widgets/edit_client_contact_dialog.dart';
import '../widgets/share_read_only_link_dialog.dart';
import '../widgets/third_party_matches_overlay.dart';

class GuestMatchesScreen extends StatefulWidget {
  final String guestId;
  final VoidCallback onDataChanged;
  final FutureOr<void> Function(VehicleMatch match, GuestProfile guest)
      onSelectMatch;

  const GuestMatchesScreen({
    super.key,
    required this.guestId,
    required this.onDataChanged,
    required this.onSelectMatch,
  });

  @override
  State<GuestMatchesScreen> createState() => _GuestMatchesScreenState();
}

class _GuestMatchesScreenState extends State<GuestMatchesScreen> {
  static const String _allLocationsFilter = '__ALL__';
  static const String _allMillsboroFilter = '__MILLSBORO__';
  static const String _allVehiclesFilter = '__ALL_VEHICLES__';

  GuestProfile? _guest;
  List<VehicleMatch> _matches = [];
  bool _loading = true;
  bool _searchingNow = false;
  bool _searchingThirdParty = false;
  String? _error;

  String _selectedTargetId = _allVehiclesFilter;
  String _selectedLocation = _allLocationsFilter;
  bool _onlySelectedCandidates = false;
  final Set<String> _togglingCandidateVins = {};
  final Set<String> _togglingRecallWatchVins = {};
  String _sortBy = 'score';
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _newNoteCtrl = TextEditingController();
  final TextEditingController _thirdPartyWebsiteCtrl = TextEditingController();
  bool _notesDropdownOpen = false;
  bool _markedDropdownOpen = false;
  bool _savingNote = false;

  @override
  void initState() {
    super.initState();
    GoogleDriveSyncService.instance.addCloudMergeListener(_reloadSilently);
    _loadData();
  }

  @override
  void dispose() {
    GoogleDriveSyncService.instance.removeCloudMergeListener(_reloadSilently);
    _searchCtrl.dispose();
    _newNoteCtrl.dispose();
    _thirdPartyWebsiteCtrl.dispose();
    super.dispose();
  }

  void _reconcileActiveFilters(
    GuestProfile updatedGuest,
    List<VehicleMatch> updatedMatches,
  ) {
    final validTargetIds =
        updatedGuest.effectiveTargets.map((t) => t.id).toSet();
    if (_selectedTargetId != _allVehiclesFilter &&
        !validTargetIds.contains(_selectedTargetId)) {
      _selectedTargetId = _allVehiclesFilter;
    }
    if (_onlySelectedCandidates &&
        !updatedMatches.any((m) => m.isSelectedCandidate)) {
      _onlySelectedCandidates = false;
    }
    if (_selectedLocation == _allMillsboroFilter) {
      final hasMillsboro = updatedMatches.any((m) {
        final lower = m.location.toLowerCase();
        return lower.contains('millsboro') || lower.contains('boulevard');
      });
      if (!hasMillsboro) {
        _selectedLocation = _allLocationsFilter;
      }
    } else if (_selectedLocation != _allLocationsFilter) {
      final hasSelectedLoc = updatedMatches
          .any((m) => m.location.trim() == _selectedLocation);
      if (!hasSelectedLoc) {
        _selectedLocation = _allLocationsFilter;
      }
    }
  }

  Future<void> _reloadSilently() async {
    if (!mounted) return;
    try {
      final res = await ApiService.fetchGuestWithMatches(widget.guestId);
      if (!mounted) return;
      final qualified =
          LocalScoutEngine.filterMatchesForGuest(res.guest, res.matches);
      setState(() {
        _guest = res.guest;
        _matches = qualified;
        _reconcileActiveFilters(res.guest, qualified);
      });
    } catch (_) {}
  }

  Future<void> _verifyLiveWebsiteMatchesOnOpen() async {
    if (!mounted) return;
    try {
      final res = await ApiService.verifyGuestWebsiteInventory(widget.guestId);
      if (!mounted || !res.verified) return;
      final qualified =
          LocalScoutEngine.filterMatchesForGuest(res.guest, res.matches);
      setState(() {
        _guest = res.guest;
        _matches = qualified;
        _reconcileActiveFilters(res.guest, qualified);
      });
      if (res.removedCount > 0) {
        widget.onDataChanged();
        if (!mounted) return;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              'Removed ${res.removedCount} vehicle${res.removedCount == 1 ? '' : 's'} no longer listed on prestonmotor.com.',
            ),
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _evaluateRecallWatchesOnOpen() async {
    if (!mounted) return;
    try {
      final triggered = await ApiService.evaluateRecallWatches(
        guestId: widget.guestId,
        force: true,
      );
      if (!mounted) return;
      await _reloadSilently();
      if (triggered > 0) {
        widget.onDataChanged();
      }
    } catch (_) {}
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiService.fetchGuestWithMatches(widget.guestId);
      if (!mounted) return;
      final qualified =
          LocalScoutEngine.filterMatchesForGuest(res.guest, res.matches);
      setState(() {
        _guest = res.guest;
        _matches = qualified;
        _reconcileActiveFilters(res.guest, qualified);
        _loading = false;
      });
      if (qualified.isNotEmpty) {
        unawaited(_verifyLiveWebsiteMatchesOnOpen());
        if (qualified.any(
          (m) => m.isOnRecallWatch && (m.recallWatchFixNotifiedAt ?? '').isEmpty,
        )) {
          unawaited(_evaluateRecallWatchesOnOpen());
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _runLiveGeminiSearch() async {
    final previousVins = _matches
        .map((m) => m.vin.trim())
        .where((v) => v.isNotEmpty)
        .toSet();
    setState(() => _searchingNow = true);
    try {
      final res = await ApiService.triggerGuestSearch(widget.guestId);
      widget.onDataChanged();
      if (!mounted) return;
      final qualified =
          LocalScoutEngine.filterMatchesForGuest(res.guest, res.matches);
      final nextVins = qualified
          .map((m) => m.vin.trim())
          .where((v) => v.isNotEmpty)
          .toSet();
      final removedCount = previousVins.difference(nextVins).length;
      setState(() {
        _guest = res.guest;
        _matches = qualified;
        _reconcileActiveFilters(res.guest, qualified);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            removedCount > 0
                ? '${res.summary} • Removed $removedCount vehicle${removedCount == 1 ? '' : 's'} no longer on prestonmotor.com.'
                : res.summary,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Search error: $e')),
      );
    } finally {
      if (mounted) setState(() => _searchingNow = false);
    }
  }

  Future<void> _openAddVehicleDialog() async {
    final g = _guest;
    if (g == null) return;

    final res = await showDialog<
        ({GuestProfile guest, List<VehicleMatch> matches, String summary})>(
      context: context,
      builder: (_) => AddVehicleCriteriaDialog(guest: g),
    );

    if (res == null || !mounted) return;
    widget.onDataChanged();
    final qualified =
        LocalScoutEngine.filterMatchesForGuest(res.guest, res.matches);
    setState(() {
      _guest = res.guest;
      _matches = qualified;
      _reconcileActiveFilters(res.guest, qualified);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(res.summary)),
    );
  }

  Future<void> _openEditContactDialog() async {
    final g = _guest;
    if (g == null) return;

    final updatedGuest = await showDialog<GuestProfile>(
      context: context,
      builder: (_) => EditClientContactDialog(guest: g),
    );

    if (updatedGuest == null || !mounted) return;
    widget.onDataChanged();
    setState(() {
      _guest = updatedGuest;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Updated contact info for ${updatedGuest.name}.'),
      ),
    );
  }

  Future<void> _openEditVehicleDialog([
    VehicleSearchTarget? targetOverride,
  ]) async {
    final g = _guest;
    if (g == null) return;
    final targets = g.effectiveTargets;
    if (targets.isEmpty) return;

    VehicleSearchTarget targetToEdit = targetOverride ?? targets.first;
    if (targetOverride == null && _selectedTargetId != _allVehiclesFilter) {
      for (final t in targets) {
        if (t.id == _selectedTargetId) {
          targetToEdit = t;
          break;
        }
      }
    }

    final previousVins = _matches
        .map((m) => m.vin.trim())
        .where((v) => v.isNotEmpty)
        .toSet();

    final res = await showDialog<
        ({GuestProfile guest, List<VehicleMatch> matches, String summary})>(
      context: context,
      builder: (_) => AddVehicleCriteriaDialog(
        guest: g,
        existingTarget: targetToEdit,
      ),
    );

    if (res == null || !mounted) return;
    widget.onDataChanged();
    final qualified =
        LocalScoutEngine.filterMatchesForGuest(res.guest, res.matches);
    final nextVins = qualified
        .map((m) => m.vin.trim())
        .where((v) => v.isNotEmpty)
        .toSet();
    final removedCount = previousVins.difference(nextVins).length;

    setState(() {
      _guest = res.guest;
      _matches = qualified;
      _reconcileActiveFilters(res.guest, qualified);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          removedCount > 0
              ? 'Updated search for ${res.guest.name} (removed $removedCount non-matching vehicle${removedCount == 1 ? '' : 's'}) • ${res.summary}'
              : 'Updated search for ${res.guest.name} • ${res.summary}',
        ),
      ),
    );
  }

  Future<void> _confirmRemoveVehicleTarget(VehicleSearchTarget target) async {
    final g = _guest;
    if (g == null || g.effectiveTargets.length <= 1) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Vehicle Criteria?'),
        content: Text(
          'Stop searching prestonmotor.com for "${target.label}" on ${g.name} and remove matches specific to that vehicle?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove Vehicle'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final res = await ApiService.removeVehicleFromGuest(g.id, target.id);
      widget.onDataChanged();
      if (!mounted) return;
      final qualified =
          LocalScoutEngine.filterMatchesForGuest(res.guest, res.matches);
      setState(() {
        _guest = res.guest;
        _matches = qualified;
        if (_selectedTargetId == target.id) {
          _selectedTargetId = _allVehiclesFilter;
        }
        _reconcileActiveFilters(res.guest, qualified);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Removed "${target.label}" from ${g.name}.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not remove vehicle: $e')),
      );
    }
  }

  bool _doesMatchBelongToTarget(
    VehicleMatch m,
    VehicleSearchTarget target,
    List<VehicleSearchTarget> allTargets,
  ) {
    if (m.targetId.isNotEmpty) {
      return m.targetId == target.id;
    }
    return allTargets.isNotEmpty && target.id == allTargets.first.id;
  }

  int _countMatchesForTarget(
    VehicleSearchTarget target,
    List<VehicleSearchTarget> allTargets,
  ) {
    int c = 0;
    for (final m in _matches) {
      if (_doesMatchBelongToTarget(m, target, allTargets)) c++;
    }
    return c;
  }

  String _formatFoundDate(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return iso;
    return DateFormat('MMM d, yyyy • h:mm a').format(dt);
  }

  String _formatNoteDate(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return iso;
    return DateFormat('MMM d, yyyy • h:mm a').format(dt);
  }

  Future<void> _saveNewClientNote() async {
    final g = _guest;
    final trimmed = _newNoteCtrl.text.trim();
    if (g == null || trimmed.isEmpty || _savingNote) return;

    setState(() => _savingNote = true);
    try {
      final updatedGuest = await ApiService.addGuestNote(
        guestId: g.id,
        text: trimmed,
      );
      _newNoteCtrl.clear();
      widget.onDataChanged();
      if (!mounted) return;
      setState(() {
        _guest = updatedGuest;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved note for ${updatedGuest.name}.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save note: $e')),
      );
    } finally {
      if (mounted) setState(() => _savingNote = false);
    }
  }

  Future<void> _deleteClientNote(GuestNote note) async {
    final g = _guest;
    if (g == null) return;
    try {
      final updatedGuest = await ApiService.deleteGuestNote(
        guestId: g.id,
        noteId: note.id,
      );
      widget.onDataChanged();
      if (!mounted) return;
      setState(() {
        _guest = updatedGuest;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not remove note: $e')),
      );
    }
  }

  List<MapEntry<String, int>> _computeLocationCounts() {
    final counts = <String, int>{};
    for (final m in _matches) {
      final loc = m.location.trim().isEmpty
          ? 'Preston Automotive Group'
          : m.location.trim();
      counts[loc] = (counts[loc] ?? 0) + 1;
    }
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries;
  }

  int _computeMillsboroCount() {
    int c = 0;
    for (final m in _matches) {
      final lower = m.location.toLowerCase();
      if (lower.contains('millsboro') || lower.contains('boulevard')) {
        c++;
      }
    }
    return c;
  }

  int _countSelectedCandidates() {
    int c = 0;
    for (final m in _matches) {
      if (m.isSelectedCandidate) c++;
    }
    return c;
  }

  Future<void> _toggleSelectedCandidate(VehicleMatch match) async {
    final g = _guest;
    if (g == null) return;
    final key = match.vin.isNotEmpty ? match.vin : match.id;
    if (_togglingCandidateVins.contains(key)) return;

    final nextSelected = !match.isSelectedCandidate;
    final prevMatches = _matches;
    final nowIso = DateTime.now().toUtc().toIso8601String();

    setState(() {
      _togglingCandidateVins.add(key);
      if (!nextSelected && match.isThirdPartyCandidate) {
        _matches = _matches.where((m) {
          final mKey = m.vin.isNotEmpty ? m.vin : m.id;
          return mKey != key;
        }).toList();
        _reconcileActiveFilters(g, _matches);
      } else {
        _matches = _matches.map((m) {
          final mKey = m.vin.isNotEmpty ? m.vin : m.id;
          if (mKey != key) return m;
          return m.copyWith(
            isSelectedCandidate: nextSelected,
            selectedAt: nextSelected ? nowIso : null,
            clearSelectedAt: !nextSelected,
            selectedUpdatedAt: nowIso,
          );
        }).toList();
      }
    });

    try {
      final res = await ApiService.setMatchSelectedCandidate(
        guestId: g.id,
        vin: key,
        selected: nextSelected,
      );
      widget.onDataChanged();
      if (!mounted) return;
      final qualified =
          LocalScoutEngine.filterMatchesForGuest(res.guest, res.matches);
      setState(() {
        _guest = res.guest;
        _matches = qualified;
        _reconcileActiveFilters(res.guest, qualified);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 3),
          content: Text(
            nextSelected
                ? 'Marked ${match.title} as a Selected Candidate for ${g.name}.'
                : (match.isThirdPartyCandidate
                    ? 'Removed ${match.title} from Selected Candidates & Found Matches.'
                    : 'Removed ${match.title} from Selected Candidates.'),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _matches = prevMatches;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update candidate status: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _togglingCandidateVins.remove(key));
      }
    }
  }

  Future<void> _toggleRecallWatch(VehicleMatch match) async {
    final g = _guest;
    if (g == null) return;
    final key = match.vin.isNotEmpty ? match.vin : match.id;
    if (_togglingRecallWatchVins.contains(key)) return;

    final nextWatch = !match.isOnRecallWatch;
    if (nextWatch) {
      if (!MatchNotificationService.instance.permissionGranted) {
        unawaited(MatchNotificationService.instance.requestPermission());
      }
      if (!CalendarService.instance.permissionGranted) {
        unawaited(CalendarService.instance.requestCalendarPermission());
      }
    }

    setState(() {
      _togglingRecallWatchVins.add(key);
    });

    try {
      final res = await ApiService.setMatchRecallWatch(
        guestId: g.id,
        vin: key,
        watch: nextWatch,
      );
      widget.onDataChanged();
      if (!mounted) return;
      final qualified =
          LocalScoutEngine.filterMatchesForGuest(res.guest, res.matches);
      setState(() {
        _guest = res.guest;
        _matches = qualified;
        _reconcileActiveFilters(res.guest, qualified);
      });

      final updatedMatch = res.match;
      String snackText;
      if (!nextWatch) {
        snackText = 'Removed ${match.title} from Recall Watch.';
      } else if (updatedMatch.recallWatchStatus == 'fix_available' ||
          res.fixTriggered) {
        snackText =
            'Recall fix is available for ${updatedMatch.title}! Sent notification & added an appointment to call ${g.name} to your calendar.';
      } else if (updatedMatch.recallWatchStatus == 'watching_waiting_for_fix') {
        snackText =
            'Placed ${updatedMatch.title} on Recall Watch — active recall awaits a fix. Checked twice daily at 8:30 AM & 2:00 PM; you will get a notification & calendar appointment to call ${g.name} once a fix is available.';
      } else if (updatedMatch.recallWatchStatus == 'no_active_recall') {
        snackText =
            'Placed ${updatedMatch.title} on Recall Watch — 0 active recalls currently open on VIN ${updatedMatch.vin}. Checked twice daily at 8:30 AM & 2:00 PM.';
      } else {
        snackText =
            'Placed ${updatedMatch.title} on Recall Watch — checking NHTSA recall status twice daily at 8:30 AM & 2:00 PM for ${g.name}.';
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 4),
          content: Text(snackText),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final errMsg = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update Recall Watch: $errMsg')),
      );
    } finally {
      if (mounted) {
        setState(() => _togglingRecallWatchVins.remove(key));
      }
    }
  }

  Future<void> _runThirdPartyWebsiteSearch() async {
    final g = _guest;
    if (g == null || _searchingThirdParty) return;

    final rawUrl = _thirdPartyWebsiteCtrl.text.trim();
    if (rawUrl.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Enter another dealership\'s website URL to search its inventory.',
          ),
        ),
      );
      return;
    }

    setState(() => _searchingThirdParty = true);
    ThirdPartySearchResult? searchRes;
    try {
      searchRes = await ApiService.searchThirdPartyDealershipWebsite(
        guestId: g.id,
        websiteUrl: rawUrl,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e.toString().replaceFirst(RegExp(r'^Exception:\s*'), ''),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _searchingThirdParty = false);
      }
    }

    if (searchRes == null || !mounted) return;
    final currentGuest = _guest ?? g;

    final overlayResult =
        await showDialog<({bool canceled, int selectedCount})>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ThirdPartyMatchesOverlayDialog(
        guest: currentGuest,
        searchResult: searchRes!,
        onCandidatesUpdated: (updatedGuest, updatedMatches) {
          widget.onDataChanged();
          if (!mounted) return;
          final qualified = LocalScoutEngine.filterMatchesForGuest(
            updatedGuest,
            updatedMatches,
          );
          setState(() {
            _guest = updatedGuest;
            _matches = qualified;
            _reconcileActiveFilters(updatedGuest, qualified);
          });
        },
      ),
    );

    if (!mounted || overlayResult == null) return;
    if (overlayResult.canceled) {
      _thirdPartyWebsiteCtrl.clear();
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Canceled extra search on ${searchRes.dealershipName}.',
          ),
        ),
      );
    } else if (overlayResult.selectedCount > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Saved ${overlayResult.selectedCount} selected candidate${overlayResult.selectedCount == 1 ? '' : 's'} from ${searchRes.dealershipName}.',
          ),
        ),
      );
    }
  }

  List<VehicleMatch> _computeFilteredMatches() {
    final q = _searchQuery.trim().toLowerCase();
    final allTargets = _guest?.effectiveTargets ?? const <VehicleSearchTarget>[];
    VehicleSearchTarget? activeTarget;
    if (_selectedTargetId != _allVehiclesFilter) {
      for (final t in allTargets) {
        if (t.id == _selectedTargetId) {
          activeTarget = t;
          break;
        }
      }
    }

    final filtered = _matches.where((m) {
      if (_onlySelectedCandidates && !m.isSelectedCandidate) {
        return false;
      }

      if (activeTarget != null &&
          !_doesMatchBelongToTarget(m, activeTarget, allTargets)) {
        return false;
      }

      if (_selectedLocation == _allMillsboroFilter) {
        final lowerLoc = m.location.toLowerCase();
        if (!lowerLoc.contains('millsboro') &&
            !lowerLoc.contains('boulevard')) {
          return false;
        }
      } else if (_selectedLocation != _allLocationsFilter) {
        if (m.location.trim() != _selectedLocation) return false;
      }

      if (q.isNotEmpty) {
        final hay =
            '${m.title} ${m.make} ${m.model} ${m.trim} ${m.location} ${m.exteriorColor} ${m.vin} ${m.stockNumber} ${m.drivetrain} ${m.targetLabel}'
                .toLowerCase();
        final tokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
        if (!tokens.every((t) => hay.contains(t))) return false;
      }
      return true;
    }).toList();

    switch (_sortBy) {
      case 'date_found_desc':
        filtered.sort(
          (a, b) => _compareMatchesByDateFound(a, b, newestFirst: true),
        );
        break;
      case 'date_found_asc':
        filtered.sort(
          (a, b) => _compareMatchesByDateFound(a, b, newestFirst: false),
        );
        break;
      case 'selected_first':
        filtered.sort((a, b) {
          if (a.isSelectedCandidate != b.isSelectedCandidate) {
            return b.isSelectedCandidate ? 1 : -1;
          }
          final cmp = b.matchScore.compareTo(a.matchScore);
          if (cmp != 0) return cmp;
          return (a.price ?? double.maxFinite)
              .compareTo(b.price ?? double.maxFinite);
        });
        break;
      case 'price_asc':
        filtered.sort((a, b) =>
            (a.price ?? double.maxFinite).compareTo(b.price ?? double.maxFinite));
        break;
      case 'price_desc':
        filtered.sort((a, b) => (b.price ?? 0).compareTo(a.price ?? 0));
        break;
      case 'year_desc':
        filtered.sort((a, b) => (b.year ?? 0).compareTo(a.year ?? 0));
        break;
      default:
        filtered.sort((a, b) {
          final cmp = b.matchScore.compareTo(a.matchScore);
          if (cmp != 0) return cmp;
          return (a.price ?? double.maxFinite)
              .compareTo(b.price ?? double.maxFinite);
        });
    }
    return filtered;
  }

  static int? _parseFoundEpochMs(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    return DateTime.tryParse(trimmed)?.toUtc().millisecondsSinceEpoch;
  }

  static int _compareMatchesByDateFound(
    VehicleMatch a,
    VehicleMatch b, {
    required bool newestFirst,
  }) {
    final aMs = _parseFoundEpochMs(a.foundAt);
    final bMs = _parseFoundEpochMs(b.foundAt);
    if (aMs != null && bMs != null) {
      final cmp = newestFirst ? bMs.compareTo(aMs) : aMs.compareTo(bMs);
      if (cmp != 0) return cmp;
    } else if (aMs != null && bMs == null) {
      return -1;
    } else if (aMs == null && bMs != null) {
      return 1;
    } else if (a.foundAt.trim() != b.foundAt.trim()) {
      if (a.foundAt.trim().isEmpty) return 1;
      if (b.foundAt.trim().isEmpty) return -1;
      final cmp = newestFirst
          ? b.foundAt.compareTo(a.foundAt)
          : a.foundAt.compareTo(b.foundAt);
      if (cmp != 0) return cmp;
    }
    final scoreCmp = b.matchScore.compareTo(a.matchScore);
    if (scoreCmp != 0) return scoreCmp;
    final priceCmp =
        (a.price ?? double.maxFinite).compareTo(b.price ?? double.maxFinite);
    if (priceCmp != 0) return priceCmp;
    return a.vin.compareTo(b.vin);
  }

  String _sortButtonLabel() {
    switch (_sortBy) {
      case 'date_found_desc':
        return 'Sort: Date Found (Newest)';
      case 'date_found_asc':
        return 'Sort: Date Found (Oldest)';
      case 'selected_first':
        return 'Sort: Selected First';
      case 'price_asc':
        return 'Sort: Price ↑';
      case 'price_desc':
        return 'Sort: Price ↓';
      case 'year_desc':
        return 'Sort: Newest Year';
      default:
        return 'Sort';
    }
  }

  Future<void> _openShareReadOnlyDialog({bool markedOnly = false}) async {
    final g = _guest;
    if (g == null) return;
    await showDialog<void>(
      context: context,
      builder: (_) => ShareReadOnlyLinkDialog.forSingleGuest(
        guest: g,
        matches: _matches,
        initialMarkedOnly: markedOnly || _onlySelectedCandidates,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final currencyFmt = NumberFormat.currency(symbol: '\$', decimalDigits: 0);
    final numberFmt = NumberFormat.decimalPattern();

    final locationCounts = _computeLocationCounts();
    final millsboroCount = _computeMillsboroCount();
    final visibleMatches = _computeFilteredMatches();

    final hasLeadingBack = ModalRoute.of(context)?.impliesAppBarDismissal ??
        Navigator.maybeOf(context)?.canPop() ??
        false;

    return SkyMistBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
        title: Text(_guest != null
            ? '${_guest!.name} • Vehicle Matches'
            : 'Guest Vehicle Matches'),
        actions: [
          Flexible(
            child: Padding(
              padding: EdgeInsets.only(left: hasLeadingBack ? 56.0 : 0.0),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_guest != null) ...[
                    IconButton(
                      key: const ValueKey(
                        'share_guest_matches_readonly_button',
                      ),
                      tooltip: 'Share Read-Only Link',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _openShareReadOnlyDialog(),
                      icon: const Icon(Icons.share_outlined),
                    ),
                    IconButton(
                      key: const ValueKey('appbar_edit_contact_button'),
                      tooltip: 'Edit Client Contact Info',
                      visualDensity: VisualDensity.compact,
                      onPressed: _openEditContactDialog,
                      icon: const Icon(Icons.contact_phone_outlined),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: OutlinedButton(
                        key: const ValueKey('appbar_edit_search_button'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: _searchingNow
                            ? null
                            : () => _openEditVehicleDialog(),
                        child: const Text('Edit Search'),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: OutlinedButton(
                        key: const ValueKey('appbar_add_vehicle_button'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: _searchingNow ? null : _openAddVehicleDialog,
                        child: const Text('Add Vehicle'),
                      ),
                    ),
                  ],
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: FilledButton.tonal(
                      key: const ValueKey('appbar_search_now_button'),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: _searchingNow ? null : _runLiveGeminiSearch,
                      child: Text(
                        _searchingNow ? 'Searching...' : 'Search Now',
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.error_outline,
                            size: 48, color: scheme.error),
                        const SizedBox(height: 12),
                        Text('Unable to load guest matches: $_error'),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _loadData,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 980),
                    child: RefreshIndicator(
                      onRefresh: _loadData,
                      child: CustomScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
                            sliver: SliverToBoxAdapter(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (_guest != null) ...[
                                    _buildClientNotesDropdownCard(
                                        scheme, textTheme),
                                    const SizedBox(height: 8),
                                    _buildRequirementsCard(
                                        scheme, textTheme, currencyFmt),
                                    const SizedBox(height: 8),
                                    _buildMarkedVehiclesDropdownCard(
                                        scheme, textTheme, currencyFmt),
                                  ],
                                  const SizedBox(height: 12),
                                  Wrap(
                                    spacing: 12,
                                    runSpacing: 6,
                                    alignment: WrapAlignment.spaceBetween,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        visibleMatches.length == _matches.length
                                            ? 'Found Matches (${numberFmt.format(_matches.length)})'
                                            : 'Showing ${numberFmt.format(visibleMatches.length)} of ${numberFmt.format(_matches.length)} Matches',
                                        style: textTheme.titleLarge?.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        'Select any vehicle for price, dealership location, date & matched features',
                                        style: textTheme.bodySmall?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (_matches.isNotEmpty ||
                                      (_guest?.effectiveTargets.length ?? 0) >
                                          1) ...[
                                    const SizedBox(height: 8),
                                    _buildFilterAndSortBar(
                                      scheme,
                                      textTheme,
                                      numberFmt,
                                      locationCounts,
                                      millsboroCount,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          if (_matches.isEmpty)
                            SliverPadding(
                              padding:
                                  const EdgeInsets.fromLTRB(20, 0, 20, 40),
                              sliver: SliverToBoxAdapter(
                                child:
                                    _buildZeroMatchesCard(scheme, textTheme),
                              ),
                            )
                          else if (visibleMatches.isEmpty)
                            SliverPadding(
                              padding:
                                  const EdgeInsets.fromLTRB(20, 0, 20, 40),
                              sliver: SliverToBoxAdapter(
                                child: Card(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Column(
                                      children: [
                                        Icon(
                                          _onlySelectedCandidates
                                              ? Icons.star_border_rounded
                                              : Icons.filter_alt_off_outlined,
                                          size: 40,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          _onlySelectedCandidates &&
                                                  _countSelectedCandidates() == 0
                                              ? 'No vehicles marked as Selected Candidates yet. Tap "Select Candidate" on any match card to shortlist it.'
                                              : 'No vehicles match the active vehicle/location/keyword filter.',
                                          textAlign: TextAlign.center,
                                          style: textTheme.titleSmall,
                                        ),
                                        const SizedBox(height: 10),
                                        TextButton.icon(
                                          onPressed: () {
                                            _searchCtrl.clear();
                                            setState(() {
                                              _onlySelectedCandidates = false;
                                              _selectedTargetId =
                                                  _allVehiclesFilter;
                                              _selectedLocation =
                                                  _allLocationsFilter;
                                              _searchQuery = '';
                                            });
                                          },
                                          icon: const Icon(Icons.clear_all),
                                          label: Text(
                                            _onlySelectedCandidates
                                                ? 'Show All Matches'
                                                : 'Reset Filters',
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            )
                          else
                            SliverPadding(
                              padding:
                                  const EdgeInsets.fromLTRB(20, 0, 20, 40),
                              sliver: SliverList.builder(
                                itemCount: visibleMatches.length,
                                itemBuilder: (context, index) {
                                  final m = visibleMatches[index];
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: _buildMatchCard(
                                        m, scheme, textTheme, currencyFmt),
                                  );
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
      ),
    );
  }

  Widget _buildFilterAndSortBar(
    ColorScheme scheme,
    TextTheme textTheme,
    NumberFormat numberFmt,
    List<MapEntry<String, int>> locationCounts,
    int millsboroCount,
  ) {
    final targets = _guest?.effectiveTargets ?? const <VehicleSearchTarget>[];
    final selectedCandidatesCount = _countSelectedCandidates();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_matches.isNotEmpty) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilterChip(
                key: const ValueKey('filter_all_matches_chip'),
                avatar: const Icon(Icons.directions_car_outlined, size: 16),
                label: Text(
                  'All Matches (${numberFmt.format(_matches.length)})',
                ),
                selected: !_onlySelectedCandidates,
                onSelected: (_) =>
                    setState(() => _onlySelectedCandidates = false),
              ),
              FilterChip(
                key: const ValueKey('filter_selected_candidates_chip'),
                avatar: Icon(
                  selectedCandidatesCount > 0 || _onlySelectedCandidates
                      ? Icons.star_rounded
                      : Icons.star_border_rounded,
                  size: 17,
                  color: selectedCandidatesCount > 0 || _onlySelectedCandidates
                      ? const Color(0xFFB37A00)
                      : null,
                ),
                label: Text(
                  'Selected Candidates (${numberFmt.format(selectedCandidatesCount)})',
                ),
                selected: _onlySelectedCandidates,
                onSelected: (sel) =>
                    setState(() => _onlySelectedCandidates = sel),
              ),
              FilterChip(
                key: const ValueKey('quick_sort_date_found_chip'),
                showCheckmark: false,
                avatar: Icon(
                  _sortBy == 'date_found_desc'
                      ? Icons.arrow_downward_rounded
                      : (_sortBy == 'date_found_asc'
                          ? Icons.arrow_upward_rounded
                          : Icons.schedule_rounded),
                  size: 16,
                ),
                label: Text(
                  _sortBy == 'date_found_desc'
                      ? 'Date Found: Newest'
                      : (_sortBy == 'date_found_asc'
                          ? 'Date Found: Oldest'
                          : 'Date Found'),
                ),
                selected: _sortBy == 'date_found_desc' ||
                    _sortBy == 'date_found_asc',
                onSelected: (_) {
                  setState(() {
                    if (_sortBy == 'date_found_desc') {
                      _sortBy = 'date_found_asc';
                    } else if (_sortBy == 'date_found_asc') {
                      _sortBy = 'score';
                    } else {
                      _sortBy = 'date_found_desc';
                    }
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        if (targets.length > 1) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    avatar: const Icon(Icons.layers_outlined, size: 16),
                    label: Text(
                      'All Monitored Vehicles (${numberFmt.format(_matches.length)})',
                    ),
                    selected: _selectedTargetId == _allVehiclesFilter,
                    onSelected: (_) =>
                        setState(() => _selectedTargetId = _allVehiclesFilter),
                  ),
                ),
                ...targets.asMap().entries.map((entry) {
                  final idx = entry.key;
                  final t = entry.value;
                  final count = _countMatchesForTarget(t, targets);
                  final selected = _selectedTargetId == t.id;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      avatar: const Icon(Icons.directions_car_outlined, size: 16),
                      label: Text(
                        'Vehicle ${idx + 1}: ${t.label} (${numberFmt.format(count)})',
                      ),
                      selected: selected,
                      onSelected: (sel) => setState(
                        () => _selectedTargetId =
                            sel ? t.id : _allVehiclesFilter,
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (_matches.isNotEmpty)
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _searchQuery = v),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText:
                        'Filter by model, trim, city, dealership (e.g. Millsboro, Expedition, Navigator)...',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _searchQuery = '');
                            },
                          )
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              PopupMenuButton<String>(
                key: const ValueKey('guest_matches_sort_button'),
                tooltip: 'Sort Matches',
                initialValue: _sortBy,
                onSelected: (v) => setState(() => _sortBy = v),
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    key: ValueKey('sort_menu_date_found_desc'),
                    value: 'date_found_desc',
                    child: Text('Date Found: Newest First'),
                  ),
                  PopupMenuItem(
                    key: ValueKey('sort_menu_date_found_asc'),
                    value: 'date_found_asc',
                    child: Text('Date Found: Oldest First'),
                  ),
                  PopupMenuItem(
                    value: 'selected_first',
                    child: Text('Selected Candidates First'),
                  ),
                  PopupMenuItem(
                      value: 'score', child: Text('Best Match & Lowest Price')),
                  PopupMenuItem(
                      value: 'price_asc', child: Text('Price: Low to High')),
                  PopupMenuItem(
                      value: 'price_desc', child: Text('Price: High to Low')),
                  PopupMenuItem(
                      value: 'year_desc', child: Text('Model Year: Newest')),
                ],
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.sort, size: 18, color: scheme.primary),
                      const SizedBox(width: 6),
                      Text(
                        _sortButtonLabel(),
                        style: textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        if (locationCounts.length > 1) ...[
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    label: Text(
                        'All Locations (${numberFmt.format(_matches.length)})'),
                    selected: _selectedLocation == _allLocationsFilter,
                    onSelected: (_) =>
                        setState(() => _selectedLocation = _allLocationsFilter),
                  ),
                ),
                if (millsboroCount > 0)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      avatar: const Icon(Icons.place_outlined, size: 16),
                      label: Text(
                          'Boulevard / Millsboro, DE (${numberFmt.format(millsboroCount)})'),
                      selected: _selectedLocation == _allMillsboroFilter,
                      onSelected: (sel) => setState(() => _selectedLocation =
                          sel ? _allMillsboroFilter : _allLocationsFilter),
                    ),
                  ),
                ...locationCounts.map((entry) {
                  final selected = _selectedLocation == entry.key;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      label: Text(
                          '${entry.key} (${numberFmt.format(entry.value)})'),
                      selected: selected,
                      onSelected: (sel) => setState(() => _selectedLocation =
                          sel ? entry.key : _allLocationsFilter),
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildMarkedVehiclesDropdownCard(
    ColorScheme scheme,
    TextTheme textTheme,
    NumberFormat currencyFmt,
  ) {
    final g = _guest!;
    final markedMatches = _matches
        .where((m) => m.isSelectedCandidate)
        .toList()
      ..sort((a, b) {
        final aSel = a.selectedAt ?? '';
        final bSel = b.selectedAt ?? '';
        final cmp = bSel.compareTo(aSel);
        if (cmp != 0) return cmp;
        return b.matchScore.compareTo(a.matchScore);
      });

    final hasMarked = markedMatches.isNotEmpty;

    return Card(
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Material(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                key: const ValueKey('marked_vehicles_dropdown_toggle'),
                borderRadius: BorderRadius.circular(14),
                onTap: () => setState(
                  () => _markedDropdownOpen = !_markedDropdownOpen,
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _markedDropdownOpen
                          ? scheme.primary
                          : (hasMarked
                              ? const Color(0xFFD99B00)
                              : scheme.outlineVariant),
                      width: _markedDropdownOpen || hasMarked ? 1.5 : 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        hasMarked
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        size: 21,
                        color: hasMarked
                            ? const Color(0xFFB37A00)
                            : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Marked Vehicles',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: hasMarked
                              ? const Color(0xFFFFF0C2)
                              : scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(999),
                          border: hasMarked
                              ? Border.all(color: const Color(0xFFD99B00))
                              : null,
                        ),
                        child: Text(
                          '${markedMatches.length} Marked',
                          style: textTheme.labelSmall?.copyWith(
                            color: hasMarked
                                ? const Color(0xFF7A5200)
                                : scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          _markedDropdownOpen ? 'Hide Marked' : 'Show Marked',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelMedium?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Icon(
                        _markedDropdownOpen
                            ? Icons.arrow_drop_up_rounded
                            : Icons.arrow_drop_down_rounded,
                        color: scheme.primary,
                        size: 24,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_markedDropdownOpen) ...[
              const SizedBox(height: 10),
              Container(
                key: const ValueKey('marked_vehicles_dropdown_list'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: markedMatches.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'No marked vehicles yet for ${g.name}. Tap "Select Candidate" on any match below to add it here.',
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              key: const ValueKey(
                                'share_marked_vehicles_readonly_button',
                              ),
                              onPressed: () =>
                                  _openShareReadOnlyDialog(markedOnly: true),
                              icon: const Icon(Icons.share_outlined, size: 17),
                              label: const Text('Share Marked List (Read-Only)'),
                            ),
                          ),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 320),
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: markedMatches.length,
                              separatorBuilder: (_, _) =>
                                  const Divider(height: 16),
                              itemBuilder: (context, idx) {
                            final m = markedMatches[idx];
                            final key = m.vin.isNotEmpty ? m.vin : m.id;
                            final isToggling =
                                _togglingCandidateVins.contains(key);
                            final photoUrl = ApiService.resolveVehiclePhotoUrl(
                              m.photoUrl,
                            );

                            return InkWell(
                              key: ValueKey('marked_dropdown_item_$key'),
                              borderRadius: BorderRadius.circular(10),
                              onTap: () async {
                                await widget.onSelectMatch(m, g);
                                if (mounted) {
                                  unawaited(_loadData());
                                }
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                  horizontal: 4,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: Container(
                                        width: 64,
                                        height: 48,
                                        color: scheme.surfaceContainerHighest,
                                        child: photoUrl.isNotEmpty
                                            ? Image.network(
                                                photoUrl,
                                                fit: BoxFit.cover,
                                                errorBuilder: (_, _, _) => Icon(
                                                  Icons.directions_car,
                                                  size: 24,
                                                  color:
                                                      scheme.onSurfaceVariant,
                                                ),
                                              )
                                            : Icon(
                                                Icons.directions_car,
                                                size: 24,
                                                color: scheme.onSurfaceVariant,
                                              ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  m.title,
                                                  style: textTheme.titleSmall
                                                      ?.copyWith(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Text(
                                                m.price != null
                                                    ? currencyFmt.format(
                                                        m.price,
                                                      )
                                                    : 'Call for Price',
                                                style: textTheme.titleSmall
                                                    ?.copyWith(
                                                  fontWeight: FontWeight.w800,
                                                  color: scheme.primary,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            [
                                              m.location,
                                              if (m.selectedAt != null)
                                                'Marked ${_formatFoundDate(m.selectedAt!)}',
                                            ].join(' • '),
                                            style:
                                                textTheme.labelSmall?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                          ),
                                          if (m.vin.trim().isNotEmpty ||
                                              m.stockNumber
                                                  .trim()
                                                  .isNotEmpty) ...[
                                            const SizedBox(height: 6),
                                            Wrap(
                                              spacing: 6,
                                              runSpacing: 4,
                                              children: [
                                                if (m.vin.trim().isNotEmpty)
                                                  CopyableIdentifierBadge.vin(
                                                    m.vin,
                                                    compact: true,
                                                  ),
                                                if (m.stockNumber
                                                    .trim()
                                                    .isNotEmpty)
                                                  CopyableIdentifierBadge.stock(
                                                    m.stockNumber,
                                                    compact: true,
                                                  ),
                                              ],
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    IconButton(
                                      key: ValueKey(
                                        'unmark_dropdown_button_$key',
                                      ),
                                      tooltip: 'Remove from Marked Vehicles',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: isToggling
                                          ? null
                                          : () => _toggleSelectedCandidate(m),
                                      icon: const Icon(
                                        Icons.star_rounded,
                                        color: Color(0xFFB37A00),
                                        size: 21,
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
                      ),
              ),
            ],
            const SizedBox(height: 8),
            _buildThirdPartyWebsiteSearchField(scheme),
          ],
        ),
      ),
    );
  }

  Widget _buildThirdPartyWebsiteSearchField(ColorScheme scheme) {
    return Container(
      key: const ValueKey('third_party_dealership_search_card'),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 460;
          final inputField = SizedBox(
            height: 38,
            child: TextField(
              key: const ValueKey('third_party_website_input'),
              controller: _thirdPartyWebsiteCtrl,
              enabled: !_searchingThirdParty,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.search,
              style: const TextStyle(fontSize: 13),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _runThirdPartyWebsiteSearch(),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: scheme.surface,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                hintText:
                    'Search another dealership website (e.g. koonsford.com)...',
                prefixIcon: const Icon(Icons.travel_explore_rounded, size: 18),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 34,
                  minHeight: 34,
                ),
                suffixIcon: _thirdPartyWebsiteCtrl.text.isNotEmpty
                    ? IconButton(
                        tooltip: 'Clear website',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.clear_rounded, size: 16),
                        onPressed: _searchingThirdParty
                            ? null
                            : () {
                                _thirdPartyWebsiteCtrl.clear();
                                setState(() {});
                              },
                      )
                    : null,
              ),
            ),
          );

          final actionButton = SizedBox(
            height: 38,
            child: FilledButton.tonalIcon(
              key: const ValueKey('search_third_party_website_button'),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onPressed:
                  _searchingThirdParty ? null : _runThirdPartyWebsiteSearch,
              icon: _searchingThirdParty
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.manage_search_rounded, size: 17),
              label: Text(
                _searchingThirdParty ? 'Searching...' : 'Search Location',
              ),
            ),
          );

          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                inputField,
                const SizedBox(height: 8),
                actionButton,
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: inputField),
              const SizedBox(width: 10),
              actionButton,
            ],
          );
        },
      ),
    );
  }

  Widget _buildClientNotesDropdownCard(
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    final g = _guest!;
    final notes = g.clientNotes;
    final latest = g.latestClientNote;

    return Card(
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Dropdown Header + Always-Visible Most Recent Note Preview
            Material(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                key: const ValueKey('client_notes_dropdown_toggle'),
                borderRadius: BorderRadius.circular(14),
                onTap: () =>
                    setState(() => _notesDropdownOpen = !_notesDropdownOpen),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _notesDropdownOpen
                          ? scheme.primary
                          : scheme.outlineVariant,
                      width: _notesDropdownOpen ? 1.5 : 1,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.sticky_note_2_outlined,
                            size: 20,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Client Notes',
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: notes.isNotEmpty
                                  ? scheme.primaryContainer
                                  : scheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${notes.length} ${notes.length == 1 ? 'Note' : 'Notes'}',
                              style: textTheme.labelSmall?.copyWith(
                                color: notes.isNotEmpty
                                    ? scheme.onPrimaryContainer
                                    : scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _notesDropdownOpen ? 'Hide History' : 'All Notes',
                            style: textTheme.labelMedium?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Icon(
                            _notesDropdownOpen
                                ? Icons.arrow_drop_up_rounded
                                : Icons.arrow_drop_down_rounded,
                            color: scheme.primary,
                            size: 26,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      // Most recent note is ALWAYS visible here without selecting/opening the dropdown!
                      if (latest != null)
                        Container(
                          key: const ValueKey('most_recent_client_note_preview'),
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.secondaryContainer
                                .withValues(alpha: 0.38),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.schedule_rounded,
                                    size: 14,
                                    color: scheme.onSecondaryContainer,
                                  ),
                                  const SizedBox(width: 5),
                                  Expanded(
                                    child: Text(
                                      'Most Recent Note • ${_formatNoteDate(latest.createdAt)}',
                                      style: textTheme.labelSmall?.copyWith(
                                        color: scheme.onSecondaryContainer,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                latest.text,
                                style: textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        Text(
                          'No notes added yet for ${g.name}. Enter a new note below.',
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),

            // Expanded Dropdown Content — displays all saved notes with the date each note was added
            if (_notesDropdownOpen) ...[
              const SizedBox(height: 10),
              Container(
                key: const ValueKey('client_notes_dropdown_list'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: notes.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'Saved notes will appear here with the date each note was added.',
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 260),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: notes.length,
                          separatorBuilder: (_, _) =>
                              const Divider(height: 14),
                          itemBuilder: (context, idx) {
                            final n = notes[idx];
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  idx == 0
                                      ? Icons.bookmark_added_rounded
                                      : Icons.notes_rounded,
                                  size: 18,
                                  color: idx == 0
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Added ${_formatNoteDate(n.createdAt)}',
                                        style: textTheme.labelSmall?.copyWith(
                                          color: scheme.primary,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        n.text,
                                        style: textTheme.bodyMedium,
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Delete note',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _deleteClientNote(n),
                                  icon: Icon(
                                    Icons.delete_outline,
                                    size: 18,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
              ),
            ],

            const SizedBox(height: 12),

            // Field for entering new notes + Save Note button
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('new_client_note_input'),
                    controller: _newNoteCtrl,
                    minLines: 1,
                    maxLines: 3,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _saveNewClientNote(),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Enter a new note for ${g.name}...',
                      prefixIcon: const Icon(Icons.edit_note_rounded, size: 20),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  key: const ValueKey('save_client_note_button'),
                  onPressed: _savingNote ? null : _saveNewClientNote,
                  icon: _savingNote
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_outlined, size: 18),
                  label: const Text('Save Note'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRequirementsCard(
      ColorScheme scheme, TextTheme textTheme, NumberFormat currencyFmt) {
    final g = _guest!;
    final targets = g.effectiveTargets;

    return Card(
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 10,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      backgroundColor: scheme.primary,
                      foregroundColor: scheme.onPrimary,
                      child: Text(g.initials),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Target Vehicles for ${g.name} (${targets.length})',
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'Monitored daily at 7:30 AM & 2:00 PM on prestonmotor.com',
                            style: textTheme.labelMedium?.copyWith(
                              color: scheme.primary,
                            ),
                          ),
                          if (g.phone.isNotEmpty || g.email.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Wrap(
                                key: const ValueKey(
                                  'client_contact_info_summary',
                                ),
                                spacing: 12,
                                runSpacing: 2,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (g.phone.isNotEmpty)
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.phone_outlined,
                                          size: 13,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                          const SizedBox(width: 4),
                                          Flexible(
                                            child: Text(
                                              g.phone,
                                              overflow: TextOverflow.ellipsis,
                                              style: textTheme.bodySmall?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    if (g.email.isNotEmpty)
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.email_outlined,
                                            size: 13,
                                            color: scheme.onSurfaceVariant,
                                          ),
                                          const SizedBox(width: 4),
                                          Flexible(
                                            child: Text(
                                              g.email,
                                              overflow: TextOverflow.ellipsis,
                                              style: textTheme.bodySmall?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                  ],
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
                    children: [
                      OutlinedButton.icon(
                        key: const ValueKey('edit_client_contact_button'),
                        onPressed: _openEditContactDialog,
                        icon: Icon(
                          (g.phone.isNotEmpty || g.email.isNotEmpty)
                              ? Icons.contact_phone_outlined
                              : Icons.person_add_alt_1_outlined,
                          size: 18,
                        ),
                        label: Text(
                          (g.phone.isNotEmpty || g.email.isNotEmpty)
                              ? 'Edit Contact'
                              : 'Add Contact',
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: _searchingNow ? null : _openAddVehicleDialog,
                        icon: const Icon(Icons.add_circle_outline, size: 18),
                        label: const Text('Add Another Vehicle'),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Render each monitored vehicle target independently
              ...targets.asMap().entries.map((entry) {
                final idx = entry.key;
                final t = entry.value;
                final count = _countMatchesForTarget(t, targets);

                return Padding(
                  padding: EdgeInsets.only(
                    bottom: idx == targets.length - 1 ? 0 : 10,
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _selectedTargetId == t.id
                            ? scheme.primary
                            : scheme.outlineVariant,
                        width: _selectedTargetId == t.id ? 1.5 : 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scheme.primaryContainer,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    'Vehicle ${idx + 1}',
                                    style: textTheme.labelSmall?.copyWith(
                                      color: scheme.onPrimaryContainer,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    t.label,
                                    style: textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: count > 0
                                        ? const Color(0xFFC4EED0)
                                        : scheme.surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Text(
                                    '$count ${count == 1 ? 'Match' : 'Matches'}',
                                    style: textTheme.labelSmall?.copyWith(
                                      color: count > 0
                                          ? const Color(0xFF0F5223)
                                          : scheme.onSurfaceVariant,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                OutlinedButton(
                                  key: ValueKey('edit_vehicle_target_${t.id}'),
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                  ),
                                  onPressed: _searchingNow
                                      ? null
                                      : () => _openEditVehicleDialog(t),
                                  child: const Text('Edit Search'),
                                ),
                                if (targets.length > 1)
                                  IconButton(
                                    tooltip: 'Remove this vehicle criteria',
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () =>
                                        _confirmRemoveVehicleTarget(t),
                                    icon: Icon(
                                      Icons.delete_outline,
                                      size: 18,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          if (t.vehicleType != 'Any' && t.vehicleType.isNotEmpty)
                            _specChip(
                              Icons.directions_car_outlined,
                              'Type: ${t.vehicleType}',
                              scheme,
                            ),
                          if (t.trim.isNotEmpty)
                            _specChip(
                              Icons.workspace_premium_outlined,
                              'Trim: ${t.trim}',
                              scheme,
                            ),
                          if (t.doors.isNotEmpty)
                            _specChip(
                              Icons.sensor_door_outlined,
                              NaturalLanguageVehicleParser.formatDoorsLabel(
                                t.doors,
                              ),
                              scheme,
                            ),
                          if (t.bedLength.isNotEmpty)
                            _specChip(
                              Icons.straighten_rounded,
                              NaturalLanguageVehicleParser.formatBedLengthLabel(
                                t.bedLength,
                              ),
                              scheme,
                            ),
                          if (t.cabStyle.isNotEmpty)
                            _specChip(
                              Icons.airline_seat_recline_normal_rounded,
                              t.cabStyle,
                              scheme,
                            ),
                          if (t.transmission != 'Any')
                            _specChip(
                              Icons.settings_input_component_outlined,
                              '${t.transmission} Trans.',
                              scheme,
                            ),
                          if (t.drivetrain != 'Any')
                            _specChip(
                                Icons.settings_outlined, t.drivetrain, scheme),
                          if (t.minPrice != null && t.maxPrice != null)
                            _specChip(
                              Icons.attach_money,
                              '${currencyFmt.format(t.minPrice)}–${currencyFmt.format(t.maxPrice)}',
                              scheme,
                            )
                          else if (t.minPrice != null)
                            _specChip(
                              Icons.attach_money,
                              'Min ${currencyFmt.format(t.minPrice)}',
                              scheme,
                            )
                          else if (t.maxPrice != null)
                            _specChip(
                              Icons.attach_money,
                              'Max ${currencyFmt.format(t.maxPrice)}',
                              scheme,
                            ),
                          if (t.maxMileage != null)
                            _specChip(
                              Icons.speed_outlined,
                              'Under ${NumberFormat.decimalPattern().format(t.maxMileage)} mi',
                              scheme,
                            ),
                          if (t.exteriorColor.isNotEmpty)
                            _specChip(
                              Icons.palette_outlined,
                              '${t.exteriorColor} Ext.',
                              scheme,
                            ),
                          ...t.features.map(
                            (f) => _specChip(
                                Icons.check_circle_outline, f, scheme),
                          ),
                        ],
                      ),
                      if (t.notes.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Notes: ${t.notes}',
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }),

            if (g.lastSearchSummary.isNotEmpty) ...[
              const Divider(height: 22),
              Row(
                children: [
                  Icon(Icons.auto_awesome, size: 15, color: scheme.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      g.lastSearchSummary,
                      style: textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _specChip(IconData icon, String label, ColorScheme scheme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: scheme.primary),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildZeroMatchesCard(ColorScheme scheme, TextTheme textTheme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          children: [
            Icon(Icons.manage_search_rounded,
                size: 52, color: scheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              'No Matching Vehicles in Stock Right Now',
              style:
                  textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              'Our Gemini Agent will continue checking prestonmotor.com automatically at 7:30 AM and 2:00 PM every day — or edit your search criteria or add another vehicle below.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  key: const ValueKey('zero_matches_edit_search_button'),
                  onPressed:
                      _searchingNow ? null : () => _openEditVehicleDialog(),
                  icon: const Icon(Icons.edit_outlined, size: 17),
                  label: const Text('Edit Search Criteria'),
                ),
                OutlinedButton.icon(
                  onPressed: _searchingNow ? null : _openAddVehicleDialog,
                  icon: const Icon(Icons.add_circle_outline, size: 17),
                  label: const Text('Add Another Vehicle'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMatchCard(VehicleMatch match, ColorScheme scheme,
      TextTheme textTheme, NumberFormat currencyFmt) {
    final photoUrl = ApiService.resolveVehiclePhotoUrl(match.photoUrl);
    final targets = _guest?.effectiveTargets ?? const <VehicleSearchTarget>[];
    final showTargetBadge = targets.length > 1;
    final resolvedTargetLabel = match.targetLabel.isNotEmpty
        ? match.targetLabel
        : (targets.isNotEmpty ? targets.first.label : '');
    final candidateKey = match.vin.isNotEmpty ? match.vin : match.id;
    final isToggling = _togglingCandidateVins.contains(candidateKey);
    final isTogglingRecall = _togglingRecallWatchVins.contains(candidateKey);

    return Card(
      clipBehavior: Clip.antiAlias,
      color: match.isSelectedCandidate
          ? scheme.primaryContainer.withValues(alpha: 0.14)
          : null,
      shape: match.isSelectedCandidate
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: scheme.primary, width: 2),
            )
          : null,
      child: InkWell(
        onTap: () async {
          if (_guest != null) {
            await widget.onSelectMatch(match, _guest!);
            if (mounted) {
              unawaited(_loadData());
            }
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth > 620;
              final imageWidget = ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: wide ? 210 : double.infinity,
                  height: wide ? 145 : 185,
                  color: scheme.surfaceContainerHighest,
                  child: photoUrl.isNotEmpty
                      ? Image.network(
                          photoUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Icon(
                            Icons.directions_car,
                            size: 48,
                            color: scheme.onSurfaceVariant,
                          ),
                        )
                      : Icon(
                          Icons.directions_car,
                          size: 48,
                          color: scheme.onSurfaceVariant,
                        ),
                ),
              );

              final infoWidget = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (match.isSelectedCandidate ||
                      match.isOnRecallWatch ||
                      match.isThirdPartyCandidate ||
                      (showTargetBadge && resolvedTargetLabel.isNotEmpty)) ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (match.isSelectedCandidate)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF0C2),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: const Color(0xFFD99B00),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.star_rounded,
                                  size: 13,
                                  color: Color(0xFF7A5200),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'SELECTED CANDIDATE',
                                  style: textTheme.labelSmall?.copyWith(
                                    color: const Color(0xFF7A5200),
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (match.isOnRecallWatch)
                          _buildRecallWatchBadge(
                            match: match,
                            candidateKey: candidateKey,
                            textTheme: textTheme,
                            scheme: scheme,
                          ),
                        if (match.isThirdPartyCandidate)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.tertiaryContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.public_rounded,
                                  size: 13,
                                  color: scheme.onTertiaryContainer,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'External • ${match.sourceHostLabel}',
                                  style: textTheme.labelSmall?.copyWith(
                                    color: scheme.onTertiaryContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (showTargetBadge && resolvedTargetLabel.isNotEmpty)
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
                              'Criteria: $resolvedTargetLabel',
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
                              match.title,
                              style: textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Icon(Icons.location_on_outlined,
                                    size: 15, color: scheme.primary),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    match.location,
                                    style: textTheme.bodySmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            match.price != null
                                ? currencyFmt.format(match.price)
                                : 'Call for Price',
                            style: textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: scheme.primary,
                            ),
                          ),
                          Text(
                            'Found ${_formatFoundDate(match.foundAt)}',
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
                    spacing: 6,
                    runSpacing: 6,
                    children: match.matchedFeatures.take(4).map((feat) {
                      return Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFC4EED0),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.check_circle,
                                size: 13, color: Color(0xFF0F5223)),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                feat,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF0F5223),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (match.trim.trim().isNotEmpty)
                        Container(
                          key: ValueKey('match_trim_badge_$candidateKey'),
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
                                size: 13,
                                color: scheme.onPrimaryContainer,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                match.trim.trim(),
                                style: textTheme.labelSmall?.copyWith(
                                  color: scheme.onPrimaryContainer,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (match.vin.trim().isNotEmpty)
                        CopyableIdentifierBadge.vin(
                          match.vin,
                          compact: true,
                        ),
                      if (match.stockNumber.trim().isNotEmpty)
                        CopyableIdentifierBadge.stock(
                          match.stockNumber,
                          compact: true,
                        ),
                      if (match.mileage > 0 || match.condition.isNotEmpty)
                        Text(
                          [
                            if (match.mileage > 0)
                              '${NumberFormat.decimalPattern().format(match.mileage)} mi',
                            if (match.condition.isNotEmpty) match.condition,
                          ].join(' • '),
                          style: textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                  if (match.isOnRecallWatch &&
                      match.recallWatchSummary.trim().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _buildRecallWatchSummaryStrip(
                      match: match,
                      candidateKey: candidateKey,
                      textTheme: textTheme,
                      scheme: scheme,
                    ),
                  ],
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          match.isSelectedCandidate
                              ? FilledButton.tonalIcon(
                                  key: ValueKey(
                                    'toggle_selected_candidate_$candidateKey',
                                  ),
                                  style: FilledButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 6,
                                    ),
                                  ),
                                  onPressed: isToggling
                                      ? null
                                      : () => _toggleSelectedCandidate(match),
                                  icon:
                                      const Icon(Icons.star_rounded, size: 17),
                                  label: const Text('Selected Candidate'),
                                )
                              : OutlinedButton.icon(
                                  key: ValueKey(
                                    'toggle_selected_candidate_$candidateKey',
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 6,
                                    ),
                                  ),
                                  onPressed: isToggling
                                      ? null
                                      : () => _toggleSelectedCandidate(match),
                                  icon: const Icon(
                                    Icons.star_border_rounded,
                                    size: 17,
                                  ),
                                  label: const Text('Select Candidate'),
                                ),
                          _buildRecallWatchButton(
                            match: match,
                            candidateKey: candidateKey,
                            isTogglingRecall: isTogglingRecall,
                          ),
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'View Match Details',
                            style: textTheme.labelMedium?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(Icons.arrow_forward,
                              size: 16, color: scheme.primary),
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
                    imageWidget,
                    const SizedBox(width: 18),
                    Expanded(child: infoWidget),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  imageWidget,
                  const SizedBox(height: 14),
                  infoWidget,
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildRecallWatchBadge({
    required VehicleMatch match,
    required String candidateKey,
    required TextTheme textTheme,
    required ColorScheme scheme,
  }) {
    final Color bg;
    final Color border;
    final Color fg;
    final IconData icon;
    final String label;

    switch (match.recallWatchStatus) {
      case 'fix_available':
        bg = const Color(0xFFC4EED0);
        border = const Color(0xFF1E8E3E);
        fg = const Color(0xFF0F5223);
        icon = Icons.verified_rounded;
        label = 'RECALL FIX AVAILABLE • CALL SCHEDULED';
        break;
      case 'watching_waiting_for_fix':
        bg = const Color(0xFFFFE8CC);
        border = const Color(0xFFE67700);
        fg = const Color(0xFF7C3A00);
        icon = Icons.notifications_active_rounded;
        label = 'ON RECALL WATCH • WAITING FOR FIX';
        break;
      case 'no_active_recall':
        bg = const Color(0xFFE0F2FE);
        border = const Color(0xFF0284C7);
        fg = const Color(0xFF075985);
        icon = Icons.shield_rounded;
        label = 'ON RECALL WATCH • NO ACTIVE RECALL';
        break;
      default:
        bg = scheme.secondaryContainer;
        border = scheme.outlineVariant;
        fg = scheme.onSecondaryContainer;
        icon = Icons.health_and_safety_outlined;
        label = 'ON RECALL WATCH';
        break;
    }

    return Container(
      key: ValueKey('recall_watch_badge_$candidateKey'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(
              color: fg,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecallWatchSummaryStrip({
    required VehicleMatch match,
    required String candidateKey,
    required TextTheme textTheme,
    required ColorScheme scheme,
  }) {
    final isFix = match.recallWatchStatus == 'fix_available';
    final isWaiting = match.recallWatchStatus == 'watching_waiting_for_fix';
    final bg = isFix
        ? const Color(0xFFE6F4EA)
        : (isWaiting
            ? const Color(0xFFFFF4E5)
            : scheme.surfaceContainerHighest.withValues(alpha: 0.65));
    final fg = isFix
        ? const Color(0xFF0F5223)
        : (isWaiting ? const Color(0xFF7C3A00) : scheme.onSurfaceVariant);

    return Container(
      key: ValueKey('recall_watch_summary_$candidateKey'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(
            isFix
                ? Icons.event_available_rounded
                : (isWaiting
                    ? Icons.watch_later_outlined
                    : Icons.health_and_safety_outlined),
            size: 15,
            color: fg,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              match.recallWatchSummary.trim(),
              style: textTheme.bodySmall?.copyWith(
                color: fg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecallWatchButton({
    required VehicleMatch match,
    required String candidateKey,
    required bool isTogglingRecall,
  }) {
    final buttonKey = ValueKey('toggle_recall_watch_$candidateKey');

    if (isTogglingRecall) {
      return OutlinedButton.icon(
        key: buttonKey,
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        ),
        onPressed: null,
        icon: const SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        label: const Text('Checking Recall...'),
      );
    }

    if (!match.isOnRecallWatch) {
      return OutlinedButton.icon(
        key: buttonKey,
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        ),
        onPressed: () => _toggleRecallWatch(match),
        icon: const Icon(Icons.health_and_safety_outlined, size: 17),
        label: const Text('Recall Watch'),
      );
    }

    final isFix = match.recallWatchStatus == 'fix_available';
    final isWaiting = match.recallWatchStatus == 'watching_waiting_for_fix';

    return FilledButton.tonalIcon(
      key: buttonKey,
      style: FilledButton.styleFrom(
        visualDensity: VisualDensity.compact,
        backgroundColor: isFix
            ? const Color(0xFFC4EED0)
            : (isWaiting ? const Color(0xFFFFE8CC) : null),
        foregroundColor: isFix
            ? const Color(0xFF0F5223)
            : (isWaiting ? const Color(0xFF7C3A00) : null),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
      onPressed: () => _toggleRecallWatch(match),
      icon: Icon(
        isFix
            ? Icons.verified_rounded
            : (isWaiting
                ? Icons.notifications_active_rounded
                : Icons.shield_rounded),
        size: 17,
      ),
      label: Text(isFix ? 'Recall Watch • Fix Ready' : 'On Recall Watch'),
    );
  }
}
