import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tdah_app/data/appearance_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/sync_repository.dart';
import 'package:tdah_app/features/appearance/appearance_controller.dart';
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
    expect(find.text('Cores prontas'.toUpperCase()), findsOneWidget);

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
}
