import 'dart:math';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'recurrence.dart';

export 'recurrence.dart';

part 'database.g.dart';

/// Prioridade de uma task. A ordem importa: é salva como índice no banco.
enum TaskPriority { baixa, normal, alta }

final _random = Random.secure();

/// Código único (32 letras hexadecimais) que identifica um item em todos os
/// aparelhos. O `id` numérico é só deste aparelho; na sincronização vale o
/// [newSyncId].
String newSyncId() => List.generate(
  16,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

/// Código previsível derivado de outro: a próxima task de uma rotina recebe
/// sempre o mesmo código, mesmo se a anterior for concluída em dois
/// aparelhos antes de sincronizar (assim não vira duas).
String deriveSyncId(String parent, String salt) {
  String fnv(int seed) {
    // FNV-1a de 64 bits (os ints do Dart "dão a volta" no estouro).
    var h = 0xcbf29ce484222325 ^ seed;
    for (final c in '$parent/$salt'.codeUnits) {
      h ^= c;
      h *= 0x100000001b3;
    }
    return h.toUnsigned(64).toRadixString(16).padLeft(16, '0');
  }

  return fnv(1) + fnv(2);
}

/// Uma task da lista.
///
/// Pensada para crescer junto com o app:
/// - [dueAt] é o elo com a agenda: uma task com data aparece no calendário.
/// - [estimatedPomodoros] / [completedPomodoros] alimentam o pomodoro.
/// - as tags ficam na tabela [TaskTags], ligando [Tasks] a [Tags].
/// - [parentId] faz dela uma subtask de outra task (que pode ter as suas).
@DataClassName('Task')
@TableIndex(name: 'tasks_sync_id', columns: {#syncId}, unique: true)
@TableIndex(name: 'tasks_parent', columns: {#parentId})
class Tasks extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Código do item na sincronização (igual em todos os aparelhos).
  TextColumn get syncId => text().clientDefault(newSyncId)();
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

  /// Task "mãe": se não for nulo, esta é uma subtask dela. Uma subtask é
  /// uma task completa (data, tags, pomodoro, avisos, rotina). Sem chave
  /// estrangeira de propósito: quem apaga as subtasks junto é o
  /// [TaskRepository], deixando a marca de apagado de cada uma.
  IntColumn get parentId => integer().nullable()();

  /// Quando foi concluída. Nulo = pendente.
  DateTimeColumn get completedAt => dateTime().nullable()();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Tag com nome, usada em tasks, eventos e entradas do diário.
///
/// O nome não é `UNIQUE` no banco: dois aparelhos podem criar a mesma tag
/// antes de sincronizar, e a junção não pode quebrar por isso. O
/// [TagRepository] evita nomes repetidos ao criar e renomear.
@DataClassName('Tag')
@TableIndex(name: 'tags_sync_id', columns: {#syncId}, unique: true)
class Tags extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Código do item na sincronização (igual em todos os aparelhos).
  TextColumn get syncId => text().clientDefault(newSyncId)();
  TextColumn get name => text().withLength(min: 1, max: 50)();

  /// Cor ARGB (ex.: 0xFF4CAF50).
  IntColumn get color => integer().withDefault(const Constant(0xFF9E9E9E))();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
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
@TableIndex(name: 'events_sync_id', columns: {#syncId}, unique: true)
class Events extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Código do item na sincronização (igual em todos os aparelhos).
  TextColumn get syncId => text().clientDefault(newSyncId)();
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

/// Entrada do diário: um "bloco de notas" com data, para desabafos e rotina.
@DataClassName('DiaryEntry')
@TableIndex(name: 'diary_sync_id', columns: {#syncId}, unique: true)
class DiaryEntries extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Código do item na sincronização (igual em todos os aparelhos).
  TextColumn get syncId => text().clientDefault(newSyncId)();

  /// Texto livre. Pode ficar vazio enquanto está sendo escrito.
  TextColumn get body => text().withDefault(const Constant(''))();

  /// Dia (e hora) a que a entrada se refere. Começa como o momento em que
  /// foi criada, mas dá para mudar (escrever hoje sobre ontem).
  DateTimeColumn get writtenAt => dateTime()();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Ligação muitos-para-muitos entre entradas do diário e tags.
class DiaryTags extends Table {
  IntColumn get entryId =>
      integer().references(DiaryEntries, #id, onDelete: KeyAction.cascade)();
  IntColumn get tagId =>
      integer().references(Tags, #id, onDelete: KeyAction.cascade)();

  @override
  Set<Column> get primaryKey => {entryId, tagId};
}

/// Emoção que dá para marcar numa página do diário ("como eu estava").
///
/// Separada das tags de propósito: as tags organizam tasks e eventos; as
/// emoções são só do diário. O app já vem com algumas
/// ([AppDatabase.defaultEmotions]) e dá para criar, mudar e apagar.
@DataClassName('Emotion')
@TableIndex(name: 'emotions_sync_id', columns: {#syncId}, unique: true)
class Emotions extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Código do item na sincronização (igual em todos os aparelhos).
  TextColumn get syncId => text().clientDefault(newSyncId)();
  TextColumn get name => text().withLength(min: 1, max: 40)();

  /// Emoji que aparece antes do nome (vazio = só a bolinha da cor).
  TextColumn get emoji => text().withDefault(const Constant(''))();

  /// Cor ARGB.
  IntColumn get color => integer().withDefault(const Constant(0xFF5B7A99))();

  /// Ordem na lista (as novas vão para o fim).
  RealColumn get position => real().withDefault(const Constant(0))();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Emoções marcadas em cada página do diário.
class DiaryEmotions extends Table {
  IntColumn get entryId =>
      integer().references(DiaryEntries, #id, onDelete: KeyAction.cascade)();
  IntColumn get emotionId =>
      integer().references(Emotions, #id, onDelete: KeyAction.cascade)();

  @override
  Set<Column> get primaryKey => {entryId, emotionId};
}

// ---------------------------------------------------------------------------
// Quadros (estilo Trello): quadro → listas (colunas) → cartões.
//
// Sem chave estrangeira entre eles de propósito (como em `Tasks.parentId`):
// quem apaga os filhos junto é o [BoardRepository], deixando a marca de
// apagado de cada um para a sincronização. A ordem dentro de uma lista é um
// número real ([BoardCards.position]): mover um cartão muda só ele.
// ---------------------------------------------------------------------------

/// Um quadro: um projeto, com as suas colunas e etiquetas.
@DataClassName('Board')
@TableIndex(name: 'boards_sync_id', columns: {#syncId}, unique: true)
class Boards extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get syncId => text().clientDefault(newSyncId)();
  TextColumn get name => text().withLength(min: 1, max: 100)();

  /// Cor ARGB do quadro (faixa na lista de quadros e itens na agenda).
  IntColumn get color => integer().withDefault(const Constant(0xFF3F7FBF))();
  RealColumn get position => real().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Uma lista (coluna) de um quadro, como "A fazer", "Fazendo" e "Feito".
@DataClassName('BoardList')
@TableIndex(name: 'board_lists_sync_id', columns: {#syncId}, unique: true)
@TableIndex(name: 'board_lists_board', columns: {#boardId})
class BoardLists extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get syncId => text().clientDefault(newSyncId)();
  IntColumn get boardId => integer()();
  TextColumn get name => text().withLength(min: 1, max: 100)();
  RealColumn get position => real().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Etiqueta colorida de um quadro (cada quadro tem as suas; nome opcional).
@DataClassName('BoardLabel')
@TableIndex(name: 'board_labels_sync_id', columns: {#syncId}, unique: true)
class BoardLabels extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get syncId => text().clientDefault(newSyncId)();
  IntColumn get boardId => integer()();
  TextColumn get name => text().withDefault(const Constant(''))();
  IntColumn get color => integer()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Um cartão (uma demanda) dentro de uma lista.
@DataClassName('BoardCard')
@TableIndex(name: 'board_cards_sync_id', columns: {#syncId}, unique: true)
@TableIndex(name: 'board_cards_list', columns: {#listId})
@TableIndex(name: 'board_cards_due', columns: {#dueAt})
class BoardCards extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get syncId => text().clientDefault(newSyncId)();
  IntColumn get listId => integer()();
  TextColumn get title => text().withLength(min: 1, max: 300)();
  TextColumn get description => text().withDefault(const Constant(''))();
  RealColumn get position => real().withDefault(const Constant(0))();

  /// Data de entrega (prazo). Nulo = sem prazo.
  DateTimeColumn get dueAt => dateTime().nullable()();
  BoolColumn get dueHasTime => boolean().withDefault(const Constant(true))();

  /// Entrega marcada como feita.
  BoolColumn get dueDone => boolean().withDefault(const Constant(false))();

  /// Lembrete: quantos minutos antes da entrega avisar. Nulo = sem aviso.
  IntColumn get reminderMinutes => integer().nullable()();

  /// Capa: uma cor ARGB ou um anexo de imagem ([CardAttachments.id]).
  IntColumn get coverColor => integer().nullable()();
  IntColumn get coverAttachmentId => integer().nullable()();

  /// Task ligada ao cartão (para usar o pomodoro, subtasks etc.).
  IntColumn get taskId => integer().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Etiquetas de cada cartão. Viajam junto com o cartão na sincronização.
class BoardCardLabels extends Table {
  IntColumn get cardId =>
      integer().references(BoardCards, #id, onDelete: KeyAction.cascade)();
  IntColumn get labelId =>
      integer().references(BoardLabels, #id, onDelete: KeyAction.cascade)();

  @override
  Set<Column> get primaryKey => {cardId, labelId};
}

/// Checklist de um cartão (um cartão pode ter várias).
@DataClassName('CardChecklist')
@TableIndex(name: 'card_checklists_sync_id', columns: {#syncId}, unique: true)
class CardChecklists extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get syncId => text().clientDefault(newSyncId)();
  IntColumn get cardId => integer()();
  TextColumn get title => text().withLength(min: 1, max: 200)();
  RealColumn get position => real().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Item de uma checklist.
@DataClassName('ChecklistItem')
@TableIndex(name: 'checklist_items_sync_id', columns: {#syncId}, unique: true)
class ChecklistItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get syncId => text().clientDefault(newSyncId)();
  IntColumn get checklistId => integer()();
  TextColumn get content => text().withLength(min: 1, max: 500)();
  BoolColumn get done => boolean().withDefault(const Constant(false))();
  RealColumn get position => real().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Comentário num cartão.
@DataClassName('CardComment')
@TableIndex(name: 'card_comments_sync_id', columns: {#syncId}, unique: true)
class CardComments extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get syncId => text().clientDefault(newSyncId)();
  IntColumn get cardId => integer()();
  TextColumn get body => text().withLength(min: 1, max: 5000)();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Histórico: uma linha para cada mudança num cartão ("Moveu de A fazer
/// para Fazendo"). Nunca é editada.
@DataClassName('CardActivity')
@TableIndex(name: 'card_activities_sync_id', columns: {#syncId}, unique: true)
@TableIndex(name: 'card_activities_card', columns: {#cardId})
class CardActivities extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get syncId => text().clientDefault(newSyncId)();
  IntColumn get cardId => integer()();
  TextColumn get description => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Anexo de um cartão. O arquivo fica na pasta de anexos do app com o nome
/// `<syncId><extensão>` (ver `AttachmentStore`); aqui só o nome e o tamanho.
@DataClassName('CardAttachment')
@TableIndex(name: 'card_attachments_sync_id', columns: {#syncId}, unique: true)
class CardAttachments extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get syncId => text().clientDefault(newSyncId)();
  IntColumn get cardId => integer()();

  /// Nome original do arquivo (ex.: `orcamento.pdf`).
  TextColumn get name => text()();
  IntColumn get size => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Marca de apagado: lembra que um item (task, evento ou entrada do diário) foi apagado, para
/// que a sincronização apague também nos outros aparelhos em vez de trazer
/// o item de volta.
@DataClassName('Tombstone')
class SyncTombstones extends Table {
  TextColumn get syncId => text()();

  /// `task`, `event`, `diary`, `tag`, `emocao` ou uma parte dos quadros (`quadro`,
  /// `lista`, `etiqueta`, `cartao`, `checklist`, `item`, `comentario`,
  /// `historico`, `anexo`).
  TextColumn get kind => text()();
  DateTimeColumn get deletedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {syncId};
}

/// Ajustes do app (chave → valor), como a pasta de sincronização.
@DataClassName('Setting')
class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

@DriftDatabase(
  tables: [
    Tasks,
    Tags,
    TaskTags,
    Events,
    EventExceptions,
    EventTags,
    SyncTombstones,
    Settings,
    DiaryEntries,
    DiaryTags,
    Emotions,
    DiaryEmotions,
    Boards,
    BoardLists,
    BoardLabels,
    BoardCards,
    BoardCardLabels,
    CardChecklists,
    ChecklistItems,
    CardComments,
    CardActivities,
    CardAttachments,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'tdah_app'));

  @override
  int get schemaVersion => 8;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _seedEmotions();
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        // Agenda: eventos e rotina nas tasks. Só adiciona, nada é apagado.
        await m.addColumn(tasks, tasks.recurrence);
        await m.addColumn(tasks, tasks.repeatedFromId);
        await m.createTable(events);
        await m.createTable(eventExceptions);
        await m.createTable(eventTags);
      }
      if (from < 3) {
        // Sincronização: código único para cada task/evento já existente,
        // marcas de apagado e ajustes. Só adiciona, nada é apagado.
        // Vindo da versão 1, `events` acabou de ser criada acima já com a
        // coluna nova.
        for (final table in ['tasks', if (from >= 2) 'events']) {
          await customStatement(
            "ALTER TABLE $table ADD COLUMN sync_id TEXT NOT NULL DEFAULT ''",
          );
          await customStatement(
            'UPDATE $table SET sync_id = lower(hex(randomblob(16)))',
          );
        }
        await m.createIndex(tasksSyncId);
        await m.createIndex(eventsSyncId);
        await m.createTable(syncTombstones);
        await m.createTable(settings);
      }
      if (from < 4) {
        // Diário. Só adiciona, nada é apagado.
        await m.createTable(diaryEntries);
        await m.createIndex(diarySyncId);
      }
      if (from < 5) {
        // Tags: código de sincronização, datas e ligação com o diário. A
        // tabela é refeita (para tirar o UNIQUE do nome) copiando as tags
        // que já existem; nada é apagado.
        await customStatement('DROP INDEX IF EXISTS tags_sync_id');
        await m.alterTable(
          TableMigration(
            tags,
            columnTransformer: {
              tags.syncId: const CustomExpression<String>(
                'lower(hex(randomblob(16)))',
              ),
            },
            newColumns: [tags.syncId, tags.createdAt, tags.updatedAt],
          ),
        );
        await m.createIndex(tagsSyncId);
        await m.createTable(diaryTags);
      }
      if (from < 6) {
        // Subtasks: só uma coluna nova (vazia = task normal). Nada é apagado.
        await m.addColumn(tasks, tasks.parentId);
        await m.createIndex(tasksParent);
      }
      if (from < 7) {
        // Quadros (estilo Trello). Só tabelas novas; nada é apagado.
        for (final TableInfo<Table, dynamic> t in [
          boards,
          boardLists,
          boardLabels,
          boardCards,
          boardCardLabels,
          cardChecklists,
          checklistItems,
          cardComments,
          cardActivities,
          cardAttachments,
        ]) {
          await m.createTable(t);
        }
        for (final i in [
          boardsSyncId,
          boardListsSyncId,
          boardListsBoard,
          boardLabelsSyncId,
          boardCardsSyncId,
          boardCardsList,
          boardCardsDue,
          cardChecklistsSyncId,
          checklistItemsSyncId,
          cardCommentsSyncId,
          cardActivitiesSyncId,
          cardActivitiesCard,
          cardAttachmentsSyncId,
        ]) {
          // Robusto se a migração for repetida pela metade.
          await customStatement('DROP INDEX IF EXISTS ${i.entityName}');
          await m.createIndex(i);
        }
      }
      if (from < 8) {
        // Emoções do diário, separadas das tags. Só adiciona: as ligações
        // antigas do diário com tags ficam guardadas (só não aparecem mais).
        await m.createTable(emotions);
        await customStatement('DROP INDEX IF EXISTS emotions_sync_id');
        await m.createIndex(emotionsSyncId);
        await m.createTable(diaryEmotions);
        await _seedEmotions();
        await _emotionsFromDiaryTags();
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  /// Emoções que já vêm no app: nome, emoji e cor.
  static const defaultEmotions = <(String, String, int)>[
    ('Alegria', '😊', 0xFFE0A100),
    ('Gratidão', '🙏', 0xFF2E9E6A),
    ('Calma', '😌', 0xFF2E9E8F),
    ('Animação', '🤩', 0xFFD45D8C),
    ('Orgulho', '💪', 0xFF3F7FBF),
    ('Cansaço', '😴', 0xFF6D7A86),
    ('Ansiedade', '😰', 0xFF8E5BC9),
    ('Tristeza', '😢', 0xFF5B7A99),
    ('Medo', '😨', 0xFF8E5BC9),
    ('Solidão', '🥺', 0xFF5B7A99),
    ('Frustração', '😤', 0xFF8D6E63),
    ('Raiva', '😠', 0xFFE5533D),
  ];

  /// Data das emoções que vêm no app: antiga de propósito, para qualquer
  /// mudança feita pela pessoa (ou apagar) vencer na sincronização.
  static final defaultEmotionsDate = DateTime.utc(2026);

  /// Código de sincronização de uma emoção pelo nome: o mesmo em todos os
  /// aparelhos (assim as que vêm no app não viram duplicadas).
  static String emotionSyncId(String name) =>
      deriveSyncId('emocao', name.trim().toLowerCase());

  Future<void> _seedEmotions() async {
    for (final (i, (name, emoji, color)) in defaultEmotions.indexed) {
      await into(emotions).insert(
        EmotionsCompanion.insert(
          syncId: Value(emotionSyncId(name)),
          name: name,
          emoji: Value(emoji),
          color: Value(color),
          position: Value(i.toDouble()),
          createdAt: Value(defaultEmotionsDate),
          updatedAt: Value(defaultEmotionsDate),
        ),
        mode: InsertMode.insertOrIgnore,
      );
    }
  }

  /// Quem já usava tags no diário: cada tag de uma página vira uma emoção
  /// com o mesmo nome e cor (ou a emoção do app com esse nome), e a página
  /// fica com ela. As tags continuam existindo nas tasks e eventos.
  Future<void> _emotionsFromDiaryTags() async {
    final used = await customSelect(
      'SELECT DISTINCT t.id AS id, t.name AS name, t.color AS color, '
      't.updated_at AS updated_at FROM tags t '
      'JOIN diary_tags d ON d.tag_id = t.id',
    ).get();
    var position = defaultEmotions.length.toDouble();
    for (final r in used) {
      final name = r.read<String>('name').trim();
      final syncId = emotionSyncId(name);
      var emotion = await (select(
        emotions,
      )..where((e) => e.syncId.equals(syncId))).getSingleOrNull();
      if (emotion == null) {
        final stamp = r.read<DateTime>('updated_at');
        await into(emotions).insert(
          EmotionsCompanion.insert(
            syncId: Value(syncId),
            name: name.length > 40 ? name.substring(0, 40) : name,
            color: Value(r.read<int>('color')),
            position: Value(position++),
            createdAt: Value(stamp),
            updatedAt: Value(stamp),
          ),
        );
        emotion = await (select(
          emotions,
        )..where((e) => e.syncId.equals(syncId))).getSingle();
      }
      await customStatement(
        'INSERT OR IGNORE INTO diary_emotions (entry_id, emotion_id) '
        'SELECT entry_id, ? FROM diary_tags WHERE tag_id = ?',
        [emotion.id, r.read<int>('id')],
      );
    }
  }

  /// Lê um ajuste salvo.
  Future<String?> getSetting(String key) async => (await (select(
    settings,
  )..where((s) => s.key.equals(key))).getSingleOrNull())?.value;

  /// Salva um ajuste; `null` apaga.
  Future<void> setSetting(String key, String? value) async {
    if (value == null) {
      await (delete(settings)..where((s) => s.key.equals(key))).go();
    } else {
      await into(settings).insertOnConflictUpdate(
        SettingsCompanion.insert(key: key, value: value),
      );
    }
  }

  /// Registra que o item [syncId] foi apagado em [at].
  Future<void> markDeleted(String syncId, String kind, DateTime at) =>
      into(syncTombstones).insertOnConflictUpdate(
        SyncTombstonesCompanion.insert(
          syncId: syncId,
          kind: kind,
          deletedAt: at,
        ),
      );

  /// Item voltou (desfazer ou recriado): tira a marca de apagado e devolve
  /// um `updatedAt` que vence a marca nos outros aparelhos.
  Future<DateTime> unmarkDeleted(String syncId, DateTime now) async {
    final tomb = await (select(
      syncTombstones,
    )..where((t) => t.syncId.equals(syncId))).getSingleOrNull();
    if (tomb == null) return now;
    await (delete(syncTombstones)..where((t) => t.syncId.equals(syncId))).go();
    // O banco guarda segundos: garante que fique depois da marca.
    final min = tomb.deletedAt.add(const Duration(seconds: 1));
    return now.isBefore(min) ? min : now;
  }
}
