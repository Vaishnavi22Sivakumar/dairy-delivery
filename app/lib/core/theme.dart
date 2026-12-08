import 'package:material_ui/material_ui.dart';

/// Worli Dairy design tokens: cream paper, navy ink, milk blue, sunrise orange.
class Brand {
  static const cream = Color(0xFFFBF5E9);
  static const cream2 = Color(0xFFF4EBD8);
  static const paper = Color(0xFFFFFDF8);
  static const ink = Color(0xFF1C2554);
  static const ink2 = Color(0xFF4A5275);
  static const muted = Color(0xFF8C90A6);
  static const line = Color(0xFFECE3D0);
  static const blue = Color(0xFF2F6FE4);
  static const sky = Color(0xFFE3ECFF);
  static const pink = Color(0xFFF7C9CA);
  static const orange = Color(0xFFEF8A2B);
  static const green = Color(0xFF23935F);
  static const greenBg = Color(0xFFE3F4EA);
  static const red = Color(0xFFD44A4A);
  static const redBg = Color(0xFFFBE7E5);
  static const amber = Color(0xFFB7791F);
  static const amberBg = Color(0xFFFDF1DC);

  static const serif = 'Fraunces';
  static const sans = 'Jakarta';

  static const ease = Curves.easeOutCubic;
  static const fast = Duration(milliseconds: 220);
  static const medium = Duration(milliseconds: 420);

  static TextStyle display(double size, {Color color = ink}) =>
      TextStyle(fontFamily: serif, fontWeight: FontWeight.w700, fontSize: size, height: 1.08, color: color, letterSpacing: -0.3);

  static ThemeData theme() {
    final scheme = ColorScheme.fromSeed(seedColor: ink, brightness: Brightness.light).copyWith(
      primary: ink,
      onPrimary: Colors.white,
      primaryContainer: sky,
      onPrimaryContainer: ink,
      secondary: blue,
      onSecondary: Colors.white,
      secondaryContainer: sky,
      onSecondaryContainer: ink,
      tertiary: orange,
      surface: cream,
      onSurface: ink,
      onSurfaceVariant: ink2,
      surfaceContainerLowest: paper,
      surfaceContainerLow: paper,
      surfaceContainer: paper,
      surfaceContainerHigh: cream2,
      surfaceContainerHighest: cream2,
      outline: line,
      outlineVariant: line,
      error: red,
    );
    final base = ThemeData(useMaterial3: true, colorScheme: scheme, fontFamily: sans, scaffoldBackgroundColor: cream);
    final t = base.textTheme;
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
    return base.copyWith(
      textTheme: t.copyWith(
        displayLarge: t.displayLarge?.copyWith(fontFamily: serif, fontWeight: FontWeight.w700, color: ink),
        displayMedium: t.displayMedium?.copyWith(fontFamily: serif, fontWeight: FontWeight.w700, color: ink),
        displaySmall: t.displaySmall?.copyWith(fontFamily: serif, fontWeight: FontWeight.w700, color: ink),
        headlineLarge: t.headlineLarge?.copyWith(fontFamily: serif, fontWeight: FontWeight.w700, color: ink),
        headlineMedium: t.headlineMedium?.copyWith(fontFamily: serif, fontWeight: FontWeight.w700, color: ink),
        headlineSmall: t.headlineSmall?.copyWith(fontFamily: serif, fontWeight: FontWeight.w700, color: ink),
        titleLarge: t.titleLarge?.copyWith(fontFamily: serif, fontWeight: FontWeight.w700, color: ink),
        titleMedium: t.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: ink),
        titleSmall: t.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: ink),
        bodyLarge: t.bodyLarge?.copyWith(color: ink, fontWeight: FontWeight.w500),
        bodyMedium: t.bodyMedium?.copyWith(color: ink, fontWeight: FontWeight.w500),
        bodySmall: t.bodySmall?.copyWith(color: muted, fontWeight: FontWeight.w500),
        labelLarge: t.labelLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: cream,
        surfaceTintColor: Colors.transparent,
        foregroundColor: ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(fontFamily: serif, fontWeight: FontWeight.w700, fontSize: 22, color: ink),
      ),
      cardTheme: CardThemeData(
        color: paper,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: const BorderSide(color: line)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: ink,
          foregroundColor: Colors.white,
          minimumSize: const Size(64, 50),
          shape: shape,
          textStyle: const TextStyle(fontFamily: sans, fontWeight: FontWeight.w700, fontSize: 15),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: ink,
          minimumSize: const Size(64, 48),
          shape: shape,
          side: const BorderSide(color: line, width: 1.5),
          textStyle: const TextStyle(fontFamily: sans, fontWeight: FontWeight.w700),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: blue, textStyle: const TextStyle(fontFamily: sans, fontWeight: FontWeight.w700)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: paper,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        labelStyle: const TextStyle(color: muted, fontWeight: FontWeight.w600),
        floatingLabelStyle: const TextStyle(color: blue, fontWeight: FontWeight.w700),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: line, width: 1.5)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: line, width: 1.5)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: blue, width: 1.8)),
        errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: red, width: 1.5)),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: paper,
        selectedColor: sky,
        side: const BorderSide(color: line, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        labelStyle: const TextStyle(fontFamily: sans, fontWeight: FontWeight.w600, color: ink, fontSize: 13),
        checkmarkColor: blue,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: ink,
        contentTextStyle: const TextStyle(fontFamily: sans, fontWeight: FontWeight.w600, color: Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        behavior: SnackBarBehavior.floating,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: paper,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        titleTextStyle: const TextStyle(fontFamily: serif, fontWeight: FontWeight.w700, fontSize: 22, color: ink),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: cream,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      ),
      dividerTheme: const DividerThemeData(color: line, thickness: 1),
      listTileTheme: const ListTileThemeData(iconColor: ink2),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: ink, linearTrackColor: line),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: ink,
          selectedForegroundColor: Colors.white,
          side: const BorderSide(color: line, width: 1.5),
        ),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.macOS: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
      }),
    );
  }
}
