import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/diary_repository.dart';
import 'package:tdah_app/data/tag_repository.dart';
import 'package:tdah_app/features/diary/diary_page.dart';
import 'package:tdah_app/features/tags/tag_scope.dart';
import 'package:tdah_app/features/tags/tag_widgets.dart';
import 'package:tdah_app/features/tags/tags_page.dart';

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  AppDatabase openDb() => AppDatabase(
    DatabaseConnection(
      NativeDatabase.memory(),
      closeStreamsSynchronously: true,
    ),
  );

  Future<void> closeDb(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(db.close);
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('criar, renomear e não repetir tag', (tester) async {
    final db = openDb();
    final repo = TagRepository(db);
    await tester.pumpWidget(MaterialApp(home: TagsPage(repo: repo)));
    await settle(tester);
    expect(find.textContaining('Nenhuma tag ainda'), findsOneWidget);

    await tester.tap(find.text('Nova tag'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Trabalho');
    await tester.tap(find.text('Salvar'));
    await settle(tester);
    await tester.pumpAndSettle();
    expect(find.text('Trabalho'), findsOneWidget);
    expect(find.text('Sem uso'), findsOneWidget);

    await tester.tap(find.text('Nova tag'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'trabalho');
    await tester.tap(find.text('Salvar'));
    await settle(tester);
    expect(find.text('Já existe a tag "Trabalho".'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Trabalho'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Serviço');
    await tester.tap(find.text('Salvar'));
    await settle(tester);
    await tester.pumpAndSettle();
    expect(find.text('Serviço'), findsOneWidget);

    await closeDb(tester, db);
  });

  testWidgets('marcar tag numa entrada do diário', (tester) async {
    final db = openDb();
    final tags = TagRepository(db);
    final diary = DiaryRepository(db);
    await tester.runAsync(() async {
      await tags.create('Humor');
      await diary.add(body: 'dia bom');
    });
    await tester.pumpWidget(
      TagScope(
        repo: tags,
        child: MaterialApp(home: DiaryPage(repo: diary)),
      ),
    );
    await settle(tester);

    await tester.tap(find.text('dia bom'));
    await settle(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tags'));
    await tester.pumpAndSettle();
    await settle(tester);
    await tester.tap(find.widgetWithText(FilterChip, 'Humor'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pronto'));
    await tester.pumpAndSettle();
    await settle(tester);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await settle(tester);
    // A tag aparece no cartão da lista.
    expect(find.text('Humor'), findsOneWidget);

    await closeDb(tester, db);
  });

  testWidgets('folha de tags fica acima da barra de navegação do celular', (
    tester,
  ) async {
    // Barra de voltar/home/janelas do Android ocupando 48 px embaixo.
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    tester.view.padding = const FakeViewPadding(bottom: 48 * 3);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48 * 3);
    addTearDown(tester.view.reset);

    final db = openDb();
    final repo = TagRepository(db);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showTagPicker(context, repo, selected: {}),
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await settle(tester);
    await tester.pumpAndSettle();

    const screenHeight = 2340 / 3;
    const navBarTop = screenHeight - 48;
    expect(
      tester.getRect(find.widgetWithText(FilledButton, 'Pronto')).bottom,
      lessThanOrEqualTo(navBarTop),
    );
    expect(
      tester.getRect(find.byType(TextField)).bottom,
      lessThanOrEqualTo(navBarTop),
    );
    await closeDb(tester, db);
  });
}
