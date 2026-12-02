import 'package:drift/drift.dart';

import 'board_repository.dart';
import 'database.dart';
import 'task_repository.dart';

/// Uma linha da agenda num dia: ocorrência de evento ou task.
sealed class AgendaItem {
  const AgendaItem();

  /// Quando começa. Itens de dia inteiro ficam à meia-noite.
  DateTime get start;
  bool get allDay;
  String get title;
}

/// Ocorrência de um [Event] num dia (eventos repetidos geram várias).
class EventOccurrence extends AgendaItem {
  const EventOccurrence(this.event, this.start);

  final Event event;
  @override
  final DateTime start;

  DateTime get end => start.add(Duration(minutes: event.durationMinutes));
  @override
  bool get allDay => event.allDay;
  @override
  String get title => event.title;
  bool get repeats => event.recurrence != null;
}

/// Task no calendário.
///
/// [projected] = próxima ocorrência prevista de uma task de rotina; ela só
/// vira uma task de verdade quando a atual for concluída.
class TaskOccurrence extends AgendaItem {
  const TaskOccurrence(this.task, this.start, {this.projected = false});

  final Task task;
  @override
  final DateTime start;
  final bool projected;

  @override
  bool get allDay => !task.dueHasTime;
  @override
  String get title => task.title;
  bool get done => !projected && task.completedAt != null;
}

/// Cartão de um quadro com data de entrega (sem task ligada: com task, a
/// agenda mostra a task).
class CardOccurrence extends AgendaItem {
  const CardOccurrence(this.due);

  final DueCard due;
  BoardCard get card => due.card;
  @override
  DateTime get start => due.card.dueAt!;
  @override
  bool get allDay => !due.card.dueHasTime;
  @override
  String get title => due.card.title;
  bool get done => due.card.dueDone;
}

/// Como apagar um evento que se repete.
enum DeleteScope {
  /// Só a ocorrência escolhida.
  thisOne,

  /// A escolhida e as seguintes (a série termina no dia anterior).
  thisAndFollowing,

  /// O evento inteiro.
  all,
}

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

/// Eventos da agenda e a visão do calendário (eventos + tasks).
class AgendaRepository {
  AgendaRepository(
    this._db,
    this._tasks, {
    DateTime Function()? clock,
    BoardRepository? boards,
  }) : _clock = clock ?? DateTime.now,
       boards = boards ?? BoardRepository(_db, _tasks, clock: clock);

  final AppDatabase _db;
  final TaskRepository _tasks;
  final DateTime Function() _clock;

  TaskRepository get tasks => _tasks;

  /// Quadros: cartões com entrega também aparecem na agenda.
  final BoardRepository boards;

  /// Itens de cada dia em `[from, to)`, já ordenados (dia inteiro primeiro,
  /// depois por horário). Atualiza sozinho quando eventos ou tasks mudam.
  Stream<Map<DateTime, List<AgendaItem>>> watchRange(
    DateTime from,
    DateTime to,
  ) async* {
    yield await loadRange(from, to);
    final updates = _db.tableUpdates(
      TableUpdateQuery.onAllTables([
        _db.events,
        _db.eventExceptions,
        _db.tasks,
        _db.boards,
        _db.boardLists,
        _db.boardCards,
      ]),
    );
    await for (final _ in updates) {
      yield await loadRange(from, to);
    }
  }

  Future<Map<DateTime, List<AgendaItem>>> loadRange(
    DateTime from,
    DateTime to,
  ) async {
    final items = <AgendaItem>[];

    // Eventos: os únicos que caem no intervalo e todos os repetidos que
    // começaram antes do fim dele.
    final events =
        await (_db.select(_db.events)..where(
              (e) =>
                  e.startAt.isSmallerThanValue(to) &
                  (e.recurrence.isNotNull() |
                      e.startAt.isBiggerOrEqualValue(dayOf(from))),
            ))
            .get();
    final skipped = await _exceptionsFor(events.map((e) => e.id));

    for (final e in events) {
      final rule = e.recurrence;
      if (rule == null) {
        if (!e.startAt.isBefore(from)) items.add(EventOccurrence(e, e.startAt));
        continue;
      }
      final skip = skipped[e.id] ?? const <DateTime>{};
      for (final d in rule.occurrences(e.startAt, from: from, to: to)) {
        if (!skip.contains(dayOf(d))) items.add(EventOccurrence(e, d));
      }
    }

    // Tasks com data, e as próximas ocorrências das tasks de rotina.
    for (final t in await _tasks.between(from, to)) {
      final due = t.dueAt!;
      if (!due.isBefore(from) && due.isBefore(to)) {
        items.add(TaskOccurrence(t, due));
      }
      final rule = t.recurrence;
      if (rule != null && t.completedAt == null) {
        final start = DateTime(due.year, due.month, due.day + 1);
        for (final d in rule.occurrences(
          due,
          from: start.isAfter(from) ? start : from,
          to: to,
        )) {
          items.add(TaskOccurrence(t, d, projected: true));
        }
      }
    }

    // Cartões dos quadros com data de entrega.
    for (final d in await boards.dueBetween(dayOf(from), to)) {
      if (!d.card.dueAt!.isBefore(from)) items.add(CardOccurrence(d));
    }

    final byDay = <DateTime, List<AgendaItem>>{};
    for (final item in items) {
      (byDay[dayOf(item.start)] ??= []).add(item);
    }
    for (final list in byDay.values) {
      list.sort(compareItems);
    }
    return byDay;
  }

  static int compareItems(AgendaItem a, AgendaItem b) {
    if (a.allDay != b.allDay) return a.allDay ? -1 : 1;
    final c = a.start.compareTo(b.start);
    if (c != 0) return c;
    // Eventos antes de tasks no mesmo horário.
    int rank(AgendaItem i) => switch (i) {
      EventOccurrence() => 0,
      TaskOccurrence() => 1,
      CardOccurrence() => 2,
    };
    final r = rank(a).compareTo(rank(b));
    if (r != 0) return r;
    return a.title.compareTo(b.title);
  }

  Future<Map<int, Set<DateTime>>> _exceptionsFor(Iterable<int> ids) async {
    final list = ids.toList();
    if (list.isEmpty) return {};
    final rows = await (_db.select(
      _db.eventExceptions,
    )..where((x) => x.eventId.isIn(list))).get();
    final map = <int, Set<DateTime>>{};
    for (final r in rows) {
      (map[r.eventId] ??= {}).add(dayOf(r.day));
    }
    return map;
  }

  Future<Event?> getEvent(int id) =>
      (_db.select(_db.events)..where((e) => e.id.equals(id))).getSingleOrNull();

  Future<int> addEvent({
    required String title,
    String? notes,
    required DateTime startAt,
    int durationMinutes = 60,
    bool allDay = false,
    int? color,
    Recurrence? recurrence,
  }) {
    final now = _clock();
    return _db
        .into(_db.events)
        .insert(
          EventsCompanion.insert(
            title: title.trim(),
            notes: Value(_blankToNull(notes)),
            startAt: allDay ? dayOf(startAt) : startAt,
            durationMinutes: Value(durationMinutes < 1 ? 1 : durationMinutes),
            allDay: Value(allDay),
            color: color == null ? const Value.absent() : Value(color),
            recurrence: Value(recurrence),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
  }

  /// Salva mudanças no evento (vale para a série inteira).
  Future<void> saveEvent(Event event) {
    final fixed = event.copyWith(
      title: event.title.trim(),
      notes: Value(_blankToNull(event.notes)),
      startAt: event.allDay ? dayOf(event.startAt) : event.startAt,
      durationMinutes: event.durationMinutes < 1 ? 1 : event.durationMinutes,
      updatedAt: _clock(),
    );
    return _db.update(_db.events).replace(fixed);
  }

  /// Apaga um evento. Para eventos repetidos, [occurrence] diz qual
  /// ocorrência foi escolhida e [scope] quanto da série apagar.
  Future<void> deleteEvent(
    Event event, {
    DateTime? occurrence,
    DeleteScope scope = DeleteScope.all,
  }) async {
    final rule = event.recurrence;
    if (rule == null || occurrence == null || scope == DeleteScope.all) {
      await _deleteRow(event);
      return;
    }
    final day = dayOf(occurrence);
    switch (scope) {
      case DeleteScope.thisOne:
        await _db.transaction(() async {
          await _db
              .into(_db.eventExceptions)
              .insert(
                EventExceptionsCompanion.insert(eventId: event.id, day: day),
                mode: InsertMode.insertOrIgnore,
              );
          await _touch(event.id);
        });
      case DeleteScope.thisAndFollowing:
        if (!day.isAfter(dayOf(event.startAt))) {
          // Escolheu a primeira: é o mesmo que apagar tudo.
          await _deleteRow(event);
          return;
        }
        final until = DateTime(day.year, day.month, day.day - 1);
        await saveEvent(
          event.copyWith(recurrence: Value(rule.copyWith(until: () => until))),
        );
      case DeleteScope.all:
        break;
    }
  }

  /// Apaga o evento e deixa a marca de apagado para a sincronização.
  Future<void> _deleteRow(Event event) => _db.transaction(() async {
    final now = _clock();
    await (_db.delete(_db.events)..where((e) => e.id.equals(event.id))).go();
    await _db.markDeleted(
      event.syncId,
      'event',
      event.updatedAt.isAfter(now) ? event.updatedAt : now,
    );
  });

  /// Os dias pulados viajam junto com o evento na sincronização, então
  /// mudar um deles conta como mudar o evento.
  Future<void> _touch(int eventId) =>
      (_db.update(_db.events)..where((e) => e.id.equals(eventId))).write(
        EventsCompanion(updatedAt: Value(_clock())),
      );

  /// Recoloca um evento apagado (para o "Desfazer").
  Future<void> restoreEvent(Event event) => _db.transaction(() async {
    final stamp = await _db.unmarkDeleted(event.syncId, _clock());
    await _db
        .into(_db.events)
        .insert(
          event.copyWith(updatedAt: stamp),
          mode: InsertMode.insertOrReplace,
        );
  });

  /// Desfaz um "só este".
  Future<void> unskip(int eventId, DateTime occurrence) =>
      _db.transaction(() async {
        await (_db.delete(_db.eventExceptions)..where(
              (x) =>
                  x.eventId.equals(eventId) & x.day.equals(dayOf(occurrence)),
            ))
            .go();
        await _touch(eventId);
      });

  static String? _blankToNull(String? s) =>
      (s == null || s.trim().isEmpty) ? null : s.trim();
}
