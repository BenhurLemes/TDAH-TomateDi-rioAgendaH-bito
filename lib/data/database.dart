import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'recurrence.dart';

export 'recurrence.dart';

part 'database.g.dart';

/// Prioridade de uma task. A ordem importa: é salva como índice no banco.
enum TaskPriority { baixa, normal, alta }

/// Uma task da lista.
///
/// Pensada para crescer junto com o app:
/// - [dueAt] é o elo com a agenda: uma task com data aparece no calendário.
/// - [estimatedPomodoros] / [completedPomodoros] alimentam o pomodoro.
/// - as tags ficam na tabela [TaskTags], ligando [Tasks] a [Tags].
@DataClassName('Task')
class Tasks extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get title => text().withLength(min: 1, max: 200)();
  TextColumn get notes => text().nullable()();
  IntColumn get priority => intEnum<TaskPriority>().withDefault(
    Constant(TaskPriority.normal.index),
  )();

  /// Data (e talvez horário) em que a task deve ser feita. Nulo = sem data.
  DateTimeColumn get dueAt => dateTime().nullable()();

  /// Se `false`, só o dia de [dueAt] importa (task "o dia todo").
  BoolColumn get dueHasTime => boolean().withDefault(const Constant(false))();

  IntColumn get estimatedPomodoros =>
      integer().withDefault(const Constant(0))();
  IntColumn get completedPomodoros =>
      integer().withDefault(const Constant(0))();

  /// Rotina: se não for nulo, ao concluir a task nasce a próxima ocorrência
  /// (uma nova linha) na data seguinte da regra.
  TextColumn get recurrence =>
      text().nullable().map(const RecurrenceConverter())();

  /// De qual task concluída esta nasceu (ocorrência anterior da rotina).
  /// Usado para desfazer a conclusão sem deixar uma duplicata.
  IntColumn get repeatedFromId => integer().nullable()();

  /// Quando foi concluída. Nulo = pendente.
  DateTimeColumn get completedAt => dateTime().nullable()();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Tag reutilizável por tasks e, no futuro, eventos e diário.
@DataClassName('Tag')
class Tags extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 50).unique()();

  /// Cor ARGB (ex.: 0xFF4CAF50).
  IntColumn get color => integer().withDefault(const Constant(0xFF9E9E9E))();
}

/// Ligação muitos-para-muitos entre tasks e tags.
class TaskTags extends Table {
  IntColumn get taskId =>
      integer().references(Tasks, #id, onDelete: KeyAction.cascade)();
  IntColumn get tagId =>
      integer().references(Tags, #id, onDelete: KeyAction.cascade)();

  @override
  Set<Column> get primaryKey => {taskId, tagId};
}

/// Compromisso/evento da agenda. Pode se repetir ([recurrence]).
@DataClassName('Event')
class Events extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get title => text().withLength(min: 1, max: 200)();
  TextColumn get notes => text().nullable()();

  /// Início da primeira ocorrência (a âncora da repetição).
  DateTimeColumn get startAt => dateTime()();

  /// Duração em minutos. Ignorada se [allDay].
  IntColumn get durationMinutes => integer().withDefault(const Constant(60))();

  /// Evento de dia inteiro: só o dia de [startAt] importa.
  BoolColumn get allDay => boolean().withDefault(const Constant(false))();

  /// Cor ARGB para o calendário.
  IntColumn get color => integer().withDefault(const Constant(0xFF3F7FBF))();

  TextColumn get recurrence =>
      text().nullable().map(const RecurrenceConverter())();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Ocorrência de um evento repetido que foi apagada ("só este").
class EventExceptions extends Table {
  IntColumn get eventId =>
      integer().references(Events, #id, onDelete: KeyAction.cascade)();

  /// Dia da ocorrência pulada, à meia-noite.
  DateTimeColumn get day => dateTime()();

  @override
  Set<Column> get primaryKey => {eventId, day};
}

/// Ligação muitos-para-muitos entre eventos e tags.
class EventTags extends Table {
  IntColumn get eventId =>
      integer().references(Events, #id, onDelete: KeyAction.cascade)();
  IntColumn get tagId =>
      integer().references(Tags, #id, onDelete: KeyAction.cascade)();

  @override
  Set<Column> get primaryKey => {eventId, tagId};
}

@DriftDatabase(
  tables: [Tasks, Tags, TaskTags, Events, EventExceptions, EventTags],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'tdah_app'));

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        // Agenda: eventos e rotina nas tasks. Só adiciona, nada é apagado.
        await m.addColumn(tasks, tasks.recurrence);
        await m.addColumn(tasks, tasks.repeatedFromId);
        await m.createTable(events);
        await m.createTable(eventExceptions);
        await m.createTable(eventTags);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
