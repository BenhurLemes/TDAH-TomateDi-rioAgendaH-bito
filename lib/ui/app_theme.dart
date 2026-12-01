import 'package:material_ui/material_ui.dart';

/// Sistema visual do app num lugar só: cores, espaçamentos, cantos e o tema.
///
/// Regras (do guia visual): uma cor principal (azul suave), tons de
/// azul-acinzentado para fundo e texto, e poucas cores com significado
/// (sucesso, aviso, erro). Fundo azul quase preto e texto sem branco puro,
/// para não cansar a vista.
abstract final class AppColors {
  // Fundos, do mais escuro (fundo da tela) ao mais claro (campos, menus).
  static const background = Color(0xFF0D1320);
  static const surfaceLow = Color(0xFF111A28);
  static const surface = Color(0xFF151F30);
  static const surfaceHigh = Color(0xFF1B2638);
  static const surfaceHighest = Color(0xFF223044);

  // Linhas e bordas.
  static const outline = Color(0xFF3A4A63);
  static const outlineVariant = Color(0xFF243149);

  // Texto: nunca branco puro.
  static const text = Color(0xFFD3DBE7);
  static const textMuted = Color(0xFF8E9BB0);

  // Cor principal: azul suave.
  static const primary = Color(0xFF7FA6DA);
  static const onPrimary = Color(0xFF0A1628);
  static const primaryContainer = Color(0xFF1F3658);
  static const onPrimaryContainer = Color(0xFFCADCF5);

  static const secondary = Color(0xFF93A8C4);
  static const secondaryContainer = Color(0xFF26364D);
  static const onSecondaryContainer = Color(0xFFD2DDEC);

  // Pausas do pomodoro e tasks na agenda.
  static const tertiary = Color(0xFF7DBDB3);
  static const tertiaryContainer = Color(0xFF1C3B3A);
  static const onTertiaryContainer = Color(0xFFC3E6E0);

  // Cores com significado.
  static const success = Color(0xFF86C29E);
  static const warning = Color(0xFFDDBA70);
  static const error = Color(0xFFE5918A);
  static const errorContainer = Color(0xFF4A2426);
  static const onErrorContainer = Color(0xFFF6CFCB);
}

/// Escala fixa de espaçamento (4/8/12/16/24/32).
abstract final class Space {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
}

/// Cantos arredondados.
abstract final class Radii {
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;

  static final card = BorderRadius.circular(lg);
  static final field = BorderRadius.circular(md);
}

const _scheme = ColorScheme(
  brightness: Brightness.dark,
  primary: AppColors.primary,
  onPrimary: AppColors.onPrimary,
  primaryContainer: AppColors.primaryContainer,
  onPrimaryContainer: AppColors.onPrimaryContainer,
  secondary: AppColors.secondary,
  onSecondary: AppColors.onPrimary,
  secondaryContainer: AppColors.secondaryContainer,
  onSecondaryContainer: AppColors.onSecondaryContainer,
  tertiary: AppColors.tertiary,
  onTertiary: AppColors.onPrimary,
  tertiaryContainer: AppColors.tertiaryContainer,
  onTertiaryContainer: AppColors.onTertiaryContainer,
  error: AppColors.error,
  onError: Color(0xFF2B0E0E),
  errorContainer: AppColors.errorContainer,
  onErrorContainer: AppColors.onErrorContainer,
  surface: AppColors.background,
  onSurface: AppColors.text,
  onSurfaceVariant: AppColors.textMuted,
  surfaceDim: AppColors.background,
  surfaceBright: AppColors.surfaceHighest,
  surfaceContainerLowest: Color(0xFF0A0F1A),
  surfaceContainerLow: AppColors.surfaceLow,
  surfaceContainer: AppColors.surface,
  surfaceContainerHigh: AppColors.surfaceHigh,
  surfaceContainerHighest: AppColors.surfaceHighest,
  outline: AppColors.outline,
  outlineVariant: AppColors.outlineVariant,
  shadow: Colors.black,
  scrim: Colors.black,
  inverseSurface: AppColors.text,
  onInverseSurface: AppColors.background,
  inversePrimary: Color(0xFF34588A),
);

/// Tema escuro do app (o único: azul entre o azul e o preto).
ThemeData buildAppTheme() {
  final base = ThemeData(colorScheme: _scheme, useMaterial3: true);
  final text = base.textTheme.copyWith(
    displayMedium: base.textTheme.displayMedium?.copyWith(
      fontWeight: FontWeight.w300,
      letterSpacing: -0.5,
    ),
    headlineSmall: base.textTheme.headlineSmall?.copyWith(
      fontWeight: FontWeight.w600,
    ),
    titleLarge: base.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w600,
    ),
    titleMedium: base.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w600,
    ),
    titleSmall: base.textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w600,
    ),
    bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.4),
    bodyLarge: base.textTheme.bodyLarge?.copyWith(height: 1.4),
  );
  final fieldBorder = OutlineInputBorder(
    borderRadius: Radii.field,
    borderSide: BorderSide.none,
  );
  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(Radii.md),
  );
  const buttonPadding = EdgeInsets.symmetric(
    horizontal: Space.lg + 4,
    vertical: Space.md,
  );

  return base.copyWith(
    scaffoldBackgroundColor: AppColors.background,
    textTheme: text,
    appBarTheme: AppBarTheme(
      backgroundColor: AppColors.background,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      titleSpacing: Space.lg + 4,
      titleTextStyle: text.titleLarge?.copyWith(
        color: AppColors.text,
        fontSize: 22,
      ),
    ),
    cardTheme: CardThemeData(
      color: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: Radii.card,
        side: const BorderSide(color: AppColors.outlineVariant),
      ),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: AppColors.textMuted,
      contentPadding: EdgeInsets.symmetric(horizontal: Space.lg),
    ),
    dividerTheme: const DividerThemeData(
      color: AppColors.outlineVariant,
      thickness: 1,
      space: 1,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.surfaceLow,
      surfaceTintColor: Colors.transparent,
      indicatorColor: AppColors.primaryContainer,
      elevation: 0,
      height: 68,
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected)
              ? AppColors.onPrimaryContainer
              : AppColors.textMuted,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => text.labelMedium?.copyWith(
          color: s.contains(WidgetState.selected)
              ? AppColors.text
              : AppColors.textMuted,
          fontWeight: s.contains(WidgetState.selected)
              ? FontWeight.w600
              : FontWeight.w500,
        ),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: AppColors.surfaceLow,
      indicatorColor: AppColors.primaryContainer,
      selectedIconTheme: const IconThemeData(
        color: AppColors.onPrimaryContainer,
      ),
      unselectedIconTheme: const IconThemeData(color: AppColors.textMuted),
      selectedLabelTextStyle: text.labelMedium?.copyWith(
        color: AppColors.text,
        fontWeight: FontWeight.w600,
      ),
      unselectedLabelTextStyle: text.labelMedium?.copyWith(
        color: AppColors.textMuted,
      ),
    ),
    tabBarTheme: TabBarThemeData(
      dividerColor: AppColors.outlineVariant,
      indicatorColor: AppColors.primary,
      labelColor: AppColors.text,
      unselectedLabelColor: AppColors.textMuted,
      labelStyle: text.titleSmall,
      unselectedLabelStyle: text.titleSmall?.copyWith(
        fontWeight: FontWeight.w500,
      ),
      indicatorSize: TabBarIndicatorSize.label,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.surfaceHigh,
      hintStyle: const TextStyle(color: AppColors.textMuted),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: Space.lg,
        vertical: Space.md,
      ),
      border: fieldBorder,
      enabledBorder: fieldBorder,
      focusedBorder: fieldBorder.copyWith(
        borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
      ),
      errorBorder: fieldBorder.copyWith(
        borderSide: const BorderSide(color: AppColors.error),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: buttonShape,
        padding: buttonPadding,
        textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: buttonShape,
        padding: buttonPadding,
        side: const BorderSide(color: AppColors.outline),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: buttonShape),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: AppColors.primaryContainer,
      foregroundColor: AppColors.onPrimaryContainer,
      elevation: 2,
      focusElevation: 2,
      hoverElevation: 3,
      highlightElevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        backgroundColor: AppColors.surface,
        selectedBackgroundColor: AppColors.primaryContainer,
        selectedForegroundColor: AppColors.onPrimaryContainer,
        foregroundColor: AppColors.textMuted,
        side: const BorderSide(color: AppColors.outlineVariant),
        visualDensity: VisualDensity.compact,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.surface,
      selectedColor: AppColors.primaryContainer,
      side: const BorderSide(color: AppColors.outlineVariant),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.sm + 2),
      ),
      labelStyle: text.labelLarge?.copyWith(color: AppColors.text),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      side: const BorderSide(color: AppColors.outline, width: 1.5),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.surfaceLow,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: AppColors.outline,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.xl)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.surfaceHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.xl),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: AppColors.surfaceHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.md),
      ),
    ),
    datePickerTheme: const DatePickerThemeData(
      backgroundColor: AppColors.surfaceHigh,
      surfaceTintColor: Colors.transparent,
    ),
    timePickerTheme: const TimePickerThemeData(
      backgroundColor: AppColors.surfaceHigh,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.surfaceHighest,
      contentTextStyle: text.bodyMedium?.copyWith(color: AppColors.text),
      actionTextColor: AppColors.primary,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.md),
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.primary,
      linearTrackColor: AppColors.surfaceHighest,
    ),
    badgeTheme: const BadgeThemeData(
      backgroundColor: AppColors.primary,
      textColor: AppColors.onPrimary,
    ),
    expansionTileTheme: const ExpansionTileThemeData(
      shape: Border(),
      collapsedShape: Border(),
      iconColor: AppColors.textMuted,
      collapsedIconColor: AppColors.textMuted,
    ),
  );
}
