import 'package:material_ui/material_ui.dart';

/// Zenvest-inspired Airy Sky-Cloud, Frosted Iridescent Glass & Obsidian Pill Theme.
class AppTheme {
  // Retained semantic accents used across badges & verification chips
  static const Color seedBlue = Color(0xFF111418);
  static const Color verifiedGreen = Color(0xFF15803D);
  static const Color verifiedGreenContainer = Color(0xFFDDF5E6);

  // Core Zenvest Sky-Mist & Obsidian tokens (Light)
  static const Color obsidianInk = Color(0xFF111418);
  static const Color slateSecondaryInk = Color(0xFF5D6A79);
  static const Color mutedNavInk = Color(0xFF8693A2);
  static const Color skyTop = Color(0xFFC5DAE7);
  static const Color skyUpperMid = Color(0xFFD8E6F0);
  static const Color skyMist = Color(0xFFEAF1F7);
  static const Color porcelainCanvas = Color(0xFFF6F9FC);
  static const Color pureWhite = Color(0xFFFFFFFF);
  static const Color porcelainField = Color(0xFFF3F7FB);
  static const Color hairlineBorder = Color(0xFFD9E4EE);

  // Iridescent pastel pearl highlights (matching the frosted hero cards)
  static const Color pearlRose = Color(0xFFF9D1DC);
  static const Color pearlLilac = Color(0xFFE3D9F8);
  static const Color pearlWarm = Color(0xFFFCE5D2);
  static const Color pearlSky = Color(0xFFD5E7F5);

  // Midnight Cloud tokens (Dark counterpart)
  static const Color darkSkyTop = Color(0xFF0D1622);
  static const Color darkSkyMid = Color(0xFF111D2B);
  static const Color darkCanvas = Color(0xFF132030);
  static const Color darkCard = Color(0xFF172536);
  static const Color darkField = Color(0xFF1D2E42);
  static const Color darkHairline = Color(0xFF293C52);

  static ThemeData light() {
    const scheme = ColorScheme(
      brightness: Brightness.light,
      primary: obsidianInk,
      onPrimary: pureWhite,
      primaryContainer: Color(0xFFE4EEF6),
      onPrimaryContainer: obsidianInk,
      secondary: Color(0xFF2E3B49),
      onSecondary: pureWhite,
      secondaryContainer: pureWhite,
      onSecondaryContainer: obsidianInk,
      tertiary: Color(0xFF179A52),
      onTertiary: pureWhite,
      tertiaryContainer: verifiedGreenContainer,
      onTertiaryContainer: Color(0xFF0D562C),
      error: Color(0xFFD9383E),
      onError: pureWhite,
      errorContainer: Color(0xFFFEE4E6),
      onErrorContainer: Color(0xFF7A1419),
      surface: pureWhite,
      onSurface: obsidianInk,
      onSurfaceVariant: slateSecondaryInk,
      surfaceContainerLowest: pureWhite,
      surfaceContainerLow: porcelainField,
      surfaceContainer: Color(0xFFEBF2F7),
      surfaceContainerHigh: Color(0xFFE1ECF4),
      surfaceContainerHighest: Color(0xFFD7E4EE),
      outline: Color(0xFF8B9AA9),
      outlineVariant: hairlineBorder,
      shadow: Color(0x140F172A),
      scrim: Color(0x660F172A),
      inverseSurface: obsidianInk,
      onInverseSurface: pureWhite,
      inversePrimary: Color(0xFFD6E6F2),
      surfaceTint: Colors.transparent,
    );

    return _buildThemeData(scheme, isDark: false);
  }

  static ThemeData dark() {
    const scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: Color(0xFFF4F8FC),
      onPrimary: Color(0xFF0D1218),
      primaryContainer: Color(0xFF223347),
      onPrimaryContainer: Color(0xFFEAF2FA),
      secondary: Color(0xFFA8BDD1),
      onSecondary: Color(0xFF0E1720),
      secondaryContainer: Color(0xFF1E2F42),
      onSecondaryContainer: Color(0xFFEFF5FB),
      tertiary: Color(0xFF34D378),
      onTertiary: Color(0xFF062914),
      tertiaryContainer: Color(0xFF123D25),
      onTertiaryContainer: Color(0xFFC8F7DA),
      error: Color(0xFFFF6B70),
      onError: Color(0xFF3B0609),
      errorContainer: Color(0xFF521419),
      onErrorContainer: Color(0xFFFFDAD9),
      surface: darkCard,
      onSurface: Color(0xFFF1F6FA),
      onSurfaceVariant: Color(0xFF9AAABA),
      surfaceContainerLowest: Color(0xFF101A26),
      surfaceContainerLow: darkField,
      surfaceContainer: Color(0xFF203247),
      surfaceContainerHigh: Color(0xFF253A52),
      surfaceContainerHighest: Color(0xFF2C445F),
      outline: Color(0xFF5E738A),
      outlineVariant: darkHairline,
      shadow: Color(0x44000000),
      scrim: Color(0x88000000),
      inverseSurface: Color(0xFFF1F6FA),
      onInverseSurface: Color(0xFF111822),
      inversePrimary: obsidianInk,
      surfaceTint: Colors.transparent,
    );

    return _buildThemeData(scheme, isDark: true);
  }

  static ThemeData _buildThemeData(ColorScheme scheme, {required bool isDark}) {
    final pillShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(999),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: isDark ? darkCanvas : skyMist,
      dividerColor: scheme.outlineVariant.withValues(alpha: 0.7),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        iconTheme: IconThemeData(color: scheme.onSurface),
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 19.5,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.35,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: isDark ? 0 : 0.6,
        shadowColor: isDark
            ? Colors.black45
            : const Color(0xFF101C2C).withValues(alpha: 0.08),
        color: scheme.surface,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(
            color: isDark
                ? scheme.outlineVariant.withValues(alpha: 0.75)
                : const Color(0xFFE3ECF3),
            width: 1.0,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          elevation: 0,
          shape: pillShape,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.15,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          elevation: 0,
          backgroundColor: isDark
              ? scheme.surfaceContainerLow.withValues(alpha: 0.75)
              : pureWhite.withValues(alpha: 0.84),
          foregroundColor: scheme.onSurface,
          side: BorderSide(
            color: isDark ? scheme.outlineVariant : const Color(0xFFD3E0EB),
            width: 1.0,
          ),
          shape: pillShape,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w600,
            letterSpacing: -0.15,
          ),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          elevation: 0,
          backgroundColor: scheme.surface,
          foregroundColor: scheme.onSurface,
          surfaceTintColor: Colors.transparent,
          shape: pillShape,
          side: BorderSide(color: scheme.outlineVariant),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.15,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.onSurface,
          shape: pillShape,
          textStyle: const TextStyle(
            fontWeight: FontWeight.w600,
            letterSpacing: -0.1,
          ),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: 2,
        shape: const StadiumBorder(),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark
            ? darkField.withValues(alpha: 0.85)
            : porcelainField,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        labelStyle: TextStyle(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w500,
        ),
        hintStyle: TextStyle(
          color: scheme.onSurfaceVariant.withValues(alpha: 0.78),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.primary, width: 1.7),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        elevation: 0,
        backgroundColor: isDark ? darkCard : pureWhite,
        surfaceTintColor: Colors.transparent,
        indicatorColor:
            isDark ? const Color(0xFF24364B) : const Color(0xFFEDF3F8),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: isDark
            ? darkCard.withValues(alpha: 0.78)
            : pureWhite.withValues(alpha: 0.76),
        indicatorColor: scheme.primary,
        useIndicator: true,
        minWidth: 76,
        minExtendedWidth: 296,
        selectedIconTheme: IconThemeData(color: scheme.onPrimary, size: 24),
        unselectedIconTheme: IconThemeData(
          color: isDark ? const Color(0xFFA8BACB) : const Color(0xFF4B5A6A),
          size: 24,
        ),
        selectedLabelTextStyle: TextStyle(
          color: scheme.onSurface,
          fontWeight: FontWeight.w700,
          fontSize: 16.5,
          height: 1.25,
          letterSpacing: -0.15,
        ),
        unselectedLabelTextStyle: TextStyle(
          color: isDark ? const Color(0xFFA8BACB) : const Color(0xFF4B5A6A),
          fontWeight: FontWeight.w600,
          fontSize: 16.5,
          height: 1.25,
          letterSpacing: -0.1,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor:
            isDark ? darkField : pureWhite.withValues(alpha: 0.88),
        selectedColor: isDark ? scheme.primaryContainer : obsidianInk,
        secondarySelectedColor: isDark ? scheme.primaryContainer : obsidianInk,
        disabledColor: scheme.surfaceContainerLow,
        side: BorderSide(
          color: isDark ? darkHairline : const Color(0xFFD6E2EC),
          width: 1.0,
        ),
        shape: pillShape,
        labelStyle: TextStyle(
          color: scheme.onSurface,
          fontWeight: FontWeight.w600,
          fontSize: 12.5,
        ),
        secondaryLabelStyle: TextStyle(
          color: isDark ? scheme.onPrimaryContainer : pureWhite,
          fontWeight: FontWeight.w700,
          fontSize: 12.5,
        ),
        checkmarkColor: isDark ? scheme.onPrimaryContainer : pureWhite,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shadowColor: Colors.black26,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: scheme.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      badgeTheme: BadgeThemeData(
        backgroundColor: isDark ? const Color(0xFF38BDF8) : obsidianInk,
        textColor: isDark ? const Color(0xFF09131E) : pureWhite,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? const Color(0xFF1F3147) : obsidianInk,
        contentTextStyle: const TextStyle(
          color: pureWhite,
          fontWeight: FontWeight.w600,
        ),
        actionTextColor: const Color(0xFF8CD4FF),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
    );
  }

  /// Frosted iridescent pearl-glass decoration matching the Zenvest hero balance & card surfaces.
  static BoxDecoration iridescentHeroDecoration(
    BuildContext context, {
    double borderRadius = 24,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (isDark) {
      return BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF1A2A3D),
            Color(0xFF172536),
            Color(0xFF232940),
            Color(0xFF2A2438),
          ],
          stops: [0.0, 0.52, 0.82, 1.0],
        ),
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: const Color(0xFF354B66),
          width: 1.1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.24),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      );
    }

    return BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xFFF3F8FC),
          Color(0xFFFFFFFF),
          Color(0xFFF4EEF9),
          Color(0xFFFCE6EC),
        ],
        stops: [0.0, 0.48, 0.78, 1.0],
      ),
      borderRadius: BorderRadius.circular(borderRadius),
      border: Border.all(
        color: pureWhite.withValues(alpha: 0.96),
        width: 1.25,
      ),
      boxShadow: [
        BoxShadow(
          color: const Color(0xFF142436).withValues(alpha: 0.065),
          blurRadius: 28,
          offset: const Offset(0, 12),
        ),
      ],
    );
  }
}

/// Full-bleed opaque Sky-Cloud atmospheric canvas matching the Zenvest pale blue cloud-mist backdrop.
class SkyMistBackground extends StatelessWidget {
  final Widget child;

  const SkyMistBackground({
    super.key,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [
                  AppTheme.darkSkyTop,
                  AppTheme.darkSkyMid,
                  AppTheme.darkCanvas,
                  Color(0xFF101B28),
                ]
              : const [
                  AppTheme.skyTop,
                  AppTheme.skyUpperMid,
                  AppTheme.skyMist,
                  AppTheme.porcelainCanvas,
                  Color(0xFFFAFCFE),
                ],
          stops: isDark
              ? const [0.0, 0.28, 0.65, 1.0]
              : const [0.0, 0.22, 0.46, 0.76, 1.0],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Soft sunlit cloud bloom in upper-right sky
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0.72, -0.62),
                  radius: 0.78,
                  colors: isDark
                      ? [
                          const Color(0xFF2B4663).withValues(alpha: 0.26),
                          Colors.transparent,
                        ]
                      : [
                          Colors.white.withValues(alpha: 0.62),
                          Colors.white.withValues(alpha: 0.18),
                          Colors.transparent,
                        ],
                  stops: isDark ? const [0.0, 1.0] : const [0.0, 0.48, 1.0],
                ),
              ),
            ),
          ),
          // Gentle secondary mist wisp on upper-left horizon
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.78, -0.45),
                  radius: 0.72,
                  colors: isDark
                      ? [
                          const Color(0xFF223952).withValues(alpha: 0.22),
                          Colors.transparent,
                        ]
                      : [
                          Colors.white.withValues(alpha: 0.48),
                          Colors.transparent,
                        ],
                ),
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}
