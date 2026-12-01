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
}
