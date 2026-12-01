import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tdah_app/data/agenda_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/task_repository.dart';
import 'package:tdah_app/features/agenda/agenda_page.dart';

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('mês, dia escolhido, semana e novo evento', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final now = DateTime(2026, 12, 1, 9); // terça
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    final tasks = TaskRepository(db, clock: () => now);
    final agenda = AgendaRepository(db, tasks, clock: () => now);
    await agenda.addEvent(
      title: 'Academia',
      startAt: DateTime(2026, 11, 30, 7),
      recurrence: Recurrence(
        frequency: RepeatFrequency.semanal,
        weekdays: {1, 3, 5},
      ),
    );
    await tasks.add(
      title: 'Remédio',
      dueAt: DateTime(2026, 12, 1, 8),
      dueHasTime: true,
      recurrence: Recurrence(frequency: RepeatFrequency.diaria),
    );

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('pt', 'BR'),
        supportedLocales: const [Locale('pt', 'BR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: AgendaPage(repo: agenda, clock: () => now),
      ),
    );
    await settle(tester);

    expect(find.text('Dezembro 2026'), findsOneWidget);
    expect(find.text('Terça-feira, 1 de dezembro'), findsOneWidget);
    expect(find.text('Remédio'), findsOneWidget);
    expect(find.text('Academia'), findsNothing);

    // Quarta: academia (repetida) e a task da rotina prevista.
    await tester.tap(find.bySemanticsLabel(RegExp(r'^2 de dezembro')));
    await settle(tester);
    expect(find.text('Academia'), findsOneWidget);
    expect(find.textContaining('Task da rotina (prevista)'), findsOneWidget);

    // Concluir a de hoje cria a próxima de verdade.
    await tester.tap(find.bySemanticsLabel(RegExp(r'^1 de dezembro')));
    await settle(tester);
    await tester.tap(find.byType(Checkbox));
    await settle(tester);
    expect(find.text('Feito! A próxima já está na agenda 🔁'), findsOneWidget);
    final pending = await tester.runAsync(
      () => tasks.watch(TaskFilter.pendentes).first,
    );
    expect(pending!.single.dueAt, DateTime(2026, 12, 2, 8));

    // Semana: domingo 29/11 a sábado 5/12; academia seg, qua, sex.
    await tester.tap(find.text('Semana'));
    await settle(tester);
    expect(find.text('29/11 – 5/12'), findsOneWidget);
    expect(find.text('Academia'), findsNWidgets(3));

    // Novo evento pelo botão.
    await tester.tap(find.text('Evento'));
    await settle(tester);
    await tester.enterText(find.byType(TextField).first, 'Dentista');
    await tester.tap(find.text('Salvar'));
    await settle(tester);
    await settle(tester);
    expect(find.text('Dentista'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await db.close();
    await tester.pump(const Duration(seconds: 5));
  });
}
