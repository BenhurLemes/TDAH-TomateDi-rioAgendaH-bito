import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tdah_app/ui/app_theme.dart';

void main() {
  test('tema é escuro, azul e sem branco puro no texto', () {
    final theme = buildAppTheme();
    final s = theme.colorScheme;
    expect(s.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, AppColors.background);
    for (final c in [s.onSurface, s.onSurfaceVariant, s.onPrimaryContainer]) {
      expect(c, isNot(const Color(0xFFFFFFFF)));
    }
    // Fundo puxado para o azul (mais azul que vermelho), mas bem escuro.
    final bg = AppColors.background;
    expect(bg.b, greaterThan(bg.r));
    expect(bg.computeLuminance(), lessThan(0.02));
    // Texto principal com contraste confortável (WCAG AA ou mais).
    double contrast(Color a, Color b) {
      final la = a.computeLuminance() + 0.05;
      final lb = b.computeLuminance() + 0.05;
      return la > lb ? la / lb : lb / la;
    }

    expect(contrast(s.onSurface, AppColors.surface), greaterThan(7));
    expect(contrast(s.onSurfaceVariant, AppColors.surface), greaterThan(4.5));
  });

  test('padrão sem cor escolhida é o azul de sempre', () {
    expect(
      AppPalette.tinted(hue: AppPalette.standardHue),
      same(AppPalette.standard),
    );
    expect(buildAppTheme().colorScheme.primary, AppColors.primary);
  });

  test('qualquer cor base mantém fundo escuro e contraste confortável', () {
    double contrast(Color a, Color b) {
      final la = a.computeLuminance() + 0.05;
      final lb = b.computeLuminance() + 0.05;
      return la > lb ? la / lb : lb / la;
    }

    for (var hue = 0; hue < 360; hue += 5) {
      for (final k in [0.0, 0.5, 1.0, AppPalette.maxIntensity]) {
        final p = AppPalette.tinted(hue: hue.toDouble(), intensity: k);
        final s = buildAppTheme(p).colorScheme;
        final why = 'tom $hue, intensidade $k';
        expect(s.brightness, Brightness.dark, reason: why);
        expect(p.background.computeLuminance(), lessThan(0.02), reason: why);
        expect(p.text, isNot(const Color(0xFFFFFFFF)), reason: why);
        expect(contrast(p.text, p.surface), greaterThan(7), reason: why);
        expect(contrast(p.textMuted, p.surface), greaterThan(4.5), reason: why);
        expect(contrast(p.onPrimary, p.primary), greaterThan(4.5), reason: why);
        expect(
          contrast(p.onPrimaryContainer, p.primaryContainer),
          greaterThan(4.5),
          reason: why,
        );
        expect(
          contrast(p.primary, p.background),
          greaterThan(4.5),
          reason: why,
        );
      }
    }
  });
}
