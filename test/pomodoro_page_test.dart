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
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('botão da task começa o foco e conta o bloco', (tester) async {
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    var now = DateTime(2026, 12, 1, 9);
    final tasks = TaskRepository(db);
    final pomodoro = PomodoroController(
      PomodoroRepository(db, tasks),
      clock: () => now,
    );
    late int id;
    await tester.runAsync(() async {
      id = await tasks.add(
        title: 'Relatório',
        dueAt: DateTime.now(),
        estimatedPomodoros: 2,
      );
    });

    await tester.pumpWidget(
      TdahApp(
        agenda: AgendaRepository(db, tasks),
        diary: DiaryRepository(db),
        tags: TagRepository(db),
        sync: SyncController(SyncRepository(db, deviceName: 'teste')),
        pomodoro: pomodoro,
      ),
    );
    await settle(tester);

    await tester.tap(find.byTooltip('Focar nesta task'));
    await settle(tester);
    expect(pomodoro.phase, PomodoroPhase.foco);
    expect(find.text('Relatório'), findsWidgets);
    expect(find.text('0 de 2 blocos estimados'), findsOneWidget);
    // Relógio grande e rótulo da aba mostram o tempo.
    expect(find.text('25:00'), findsNWidgets(2));
    expect(find.text('Pausar'), findsOneWidget);

    now = now.add(const Duration(minutes: 25));
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(pomodoro.flush);
    await settle(tester);
    expect(find.text('Bloco feito! Hora de uma pausa curta.'), findsOneWidget);
    expect(find.text('Pausa curta'), findsOneWidget);
    expect(find.text('1 de 2 blocos estimados'), findsOneWidget);
    await tester.runAsync(() async {
      expect((await tasks.getById(id))!.completedPomodoros, 1);
    });

    await tester.tap(find.text('Pular pausa'));
    await settle(tester);
    expect(pomodoro.phase, PomodoroPhase.foco);

    pomodoro.stop();
    await settle(tester);
    // Parado, dá para começar uma pausa curta à mão.
    await tester.ensureVisible(find.text('Pausa curta (5 min)'));
    await settle(tester);
    await tester.tap(find.text('Pausa curta (5 min)'));
    await settle(tester);
    expect(pomodoro.phase, PomodoroPhase.pausaCurta);
    expect(find.text('05:00'), findsWidgets);

    pomodoro.stop();
    await tester.runAsync(pomodoro.flush);
    await tester.pumpWidget(const SizedBox());
    pomodoro.dispose();
    await db.close();
    await tester.pump(const Duration(seconds: 5));
  });
}
