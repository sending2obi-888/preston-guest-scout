import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'models/models.dart';
import 'screens/autocheck_screen.dart';
import 'screens/calculator_screen.dart';
import 'screens/guest_list_screen.dart';
import 'screens/guest_matches_screen.dart';
import 'screens/home_intake_screen.dart';
import 'screens/inventory_search_screen.dart';
import 'screens/match_detail_screen.dart';
import 'screens/read_only_shared_list_screen.dart';
import 'screens/vin_recall_screen.dart';
import 'screens/window_sticker_screen.dart';
import 'services/api_service.dart';
import 'services/biometric_auth_service.dart';
import 'services/calendar_service.dart';
import 'services/google_drive_sync_service.dart';
import 'services/local_engine.dart';
import 'services/match_notification_service.dart';
import 'services/read_only_share_service.dart';
import 'services/widget_sync_service.dart';
import 'theme/app_theme.dart';
import 'widgets/calendar_events_dialog.dart';
import 'widgets/google_account_sync_dialog.dart';
import 'widgets/launcher_widget_sheet.dart';
import 'widgets/match_notifications_dialog.dart';
import 'widgets/settings_and_chromebook_dialog.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PrestonGuestScoutApp());
}

class PrestonGuestScoutApp extends StatefulWidget {
  const PrestonGuestScoutApp({super.key});

  @override
  State<PrestonGuestScoutApp> createState() => _PrestonGuestScoutAppState();
}

class _PrestonGuestScoutAppState extends State<PrestonGuestScoutApp> {
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  ThemeMode _themeMode = ThemeMode.light;
  ReadOnlySharedListPayload? _initialReadOnlyPayload;

  void _toggleTheme() {
    setState(() {
      _themeMode =
          _themeMode == ThemeMode.light ? ThemeMode.dark : ThemeMode.light;
    });
  }

  Future<void> _navigateToGuestMatches(String guestId) async {
    if (guestId.isEmpty) return;
    // Query Google Drive first when opening from the Launcher Widget or OS Notification so matches are fresh
    unawaited(GoogleDriveSyncService.instance.queryDriveOnAppOpen());
    final nav = _navKey.currentState;
    if (nav == null) return;
    nav.push(
      MaterialPageRoute(
        builder: (_) => GuestMatchesScreen(
          guestId: guestId,
          onDataChanged: () {},
          onSelectMatch: (match, guest) async {
            await nav.push(
              MaterialPageRoute(
                builder: (_) => MatchDetailScreen(match: match, guest: guest),
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _initialReadOnlyPayload = ReadOnlyShareService.resolveInitialPayload();
    if (_initialReadOnlyPayload != null) {
      // Zero-login read-only view: do not initialize auth, notifications, or calendar prompts
      return;
    }

    WidgetSyncService.initialize(onSelectGuest: _navigateToGuestMatches);
    unawaited(
      MatchNotificationService.instance.initialize(
        onTapNotification: _navigateToGuestMatches,
      ),
    );
    unawaited(CalendarService.instance.initialize());

    // Handle initial Web URL deep-link from ChromeOS Extension Widget or Notification (e.g. ?guestId=... or #/guest/...)
    if (kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final uri = Uri.base;
        String? deepGuestId = uri.queryParameters['guestId'];
        if ((deepGuestId == null || deepGuestId.isEmpty) &&
            uri.fragment.startsWith('/guest/')) {
          deepGuestId = Uri.decodeComponent(
              uri.fragment.substring('/guest/'.length).split('/').first);
        }
        if (deepGuestId != null && deepGuestId.isNotEmpty) {
          _navigateToGuestMatches(deepGuestId);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final readOnlyPayload =
        _initialReadOnlyPayload ?? ReadOnlyShareService.resolveInitialPayload();

    if (readOnlyPayload != null) {
      return MaterialApp(
        navigatorKey: _navKey,
        title: '${readOnlyPayload.title} • Read-Only',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: _themeMode,
        onGenerateInitialRoutes: (_) => [
          MaterialPageRoute(
            builder: (_) => ReadOnlySharedListScreen(
              payload: readOnlyPayload,
              themeMode: _themeMode,
              onToggleTheme: _toggleTheme,
            ),
          ),
        ],
        onGenerateRoute: (_) => MaterialPageRoute(
          builder: (_) => ReadOnlySharedListScreen(
            payload: readOnlyPayload,
            themeMode: _themeMode,
            onToggleTheme: _toggleTheme,
          ),
        ),
      );
    }

    return MaterialApp(
      navigatorKey: _navKey,
      title: 'Preston Guest Scout • Gemini Inventory Agent',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: _themeMode,
      home: MainShellScreen(
        themeMode: _themeMode,
        onToggleTheme: _toggleTheme,
      ),
    );
  }
}

class MainShellScreen extends StatefulWidget {
  final ThemeMode themeMode;
  final VoidCallback onToggleTheme;

  const MainShellScreen({
    super.key,
    required this.themeMode,
    required this.onToggleTheme,
  });

  @override
  State<MainShellScreen> createState() => _MainShellScreenState();
}

class _MainShellScreenState extends State<MainShellScreen>
    with WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  int _selectedPageIndex =
      0; // 0 = Page 1 (Home Intake), 1 = Page 2 (Guests List), ..., 6 = Calculator
  bool? _railExtendedOverride;
  SystemStatus _status = const SystemStatus();
  List<GuestProfile> _guests = [];
  bool _loadingGuests = true;
  bool _didPromptCalendar = false;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    GoogleDriveSyncService.instance.addCloudMergeListener(_handleCloudMerged);
    MatchNotificationService.instance.onForegroundBanner =
        _showNewMatchSnackBar;
    CalendarService.instance.onCalendarEventCreated =
        _showCalendarEventSnackBar;

    // Load local/cached data immediately and query Google Drive on app open
    _initializeAndQueryDriveOnOpen();

    // Keep status and twice-daily match counts & notifications fresh automatically
    _pollTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      unawaited(GoogleDriveSyncService.instance.checkSessionExpiry());
      _refreshAll(silent: true);
      unawaited(_reconcileWebsiteInventorySilently());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    GoogleDriveSyncService.instance
        .removeCloudMergeListener(_handleCloudMerged);
    if (MatchNotificationService.instance.onForegroundBanner ==
        _showNewMatchSnackBar) {
      MatchNotificationService.instance.onForegroundBanner = null;
    }
    if (CalendarService.instance.onCalendarEventCreated ==
        _showCalendarEventSnackBar) {
      CalendarService.instance.onCalendarEventCreated = null;
    }
    _pollTimer?.cancel();
    super.dispose();
  }

  void _showNewMatchSnackBar(MatchAlertNotification alert) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 7),
        content: Row(
          children: [
            const Icon(
              Icons.notifications_active_rounded,
              color: Colors.white,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                alert.message,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        action: SnackBarAction(
          label: 'View',
          onPressed: () {
            ApiService.markAllNotificationsRead();
            _openGuestMatches(alert.guestId);
          },
        ),
      ),
    );
  }

  void _showCalendarEventSnackBar(CalendarCallEvent event) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 7),
        content: Row(
          children: [
            const Icon(
              Icons.event_available_rounded,
              color: Colors.white,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Same-day call scheduled: ${event.title}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        action: SnackBarAction(
          label: 'Open',
          onPressed: _openCalendarEventsDialog,
        ),
      ),
    );
  }

  Future<void> _reconcileWebsiteInventorySilently({bool force = false}) async {
    try {
      final res = await ApiService.verifyWebsiteInventory(force: force);
      if (res.verified && res.removedCount > 0 && mounted) {
        await _refreshAll(silent: true);
      }
    } catch (_) {}
  }

  /// Automatically queries Google Drive every time the app is opened or foregrounded
  /// on any device so search requirements and matches are always up to date.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!kIsWeb) {
        unawaited(LocalScoutEngine.reloadFromDiskOnResume());
      }
      unawaited(MatchNotificationService.instance.refreshPermissionStatus());
      _queryDriveAndRefresh();
      unawaited(_reconcileWebsiteInventorySilently(force: true));
    }
  }

  void _handleCloudMerged() {
    if (!mounted) return;
    _refreshAll(silent: true);
  }

  Future<void> _initializeAndQueryDriveOnOpen() async {
    unawaited(BiometricAuthService.instance.initialize());
    final calFuture = CalendarService.instance.initialize();
    await _refreshAll();
    unawaited(_maybePromptCalendarAfterInit(calFuture));
    await _queryDriveAndRefresh();
    unawaited(_reconcileWebsiteInventorySilently());
  }

  Future<void> _maybePromptCalendarAfterInit(Future<void> calFuture) async {
    await calFuture;
    if (mounted &&
        !_didPromptCalendar &&
        CalendarService.instance.shouldShowPermissionDialog) {
      _didPromptCalendar = true;
      unawaited(
        showDialog<bool>(
          context: context,
          builder: (_) => const CalendarPermissionPromptDialog(),
        ),
      );
    }
  }

  Future<void> _queryDriveAndRefresh() async {
    final synced = await GoogleDriveSyncService.instance.queryDriveOnAppOpen();
    if (synced && mounted) {
      await _refreshAll(silent: true);
    }
  }

  Future<void> _refreshAll({bool silent = false}) async {
    if (!silent) {
      setState(() => _loadingGuests = true);
    }
    try {
      final results = await Future.wait([
        ApiService.fetchStatus(),
        ApiService.fetchAllGuests(),
        ApiService.fetchNotifications(),
        ApiService.fetchCalendarStatus(),
      ]);
      if (!mounted) return;
      setState(() {
        _status = results[0] as SystemStatus;
        _guests = results[1] as List<GuestProfile>;
        _loadingGuests = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingGuests = false);
    }
  }

  void _openGuestMatches(String guestId) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GuestMatchesScreen(
          guestId: guestId,
          onDataChanged: _refreshAll,
          onSelectMatch: (match, guest) async {
            await Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => MatchDetailScreen(
                  match: match,
                  guest: guest,
                  onDataChanged: _refreshAll,
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  void _openGoogleAccountSyncDialog() {
    showDialog(
      context: context,
      builder: (_) => GoogleAccountSyncDialog(
        onSynced: () => _refreshAll(silent: true),
      ),
    );
  }

  Future<void> _handleReconnectExpiredLogin() async {
    final sync = GoogleDriveSyncService.instance;
    final ok = await sync.signInWithGoogle();
    if (!mounted) return;
    if (ok) {
      await _refreshAll(silent: true);
      if (!mounted) return;
      final label = sync.userEmail.isNotEmpty
          ? sync.userEmail
          : sync.userDisplayName;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            'Logged in as $label — Google Drive multi-device sync resumed!',
          ),
        ),
      );
    } else if (!sync.isSigningIn) {
      _openGoogleAccountSyncDialog();
    }
  }

  Future<void> _handleBiometricExpiredLogin() async {
    final sync = GoogleDriveSyncService.instance;
    final bio = BiometricAuthService.instance;
    final ok = await sync.signInWithBiometrics();
    if (!mounted) return;
    if (ok) {
      await _refreshAll(silent: true);
      if (!mounted) return;
      final label = sync.userEmail.isNotEmpty
          ? sync.userEmail
          : sync.userDisplayName;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            'Authenticated via ${bio.biometricTypeLabel} as $label — Google Drive multi-device sync resumed!',
          ),
        ),
      );
    } else if (!sync.isSigningIn && (sync.lastError ?? '').isNotEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(sync.lastError!)),
      );
    }
  }

  Widget _buildExpiredLoginBanner(BuildContext context, ColorScheme scheme) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        GoogleDriveSyncService.instance,
        BiometricAuthService.instance,
      ]),
      builder: (context, _) {
        final sync = GoogleDriveSyncService.instance;
        final bio = BiometricAuthService.instance;
        if (!sync.shouldShowExpiredLoginBanner) {
          return const SizedBox.shrink();
        }
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final bgColor =
            isDark ? const Color(0xFF3A2810) : const Color(0xFFFFF4E5);
        final borderColor =
            isDark ? const Color(0xFFF5A623) : const Color(0xFFE69500);
        final titleColor =
            isDark ? const Color(0xFFFFE3B3) : const Color(0xFF5C3200);
        final bodyColor =
            isDark ? const Color(0xFFFAD390) : const Color(0xFF6E3D00);
        final accountLabel = sync.expiredAccountLabel;
        final message = accountLabel.isNotEmpty
            ? 'Your login for $accountLabel has expired. Please log in again to keep your guests and vehicle matches synced across devices.'
            : 'Your Google login has expired. Please log in again to keep your guests and vehicle matches synced across devices.';

        return Material(
          color: bgColor,
          child: Container(
            key: const ValueKey('login_expired_banner'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            decoration: BoxDecoration(
              color: bgColor,
              border: Border(
                bottom: BorderSide(color: borderColor, width: 1.4),
              ),
            ),
            child: Wrap(
              spacing: 12,
              runSpacing: 10,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 740),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.lock_clock_rounded,
                        color: borderColor,
                        size: 22,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Your login has expired',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                                color: titleColor,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              message,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 12.5,
                                color: bodyColor,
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
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (bio.isHardwareAvailable)
                      FilledButton.icon(
                        key: const ValueKey(
                          'login_expired_banner_biometric_button',
                        ),
                        onPressed:
                            (sync.isSigningIn || bio.isAuthenticating)
                                ? null
                                : _handleBiometricExpiredLogin,
                        style: FilledButton.styleFrom(
                          backgroundColor: scheme.primary,
                          foregroundColor: scheme.onPrimary,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 9,
                          ),
                        ),
                        icon: bio.isAuthenticating
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.fingerprint_rounded, size: 17),
                        label: const Text(
                          'Biometric Login',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    FilledButton.icon(
                      key: const ValueKey('login_expired_banner_login_button'),
                      onPressed: (sync.isSigningIn || bio.isAuthenticating)
                          ? null
                          : _handleReconnectExpiredLogin,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFC26400),
                        foregroundColor: Colors.white,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9,
                        ),
                      ),
                      icon: (sync.isSigningIn && !bio.isAuthenticating)
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.login_rounded, size: 17),
                      label: Text(
                        (sync.isSigningIn && !bio.isAuthenticating)
                            ? 'Logging In...'
                            : 'Log In Again',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    IconButton(
                      key:
                          const ValueKey('login_expired_banner_dismiss_button'),
                      tooltip: 'Dismiss for now',
                      visualDensity: VisualDensity.compact,
                      onPressed: sync.dismissExpiredSessionBanner,
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: titleColor,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBiometricAppLockOverlay(
    BuildContext context,
    ColorScheme scheme,
  ) {
    final bio = BiometricAuthService.instance;
    final textTheme = Theme.of(context).textTheme;
    return Material(
      key: const ValueKey('biometric_app_lock_overlay'),
      color: scheme.surface,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Card(
            elevation: 0,
            margin: const EdgeInsets.all(24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: BorderSide(color: scheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.fingerprint_rounded,
                          size: 30,
                          color: scheme.onPrimaryContainer,
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          Icons.face_rounded,
                          size: 24,
                          color: scheme.onPrimaryContainer,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Biometric Authentication Required',
                    textAlign: TextAlign.center,
                    style: textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    bio.enrolledAccountLabel.isNotEmpty
                        ? 'Verify ${bio.biometricTypeLabel} for ${bio.enrolledAccountLabel} to unlock Preston Motor Guest Scout.'
                        : 'Verify ${bio.biometricTypeLabel} to unlock Preston Motor Guest Scout.',
                    textAlign: TextAlign.center,
                    style: textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      key: const ValueKey('biometric_unlock_app_button'),
                      onPressed: bio.isAuthenticating
                          ? null
                          : () => bio.unlockAppWithBiometrics(),
                      icon: const Icon(Icons.fingerprint_rounded),
                      label: Text('Unlock with ${bio.biometricTypeLabel}'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextButton.icon(
                    key: const ValueKey(
                      'biometric_unlock_google_fallback_button',
                    ),
                    onPressed: bio.isAuthenticating
                        ? null
                        : _openGoogleAccountSyncDialog,
                    icon: const Icon(Icons.login_rounded, size: 18),
                    label: const Text('Sign in with Google Instead'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openLauncherWidgetPreview() {
    showDialog(
      context: context,
      builder: (_) => LauncherWidgetDialog(
        onSelectGuest: _openGuestMatches,
      ),
    );
  }

  void _openCalendarEventsDialog() {
    showDialog(
      context: context,
      builder: (_) => CalendarEventsDialog(
        onSelectGuest: _openGuestMatches,
      ),
    );
  }

  void _openMatchNotificationsDialog() {
    showDialog(
      context: context,
      builder: (_) => MatchNotificationsDialog(
        onSelectGuest: _openGuestMatches,
      ),
    );
  }

  void _openSettingsDialog() {
    showDialog(
      context: context,
      builder: (_) => SettingsAndChromebookDialog(
        onSaved: _refreshAll,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final screenWidth = MediaQuery.of(context).size.width;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final showSidePanel = screenWidth >= 600;
    final canExtendSidePanel = screenWidth >= 960;
    final isExtendedSidePanel = canExtendSidePanel
        ? (_railExtendedOverride ?? true)
        : false;
    final isDesktopLayout = screenWidth >= 1120;
    final isWideDesktopLayout = screenWidth >= 1500;
    final compactMobile = screenWidth < 520;

    final double sidePanelFontSize = !isExtendedSidePanel
        ? 14.5
        : isWideDesktopLayout
            ? 18.0
            : isDesktopLayout
                ? 17.0
                : 16.0;
    final double sidePanelIconSize = isWideDesktopLayout ? 25.0 : 24.0;
    final double sidePanelMinWidth = isExtendedSidePanel ? 76.0 : 128.0;
    final double sidePanelMinExtendedWidth = isWideDesktopLayout
        ? 324.0
        : isDesktopLayout
            ? 304.0
            : 284.0;
    final Color sidePanelInactiveColor =
        isDark ? const Color(0xFFA8BACB) : const Color(0xFF4B5A6A);
    final EdgeInsets sidePanelItemPadding = EdgeInsets.symmetric(
      vertical: isExtendedSidePanel ? 4.0 : 1.0,
    );

    final pages = [
      HomeIntakeScreen(
        status: _status,
        onGuestCreated: _refreshAll,
        onOpenGuestMatches: _openGuestMatches,
        onOpenSettings: _openSettingsDialog,
      ),
      GuestListScreen(
        guests: _guests,
        isLoading: _loadingGuests,
        onRefresh: _queryDriveAndRefresh,
        onSelectGuest: _openGuestMatches,
        onSwitchToIntake: () => setState(() => _selectedPageIndex = 0),
      ),
      VinRecallScreen(
        status: _status,
        onOpenSettings: _openSettingsDialog,
      ),
      WindowStickerScreen(
        status: _status,
        onOpenSettings: _openSettingsDialog,
      ),
      InventorySearchScreen(
        status: _status,
        onOpenSettings: _openSettingsDialog,
        onDataChanged: _refreshAll,
        onOpenGuestMatches: _openGuestMatches,
      ),
      AutoCheckScreen(
        status: _status,
        onOpenSettings: _openSettingsDialog,
      ),
      const CalculatorScreen(),
    ];

    final TextAlign? sidePanelTextAlign =
        isExtendedSidePanel ? null : TextAlign.center;

    final mainContent = showSidePanel
        ? Row(
            children: [
              NavigationRail(
                key: const ValueKey('tablet_desktop_side_rail'),
                scrollable: true,
                extended: isExtendedSidePanel,
                minWidth: sidePanelMinWidth,
                minExtendedWidth: sidePanelMinExtendedWidth,
                labelType: isExtendedSidePanel
                    ? NavigationRailLabelType.none
                    : NavigationRailLabelType.all,
                selectedIconTheme: IconThemeData(
                  color: scheme.onPrimary,
                  size: sidePanelIconSize,
                ),
                unselectedIconTheme: IconThemeData(
                  color: sidePanelInactiveColor,
                  size: sidePanelIconSize,
                ),
                selectedLabelTextStyle: TextStyle(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w700,
                  fontSize: sidePanelFontSize,
                  height: 1.24,
                  letterSpacing: -0.15,
                ),
                unselectedLabelTextStyle: TextStyle(
                  color: sidePanelInactiveColor,
                  fontWeight: FontWeight.w600,
                  fontSize: sidePanelFontSize,
                  height: 1.24,
                  letterSpacing: -0.1,
                ),
                selectedIndex: _selectedPageIndex,
                onDestinationSelected: (idx) {
                  setState(() => _selectedPageIndex = idx);
                  if (idx == 1) _queryDriveAndRefresh();
                },
                destinations: [
                  NavigationRailDestination(
                    padding: sidePanelItemPadding,
                    icon: const Icon(Icons.person_add_outlined),
                    selectedIcon: const Icon(Icons.person_add),
                    label: Text(
                      'Guest & Vehicle Input',
                      textAlign: sidePanelTextAlign,
                    ),
                  ),
                  NavigationRailDestination(
                    padding: sidePanelItemPadding,
                    icon: Badge(
                      isLabelVisible: _guests.isNotEmpty,
                      label: Text('${_guests.length}'),
                      child: const Icon(Icons.fact_check_outlined),
                    ),
                    selectedIcon: Badge(
                      isLabelVisible: _guests.isNotEmpty,
                      label: Text('${_guests.length}'),
                      child: const Icon(Icons.fact_check),
                    ),
                    label: Text(
                      'Monitored Guests',
                      textAlign: sidePanelTextAlign,
                    ),
                  ),
                  NavigationRailDestination(
                    padding: sidePanelItemPadding,
                    icon: const Icon(Icons.verified_user_outlined),
                    selectedIcon: const Icon(Icons.verified_user_rounded),
                    label: Text(
                      'VIN Recall Check',
                      textAlign: sidePanelTextAlign,
                    ),
                  ),
                  NavigationRailDestination(
                    padding: sidePanelItemPadding,
                    icon: const Icon(Icons.receipt_long_outlined),
                    selectedIcon: const Icon(Icons.receipt_long_rounded),
                    label: Text(
                      'Window Sticker',
                      textAlign: sidePanelTextAlign,
                    ),
                  ),
                  NavigationRailDestination(
                    padding: sidePanelItemPadding,
                    icon: const Icon(Icons.manage_search_outlined),
                    selectedIcon: const Icon(Icons.manage_search_rounded),
                    label: Text(
                      'Inventory Search',
                      textAlign: sidePanelTextAlign,
                    ),
                  ),
                  NavigationRailDestination(
                    padding: sidePanelItemPadding,
                    icon: const Icon(Icons.history_edu_outlined),
                    selectedIcon: const Icon(Icons.history_edu_rounded),
                    label: Text(
                      'AutoCheck Report',
                      textAlign: sidePanelTextAlign,
                    ),
                  ),
                  NavigationRailDestination(
                    padding: sidePanelItemPadding,
                    icon: const Icon(Icons.calculate_outlined),
                    selectedIcon: const Icon(Icons.calculate_rounded),
                    label: Text(
                      'Calculator',
                      textAlign: sidePanelTextAlign,
                    ),
                  ),
                ],
              ),
              VerticalDivider(
                  width: 1, thickness: 1, color: scheme.outlineVariant),
              Expanded(child: pages[_selectedPageIndex]),
            ],
          )
        : pages[_selectedPageIndex];
    final frostedCircleButtonStyle = IconButton.styleFrom(
      backgroundColor: isDark
          ? Colors.white.withValues(alpha: 0.08)
          : Colors.white.withValues(alpha: 0.72),
      foregroundColor: scheme.onSurface,
      side: BorderSide(
        color: isDark
            ? Colors.white.withValues(alpha: 0.12)
            : Colors.white.withValues(alpha: 0.92),
      ),
      visualDensity: compactMobile ? VisualDensity.compact : null,
      tapTargetSize:
          compactMobile ? MaterialTapTargetSize.shrinkWrap : null,
      padding: EdgeInsets.all(compactMobile ? 6 : 8),
      minimumSize: Size(compactMobile ? 34 : 38, compactMobile ? 34 : 38),
    );
    final headerPillButtonStyle = FilledButton.styleFrom(
      backgroundColor: isDark
          ? scheme.secondaryContainer
          : Colors.white.withValues(alpha: 0.88),
      foregroundColor: scheme.onSurface,
      elevation: 0,
      side: BorderSide(
        color: isDark
            ? scheme.outlineVariant
            : Colors.white.withValues(alpha: 0.96),
      ),
    );

    return SkyMistBackground(
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: Colors.transparent,
        drawer: showSidePanel
            ? null
            : _buildMobileNavigationDrawer(context, scheme),
        appBar: AppBar(
          automaticallyImplyLeading: false,
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          leadingWidth: !showSidePanel
              ? (compactMobile ? 48 : 54)
              : (canExtendSidePanel ? 54 : null),
          leading: !showSidePanel
              ? Padding(
                  padding: const EdgeInsets.only(left: 10),
                  child: Center(
                    child: IconButton(
                      key: const ValueKey('mobile_hamburger_menu_button'),
                      tooltip: 'Open Navigation Menu',
                      style: frostedCircleButtonStyle,
                      onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                      icon: const Icon(Icons.menu_rounded, size: 21),
                    ),
                  ),
                )
              : (canExtendSidePanel
                  ? Padding(
                      padding: const EdgeInsets.only(left: 10),
                      child: Center(
                        child: IconButton(
                          key: const ValueKey('desktop_rail_collapse_button'),
                          tooltip: isExtendedSidePanel
                              ? 'Collapse Side Menu'
                              : 'Expand Side Menu',
                          style: frostedCircleButtonStyle,
                          onPressed: () {
                            setState(() {
                              _railExtendedOverride = !isExtendedSidePanel;
                            });
                          },
                          icon: Icon(
                            isExtendedSidePanel
                                ? Icons.menu_open_rounded
                                : Icons.menu_rounded,
                            size: 21,
                          ),
                        ),
                      ),
                    )
                  : null),
          titleSpacing: (!showSidePanel || canExtendSidePanel) ? 6 : null,
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset(
                    'assets/images/app_icon.png',
                    width: 34,
                    height: 34,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.directions_car_filled_rounded,
                        color: scheme.onPrimary,
                        size: 20,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              const Flexible(
                child: Text(
                  'Preston Motor Guest Scout',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          actions: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: IconButtonTheme(
                  data: IconButtonThemeData(style: frostedCircleButtonStyle),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Google Single Sign-On & Multi-Device Google Drive Sync Button
                      ListenableBuilder(
                        listenable: GoogleDriveSyncService.instance,
                        builder: (context, _) {
                          final sync = GoogleDriveSyncService.instance;
                          final signedIn = sync.isSignedIn;
                          final syncing = sync.isSyncing || sync.isSigningIn;

                          if (!signedIn && sync.isSessionExpired) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: screenWidth < 960
                                  ? IconButton.filledTonal(
                                      key: const ValueKey(
                                        'appbar_expired_login_button',
                                      ),
                                      tooltip:
                                          'Google Login Expired — Tap to Log In Again',
                                      style: IconButton.styleFrom(
                                        backgroundColor:
                                            const Color(0xFFFFE5B4),
                                        foregroundColor:
                                            const Color(0xFF994D00),
                                      ),
                                      onPressed: _openGoogleAccountSyncDialog,
                                      icon: const Icon(
                                        Icons.lock_clock_rounded,
                                        size: 18,
                                      ),
                                    )
                                  : FilledButton.tonalIcon(
                                      key: const ValueKey(
                                        'appbar_expired_login_button',
                                      ),
                                      style: FilledButton.styleFrom(
                                        backgroundColor:
                                            const Color(0xFFFFE5B4),
                                        foregroundColor:
                                            const Color(0xFF8A4300),
                                      ),
                                      onPressed: _openGoogleAccountSyncDialog,
                                      icon: const Icon(
                                        Icons.lock_clock_rounded,
                                        size: 18,
                                      ),
                                      label: Text(
                                        screenWidth >= 1320
                                            ? 'Login Expired • Log In'
                                            : 'Log In Again',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                            );
                          }

                          if (!signedIn) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: screenWidth < 960
                                  ? IconButton.filledTonal(
                                      tooltip:
                                          'Sign in with Google & Sync Drive',
                                      style: frostedCircleButtonStyle,
                                      onPressed: _openGoogleAccountSyncDialog,
                                      icon: const Icon(
                                        Icons.login_rounded,
                                        size: 18,
                                      ),
                                    )
                                  : OutlinedButton.icon(
                                      onPressed: _openGoogleAccountSyncDialog,
                                      icon: const Icon(
                                        Icons.account_circle_outlined,
                                        size: 18,
                                      ),
                                      label: Text(
                                        screenWidth >= 1320
                                            ? 'Sign in with Google'
                                            : 'Sign in',
                                      ),
                                    ),
                            );
                          }

                          final shortName =
                              sync.userDisplayName.trim().isNotEmpty
                                  ? sync.userDisplayName.trim().split(' ').first
                                  : 'Drive Synced';

                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: FilledButton.tonalIcon(
                              style: headerPillButtonStyle,
                              onPressed: _openGoogleAccountSyncDialog,
                              icon: syncing
                                  ? const SizedBox(
                                      width: 15,
                                      height: 15,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.cloud_done_outlined,
                                      size: 18,
                                    ),
                              label: Text(
                                screenWidth >= 1320
                                    ? '$shortName • Drive Synced'
                                    : (compactMobile ? 'Synced' : shortName),
                              ),
                            ),
                          );
                        },
                      ),
                      SizedBox(width: compactMobile ? 4 : 6),
                      // Launcher Widget Preview Button (Strictly Last 10 Guests Input)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: compactMobile
                            ? IconButton.filledTonal(
                                tooltip: 'Launcher Widget (Last 10 Guests)',
                                style: frostedCircleButtonStyle,
                                onPressed: _openLauncherWidgetPreview,
                                icon: const Icon(
                                  Icons.widgets_outlined,
                                  size: 18,
                                ),
                              )
                            : FilledButton.tonalIcon(
                                style: headerPillButtonStyle,
                                onPressed: _openLauncherWidgetPreview,
                                icon: const Icon(
                                  Icons.widgets_outlined,
                                  size: 18,
                                ),
                                label: Text(
                                  screenWidth >= 1320
                                      ? 'Launcher Widget (Last 10)'
                                      : 'Widget',
                                ),
                              ),
                      ),
                      SizedBox(width: compactMobile ? 4 : 6),
                      // Same-Day Guest Call Calendar Button & Permission Status
                      ListenableBuilder(
                        listenable: CalendarService.instance,
                        builder: (context, _) {
                          final cal = CalendarService.instance;
                          final count = cal.events.length;
                          return IconButton(
                            tooltip: cal.permissionGranted
                                ? (count > 0
                                    ? 'Same-Day Guest Call Calendar ($count scheduled)'
                                    : 'Same-Day Guest Call Calendar (Permission Active)')
                                : 'Allow Calendar Access for Automatic Same-Day Guest Calls',
                            onPressed: _openCalendarEventsDialog,
                            icon: Badge(
                              isLabelVisible: count > 0,
                              label: Text('$count'),
                              child: Icon(
                                cal.permissionGranted
                                    ? Icons.event_available_rounded
                                    : Icons.calendar_today_outlined,
                                size: 19,
                              ),
                            ),
                          );
                        },
                      ),
                      SizedBox(width: compactMobile ? 3 : 5),
                      // New Match Notifications Bell (Post-Initial-Search Alerts)
                      ListenableBuilder(
                        listenable: MatchNotificationService.instance,
                        builder: (context, _) {
                          final unread =
                              MatchNotificationService.instance.unreadCount;
                          return IconButton(
                            tooltip: unread > 0
                                ? 'New Match Notifications ($unread unread)'
                                : 'New Match Notifications',
                            onPressed: _openMatchNotificationsDialog,
                            icon: Badge(
                              isLabelVisible: unread > 0,
                              label: Text('$unread'),
                              child: Icon(
                                unread > 0
                                    ? Icons.notifications_active_rounded
                                    : Icons.notifications_outlined,
                                size: 19,
                              ),
                            ),
                          );
                        },
                      ),
                      SizedBox(width: compactMobile ? 3 : 5),
                      IconButton(
                        tooltip: 'Gemini Agent & Googlebook Startup Settings',
                        onPressed: _openSettingsDialog,
                        icon: const Icon(Icons.settings_outlined, size: 19),
                      ),
                      SizedBox(width: compactMobile ? 3 : 5),
                      IconButton(
                        tooltip: widget.themeMode == ThemeMode.light
                            ? 'Switch to Dark Mode'
                            : 'Switch to Light Mode',
                        onPressed: widget.onToggleTheme,
                        icon: Icon(
                          widget.themeMode == ThemeMode.light
                              ? Icons.dark_mode_outlined
                              : Icons.light_mode_outlined,
                          size: 19,
                        ),
                      ),
                      SizedBox(width: compactMobile ? 4 : 10),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        body: ListenableBuilder(
          listenable: BiometricAuthService.instance,
          builder: (context, _) {
            if (BiometricAuthService.instance.isAppLocked) {
              return _buildBiometricAppLockOverlay(context, scheme);
            }
            return Column(
              children: [
                _buildExpiredLoginBanner(context, scheme),
                Expanded(child: mainContent),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildMobileNavigationDrawer(
    BuildContext context,
    ColorScheme scheme,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final destinations =
        <({
          String key,
          IconData icon,
          IconData selectedIcon,
          String label,
          String subtitle,
          bool showGuestBadge,
        })>[
          (
            key: 'drawer_nav_guest_input',
            icon: Icons.person_add_outlined,
            selectedIcon: Icons.person_add,
            label: 'Guest & Vehicle Input',
            subtitle: 'New search & document matching',
            showGuestBadge: false,
          ),
          (
            key: 'drawer_nav_monitored_guests',
            icon: Icons.fact_check_outlined,
            selectedIcon: Icons.fact_check,
            label: 'Monitored Guests',
            subtitle: 'Active searches & vehicle matches',
            showGuestBadge: true,
          ),
          (
            key: 'drawer_nav_vin_recalls',
            icon: Icons.verified_user_outlined,
            selectedIcon: Icons.verified_user_rounded,
            label: 'VIN Recall Check',
            subtitle: 'NHTSA recall lookup & recall-free stock',
            showGuestBadge: false,
          ),
          (
            key: 'drawer_nav_window_sticker',
            icon: Icons.receipt_long_outlined,
            selectedIcon: Icons.receipt_long_rounded,
            label: 'Window Sticker',
            subtitle: 'OEM Monroney sticker via iPacket',
            showGuestBadge: false,
          ),
          (
            key: 'drawer_nav_inventory_search',
            icon: Icons.manage_search_outlined,
            selectedIcon: Icons.manage_search_rounded,
            label: 'Inventory Search',
            subtitle: 'VIN, stock #, or natural language',
            showGuestBadge: false,
          ),
          (
            key: 'drawer_nav_autocheck',
            icon: Icons.history_edu_outlined,
            selectedIcon: Icons.history_edu_rounded,
            label: 'AutoCheck Report',
            subtitle: 'Experian vehicle history via iPacket',
            showGuestBadge: false,
          ),
          (
            key: 'drawer_nav_calculator',
            icon: Icons.calculate_outlined,
            selectedIcon: Icons.calculate_rounded,
            label: 'Calculator',
            subtitle: 'State vehicle tax & monthly payment',
            showGuestBadge: false,
          ),
        ];

    final inactiveColor =
        isDark ? const Color(0xFFA8BACB) : const Color(0xFF4B5A6A);

    return Drawer(
      key: const ValueKey('mobile_navigation_drawer'),
      width: 308,
      backgroundColor: isDark ? AppTheme.darkCard : AppTheme.porcelainCanvas,
      surfaceTintColor: Colors.transparent,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: AppTheme.iridescentHeroDecoration(
                  context,
                  borderRadius: 20,
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.directions_car_filled_rounded,
                        color: scheme.onPrimary,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Navigation Menu',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: scheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${destinations.length} tools • Preston Guest Scout',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('mobile_drawer_close_button'),
                      tooltip: 'Close Menu',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: ListView.separated(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                itemCount: destinations.length,
                separatorBuilder: (_, _) => const SizedBox(height: 4),
                itemBuilder: (context, idx) {
                  final item = destinations[idx];
                  final isSelected = _selectedPageIndex == idx;

                  Widget leadingIcon = Icon(
                    isSelected ? item.selectedIcon : item.icon,
                    size: 22,
                    color: isSelected ? scheme.onPrimary : inactiveColor,
                  );
                  if (item.showGuestBadge) {
                    leadingIcon = Badge(
                      isLabelVisible: _guests.isNotEmpty,
                      label: Text('${_guests.length}'),
                      child: leadingIcon,
                    );
                  }

                  return Material(
                    color: isSelected ? scheme.primary : Colors.transparent,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      key: ValueKey(item.key),
                      borderRadius: BorderRadius.circular(16),
                      onTap: () {
                        Navigator.of(context).pop();
                        setState(() => _selectedPageIndex = idx);
                        if (idx == 1) _queryDriveAndRefresh();
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        child: Row(
                          children: [
                            leadingIcon,
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.label,
                                    style: TextStyle(
                                      fontSize: 15.0,
                                      fontWeight: isSelected
                                          ? FontWeight.w800
                                          : FontWeight.w600,
                                      color: isSelected
                                          ? scheme.onPrimary
                                          : scheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    item.subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.75,
                                      fontWeight: FontWeight.w500,
                                      color: isSelected
                                          ? scheme.onPrimary
                                              .withValues(alpha: 0.82)
                                          : scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (isSelected)
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 20,
                                color: scheme.onPrimary,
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
    );
  }
}
