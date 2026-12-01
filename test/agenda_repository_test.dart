import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/data/agenda_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/task_repository.dart';

void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late AgendaRepository agenda;
  final now = DateTime(2026, 12, 1, 10);

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    tasks = TaskRepository(db, clock: () => now);
    agenda = AgendaRepository(db, tasks, clock: () => now);
  });

  tearDown(() => db.close());

  final weekly = Recurrence(
    frequency: RepeatFrequency.semanal,
    weekdays: {1, 3},
  );

  List<String> titlesOn(Map<DateTime, List<AgendaItem>> m, DateTime day) =>
      (m[day] ?? []).map((i) => i.title).toList();

  test('evento repetido aparece em cada ocorrência, junto das tasks', () async {
    await agenda.addEvent(
      title: 'Academia',
      startAt: DateTime(2026, 11, 30, 7), // segunda
      recurrence: weekly,
    );
    await agenda.addEvent(
      title: 'Dentista',
      startAt: DateTime(2026, 12, 2, 15),
    );
    await tasks.add(title: 'Pagar conta', dueAt: DateTime(2026, 12, 2));
    await tasks.add(title: 'Sem data');

    final m = await agenda.loadRange(
      DateTime(2026, 11, 30),
      DateTime(2026, 12, 14),
    );
    expect(titlesOn(m, DateTime(2026, 11, 30)), ['Academia']);
    // Dia inteiro primeiro, depois por horário.
    expect(titlesOn(m, DateTime(2026, 12, 2)), [
      'Pagar conta',
      'Academia',
      'Dentista',
    ]);
    expect(titlesOn(m, DateTime(2026, 12, 7)), ['Academia']);
    expect(titlesOn(m, DateTime(2026, 12, 9)), ['Academia']);
    expect(
      m.values.expand((l) => l).where((i) => i.title == 'Academia').length,
      4,
    );
  });

  test('apagar só esta, esta e as próximas, e tudo', () async {
    final id = await agenda.addEvent(
      title: 'Terapia',
      startAt: DateTime(2026, 11, 30, 19),
      recurrence: weekly,
    );
    var e = (await agenda.getEvent(id))!;
    Future<int> count() async => (await agenda.loadRange(
      DateTime(2026, 11, 30),
      DateTime(2026, 12, 28),
    )).values.expand((l) => l).length;

    expect(await count(), 8);
    await agenda.deleteEvent(
      e,
      occurrence: DateTime(2026, 12, 2, 19),
      scope: DeleteScope.thisOne,
    );
    expect(await count(), 7);
    await agenda.unskip(id, DateTime(2026, 12, 2, 19));
    expect(await count(), 8);

    await agenda.deleteEvent(
      e,
      occurrence: DateTime(2026, 12, 14, 19),
      scope: DeleteScope.thisAndFollowing,
    );
    e = (await agenda.getEvent(id))!;
    expect(e.recurrence!.until, DateTime(2026, 12, 13));
    expect(await count(), 4);

    await agenda.deleteEvent(
      e,
      occurrence: DateTime(2026, 12, 2, 19),
      scope: DeleteScope.all,
    );
    expect(await agenda.getEvent(id), isNull);
  });

  test('task de rotina: concluir cria a próxima, desfazer remove', () async {
    final id = await tasks.add(
      title: 'Remédio',
      dueAt: DateTime(2026, 12, 1, 8),
      dueHasTime: true,
      recurrence: Recurrence(frequency: RepeatFrequency.diaria),
    );

    // Antes de concluir: a de hoje é real, as próximas são previstas.
    var m = await agenda.loadRange(
      DateTime(2026, 12, 1),
      DateTime(2026, 12, 4),
    );
    expect(m.length, 3);
    expect(
      (m[DateTime(2026, 12, 1)]!.single as TaskOccurrence).projected,
      isFalse,
    );
    expect(
      (m[DateTime(2026, 12, 2)]!.single as TaskOccurrence).projected,
      isTrue,
    );

    await tasks.setDone(id, true);
    final pending = await tasks.watch(TaskFilter.pendentes).first;
    expect(pending.single.dueAt, DateTime(2026, 12, 2, 8));
    expect(pending.single.repeatedFromId, id);
    expect(
      pending.single.recurrence,
      Recurrence(frequency: RepeatFrequency.diaria),
    );

    m = await agenda.loadRange(DateTime(2026, 12, 1), DateTime(2026, 12, 4));
    final today = m[DateTime(2026, 12, 1)]!.single as TaskOccurrence;
    expect(today.done, isTrue);
    expect(
      (m[DateTime(2026, 12, 2)]!.single as TaskOccurrence).projected,
      isFalse,
    );
    expect(m.values.expand((l) => l).length, 3);

    // Concluir de novo não duplica; desfazer apaga a próxima.
    await tasks.setDone(id, true);
    expect((await tasks.watch(TaskFilter.pendentes).first).length, 1);
    await tasks.setDone(id, false);
    final after = await tasks.watch(TaskFilter.pendentes).first;
    expect(after.map((t) => t.id), [id]);
  });

  test('tirar a data de uma task tira a rotina', () async {
    final id = await tasks.add(
      title: 'x',
      dueAt: DateTime(2026, 12, 1),
      recurrence: Recurrence(frequency: RepeatFrequency.diaria),
    );
    final t = (await tasks.getById(id))!;
    await tasks.save(t.copyWith(dueAt: const Value(null)));
    expect((await tasks.getById(id))!.recurrence, isNull);
  });

  test('migração da versão 1 mantém as tasks', () async {
    // Este teste abre um segundo banco de propósito.
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final old = AppDatabase(
      NativeDatabase.memory(
        setup: (raw) {
          if (raw.userVersion != 0) return;
          raw.execute(_schemaV1);
          raw.execute(
            "INSERT INTO tasks (title, due_at) VALUES ('antiga', 1796000000)",
          );
          raw.userVersion = 1;
        },
      ),
    );
    final repo = TaskRepository(old, clock: () => now);
    final all = await repo.watch(TaskFilter.pendentes).first;
    expect(all.single.title, 'antiga');
    expect(all.single.recurrence, isNull);
    final ag = AgendaRepository(old, repo, clock: () => now);
    await ag.addEvent(title: 'novo', startAt: now);
    await old.close();
  });
}

const _schemaV1 = '''
CREATE TABLE "tasks" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, "title" TEXT NOT NULL, "notes" TEXT NULL, "priority" INTEGER NOT NULL DEFAULT 1, "due_at" INTEGER NULL, "due_has_time" INTEGER NOT NULL DEFAULT 0 CHECK ("due_has_time" IN (0, 1)), "estimated_pomodoros" INTEGER NOT NULL DEFAULT 0, "completed_pomodoros" INTEGER NOT NULL DEFAULT 0, "completed_at" INTEGER NULL, "created_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)), "updated_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)));
CREATE TABLE "tags" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, "name" TEXT NOT NULL UNIQUE, "color" INTEGER NOT NULL DEFAULT 4288585374);
CREATE TABLE "task_tags" ("task_id" INTEGER NOT NULL REFERENCES tasks (id) ON DELETE CASCADE, "tag_id" INTEGER NOT NULL REFERENCES tags (id) ON DELETE CASCADE, PRIMARY KEY ("task_id", "tag_id"));
''';
