import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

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

@DriftDatabase(tables: [Tasks, Tags, TaskTags])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'tdah_app'));

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
