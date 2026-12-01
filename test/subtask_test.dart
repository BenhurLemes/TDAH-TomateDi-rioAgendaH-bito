import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/task_repository.dart';

void main() {
  late AppDatabase db;
  late TaskRepository repo;
  var now = DateTime(2026, 12, 1, 10);

  setUp(() {
    now = DateTime(2026, 12, 1, 10);
    db = AppDatabase(NativeDatabase.memory());
    repo = TaskRepository(db, clock: () => now);
  });

  tearDown(() => db.close());

  Future<Task> byTitle(String title) async => (await (db.select(
    db.tasks,
  )..where((t) => t.title.equals(title))).getSingle());

  Future<List<String>> titles(TaskFilter f) async =>
      (await repo.watchItems(f).first).map((i) => i.task.title).toList();

  test('subtask é uma task completa ligada à mãe, com progresso', () async {
    final mae = await repo.add(title: 'mudança');
    final a = await repo.add(title: 'caixas', parentId: mae);
    await repo.add(
      title: 'ligar transportadora',
      parentId: mae,
      dueAt: DateTime(2026, 12, 1, 14),
      dueHasTime: true,
      estimatedPomodoros: 2,
    );
    await repo.setDone(a, true);

    // "Todas": a subtask pendente fica dentro da mãe.
    final todas = await repo.watchItems(TaskFilter.pendentes).first;
    expect(todas.map((i) => i.task.title), ['mudança']);
    expect(todas.single.subtasksDone, 1);
    expect(todas.single.subtasksTotal, 2);

    // "Hoje": a subtask com data de hoje aparece solta, com o nome da mãe.
    final hoje = await repo.watchItems(TaskFilter.hoje).first;
    expect(hoje.single.task.title, 'ligar transportadora');
    expect(hoje.single.parentTitle, 'mudança');
    expect(hoje.single.task.estimatedPomodoros, 2);

    // "Feitas": a feita aparece solta, porque a mãe ainda está pendente.
    expect(await titles(TaskFilter.concluidas), ['caixas']);

    final subs = await repo.watchSubtasks(mae).first;
    expect(subs.map((i) => i.task.title), ['caixas', 'ligar transportadora']);
  });

  test(
    'concluir a mãe conclui as que faltam; desfazer volta só essas',
    () async {
      final mae = await repo.add(title: 'mãe');
      final feita = await repo.add(title: 'já feita', parentId: mae);
      final falta = await repo.add(title: 'falta', parentId: mae);
      final neta = await repo.add(title: 'neta', parentId: falta);
      await repo.setDone(feita, true);

      now = now.add(const Duration(minutes: 5));
      await repo.setDone(mae, true);
      for (final id in [mae, feita, falta, neta]) {
        expect((await repo.getById(id))!.completedAt, isNotNull);
      }
      // Em "Feitas" as subtasks ficam dentro da mãe.
      expect(await titles(TaskFilter.concluidas), ['mãe']);

      await repo.setDone(mae, false);
      expect((await repo.getById(mae))!.completedAt, isNull);
      expect((await repo.getById(falta))!.completedAt, isNull);
      expect((await repo.getById(neta))!.completedAt, isNull);
      expect((await repo.getById(feita))!.completedAt, isNotNull);
    },
  );

  test('apagar a mãe apaga as subtasks; desfazer traz todas', () async {
    final mae = await repo.add(title: 'mãe');
    final filha = await repo.add(title: 'filha', parentId: mae);
    await repo.add(title: 'neta', parentId: filha);
    final antes = (await repo.getById(mae))!;

    expect(await repo.delete(mae), 2);
    expect(await db.select(db.tasks).get(), isEmpty);
    expect(await db.select(db.syncTombstones).get(), hasLength(3));

    await repo.restore(antes);
    expect((await byTitle('neta')).parentId, filha);
    expect((await byTitle('filha')).parentId, mae);
    expect(await db.select(db.syncTombstones).get(), isEmpty);
  });

  test('rotina: a próxima nasce com as subtasks pendentes', () async {
    final mae = await repo.add(
      title: 'faxina',
      dueAt: DateTime(2026, 12, 1),
      recurrence: Recurrence(frequency: RepeatFrequency.semanal),
    );
    final banheiro = await repo.add(
      title: 'banheiro',
      parentId: mae,
      dueAt: DateTime(2026, 12, 2, 9),
      dueHasTime: true,
    );
    await repo.add(title: 'cozinha', parentId: mae);
    await db
        .update(db.tasks)
        .replace(
          (await repo.getById(banheiro))!.copyWith(completedPomodoros: 3),
        );

    await repo.setDone(mae, true);
    final proxima = (await (db.select(
      db.tasks,
    )..where((t) => t.repeatedFromId.equals(mae))).getSingle());
    expect(proxima.dueAt, DateTime(2026, 12, 8));

    final copias = await repo.subtasksOf(proxima.id);
    expect(copias.map((t) => t.title), ['banheiro', 'cozinha']);
    expect(copias.every((t) => t.completedAt == null), isTrue);
    expect(copias.first.dueAt, DateTime(2026, 12, 9, 9));
    expect(copias.first.completedPomodoros, 0);

    // Desfazer tira a próxima e as cópias.
    await repo.setDone(mae, false);
    expect(await repo.getById(proxima.id), isNull);
    expect(await repo.subtasksOf(mae), hasLength(2));
    expect(await db.select(db.tasks).get(), hasLength(3));
  });

  test('subtask de rotina: a próxima fica na mesma mãe', () async {
    final mae = await repo.add(title: 'saúde');
    final rem = await repo.add(
      title: 'remédio',
      parentId: mae,
      dueAt: DateTime(2026, 12, 1),
      recurrence: Recurrence(frequency: RepeatFrequency.diaria),
    );
    await repo.setDone(rem, true);
    final subs = await repo.subtasksOf(mae);
    expect(subs, hasLength(2));
    expect(subs.last.dueAt, DateTime(2026, 12, 2));
    expect(subs.last.completedAt, isNull);
  });

  test('migração da versão 5 mantém as tasks como tasks normais', () async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final dir = await Directory.systemTemp.createTemp('tdah_sub_');
    final file = File('${dir.path}/v5.sqlite');
    final old = AppDatabase(NativeDatabase(file));
    await TaskRepository(old).add(title: 'antiga', estimatedPomodoros: 2);
    await old.customStatement('DROP INDEX tasks_parent');
    await old.customStatement('ALTER TABLE tasks DROP COLUMN parent_id');
    await old.customStatement('PRAGMA user_version = 5');
    await old.close();

    final migrated = AppDatabase(NativeDatabase(file));
    final repo = TaskRepository(migrated);
    final t = (await migrated.select(migrated.tasks).get()).single;
    expect(t.title, 'antiga');
    expect(t.estimatedPomodoros, 2);
    expect(t.parentId, isNull);
    await repo.add(title: 'nova', parentId: t.id);
    expect((await repo.subtasksOf(t.id)).single.title, 'nova');
    await migrated.close();
    await dir.delete(recursive: true);
  });
}
