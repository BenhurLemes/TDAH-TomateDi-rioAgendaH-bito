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

  /// Texto e ícones sobre cor cheia (botões, etiquetas, dia escolhido).
  /// Claro, sem ser branco puro: o app não usa letra escura em lugar nenhum.
  /// Por isso a cor cheia por baixo é escurecida ([darkFill]).
  static const onPrimary = Color(0xFFE6ECF4);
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

/// As cores que mudam com a cor base escolhida nos Ajustes.
///
/// [standard] é o azul de sempre ([AppColors]). [AppPalette.tinted] gira o
/// matiz de todas as cores juntas e ajusta a intensidade, mas mantém a
/// luminosidade de cada uma: o fundo continua quase preto, o texto continua
/// claro sem ser branco puro e o contraste fica confortável em qualquer cor.
/// Erro, sucesso e aviso não mudam (têm significado).
class AppPalette {
  const AppPalette({
    required this.background,
    required this.surfaceLowest,
    required this.surfaceLow,
    required this.surface,
    required this.surfaceHigh,
    required this.surfaceHighest,
    required this.outline,
    required this.outlineVariant,
    required this.text,
    required this.textMuted,
    required this.primary,
    required this.onPrimary,
    required this.primaryContainer,
    required this.onPrimaryContainer,
    required this.inversePrimary,
    required this.secondary,
    required this.secondaryContainer,
    required this.onSecondaryContainer,
    required this.tertiary,
    required this.tertiaryContainer,
    required this.onTertiaryContainer,
  });

  /// O tema de sempre: azul quase preto com destaque azul suave.
  static const standard = AppPalette(
    background: AppColors.background,
    surfaceLowest: Color(0xFF0A0F1A),
    surfaceLow: AppColors.surfaceLow,
    surface: AppColors.surface,
    surfaceHigh: AppColors.surfaceHigh,
    surfaceHighest: AppColors.surfaceHighest,
    outline: AppColors.outline,
    outlineVariant: AppColors.outlineVariant,
    text: AppColors.text,
    textMuted: AppColors.textMuted,
    primary: AppColors.primary,
    onPrimary: AppColors.onPrimary,
    primaryContainer: AppColors.primaryContainer,
    onPrimaryContainer: AppColors.onPrimaryContainer,
    inversePrimary: Color(0xFF34588A),
    secondary: AppColors.secondary,
    secondaryContainer: AppColors.secondaryContainer,
    onSecondaryContainer: AppColors.onSecondaryContainer,
    tertiary: AppColors.tertiary,
    tertiaryContainer: AppColors.tertiaryContainer,
    onTertiaryContainer: AppColors.onTertiaryContainer,
  );

  /// Matiz (0 a 360) do azul padrão: a referência para girar as cores.
  static final standardHue = HSLColor.fromColor(AppColors.primary).hue;

  /// Intensidade mínima e máxima aceitas (1 = a do azul padrão; 0 = cinza).
  static const minIntensity = 0.0;
  static const maxIntensity = 1.4;

  /// Quanto a luminosidade (HSL) do destaque muda com a profundidade
  /// máxima (-1 ou 1). O fundo e o texto não mudam.
  static const depthLift = 0.08;

  /// Mesmo tema escuro com outra cor base: [hue] é o matiz (0 a 360),
  /// [intensity] o quanto de cor (0 = cinza, 1 = como o azul padrão) e
  /// [depth] a profundidade do destaque (-1 = mais fundo, como
  /// azul-marinho; 1 = mais claro, como azul-céu). A profundidade só mexe
  /// na cor de destaque, então dá para ter vários tons do mesmo azul.
  factory AppPalette.tinted({
    required double hue,
    double intensity = 1,
    double depth = 0,
  }) {
    final shift = hue - standardHue;
    final k = intensity.clamp(minIntensity, maxIntensity);
    final dl0 = depth.clamp(-1.0, 1.0) * depthLift;
    if (shift.abs() < 0.01 && (k - 1).abs() < 0.001 && dl0 == 0) {
      return standard;
    }
    Color t(Color c, [double lift = 0]) {
      final hsl = HSLColor.fromColor(c);
      return hsl
          .withHue((hsl.hue + shift) % 360)
          .withSaturation((hsl.saturation * k).clamp(0.0, 1.0))
          .withLightness((hsl.lightness + lift).clamp(0.0, 1.0))
          .toColor();
    }

    const s = standard;
    AppPalette build(double dl) => AppPalette(
      background: t(s.background),
      surfaceLowest: t(s.surfaceLowest),
      surfaceLow: t(s.surfaceLow),
      surface: t(s.surface),
      surfaceHigh: t(s.surfaceHigh),
      surfaceHighest: t(s.surfaceHighest),
      outline: t(s.outline),
      outlineVariant: t(s.outlineVariant),
      text: t(s.text),
      textMuted: t(s.textMuted),
      primary: t(s.primary, dl),
      onPrimary: t(s.onPrimary),
      primaryContainer: t(s.primaryContainer, dl * 0.4),
      onPrimaryContainer: t(s.onPrimaryContainer),
      inversePrimary: t(s.inversePrimary, dl),
      secondary: t(s.secondary),
      secondaryContainer: t(s.secondaryContainer),
      onSecondaryContainer: t(s.onSecondaryContainer),
      tertiary: t(s.tertiary),
      tertiaryContainer: t(s.tertiaryContainer),
      onTertiaryContainer: t(s.onTertiaryContainer),
    );

    // Destaque mais fundo ou mais claro só até onde o contraste deixa:
    // se apertar (ex.: azul muito intenso e bem fundo), mexe menos.
    var lift = dl0;
    var p = build(lift);
    while (!p._comfortable && lift.abs() > 0.005) {
      lift -= lift.sign * 0.01;
      if (lift.abs() < 0.01) lift = 0;
      p = build(lift);
    }
    return p;
  }

  /// Quanto os fundos clareiam (luminosidade HSL) com a claridade máxima.
  static const daylightBackgroundLift = 0.15;

  /// Quanto o texto e as cores claras clareiam com a claridade máxima.
  static const daylightTextLift = 0.16;

  /// Limite do texto ao clarear: nunca chega ao branco puro.
  static const daylightTextMax = 0.93;

  /// A mesma paleta mais clara, para o dia. [level] vai de 0 (noite: a
  /// paleta como está) a 1 (meio do dia).
  ///
  /// Nada de letra escura: os fundos sobem de quase preto para um azul
  /// médio (ainda escuro o bastante para o texto claro) e o texto e as
  /// cores de destaque clareiam junto, sem chegar ao branco. Assim o
  /// contraste continua confortável a qualquer hora. Se uma cor base mais
  /// luminosa (ex.: âmbar) apertaria o contraste, clareia menos.
  AppPalette withDaylight(double level) {
    var d = level.clamp(0.0, 1.0);
    if (d < 0.001) return this;
    var p = _lift(d);
    // Cores com matiz mais luminoso ficam mais claras com a mesma
    // luminosidade HSL: reduz até o contraste voltar a ficar confortável.
    while (!p._comfortable && d > 0.05) {
      d -= 0.05;
      p = _lift(d);
    }
    return p._comfortable ? p : this;
  }

  AppPalette _lift(double d) {
    Color dark(Color c) {
      final hsl = HSLColor.fromColor(c);
      return hsl
          .withLightness(
            (hsl.lightness + daylightBackgroundLift * d).clamp(0.0, 1.0),
          )
          .toColor();
    }

    Color light(Color c) {
      final hsl = HSLColor.fromColor(c);
      final l = hsl.lightness;
      if (l >= daylightTextMax) return c;
      // Quanto mais escura a cor clara, mais ela sobe (o texto principal
      // sobe pouco, o texto secundário e o destaque sobem mais).
      final up = daylightTextLift * d * ((0.95 - l) / 0.35).clamp(0.0, 1.0);
      return hsl.withLightness((l + up).clamp(0.0, daylightTextMax)).toColor();
    }

    Color any(Color c) =>
        HSLColor.fromColor(c).lightness < 0.5 ? dark(c) : light(c);

    return AppPalette(
      background: any(background),
      surfaceLowest: any(surfaceLowest),
      surfaceLow: any(surfaceLow),
      surface: any(surface),
      surfaceHigh: any(surfaceHigh),
      surfaceHighest: any(surfaceHighest),
      outline: any(outline),
      outlineVariant: any(outlineVariant),
      text: any(text),
      textMuted: any(textMuted),
      primary: any(primary),
      onPrimary: any(onPrimary),
      primaryContainer: any(primaryContainer),
      onPrimaryContainer: any(onPrimaryContainer),
      inversePrimary: any(inversePrimary),
      secondary: any(secondary),
      secondaryContainer: any(secondaryContainer),
      onSecondaryContainer: any(onSecondaryContainer),
      tertiary: any(tertiary),
      tertiaryContainer: any(tertiaryContainer),
      onTertiaryContainer: any(onTertiaryContainer),
    );
  }

  /// As regras de contraste do app (as mesmas dos testes).
  bool get _comfortable =>
      contrastRatio(text, surface) >= 7 &&
      contrastRatio(textMuted, surface) >= 4.5 &&
      contrastRatio(primary, background) >= 4.5 &&
      contrastRatio(onPrimary, darkFill(primary)) >= 4.5 &&
      contrastRatio(onPrimaryContainer, primaryContainer) >= 4.5 &&
      contrastRatio(onSecondaryContainer, secondaryContainer) >= 4.5 &&
      contrastRatio(onTertiaryContainer, tertiaryContainer) >= 4.5 &&
      contrastRatio(AppColors.error, background) >= 4.5;

  final Color background;
  final Color surfaceLowest;
  final Color surfaceLow;
  final Color surface;
  final Color surfaceHigh;
  final Color surfaceHighest;
  final Color outline;
  final Color outlineVariant;
  final Color text;
  final Color textMuted;
  final Color primary;
  final Color onPrimary;
  final Color primaryContainer;
  final Color onPrimaryContainer;
  final Color inversePrimary;
  final Color secondary;
  final Color secondaryContainer;
  final Color onSecondaryContainer;
  final Color tertiary;
  final Color tertiaryContainer;
  final Color onTertiaryContainer;
}

/// Contraste entre duas cores (WCAG): 1 = nenhum, 21 = preto e branco.
/// 4,5 é o mínimo confortável para texto; 7 é o do texto principal do app.
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance() + 0.05;
  final lb = b.computeLuminance() + 0.05;
  return la > lb ? la / lb : lb / la;
}

/// Claridade do tema numa hora do dia (horário local do aparelho, então
/// segue o fuso sozinho): 0 de noite, 1 no meio do dia.
///
/// Clareia aos poucos de manhã ([daylightMorning]) e escurece aos poucos no
/// fim da tarde ([daylightEvening]), com curva suave para não "pular".
double daylightAt(DateTime t) {
  final h = t.hour + t.minute / 60 + t.second / 3600;
  double ease(double x) {
    final v = x.clamp(0.0, 1.0);
    return v * v * (3 - 2 * v);
  }

  final (ms, me) = daylightMorning;
  final (es, ee) = daylightEvening;
  if (h < ms || h >= ee) return 0;
  if (h < me) return ease((h - ms) / (me - ms));
  if (h < es) return 1;
  return 1 - ease((h - es) / (ee - es));
}

/// Manhã: começa a clarear às 6h e chega ao máximo às 9h.
const daylightMorning = (6.0, 9.0);

/// Fim da tarde: começa a escurecer às 17h e chega ao escuro às 20h.
const daylightEvening = (17.0, 20.0);

/// Escurece uma cor para servir de fundo cheio com texto claro por cima
/// (`onPrimary`). Mantém o matiz, então a cor continua reconhecível.
Color darkFill(Color c, [double amount = 0.55]) =>
    Color.lerp(c, Colors.black, amount)!;

/// Fundo de uma etiqueta/cor escolhida pelo usuário, com texto claro por cima:
/// escurece só um pouco para a cor continuar viva.
Color colorFill(Color c) => darkFill(c, 0.35);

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

ColorScheme _scheme(AppPalette p) => ColorScheme(
  brightness: Brightness.dark,
  primary: p.primary,
  onPrimary: p.onPrimary,
  primaryContainer: p.primaryContainer,
  onPrimaryContainer: p.onPrimaryContainer,
  secondary: p.secondary,
  onSecondary: p.onPrimary,
  secondaryContainer: p.secondaryContainer,
  onSecondaryContainer: p.onSecondaryContainer,
  tertiary: p.tertiary,
  onTertiary: p.onPrimary,
  tertiaryContainer: p.tertiaryContainer,
  onTertiaryContainer: p.onTertiaryContainer,
  error: AppColors.error,
  onError: p.onPrimary,
  errorContainer: AppColors.errorContainer,
  onErrorContainer: AppColors.onErrorContainer,
  surface: p.background,
  onSurface: p.text,
  onSurfaceVariant: p.textMuted,
  surfaceDim: p.background,
  surfaceBright: p.surfaceHighest,
  surfaceContainerLowest: p.surfaceLowest,
  surfaceContainerLow: p.surfaceLow,
  surfaceContainer: p.surface,
  surfaceContainerHigh: p.surfaceHigh,
  surfaceContainerHighest: p.surfaceHighest,
  outline: p.outline,
  outlineVariant: p.outlineVariant,
  shadow: Colors.black,
  scrim: Colors.black,
  inverseSurface: p.text,
  onInverseSurface: p.background,
  inversePrimary: p.inversePrimary,
);

/// Tema escuro do app. Sem [palette], é o padrão: azul entre o azul e o
/// preto. Com uma paleta tingida ([AppPalette.tinted]), o mesmo tema escuro
/// muda de cor sem perder o contraste.
ThemeData buildAppTheme([AppPalette p = AppPalette.standard]) {
  // Cor principal escurecida: fundo de tudo que é "cheio" com texto claro.
  final fill = darkFill(p.primary);
  final base = ThemeData(colorScheme: _scheme(p), useMaterial3: true);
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
    scaffoldBackgroundColor: p.background,
    textTheme: text,
    appBarTheme: AppBarTheme(
      backgroundColor: p.background,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      titleSpacing: Space.lg + 4,
      titleTextStyle: text.titleLarge?.copyWith(color: p.text, fontSize: 22),
    ),
    cardTheme: CardThemeData(
      color: p.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: Radii.card,
        side: BorderSide(color: p.outlineVariant),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: p.textMuted,
      contentPadding: EdgeInsets.symmetric(horizontal: Space.lg),
    ),
    dividerTheme: DividerThemeData(
      color: p.outlineVariant,
      thickness: 1,
      space: 1,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.surfaceLow,
      surfaceTintColor: Colors.transparent,
      indicatorColor: p.primaryContainer,
      elevation: 0,
      height: 68,
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected)
              ? p.onPrimaryContainer
              : p.textMuted,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => text.labelMedium?.copyWith(
          color: s.contains(WidgetState.selected) ? p.text : p.textMuted,
          fontWeight: s.contains(WidgetState.selected)
              ? FontWeight.w600
              : FontWeight.w500,
        ),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: p.surfaceLow,
      indicatorColor: p.primaryContainer,
      selectedIconTheme: IconThemeData(color: p.onPrimaryContainer),
      unselectedIconTheme: IconThemeData(color: p.textMuted),
      selectedLabelTextStyle: text.labelMedium?.copyWith(
        color: p.text,
        fontWeight: FontWeight.w600,
      ),
      unselectedLabelTextStyle: text.labelMedium?.copyWith(color: p.textMuted),
    ),
    tabBarTheme: TabBarThemeData(
      dividerColor: p.outlineVariant,
      indicatorColor: p.primary,
      labelColor: p.text,
      unselectedLabelColor: p.textMuted,
      labelStyle: text.titleSmall,
      unselectedLabelStyle: text.titleSmall?.copyWith(
        fontWeight: FontWeight.w500,
      ),
      indicatorSize: TabBarIndicatorSize.label,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surfaceHigh,
      hintStyle: TextStyle(color: p.textMuted),
      contentPadding: EdgeInsets.symmetric(
        horizontal: Space.lg,
        vertical: Space.md,
      ),
      border: fieldBorder,
      enabledBorder: fieldBorder,
      focusedBorder: fieldBorder.copyWith(
        borderSide: BorderSide(color: p.primary, width: 1.5),
      ),
      errorBorder: fieldBorder.copyWith(
        borderSide: BorderSide(color: AppColors.error),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: buttonShape,
        padding: buttonPadding,
        textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        backgroundColor: fill,
        foregroundColor: p.onPrimary,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: buttonShape,
        padding: buttonPadding,
        side: BorderSide(color: p.outline),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: buttonShape),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: p.primaryContainer,
      foregroundColor: p.onPrimaryContainer,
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
        backgroundColor: p.surface,
        selectedBackgroundColor: p.primaryContainer,
        selectedForegroundColor: p.onPrimaryContainer,
        foregroundColor: p.textMuted,
        side: BorderSide(color: p.outlineVariant),
        visualDensity: VisualDensity.compact,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: p.surface,
      selectedColor: p.primaryContainer,
      side: BorderSide(color: p.outlineVariant),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.sm + 2),
      ),
      labelStyle: text.labelLarge?.copyWith(color: p.text),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      side: BorderSide(color: p.outline, width: 1.5),
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? fill : Colors.transparent,
      ),
      checkColor: WidgetStatePropertyAll(p.onPrimary),
    ),
    switchTheme: SwitchThemeData(
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? fill : null,
      ),
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? p.onPrimary : null,
      ),
    ),
    sliderTheme: SliderThemeData(
      valueIndicatorColor: fill,
      valueIndicatorTextStyle: text.labelMedium?.copyWith(color: p.onPrimary),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.surfaceLow,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: p.outline,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.xl)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surfaceHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.xl),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.surfaceHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.md),
      ),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: p.surfaceHigh,
      surfaceTintColor: Colors.transparent,
      dayBackgroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? fill : null,
      ),
      yearBackgroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? fill : null,
      ),
      confirmButtonStyle: TextButton.styleFrom(foregroundColor: p.primary),
    ),
    timePickerTheme: TimePickerThemeData(
      backgroundColor: p.surfaceHigh,
      dialHandColor: fill,
      dialTextColor: WidgetStateColor.resolveWith(
        (s) => s.contains(WidgetState.selected) ? p.onPrimary : p.text,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.surfaceHighest,
      contentTextStyle: text.bodyMedium?.copyWith(color: p.text),
      actionTextColor: p.primary,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.md),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: p.primary,
      linearTrackColor: p.surfaceHighest,
    ),
    badgeTheme: BadgeThemeData(backgroundColor: fill, textColor: p.onPrimary),
    expansionTileTheme: ExpansionTileThemeData(
      shape: Border(),
      collapsedShape: Border(),
      iconColor: p.textMuted,
      collapsedIconColor: p.textMuted,
    ),
  );
}

/// Cores com significado que não mudam com a cor do app (feito, atenção).
/// As telas pegam pelo `ColorScheme`, como as outras.
extension StatusColors on ColorScheme {
  Color get success => AppColors.success;
  Color get warning => AppColors.warning;

  /// Cor principal escurecida, para fundos cheios com texto claro
  /// ([onPrimary]) por cima, como o dia escolhido na agenda.
  Color get primaryFill => darkFill(primary);

  /// Vermelho escurecido, para botões cheios de apagar (texto [onError]).
  Color get errorFill => darkFill(error);
}
