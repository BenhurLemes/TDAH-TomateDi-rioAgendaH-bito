import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/diary_repository.dart';
import 'package:tdah_app/features/diary/diary_page.dart';

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));

  /// Deixa o banco e os streams do drift trabalharem e redesenha a tela.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('escrever, voltar, ver na lista e apagar com desfazer', (
    tester,
  ) async {
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    final repo = DiaryRepository(db);
    await tester.pumpWidget(MaterialApp(home: DiaryPage(repo: repo)));
    await settle(tester);
    expect(find.textContaining('Seu diário está vazio'), findsOneWidget);

    await tester.tap(find.text('Escrever'));
    await settle(tester);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Hoje consegui focar.');
    await settle(tester);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await settle(tester);
    expect(find.text('Hoje consegui focar.'), findsOneWidget);

    await tester.drag(find.byType(DiaryEntryCard), const Offset(-600, 0));
    await tester.pumpAndSettle();
    await settle(tester);
    expect(find.text('Entrada apagada'), findsOneWidget);
    expect(find.byType(DiaryEntryCard), findsNothing);

    await tester.tap(find.text('Desfazer'));
    await settle(tester);
    expect(find.text('Hoje consegui focar.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(db.close);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('sair sem escrever não deixa entrada vazia', (tester) async {
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    final repo = DiaryRepository(db);
    await tester.pumpWidget(MaterialApp(home: DiaryPage(repo: repo)));
    await settle(tester);

    await tester.tap(find.text('Escrever'));
    await settle(tester);
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await settle(tester);

    expect(find.byType(DiaryEntryCard), findsNothing);
    final rows = await tester.runAsync(() => db.select(db.diaryEntries).get());
    expect(rows, isEmpty);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(db.close);
    await tester.pump(const Duration(seconds: 5));
  });
}
