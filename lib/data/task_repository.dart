import 'package:drift/drift.dart';

import 'database.dart';

/// Filtros das abas da task list.
enum TaskFilter {
  /// Pendentes com data até o fim de hoje (inclui atrasadas).
  hoje('Hoje'),

  /// Pendentes com data depois de hoje.
  proximas('Próximas'),

  /// Todas as pendentes, com ou sem data.
  pendentes('Todas'),

  /// Concluídas, as mais recentes primeiro.
  concluidas('Feitas');

  const TaskFilter(this.label);
  final String label;
}

DateTime _endOfDay(DateTime d) => DateTime(d.year, d.month, d.day + 1);

/// Uma task com o que a lista mostra junto: de qual task ela é subtask e o
/// progresso das subtasks dela.
class TaskItem {
  const TaskItem(
    this.task, {
    this.parentTitle,
    this.subtasksDone = 0,
    this.subtasksTotal = 0,
  });

  final Task task;

  /// Título da task "mãe" (nulo se não for subtask).
  final String? parentTitle;

  /// Subtasks diretas feitas / no total.
  final int subtasksDone;
  final int subtasksTotal;

  bool get hasSubtasks => subtasksTotal > 0;
}

/// Retrato leve de todas as tasks: títulos, quem está pendente e quantas
/// subtasks cada uma tem.
class _Family {
  _Family(List<Task> all) {
    for (final t in all) {
      titles[t.id] = t.title;
      if (t.completedAt == null) pending.add(t.id);
      final p = t.parentId;
      if (p != null) {
        total[p] = (total[p] ?? 0) + 1;
        if (t.completedAt != null) done[p] = (done[p] ?? 0) + 1;
      }
    }
  }

  final titles = <int, String>{};
  final pending = <int>{};
  final total = <int, int>{};
  final done = <int, int>{};

  TaskItem item(Task t) => TaskItem(
    t,
    parentTitle: t.parentId == null ? null : titles[t.parentId],
    subtasksDone: done[t.id] ?? 0,
    subtasksTotal: total[t.id] ?? 0,
  );
}

/// Único ponto de acesso às tasks. As telas não falam com o banco direto.
class TaskRepository {
  TaskRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  /// Subtasks apagadas junto com cada task (para o "Desfazer" trazer tudo).
  final _deletedWith = <int, List<Task>>{};

  Stream<List<Task>> watch(TaskFilter filter) {
    final endOfToday = _endOfDay(_clock());
    final q = _db.select(_db.tasks);
    final t = _db.tasks;

    switch (filter) {
      case TaskFilter.hoje:
        q.where(
          (t) =>
              t.completedAt.isNull() & t.dueAt.isSmallerThanValue(endOfToday),
        );
      case TaskFilter.proximas:
        q.where(
          (t) =>
              t.completedAt.isNull() & t.dueAt.isBiggerOrEqualValue(endOfToday),
        );
      case TaskFilter.pendentes:
        q.where((t) => t.completedAt.isNull());
      case TaskFilter.concluidas:
        q.where((t) => t.completedAt.isNotNull());
        q.orderBy([(t) => OrderingTerm.desc(t.completedAt)]);
        return q.watch();
    }

    q.orderBy([
      // Sem data vai para o fim.
      (_) => OrderingTerm.asc(t.dueAt.isNull()),
      (_) => OrderingTerm.asc(t.dueAt),
      (_) => OrderingTerm.desc(t.priority),
      (_) => OrderingTerm.asc(t.createdAt),
    ]);
    return q.watch();
  }

  /// Como [watch], com o progresso das subtasks e o nome da task "mãe".
  ///
  /// Nas abas "Todas" e "Feitas" a subtask aparece dentro da mãe, não solta
  /// na lista (só sai sozinha se estiver num estado diferente do da mãe).
  /// Em "Hoje" e "Próximas" ela aparece quando a data dela combina, com o
  /// nome da mãe embaixo.
  Stream<List<TaskItem>> watchItems(TaskFilter filter) =>
      watch(filter).asyncMap((tasks) async {
        final family = _Family(await _db.select(_db.tasks).get());
        bool insideParent(Task t) {
          final p = t.parentId;
          if (p == null || !family.titles.containsKey(p)) return false;
          return switch (filter) {
            TaskFilter.pendentes => family.pending.contains(p),
            TaskFilter.concluidas => !family.pending.contains(p),
            _ => false,
          };
        }

        return [
          for (final t in tasks)
            if (!insideParent(t)) family.item(t),
        ];
      });

  /// Subtasks diretas de uma task, na ordem em que foram criadas.
  Stream<List<TaskItem>> watchSubtasks(int parentId) =>
      (_db.select(_db.tasks)
            ..where((t) => t.parentId.equals(parentId))
            ..orderBy([
              (t) => OrderingTerm.asc(t.createdAt),
              (t) => OrderingTerm.asc(t.id),
            ]))
          .watch()
          .asyncMap((tasks) async {
            final family = _Family(await _db.select(_db.tasks).get());
            return [for (final t in tasks) family.item(t)];
          });

  /// Subtasks diretas de uma task.
  Future<List<Task>> subtasksOf(int parentId) =>
      (_db.select(_db.tasks)
            ..where((t) => t.parentId.equals(parentId))
            ..orderBy([
              (t) => OrderingTerm.asc(t.createdAt),
              (t) => OrderingTerm.asc(t.id),
            ]))
          .get();

  /// Quantas tasks pendentes existem para hoje (inclui atrasadas).
  Stream<int> watchTodayCount() {
    final endOfToday = _endOfDay(_clock());
    final count = _db.tasks.id.count();
    final q = _db.selectOnly(_db.tasks)
      ..addColumns([count])
      ..where(
        _db.tasks.completedAt.isNull() &
            _db.tasks.dueAt.isSmallerThanValue(endOfToday),
      );
    return q.map((row) => row.read(count) ?? 0).watchSingle();
  }

  Future<Task?> getById(int id) =>
      (_db.select(_db.tasks)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// Acompanha uma task (some com `null` se for apagada).
  Stream<Task?> watchById(int id) => (_db.select(
    _db.tasks,
  )..where((t) => t.id.equals(id))).watchSingleOrNull();

  /// Soma um bloco de foco (pomodoro) feito na task. Atualiza o `updatedAt`
  /// para a contagem chegar aos outros aparelhos.
  Future<void> addCompletedPomodoro(int id) => _db.transaction(() async {
    final task = await getById(id);
    if (task == null) return;
    await (_db.update(_db.tasks)..where((t) => t.id.equals(id))).write(
      TasksCompanion(
        completedPomodoros: Value(task.completedPomodoros + 1),
        updatedAt: Value(_clock()),
      ),
    );
  });

  Future<int> add({
    required String title,
    String? notes,
    TaskPriority priority = TaskPriority.normal,
    DateTime? dueAt,
    bool dueHasTime = false,
    int estimatedPomodoros = 0,
    Recurrence? recurrence,
    int? parentId,
  }) {
    final now = _clock();
    return _db
        .into(_db.tasks)
        .insert(
          TasksCompanion.insert(
            title: title.trim(),
            notes: Value(_blankToNull(notes)),
            priority: Value(priority),
            dueAt: Value(_normalizeDue(dueAt, dueHasTime)),
            dueHasTime: Value(dueAt != null && dueHasTime),
            estimatedPomodoros: Value(estimatedPomodoros),
            // Rotina só faz sentido com data.
            recurrence: Value(dueAt == null ? null : recurrence),
            parentId: Value(parentId),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
  }

  Future<void> save(Task task) {
    final fixed = task.copyWith(
      title: task.title.trim(),
      notes: Value(_blankToNull(task.notes)),
      dueAt: Value(_normalizeDue(task.dueAt, task.dueHasTime)),
      dueHasTime: task.dueAt != null && task.dueHasTime,
      recurrence: Value(task.dueAt == null ? null : task.recurrence),
      updatedAt: _clock(),
    );
    return _db.update(_db.tasks).replace(fixed);
  }

  /// Marca como feita/pendente.
  ///
  /// Subtasks: concluir a task conclui junto as subtasks que faltavam (com
  /// a mesma hora); desmarcar volta só essas, as que já estavam feitas antes
  /// continuam feitas.
  ///
  /// Task de rotina: ao concluir, nasce uma nova task pendente na próxima
  /// data da regra (a concluída fica no histórico), com cópias pendentes das
  /// subtasks. Ao desmarcar, essa próxima (e as subtasks dela) é removida se
  /// ainda estiver pendente, para não duplicar.
  Future<void> setDone(int id, bool done) {
    final now = _clock();
    return _db.transaction(() async {
      final task = await getById(id);
      if (task == null) return;
      if ((task.completedAt != null) == done) return;

      await (_db.update(_db.tasks)..where((t) => t.id.equals(id))).write(
        TasksCompanion(
          completedAt: Value(done ? now : null),
          updatedAt: Value(now),
        ),
      );
      if (done) {
        await _completeSubtasks(id, now, {id});
      } else {
        await _reopenSubtasks(id, task.completedAt!, now, {id});
      }

      final rule = task.recurrence;
      final due = task.dueAt;
      if (rule == null || due == null) return;

      if (done) {
        final already = await (_db.select(
          _db.tasks,
        )..where((t) => t.repeatedFromId.equals(id))).get();
        if (already.isNotEmpty) return;
        final next = rule.nextAfter(due, due);
        if (next == null) return;
        final nextSyncId = deriveSyncId(task.syncId, 'next');
        final stamp = await _db.unmarkDeleted(nextSyncId, now);
        final nextId = await _db
            .into(_db.tasks)
            .insert(
              TasksCompanion.insert(
                syncId: Value(nextSyncId),
                title: task.title,
                notes: Value(task.notes),
                priority: Value(task.priority),
                dueAt: Value(next),
                dueHasTime: Value(task.dueHasTime),
                estimatedPomodoros: Value(task.estimatedPomodoros),
                recurrence: Value(rule),
                repeatedFromId: Value(id),
                parentId: Value(task.parentId),
                createdAt: Value(now),
                updatedAt: Value(stamp),
              ),
            );
        await _copySubtasks(
          from: id,
          toId: nextId,
          toSyncId: nextSyncId,
          shiftDays: _daysBetween(due, next),
          now: now,
          seen: {id},
        );
      } else {
        final spawned =
            await (_db.select(_db.tasks)..where(
                  (t) => t.repeatedFromId.equals(id) & t.completedAt.isNull(),
                ))
                .get();
        for (final s in spawned) {
          await _deleteTree(s, now);
        }
      }
    });
  }

  /// Conclui (com a hora [now]) as subtasks pendentes, em todos os níveis.
  /// Aqui a rotina de uma subtask não gera a próxima: quem segue é a mãe.
  Future<void> _completeSubtasks(
    int parentId,
    DateTime now,
    Set<int> seen,
  ) async {
    for (final child in await subtasksOf(parentId)) {
      if (!seen.add(child.id)) continue;
      if (child.completedAt == null) {
        await (_db.update(
          _db.tasks,
        )..where((t) => t.id.equals(child.id))).write(
          TasksCompanion(completedAt: Value(now), updatedAt: Value(now)),
        );
      }
      await _completeSubtasks(child.id, now, seen);
    }
  }

  /// Desfaz [_completeSubtasks]: volta só as concluídas junto com a mãe
  /// (mesma hora de conclusão).
  Future<void> _reopenSubtasks(
    int parentId,
    DateTime completedAt,
    DateTime now,
    Set<int> seen,
  ) async {
    for (final child in await subtasksOf(parentId)) {
      if (!seen.add(child.id)) continue;
      if (child.completedAt != completedAt) continue;
      await (_db.update(_db.tasks)..where((t) => t.id.equals(child.id))).write(
        TasksCompanion(completedAt: const Value(null), updatedAt: Value(now)),
      );
      await _reopenSubtasks(child.id, completedAt, now, seen);
    }
  }

  /// Copia as subtasks de [from] (pendentes, sem pomodoros feitos) para a
  /// próxima ocorrência [toId] de uma rotina, com as datas andando junto.
  /// Os códigos de sincronização são previsíveis, como o da própria rotina.
  Future<void> _copySubtasks({
    required int from,
    required int toId,
    required String toSyncId,
    required int shiftDays,
    required DateTime now,
    required Set<int> seen,
  }) async {
    for (final child in await subtasksOf(from)) {
      if (!seen.add(child.id)) continue;
      // Subtask com rotina própria que já gerou a próxima: a próxima
      // (irmã dela) é que vai para a cópia.
      final superseded = await (_db.select(
        _db.tasks,
      )..where((t) => t.repeatedFromId.equals(child.id))).get();
      if (superseded.isNotEmpty) continue;
      final syncId = deriveSyncId(child.syncId, 'sub:$toSyncId');
      final exists = await (_db.select(
        _db.tasks,
      )..where((t) => t.syncId.equals(syncId))).getSingleOrNull();
      if (exists != null) continue;
      final stamp = await _db.unmarkDeleted(syncId, now);
      final due = child.dueAt;
      final newId = await _db
          .into(_db.tasks)
          .insert(
            TasksCompanion.insert(
              syncId: Value(syncId),
              title: child.title,
              notes: Value(child.notes),
              priority: Value(child.priority),
              dueAt: Value(
                due == null
                    ? null
                    : DateTime(
                        due.year,
                        due.month,
                        due.day + shiftDays,
                        due.hour,
                        due.minute,
                      ),
              ),
              dueHasTime: Value(child.dueHasTime),
              estimatedPomodoros: Value(child.estimatedPomodoros),
              recurrence: Value(child.recurrence),
              parentId: Value(toId),
              createdAt: Value(child.createdAt),
              updatedAt: Value(stamp),
            ),
          );
      await _copySubtasks(
        from: child.id,
        toId: newId,
        toSyncId: syncId,
        shiftDays: shiftDays,
        now: now,
        seen: seen,
      );
    }
  }

  static int _daysBetween(DateTime a, DateTime b) => DateTime.utc(
    b.year,
    b.month,
    b.day,
  ).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

  /// Tasks com data em `[from, to)`, mais as tasks de rotina pendentes que
  /// começam antes de `to` (as próximas ocorrências delas aparecem na agenda).
  Future<List<Task>> between(DateTime from, DateTime to) {
    final q = _db.select(_db.tasks)
      ..where(
        (t) =>
            (t.dueAt.isBiggerOrEqualValue(from) &
                t.dueAt.isSmallerThanValue(to)) |
            (t.recurrence.isNotNull() &
                t.completedAt.isNull() &
                t.dueAt.isSmallerThanValue(to)),
      )
      ..orderBy([(t) => OrderingTerm.asc(t.dueAt)]);
    return q.get();
  }

  /// Apaga a task e todas as subtasks dela. Devolve quantas subtasks
  /// foram junto. O [restore] da task traz as subtasks de volta.
  Future<int> delete(int id) => _db.transaction(() async {
    final task = await getById(id);
    if (task == null) return 0;
    final removed = await _deleteTree(task, _clock());
    _deletedWith[id] = removed.skip(1).toList();
    return removed.length - 1;
  });

  /// Apaga a task e as subtasks (todos os níveis), cada uma com a sua marca
  /// de apagado. Devolve tudo o que saiu, a task primeiro.
  Future<List<Task>> _deleteTree(Task task, DateTime now) async {
    final removed = <Task>[];
    final seen = <int>{};
    Future<void> walk(Task t) async {
      if (!seen.add(t.id)) return;
      removed.add(t);
      for (final child in await subtasksOf(t.id)) {
        await walk(child);
      }
    }

    await walk(task);
    for (final t in removed) {
      await _deleteRow(t, now);
    }
    return removed;
  }

  /// Apaga e deixa a marca de apagado para a sincronização.
  Future<void> _deleteRow(Task task, DateTime now) async {
    await (_db.delete(_db.tasks)..where((t) => t.id.equals(task.id))).go();
    await _db.markDeleted(
      task.syncId,
      'task',
      task.updatedAt.isAfter(now) ? task.updatedAt : now,
    );
  }

  /// Recoloca uma task apagada (para o "Desfazer"), com as subtasks que
  /// foram apagadas junto.
  Future<void> restore(Task task) => _db.transaction(() async {
    final now = _clock();
    for (final t in [task, ...?_deletedWith.remove(task.id)]) {
      final stamp = await _db.unmarkDeleted(t.syncId, now);
      await _db
          .into(_db.tasks)
          .insert(
            t.copyWith(updatedAt: stamp),
            mode: InsertMode.insertOrReplace,
          );
    }
  });

  static String? _blankToNull(String? s) =>
      (s == null || s.trim().isEmpty) ? null : s.trim();

  /// Sem horário, guarda a data à meia-noite para comparar só o dia.
  static DateTime? _normalizeDue(DateTime? dueAt, bool hasTime) {
    if (dueAt == null || hasTime) return dueAt;
    return DateTime(dueAt.year, dueAt.month, dueAt.day);
  }
}
