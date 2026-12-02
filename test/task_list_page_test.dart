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

  /// Deixa o banco e os streams do drift trabalharem e redesenha a tela.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('adicionar pela barra rápida e concluir', (tester) async {
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );

    final tasks = TaskRepository(db);
    await tester.pumpWidget(
      TdahApp(
        agenda: AgendaRepository(db, tasks),
        diary: DiaryRepository(db),
        tags: TagRepository(db),
        sync: SyncController(SyncRepository(db, deviceName: 'teste')),
        pomodoro: PomodoroController(PomodoroRepository(db, tasks)),
      ),
    );
    await settle(tester);
    expect(find.text('Nada para hoje. Respira!'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Beber água');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('Beber água'), findsOneWidget);

    await tester.tap(find.byType(Checkbox));
    await settle(tester);
    expect(find.text('Feito! 🎉'), findsOneWidget);
    expect(find.text('Nada para hoje. Respira!'), findsOneWidget);

    // O aviso com "Desfazer" some sozinho depois de alguns segundos.
    await tester.pump(const Duration(seconds: 1)); // termina de entrar
    await tester.pump(const Duration(seconds: 4)); // tempo na tela
    await tester.pumpAndSettle(); // animação de saída
    expect(find.text('Feito! 🎉'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await db.close();
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('subtasks: progresso na lista, abrir e adicionar no editor', (
    tester,
  ) async {
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    final tasks = TaskRepository(db);
    await tester.runAsync(() async {
      final mae = await tasks.add(title: 'Mudança');
      await tasks.add(title: 'Caixas', parentId: mae);
      await tasks.add(title: 'Fita', parentId: mae);
    });
    await tester.pumpWidget(
      TdahApp(
        agenda: AgendaRepository(db, tasks),
        diary: DiaryRepository(db),
        tags: TagRepository(db),
        sync: SyncController(SyncRepository(db, deviceName: 'teste')),
        pomodoro: PomodoroController(PomodoroRepository(db, tasks)),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('Todas'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));

    // Só a mãe na lista, com o progresso das subtasks.
    expect(find.text('Mudança'), findsOneWidget);
    expect(find.text('0/2'), findsOneWidget);
    expect(find.text('Caixas'), findsNothing);

    await tester.tap(find.byTooltip('Mostrar subtasks'));
    await settle(tester);
    expect(find.text('Caixas'), findsOneWidget);
    expect(find.text('Fita'), findsOneWidget);

    // Concluir uma subtask atualiza o progresso.
    await tester.tap(find.byType(Checkbox).at(1));
    await settle(tester);
    expect(find.text('1/2'), findsOneWidget);

    // No editor da mãe: lista das subtasks e campo para adicionar mais.
    await tester.tap(find.text('Mudança'));
    await settle(tester);
    expect(find.text('Editar task'), findsOneWidget);
    final field = find.widgetWithText(TextField, 'Adicionar subtask…');
    await tester.ensureVisible(field);
    await tester.enterText(field, 'Etiquetas');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('Etiquetas'), findsWidgets);
    expect(find.text('1/3'), findsWidgets);

    await tester.pumpWidget(const SizedBox());
    await db.close();
    await tester.pump(const Duration(seconds: 5));
  });
}
