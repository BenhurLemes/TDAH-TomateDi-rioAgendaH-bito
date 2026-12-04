import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tdah_app/data/appearance_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/sync_repository.dart';
import 'package:tdah_app/features/appearance/appearance_controller.dart';
import 'package:tdah_app/features/appearance/color_page.dart';
import 'package:tdah_app/features/sync/sync_controller.dart';
import 'package:tdah_app/features/sync/sync_page.dart';
import 'package:tdah_app/ui/app_theme.dart';

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));

  AppDatabase openDb() => AppDatabase(
    DatabaseConnection(
      NativeDatabase.memory(),
      closeStreamsSynchronously: true,
    ),
  );

  test('cor base fica salva no aparelho e volta ao padrão', () async {
    final db = openDb();
    final repo = AppearanceRepository(db);
    expect(await repo.load(), isNull);

    final c = AppearanceController(repo);
    await c.load();
    expect(c.theme.colorScheme.primary, AppColors.primary);

    await c.choose(const AppTint(hue: 145, intensity: 0.8));
    expect(c.theme.colorScheme.primary, isNot(AppColors.primary));
    final again = AppearanceController(repo);
    await again.load();
    expect(again.tint, const AppTint(hue: 145, intensity: 0.8));
    expect(again.palette.primary, c.palette.primary);

    await c.choose(null);
    expect(await repo.load(), isNull);
    expect(c.palette, same(AppPalette.standard));
    await db.close();
  });

  testWidgets('Ajustes > Cor do app troca a cor na hora', (tester) async {
    final db = openDb();
    final appearance = AppearanceController(AppearanceRepository(db));
    final sync = SyncController(SyncRepository(db, deviceName: 'Desktop'));
    await tester.pumpWidget(
      AppearanceScope(
        controller: appearance,
        child: ListenableBuilder(
          listenable: appearance,
          builder: (context, _) => MaterialApp(
            theme: appearance.theme,
            home: SyncPage(controller: sync),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Cor do app'));
    await tester.pumpAndSettle();
    expect(find.text('Tons de azul'.toUpperCase()), findsOneWidget);
    expect(find.text('Outras cores'.toUpperCase()), findsOneWidget);

    await tester.tap(find.text('Cobalto'));
    await tester.pump();
    expect(
      appearance.tint,
      const AppTint(hue: 229, intensity: 1.4, depth: 0.3),
    );

    await tester.ensureVisible(find.text('Verde'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Verde'));
    await tester.pump();
    expect(appearance.tint?.hue, 145);
    final verde = appearance.palette.primary;
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.text('Verde'))).colorScheme.primary,
      verde,
    );

    // Controle livre: arrastar o tom muda a cor.
    await tester.ensureVisible(find.byKey(const Key('cor-tom')));
    await tester.drag(find.byKey(const Key('cor-tom')), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(appearance.tint?.hue, isNot(145));

    await tester.ensureVisible(find.text('Voltar ao azul padrão'));
    await tester.tap(find.text('Voltar ao azul padrão'));
    await tester.pumpAndSettle();
    expect(appearance.tint, isNull);
    expect(await tester.runAsync(AppearanceRepository(db).load), isNull);

    sync.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(db.close);
  });

  test('tons de azul são azuis, diferentes entre si e legíveis', () {
    final seen = <Color>{};
    for (final (name, tint) in bluePresets) {
      final p = tint == null
          ? AppPalette.standard
          : AppPalette.tinted(
              hue: tint.hue,
              intensity: tint.intensity,
              depth: tint.depth,
            );
      final hue = HSLColor.fromColor(p.primary).hue;
      expect(hue, inInclusiveRange(185, 245), reason: name);
      expect(seen.add(p.primary), isTrue, reason: name);
      expect(contrastRatio(p.text, p.surface), greaterThan(7), reason: name);
      expect(
        contrastRatio(p.primary, p.background),
        greaterThan(4.5),
        reason: name,
      );
      expect(
        contrastRatio(p.onPrimary, darkFill(p.primary)),
        greaterThan(4.5),
        reason: name,
      );
      expect(
        contrastRatio(p.onPrimaryContainer, p.primaryContainer),
        greaterThan(4.5),
        reason: name,
      );
    }
  });

  test('claridade pelo horário segue o relógio e fica salva', () async {
    final db = openDb();
    final repo = AppearanceRepository(db);
    var now = DateTime(2026, 12, 3, 13);
    final c = AppearanceController(repo, clock: () => now);
    await c.load();
    // Desligada por padrão: tema de sempre, mesmo ao meio-dia.
    expect(c.daylight.enabled, isFalse);
    expect(c.palette, same(AppPalette.standard));

    await c.setDaylight(const DaylightSetting(enabled: true));
    expect(c.daylightLevel, 1);
    expect(
      c.theme.scaffoldBackgroundColor.computeLuminance(),
      greaterThan(AppColors.background.computeLuminance()),
    );

    // À noite volta ao escuro de sempre, sem mexer em nada.
    now = DateTime(2026, 12, 3, 22);
    c.refresh();
    expect(c.daylightLevel, 0);
    expect(c.palette, same(AppPalette.standard));

    // No meio da manhã, meio caminho; "quanto clareia" diminui tudo.
    now = DateTime(2026, 12, 3, 7, 30);
    c.refresh();
    expect(c.daylightLevel, closeTo(0.5, 0.03));
    await c.setDaylight(const DaylightSetting(enabled: true, strength: 0.5));
    expect(c.daylightLevel, closeTo(0.25, 0.03));

    // Junto com uma cor base.
    await c.choose(const AppTint(hue: 145, intensity: 0.8));
    expect(c.basePalette.primary, isNot(AppColors.primary));
    expect(c.palette.background, isNot(c.basePalette.background));

    final again = AppearanceController(repo, clock: () => now);
    await again.load();
    expect(again.daylight, const DaylightSetting(enabled: true, strength: 0.5));
    expect(again.palette.background, c.palette.background);
    again.dispose();

    await c.setDaylight(c.daylight.copyWith(enabled: false));
    expect(c.palette, same(c.basePalette));
    c.dispose();
    await db.close();
  });

  testWidgets('Ajustes > Cor do app liga a claridade pelo horário', (
    tester,
  ) async {
    final db = openDb();
    final appearance = AppearanceController(
      AppearanceRepository(db),
      clock: () => DateTime(2026, 12, 3, 12),
    );
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: appearance,
        builder: (context, _) => MaterialApp(
          theme: appearance.theme,
          home: ColorPage(controller: appearance),
        ),
      ),
    );
    final toggle = find.byKey(const Key('claridade-ligada'));
    await tester.scrollUntilVisible(toggle, 300);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(appearance.daylight.enabled, isTrue);
    expect(find.text('Agora: 100% da claridade máxima.'), findsOneWidget);
    expect(
      await tester.runAsync(AppearanceRepository(db).loadDaylight),
      const DaylightSetting(enabled: true),
    );

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(appearance.daylight.enabled, isFalse);
    expect(find.byKey(const Key('claridade-forca')), findsNothing);

    await tester.pumpWidget(const SizedBox());
    appearance.dispose();
    await tester.runAsync(db.close);
  });
}
