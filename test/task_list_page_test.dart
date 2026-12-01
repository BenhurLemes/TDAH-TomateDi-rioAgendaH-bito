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

    await tester.pumpWidget(const SizedBox());
    await db.close();
    await tester.pump(const Duration(seconds: 5));
  });
}
