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

/// Único ponto de acesso às tasks. As telas não falam com o banco direto.
class TaskRepository {
  TaskRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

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
  /// Task de rotina: ao concluir, nasce uma nova task pendente na próxima
  /// data da regra (a concluída fica no histórico). Ao desmarcar, essa
  /// próxima é removida se ainda estiver pendente, para não duplicar.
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
        await _db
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
                createdAt: Value(now),
                updatedAt: Value(stamp),
              ),
            );
      } else {
        final spawned =
            await (_db.select(_db.tasks)..where(
                  (t) => t.repeatedFromId.equals(id) & t.completedAt.isNull(),
                ))
                .get();
        for (final s in spawned) {
          await _deleteRow(s, now);
        }
      }
    });
  }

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

  Future<void> delete(int id) => _db.transaction(() async {
    final task = await getById(id);
    if (task != null) await _deleteRow(task, _clock());
  });

  /// Apaga e deixa a marca de apagado para a sincronização.
  Future<void> _deleteRow(Task task, DateTime now) async {
    await (_db.delete(_db.tasks)..where((t) => t.id.equals(task.id))).go();
    await _db.markDeleted(
      task.syncId,
      'task',
      task.updatedAt.isAfter(now) ? task.updatedAt : now,
    );
  }

  /// Recoloca uma task apagada (para o "Desfazer").
  Future<void> restore(Task task) => _db.transaction(() async {
    final stamp = await _db.unmarkDeleted(task.syncId, _clock());
    await _db
        .into(_db.tasks)
        .insert(
          task.copyWith(updatedAt: stamp),
          mode: InsertMode.insertOrReplace,
        );
  });

  static String? _blankToNull(String? s) =>
      (s == null || s.trim().isEmpty) ? null : s.trim();

  /// Sem horário, guarda a data à meia-noite para comparar só o dia.
  static DateTime? _normalizeDue(DateTime? dueAt, bool hasTime) {
    if (dueAt == null || hasTime) return dueAt;
    return DateTime(dueAt.year, dueAt.month, dueAt.day);
  }
}
