import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:tdah_app/data/agenda_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/pomodoro_repository.dart';
import 'package:tdah_app/data/reminder_repository.dart';
import 'package:tdah_app/data/task_repository.dart';

void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late AgendaRepository agenda;
  late ReminderRepository repo;
  late DateTime now;

  setUpAll(() => initializeDateFormatting('pt_BR'));

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 1, 9); // terça
    tasks = TaskRepository(db, clock: () => now);
    agenda = AgendaRepository(db, tasks, clock: () => now);
    repo = ReminderRepository(db, agenda, clock: () => now);
  });

  tearDown(() => db.close());

  test(
    'compromisso avisa minutos antes; os que já passaram ficam de fora',
    () async {
      await agenda.addEvent(
        title: 'Dentista',
        startAt: DateTime(2026, 12, 1, 14),
      );
      await agenda.addEvent(title: 'Passou', startAt: DateTime(2026, 12, 1, 8));

      final list = await repo.planAgenda(const ReminderSettings());
      expect(list, hasLength(1));
      expect(list.single.title, 'Dentista');
      expect(list.single.at, DateTime(2026, 12, 1, 13, 50));
      expect(list.single.body, 'Começa às 14:00 (em 10 min)');
    },
  );

  test(
    'evento repetido gera um aviso por ocorrência, sem os dias pulados',
    () async {
      final id = await agenda.addEvent(
        title: 'Remédio',
        startAt: DateTime(2026, 12, 1, 20),
        recurrence: Recurrence(frequency: RepeatFrequency.diaria),
      );
      final event = (await agenda.getEvent(id))!;
      await agenda.deleteEvent(
        event,
        occurrence: DateTime(2026, 12, 2, 20),
        scope: DeleteScope.thisOne,
      );

      final list = await repo.planAgenda(
        const ReminderSettings(eventMinutesBefore: 0),
      );
      final days = list.map((r) => r.at).toList();
      expect(days.first, DateTime(2026, 12, 1, 20));
      expect(days, isNot(contains(DateTime(2026, 12, 2, 20))));
      expect(days, contains(DateTime(2026, 12, 3, 20)));
      // Números diferentes por ocorrência, e iguais se planejar de novo.
      expect(list.map((r) => r.id).toSet(), hasLength(list.length));
      final again = await repo.planAgenda(
        const ReminderSettings(eventMinutesBefore: 0),
      );
      expect(again.map((r) => r.id), list.map((r) => r.id));
    },
  );

  test('tasks: com horário, sem horário (dia todo) e concluídas', () async {
    await tasks.add(
      title: 'Pagar conta',
      dueAt: DateTime(2026, 12, 1, 18),
      dueHasTime: true,
    );
    await tasks.add(title: 'Lavar roupa', dueAt: DateTime(2026, 12, 2));
    final done = await tasks.add(
      title: 'Feita',
      dueAt: DateTime(2026, 12, 1, 19),
      dueHasTime: true,
    );
    await tasks.setDone(done, true);
    await tasks.add(title: 'Sem data');

    final list = await repo.planAgenda(const ReminderSettings());
    expect(list.map((r) => (r.title, r.at)), [
      ('Pagar conta', DateTime(2026, 12, 1, 18)),
      ('Lavar roupa', DateTime(2026, 12, 2, 8)),
    ]);
    expect(list.first.body, 'Task para agora (18:00)');

    // Desligar o dia todo tira a task sem horário.
    final noAllDay = await repo.planAgenda(
      const ReminderSettings().copyWith(allDayHour: () => null),
    );
    expect(noAllDay.map((r) => r.title), ['Pagar conta']);

    // Desligar tasks tira tudo.
    expect(
      await repo.planAgenda(const ReminderSettings(tasks: false)),
      isEmpty,
    );
  });

  test('ajustes são salvos e lidos', () async {
    expect(await repo.loadSettings(), const ReminderSettings());
    const s = ReminderSettings(
      pomodoro: false,
      eventMinutesBefore: 30,
      allDayHour: null,
    );
    await repo.saveSettings(s);
    expect(await repo.loadSettings(), s);
  });

  test('pomodoro: no foco avisa o fim dele e o fim da pausa seguinte', () {
    final end = DateTime(2026, 12, 1, 9, 25);
    final list = ReminderRepository.planPomodoro(
      phase: PomodoroPhase.foco,
      endsAt: end,
      settings: const PomodoroSettings(),
      blocksInCycle: 0,
      taskTitle: 'Relatório',
    );
    expect(list.map((r) => r.at), [end, end.add(const Duration(minutes: 5))]);
    expect(list.first.body, contains('"Relatório"'));
    expect(list.first.body, contains('Pausa curta de 5 min'));

    // Último bloco do ciclo: a pausa é longa.
    final last = ReminderRepository.planPomodoro(
      phase: PomodoroPhase.foco,
      endsAt: end,
      settings: const PomodoroSettings(),
      blocksInCycle: 3,
    );
    expect(last[1].at, end.add(const Duration(minutes: 15)));

    // Parado: nada.
    expect(
      ReminderRepository.planPomodoro(
        phase: PomodoroPhase.parado,
        endsAt: null,
        settings: const PomodoroSettings(),
        blocksInCycle: 0,
      ),
      isEmpty,
    );
  });
}
