import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tdah_app/app.dart';
import 'package:tdah_app/data/agenda_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/diary_repository.dart';
import 'package:tdah_app/data/pomodoro_repository.dart';
import 'package:tdah_app/data/sync_repository.dart';
import 'package:tdah_app/data/tag_repository.dart';
import 'package:tdah_app/data/task_repository.dart';
import 'package:tdah_app/features/pomodoro/pomodoro_controller.dart';
import 'package:tdah_app/features/sync/sync_controller.dart';

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('criar quadro, adicionar cartão, arrastar e abrir', (
    tester,
  ) async {
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    final tasks = TaskRepository(db);
    final agenda = AgendaRepository(db, tasks);
    await tester.pumpWidget(
      TdahApp(
        agenda: agenda,
        diary: DiaryRepository(db),
        tags: TagRepository(db),
        sync: SyncController(SyncRepository(db, deviceName: 'teste')),
        pomodoro: PomodoroController(PomodoroRepository(db, tasks)),
      ),
    );
    await settle(tester);

    await tester.tap(find.text('Quadros'));
    await settle(tester);
    expect(find.text('Nenhum quadro ainda.'), findsOneWidget);

    // Novo quadro: já abre com as três colunas.
    await tester.tap(find.text('Novo quadro'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Mudança');
    await tester.tap(find.text('Criar'));
    await tester.pumpAndSettle();
    await settle(tester);
    expect(find.text('Mudança'), findsOneWidget);
    expect(find.text('A fazer'), findsOneWidget);
    expect(find.text('Fazendo'), findsOneWidget);

    // Cartão novo na primeira coluna.
    await tester.tap(find.text('Adicionar cartão').first);
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Embalar livros');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('Embalar livros'), findsOneWidget);
    await tester.tap(find.byTooltip('Fechar'));
    await settle(tester);

    // Arrasta (toque longo no celular) para "Fazendo".
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Embalar livros')),
    );
    await tester.pump(const Duration(milliseconds: 700));
    final target = tester.getCenter(find.text('Adicionar cartão').at(1));
    await gesture.moveTo(target - const Offset(0, 10));
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.moveTo(target);
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.up();
    await settle(tester);

    final lists = await tester.runAsync(() => db.select(db.boardLists).get());
    final card = (await tester.runAsync(
      () => db.select(db.boardCards).getSingle(),
    ))!;
    final doing = lists!.firstWhere((l) => l.name == 'Fazendo');
    expect(card.listId, doing.id);

    // Abre o cartão e cria uma checklist e um comentário.
    await tester.tap(find.text('Embalar livros'));
    await tester.pumpAndSettle();
    await settle(tester);
    expect(find.text('DESCRIÇÃO'), findsOneWidget);
    expect(find.text('Fazendo'), findsOneWidget); // "na lista Fazendo"

    await tester.tap(find.widgetWithText(ActionChip, 'Checklist'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Criar'));
    await tester.pumpAndSettle();
    await settle(tester);
    expect(find.text('CHECKLIST'), findsOneWidget);
    expect(find.text('0%'), findsOneWidget);

    final vertical = find
        .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .first;
    await tester.scrollUntilVisible(
      find.widgetWithText(TextField, 'Escreva um comentário…'),
      200,
      scrollable: vertical,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Escreva um comentário…'),
      'Comprar caixas',
    );
    await tester.tap(find.byTooltip('Enviar comentário'));
    await settle(tester);
    await tester.scrollUntilVisible(
      find.text('Comprar caixas'),
      200,
      scrollable: vertical,
    );
    expect(find.text('Comprar caixas'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await db.close();
  });
}
