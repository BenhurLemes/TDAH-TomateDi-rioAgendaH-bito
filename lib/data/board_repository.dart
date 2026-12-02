import 'dart:io';

import 'package:drift/drift.dart';

import 'attachment_store.dart';
import 'database.dart';
import 'task_repository.dart';

/// Cores das etiquetas e dos quadros (as seis primeiras são as etiquetas que
/// todo quadro novo já traz, sem nome, como no Trello).
const boardColors = <int>[
  0xFF2E9E6A, // verde
  0xFFE0A100, // amarelo
  0xFFE07B39, // laranja
  0xFFE5533D, // vermelho
  0xFF8E5BC9, // roxo
  0xFF3F7FBF, // azul
  0xFF2E9E8F, // verde-água
  0xFFD45D8C, // rosa
  0xFF8D6E63, // marrom
  0xFF6D7A86, // cinza
];

/// Opções de lembrete da entrega (minutos antes). `null` = sem aviso.
const reminderOptions = <int?>[null, 0, 5, 15, 60, 120, 1440, 2880];

String reminderLabel(int? minutes) => switch (minutes) {
  null => 'Sem lembrete',
  0 => 'Na hora da entrega',
  1440 => '1 dia antes',
  2880 => '2 dias antes',
  final m when m >= 60 => '${m ~/ 60} h antes',
  final m => '$m min antes',
};

/// Colunas de todo quadro novo.
const defaultListNames = ['A fazer', 'Fazendo', 'Feito'];

/// Um quadro na lista de quadros, com números para o resumo.
class BoardSummary {
  const BoardSummary(
    this.board, {
    required this.cards,
    required this.withDue,
    required this.overdue,
  });

  final Board board;
  final int cards;

  /// Cartões com prazo ainda não entregue.
  final int withDue;

  /// Desses, quantos já passaram do prazo.
  final int overdue;
}

/// Um cartão com o que a coluna mostra junto (etiquetas, contadores, capa).
class CardSummary {
  const CardSummary(
    this.card, {
    this.labels = const [],
    this.checkDone = 0,
    this.checkTotal = 0,
    this.comments = 0,
    this.attachments = 0,
    this.coverImage,
    this.task,
  });

  final BoardCard card;
  final List<BoardLabel> labels;
  final int checkDone;
  final int checkTotal;
  final int comments;
  final int attachments;

  /// Anexo usado como capa (se for imagem).
  final CardAttachment? coverImage;

  /// Task ligada (nula se não tiver ou se ela foi apagada).
  final Task? task;

  /// Entrega feita: marcada no cartão ou com a task ligada concluída.
  bool get done => card.dueDone || task?.completedAt != null;
}

class BoardColumn {
  const BoardColumn(this.list, this.cards);
  final BoardList list;
  final List<CardSummary> cards;
}

/// Um quadro aberto: colunas em ordem, com os cartões em ordem.
class BoardView {
  const BoardView(this.board, this.columns, this.labels);
  final Board board;
  final List<BoardColumn> columns;
  final List<BoardLabel> labels;
}

class ChecklistView {
  const ChecklistView(this.checklist, this.items);
  final CardChecklist checklist;
  final List<ChecklistItem> items;

  int get done => items.where((i) => i.done).length;
}

/// Tudo de um cartão, para a tela de detalhes.
class CardDetail {
  const CardDetail({
    required this.card,
    required this.board,
    required this.list,
    required this.lists,
    required this.boardLabels,
    required this.labelIds,
    required this.checklists,
    required this.comments,
    required this.activities,
    required this.attachments,
    this.task,
  });

  final BoardCard card;
  final Board board;
  final BoardList list;

  /// Colunas do quadro (para "Mover").
  final List<BoardList> lists;
  final List<BoardLabel> boardLabels;
  final Set<int> labelIds;
  final List<ChecklistView> checklists;

  /// Mais recentes primeiro.
  final List<CardComment> comments;

  /// Mais recentes primeiro.
  final List<CardActivity> activities;
  final List<CardAttachment> attachments;
  final Task? task;

  bool get done => card.dueDone || task?.completedAt != null;

  CardAttachment? get coverImage {
    final id = card.coverAttachmentId;
    if (id == null) return null;
    for (final a in attachments) {
      if (a.id == id) return a;
    }
    return null;
  }
}

/// Cartão com prazo, para a agenda e os avisos.
class DueCard {
  const DueCard(this.card, this.board, this.list);
  final BoardCard card;
  final Board board;
  final BoardList list;
}

/// Único ponto de acesso aos quadros, listas e cartões.
///
/// Toda mudança num cartão entra no histórico dele ([CardActivities]).
/// Apagar sempre por aqui: cada parte apagada deixa a sua marca para a
/// sincronização.
class BoardRepository {
  BoardRepository(
    this._db,
    this._tasks, {
    DateTime Function()? clock,
    AttachmentStore? files,
  }) : _clock = clock ?? DateTime.now,
       files = files ?? AttachmentStore();

  final AppDatabase _db;
  final TaskRepository _tasks;
  final DateTime Function() _clock;
  final AttachmentStore files;

  TaskRepository get tasks => _tasks;

  /// Avisa quando qualquer parte dos quadros muda (ou as tasks ligadas).
  Stream<void> get changes => _db
      .tableUpdates(
        TableUpdateQuery.onAllTables([
          _db.boards,
          _db.boardLists,
          _db.boardLabels,
          _db.boardCards,
          _db.boardCardLabels,
          _db.cardChecklists,
          _db.checklistItems,
          _db.cardComments,
          _db.cardActivities,
          _db.cardAttachments,
          _db.tasks,
        ]),
      )
      .map((_) {});

  Stream<T> _watch<T>(Future<T> Function() load) async* {
    yield await load();
    await for (final _ in changes) {
      yield await load();
    }
  }

  // -------------------------------------------------------------------------
  // Quadros
  // -------------------------------------------------------------------------

  Stream<List<BoardSummary>> watchBoards() => _watch(loadBoards);

  Future<List<BoardSummary>> loadBoards() async {
    final boards = await (_db.select(
      _db.boards,
    )..orderBy([(b) => OrderingTerm.asc(b.position)])).get();
    final lists = await _db.select(_db.boardLists).get();
    final boardOfList = {for (final l in lists) l.id: l.boardId};
    final cards = await _db.select(_db.boardCards).get();
    final done = await _doneTaskIds();
    final now = _clock();
    final count = <int, int>{};
    final withDue = <int, int>{};
    final overdue = <int, int>{};
    for (final c in cards) {
      final b = boardOfList[c.listId];
      if (b == null) continue;
      count[b] = (count[b] ?? 0) + 1;
      final due = c.dueAt;
      if (due == null || c.dueDone || done.contains(c.taskId)) continue;
      withDue[b] = (withDue[b] ?? 0) + 1;
      if (_dueMoment(c).isBefore(now)) overdue[b] = (overdue[b] ?? 0) + 1;
    }
    return [
      for (final b in boards)
        BoardSummary(
          b,
          cards: count[b.id] ?? 0,
          withDue: withDue[b.id] ?? 0,
          overdue: overdue[b.id] ?? 0,
        ),
    ];
  }

  /// Cria um quadro já com as colunas "A fazer", "Fazendo" e "Feito" e seis
  /// etiquetas coloridas sem nome.
  Future<int> addBoard(String name, {int? color}) => _db.transaction(() async {
    final now = _clock();
    final last =
        await (_db.select(_db.boards)
              ..orderBy([(b) => OrderingTerm.desc(b.position)])
              ..limit(1))
            .getSingleOrNull();
    final id = await _db
        .into(_db.boards)
        .insert(
          BoardsCompanion.insert(
            name: name.trim(),
            color: Value(color ?? boardColors[5]),
            position: Value((last?.position ?? 0) + 1),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
    for (final (i, n) in defaultListNames.indexed) {
      await _db
          .into(_db.boardLists)
          .insert(
            BoardListsCompanion.insert(
              boardId: id,
              name: n,
              position: Value(i + 1.0),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
    }
    for (final c in boardColors.take(6)) {
      await _db
          .into(_db.boardLabels)
          .insert(
            BoardLabelsCompanion.insert(
              boardId: id,
              color: c,
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
    }
    return id;
  });

  Future<Board?> getBoard(int id) =>
      (_db.select(_db.boards)..where((b) => b.id.equals(id))).getSingleOrNull();

  Future<void> updateBoard(int id, {String? name, int? color}) =>
      (_db.update(_db.boards)..where((b) => b.id.equals(id))).write(
        BoardsCompanion(
          name: name == null ? const Value.absent() : Value(name.trim()),
          color: color == null ? const Value.absent() : Value(color),
          updatedAt: Value(_clock()),
        ),
      );

  /// Apaga o quadro com todas as colunas, cartões e etiquetas.
  Future<void> deleteBoard(int id) => _db.transaction(() async {
    final board = await getBoard(id);
    if (board == null) return;
    final now = _clock();
    final lists = await (_db.select(
      _db.boardLists,
    )..where((l) => l.boardId.equals(id))).get();
    for (final l in lists) {
      await _deleteListRow(l, now);
    }
    final labels = await (_db.select(
      _db.boardLabels,
    )..where((l) => l.boardId.equals(id))).get();
    for (final l in labels) {
      await (_db.delete(_db.boardLabels)..where((x) => x.id.equals(l.id))).go();
      await _tomb(l.syncId, 'etiqueta', l.updatedAt, now);
    }
    await (_db.delete(_db.boards)..where((b) => b.id.equals(id))).go();
    await _tomb(board.syncId, 'quadro', board.updatedAt, now);
  });

  // -------------------------------------------------------------------------
  // Um quadro aberto
  // -------------------------------------------------------------------------

  Stream<BoardView?> watchBoard(int id) => _watch(() => loadBoard(id));

  Future<BoardView?> loadBoard(int id) async {
    final board = await getBoard(id);
    if (board == null) return null;
    final lists = await _listsOf(id);
    final labels = await _labelsOf(id);
    final labelById = {for (final l in labels) l.id: l};
    final listIds = [for (final l in lists) l.id];
    final cards = listIds.isEmpty
        ? const <BoardCard>[]
        : await (_db.select(_db.boardCards)
                ..where((c) => c.listId.isIn(listIds))
                ..orderBy([(c) => OrderingTerm.asc(c.position)]))
              .get();
    final cardIds = [for (final c in cards) c.id];

    final cardLabels = <int, List<BoardLabel>>{};
    final checkDone = <int, int>{};
    final checkTotal = <int, int>{};
    final comments = <int, int>{};
    final attachments = <int, int>{};
    final attachmentById = <int, CardAttachment>{};
    final taskById = <int, Task>{};
    if (cardIds.isNotEmpty) {
      for (final l in await (_db.select(
        _db.boardCardLabels,
      )..where((x) => x.cardId.isIn(cardIds))).get()) {
        final label = labelById[l.labelId];
        if (label != null) (cardLabels[l.cardId] ??= []).add(label);
      }
      final checklists = await (_db.select(
        _db.cardChecklists,
      )..where((x) => x.cardId.isIn(cardIds))).get();
      final cardOfChecklist = {for (final c in checklists) c.id: c.cardId};
      if (checklists.isNotEmpty) {
        for (final i
            in await (_db.select(_db.checklistItems)..where(
                  (x) => x.checklistId.isIn(cardOfChecklist.keys.toList()),
                ))
                .get()) {
          final card = cardOfChecklist[i.checklistId]!;
          checkTotal[card] = (checkTotal[card] ?? 0) + 1;
          if (i.done) checkDone[card] = (checkDone[card] ?? 0) + 1;
        }
      }
      for (final c in await (_db.select(
        _db.cardComments,
      )..where((x) => x.cardId.isIn(cardIds))).get()) {
        comments[c.cardId] = (comments[c.cardId] ?? 0) + 1;
      }
      for (final a in await (_db.select(
        _db.cardAttachments,
      )..where((x) => x.cardId.isIn(cardIds))).get()) {
        attachments[a.cardId] = (attachments[a.cardId] ?? 0) + 1;
        attachmentById[a.id] = a;
      }
      final taskIds = [
        for (final c in cards)
          if (c.taskId != null) c.taskId!,
      ];
      if (taskIds.isNotEmpty) {
        for (final t in await (_db.select(
          _db.tasks,
        )..where((t) => t.id.isIn(taskIds))).get()) {
          taskById[t.id] = t;
        }
      }
    }
    for (final l in cardLabels.values) {
      l.sort(
        (a, b) => _labelOrder(labels, a).compareTo(_labelOrder(labels, b)),
      );
    }

    final byList = <int, List<CardSummary>>{};
    for (final c in cards) {
      final cover = attachmentById[c.coverAttachmentId];
      (byList[c.listId] ??= []).add(
        CardSummary(
          c,
          labels: cardLabels[c.id] ?? const [],
          checkDone: checkDone[c.id] ?? 0,
          checkTotal: checkTotal[c.id] ?? 0,
          comments: comments[c.id] ?? 0,
          attachments: attachments[c.id] ?? 0,
          coverImage: cover != null && AttachmentStore.isImage(cover.name)
              ? cover
              : null,
          task: taskById[c.taskId],
        ),
      );
    }
    return BoardView(board, [
      for (final l in lists) BoardColumn(l, byList[l.id] ?? const []),
    ], labels);
  }

  static int _labelOrder(List<BoardLabel> all, BoardLabel l) => all.indexOf(l);

  Future<List<BoardList>> _listsOf(int boardId) =>
      (_db.select(_db.boardLists)
            ..where((l) => l.boardId.equals(boardId))
            ..orderBy([(l) => OrderingTerm.asc(l.position)]))
          .get();

  Future<List<BoardLabel>> _labelsOf(int boardId) =>
      (_db.select(_db.boardLabels)
            ..where((l) => l.boardId.equals(boardId))
            ..orderBy([(l) => OrderingTerm.asc(l.createdAt)]))
          .get();

  // -------------------------------------------------------------------------
  // Listas (colunas)
  // -------------------------------------------------------------------------

  Future<int> addList(int boardId, String name) async {
    final lists = await _listsOf(boardId);
    final now = _clock();
    return _db
        .into(_db.boardLists)
        .insert(
          BoardListsCompanion.insert(
            boardId: boardId,
            name: name.trim(),
            position: Value(lists.isEmpty ? 1 : lists.last.position + 1),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
  }

  Future<void> renameList(int listId, String name) =>
      (_db.update(_db.boardLists)..where((l) => l.id.equals(listId))).write(
        BoardListsCompanion(
          name: Value(name.trim()),
          updatedAt: Value(_clock()),
        ),
      );

  /// Muda a coluna de lugar no quadro ([index] na ordem nova).
  Future<void> moveList(int listId, int index) => _db.transaction(() async {
    final list = await _getList(listId);
    if (list == null) return;
    final others = [
      for (final l in await _listsOf(list.boardId))
        if (l.id != listId) l,
    ];
    final pos = await _positionAt(
      [for (final l in others) l.position],
      index,
      renumber: () async {
        for (final (i, l) in others.indexed) {
          await (_db.update(
            _db.boardLists,
          )..where((x) => x.id.equals(l.id))).write(
            BoardListsCompanion(
              position: Value(i + 1.0),
              updatedAt: Value(_clock()),
            ),
          );
        }
        return [for (var i = 0; i < others.length; i++) i + 1.0];
      },
    );
    await (_db.update(_db.boardLists)..where((l) => l.id.equals(listId))).write(
      BoardListsCompanion(position: Value(pos), updatedAt: Value(_clock())),
    );
  });

  /// Apaga a coluna com os cartões dela.
  Future<void> deleteList(int listId) => _db.transaction(() async {
    final list = await _getList(listId);
    if (list != null) await _deleteListRow(list, _clock());
  });

  Future<BoardList?> _getList(int id) => (_db.select(
    _db.boardLists,
  )..where((l) => l.id.equals(id))).getSingleOrNull();

  Future<void> _deleteListRow(BoardList list, DateTime now) async {
    final cards = await (_db.select(
      _db.boardCards,
    )..where((c) => c.listId.equals(list.id))).get();
    for (final c in cards) {
      await _deleteCardRow(c, now);
    }
    await (_db.delete(_db.boardLists)..where((l) => l.id.equals(list.id))).go();
    await _tomb(list.syncId, 'lista', list.updatedAt, now);
  }

  // -------------------------------------------------------------------------
  // Etiquetas
  // -------------------------------------------------------------------------

  Future<int> addLabel(int boardId, {String name = '', required int color}) {
    final now = _clock();
    return _db
        .into(_db.boardLabels)
        .insert(
          BoardLabelsCompanion.insert(
            boardId: boardId,
            name: Value(name.trim()),
            color: color,
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
  }

  Future<void> updateLabel(
    int id, {
    required String name,
    required int color,
  }) => (_db.update(_db.boardLabels)..where((l) => l.id.equals(id))).write(
    BoardLabelsCompanion(
      name: Value(name.trim()),
      color: Value(color),
      updatedAt: Value(_clock()),
    ),
  );

  /// Apaga a etiqueta do quadro (sai de todos os cartões).
  Future<void> deleteLabel(int id) => _db.transaction(() async {
    final label = await (_db.select(
      _db.boardLabels,
    )..where((l) => l.id.equals(id))).getSingleOrNull();
    if (label == null) return;
    final now = _clock();
    // Os cartões que usavam a etiqueta mudam (a lista de etiquetas viaja
    // junto com o cartão na sincronização).
    final users = await (_db.select(
      _db.boardCardLabels,
    )..where((x) => x.labelId.equals(id))).get();
    for (final u in users) {
      await _touchCard(u.cardId);
    }
    await (_db.delete(_db.boardLabels)..where((l) => l.id.equals(id))).go();
    await _tomb(label.syncId, 'etiqueta', label.updatedAt, now);
  });

  /// Liga ou desliga uma etiqueta no cartão.
  Future<void> toggleCardLabel(
    int cardId,
    int labelId,
  ) => _db.transaction(() async {
    final label = await (_db.select(
      _db.boardLabels,
    )..where((l) => l.id.equals(labelId))).getSingleOrNull();
    if (label == null) return;
    final existing =
        await (_db.select(_db.boardCardLabels)..where(
              (x) => x.cardId.equals(cardId) & x.labelId.equals(labelId),
            ))
            .getSingleOrNull();
    final name = label.name.isEmpty ? 'sem nome' : '"${label.name}"';
    if (existing == null) {
      await _db
          .into(_db.boardCardLabels)
          .insert(
            BoardCardLabelsCompanion.insert(cardId: cardId, labelId: labelId),
          );
      await _log(cardId, 'Pôs a etiqueta $name');
    } else {
      await (_db.delete(_db.boardCardLabels)
            ..where((x) => x.cardId.equals(cardId) & x.labelId.equals(labelId)))
          .go();
      await _log(cardId, 'Tirou a etiqueta $name');
    }
    await _touchCard(cardId);
  });

  // -------------------------------------------------------------------------
  // Cartões
  // -------------------------------------------------------------------------

  Future<BoardCard?> getCard(int id) => (_db.select(
    _db.boardCards,
  )..where((c) => c.id.equals(id))).getSingleOrNull();

  Future<List<BoardCard>> _cardsOf(int listId) =>
      (_db.select(_db.boardCards)
            ..where((c) => c.listId.equals(listId))
            ..orderBy([(c) => OrderingTerm.asc(c.position)]))
          .get();

  /// Cria um cartão no fim da coluna.
  Future<int> addCard(int listId, String title) => _db.transaction(() async {
    final list = await _getList(listId);
    final cards = await _cardsOf(listId);
    final now = _clock();
    final id = await _db
        .into(_db.boardCards)
        .insert(
          BoardCardsCompanion.insert(
            listId: listId,
            title: title.trim(),
            position: Value(cards.isEmpty ? 1 : cards.last.position + 1),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
    await _log(id, 'Criou o cartão em ${list?.name ?? 'uma lista'}');
    return id;
  });

  /// Leva o cartão para a coluna [listId], na posição [index] (contada sem
  /// o próprio cartão).
  Future<void> moveCard(int cardId, int listId, int index) =>
      _db.transaction(() async {
        final card = await getCard(cardId);
        if (card == null) return;
        final others = [
          for (final c in await _cardsOf(listId))
            if (c.id != cardId) c,
        ];
        final pos = await _positionAt(
          [for (final c in others) c.position],
          index,
          renumber: () async {
            for (final (i, c) in others.indexed) {
              await (_db.update(
                _db.boardCards,
              )..where((x) => x.id.equals(c.id))).write(
                BoardCardsCompanion(
                  position: Value(i + 1.0),
                  updatedAt: Value(_clock()),
                ),
              );
            }
            return [for (var i = 0; i < others.length; i++) i + 1.0];
          },
        );
        await (_db.update(
          _db.boardCards,
        )..where((c) => c.id.equals(cardId))).write(
          BoardCardsCompanion(
            listId: Value(listId),
            position: Value(pos),
            updatedAt: Value(_clock()),
          ),
        );
        if (card.listId != listId) {
          final from = await _getList(card.listId);
          final to = await _getList(listId);
          await _log(
            cardId,
            'Moveu de ${from?.name ?? '?'} para ${to?.name ?? '?'}',
          );
        }
      });

  /// Posição (número real) para entrar no lugar [index] de [positions].
  /// Se não couber mais nada entre dois vizinhos, renumera a coluna antes.
  Future<double> _positionAt(
    List<double> positions,
    int index, {
    required Future<List<double>> Function() renumber,
  }) async {
    var p = positions;
    final i = index.clamp(0, p.length);
    double between() {
      final before = i > 0 ? p[i - 1] : null;
      final after = i < p.length ? p[i] : null;
      if (before == null && after == null) return 1;
      if (before == null) return after! - 1;
      if (after == null) return before + 1;
      return (before + after) / 2;
    }

    var pos = between();
    final tight =
        (i > 0 && (pos - p[i - 1]).abs() < 1e-6) ||
        (i < p.length && (p[i] - pos).abs() < 1e-6);
    if (tight) {
      p = await renumber();
      pos = between();
    }
    return pos;
  }

  Future<void> renameCard(int cardId, String title) async {
    final card = await getCard(cardId);
    if (card == null || card.title == title.trim()) return;
    await _db.transaction(() async {
      await _writeCard(cardId, BoardCardsCompanion(title: Value(title.trim())));
      await _log(cardId, 'Mudou o título para "${title.trim()}"');
    });
  }

  Future<void> setDescription(int cardId, String text) async {
    final card = await getCard(cardId);
    if (card == null || card.description == text) return;
    await _db.transaction(() async {
      await _writeCard(cardId, BoardCardsCompanion(description: Value(text)));
      // Salva ao digitar: um registro só por "sessão" de edição (se a
      // última linha do histórico já é esta, não repete).
      final last = await _lastActivity(cardId);
      const msg = 'Editou a descrição';
      final recent =
          last != null &&
          last.description == msg &&
          _clock().difference(last.createdAt) < const Duration(minutes: 10);
      if (!recent) await _log(cardId, msg);
    });
  }

  /// Muda a entrega. Com task ligada, a data dela muda junto.
  Future<void> setDue(
    int cardId,
    DateTime? due, {
    bool hasTime = true,
    int? reminderMinutes,
  }) => _db.transaction(() async {
    final card = await getCard(cardId);
    if (card == null) return;
    final fixed = due == null
        ? null
        : hasTime
        ? DateTime(due.year, due.month, due.day, due.hour, due.minute)
        : DateTime(due.year, due.month, due.day);
    await _writeCard(
      cardId,
      BoardCardsCompanion(
        dueAt: Value(fixed),
        dueHasTime: Value(hasTime),
        reminderMinutes: Value(fixed == null ? null : reminderMinutes),
        dueDone: fixed == null ? const Value(false) : const Value.absent(),
      ),
    );
    if (fixed == null) {
      if (card.dueAt != null) await _log(cardId, 'Tirou a data de entrega');
    } else if (card.dueAt != fixed || card.dueHasTime != hasTime) {
      await _log(
        cardId,
        'Mudou a entrega para ${formatDue(fixed, hasTime: hasTime)}',
      );
    } else if (card.reminderMinutes != reminderMinutes) {
      await _log(
        cardId,
        'Mudou o lembrete: ${reminderLabel(reminderMinutes).toLowerCase()}',
      );
    }
    final task = await _linkedTask(card);
    if (task != null && task.completedAt == null) {
      await _tasks.save(
        task.copyWith(
          dueAt: Value(fixed),
          dueHasTime: fixed != null && hasTime,
        ),
      );
    }
  });

  /// Marca a entrega como feita (ou não). Com task ligada, ela acompanha.
  Future<void> setDueDone(int cardId, bool done) async {
    final card = await getCard(cardId);
    if (card == null) return;
    await _db.transaction(() async {
      await _writeCard(cardId, BoardCardsCompanion(dueDone: Value(done)));
      await _log(
        cardId,
        done ? 'Marcou a entrega como feita' : 'Desmarcou a entrega',
      );
    });
    final task = await _linkedTask(card);
    if (task != null && (task.completedAt != null) != done) {
      await _tasks.setDone(task.id, done);
    }
  }

  /// Capa: uma cor, um anexo de imagem ou nada (os dois nulos).
  Future<void> setCover(int cardId, {int? color, int? attachmentId}) =>
      _db.transaction(() async {
        await _writeCard(
          cardId,
          BoardCardsCompanion(
            coverColor: Value(attachmentId == null ? color : null),
            coverAttachmentId: Value(attachmentId),
          ),
        );
        await _log(
          cardId,
          color == null && attachmentId == null
              ? 'Tirou a capa'
              : 'Mudou a capa',
        );
      });

  /// Cria uma task com o título e a entrega do cartão e liga as duas (para
  /// usar pomodoro, subtasks e a lista de tasks). Na agenda e nos avisos
  /// aparece a task, não o cartão, para não repetir.
  Future<int> createLinkedTask(int cardId) => _db.transaction(() async {
    final card = (await getCard(cardId))!;
    final list = await _getList(card.listId);
    final board = list == null ? null : await getBoard(list.boardId);
    final taskId = await _tasks.add(
      title: card.title,
      notes: board == null ? null : 'Cartão do quadro ${board.name}',
      dueAt: card.dueAt,
      dueHasTime: card.dueHasTime,
    );
    if (card.dueDone) await _tasks.setDone(taskId, true);
    await _writeCard(cardId, BoardCardsCompanion(taskId: Value(taskId)));
    await _log(cardId, 'Criou uma task ligada ao cartão');
    return taskId;
  });

  /// Desfaz a ligação (a task continua na lista de tasks).
  Future<void> unlinkTask(int cardId) => _db.transaction(() async {
    await _writeCard(cardId, const BoardCardsCompanion(taskId: Value(null)));
    await _log(cardId, 'Desligou a task do cartão');
  });

  Future<Task?> _linkedTask(BoardCard card) async {
    final id = card.taskId;
    return id == null ? null : _tasks.getById(id);
  }

  Future<void> deleteCard(int cardId) => _db.transaction(() async {
    final card = await getCard(cardId);
    if (card != null) await _deleteCardRow(card, _clock());
  });

  Future<void> _deleteCardRow(BoardCard card, DateTime now) async {
    final id = card.id;
    final checklists = await (_db.select(
      _db.cardChecklists,
    )..where((x) => x.cardId.equals(id))).get();
    for (final c in checklists) {
      await _deleteChecklistRow(c, now);
    }
    for (final c in await (_db.select(
      _db.cardComments,
    )..where((x) => x.cardId.equals(id))).get()) {
      await (_db.delete(
        _db.cardComments,
      )..where((x) => x.id.equals(c.id))).go();
      await _tomb(c.syncId, 'comentario', c.updatedAt, now);
    }
    for (final a in await (_db.select(
      _db.cardActivities,
    )..where((x) => x.cardId.equals(id))).get()) {
      await (_db.delete(
        _db.cardActivities,
      )..where((x) => x.id.equals(a.id))).go();
      await _tomb(a.syncId, 'historico', a.updatedAt, now);
    }
    for (final a in await (_db.select(
      _db.cardAttachments,
    )..where((x) => x.cardId.equals(id))).get()) {
      await _deleteAttachmentRow(a, now);
    }
    await (_db.delete(_db.boardCards)..where((c) => c.id.equals(id))).go();
    await _tomb(card.syncId, 'cartao', card.updatedAt, now);
  }

  Future<void> _writeCard(int cardId, BoardCardsCompanion c) =>
      (_db.update(_db.boardCards)..where((x) => x.id.equals(cardId))).write(
        c.copyWith(updatedAt: Value(_clock())),
      );

  Future<void> _touchCard(int cardId) =>
      _writeCard(cardId, const BoardCardsCompanion());

  // -------------------------------------------------------------------------
  // Detalhes do cartão
  // -------------------------------------------------------------------------

  Stream<CardDetail?> watchCard(int id) => _watch(() => loadCard(id));

  Future<CardDetail?> loadCard(int id) async {
    final card = await getCard(id);
    if (card == null) return null;
    final list = await _getList(card.listId);
    if (list == null) return null;
    final board = await getBoard(list.boardId);
    if (board == null) return null;
    final checklists =
        await (_db.select(_db.cardChecklists)
              ..where((x) => x.cardId.equals(id))
              ..orderBy([(x) => OrderingTerm.asc(x.position)]))
            .get();
    final items = checklists.isEmpty
        ? const <ChecklistItem>[]
        : await (_db.select(_db.checklistItems)
                ..where(
                  (x) => x.checklistId.isIn([for (final c in checklists) c.id]),
                )
                ..orderBy([(x) => OrderingTerm.asc(x.position)]))
              .get();
    return CardDetail(
      card: card,
      board: board,
      list: list,
      lists: await _listsOf(board.id),
      boardLabels: await _labelsOf(board.id),
      labelIds: {
        for (final l in await (_db.select(
          _db.boardCardLabels,
        )..where((x) => x.cardId.equals(id))).get())
          l.labelId,
      },
      checklists: [
        for (final c in checklists)
          ChecklistView(c, [
            for (final i in items)
              if (i.checklistId == c.id) i,
          ]),
      ],
      comments:
          await (_db.select(_db.cardComments)
                ..where((x) => x.cardId.equals(id))
                ..orderBy([
                  (x) => OrderingTerm.desc(x.createdAt),
                  (x) => OrderingTerm.desc(x.id),
                ]))
              .get(),
      activities:
          await (_db.select(_db.cardActivities)
                ..where((x) => x.cardId.equals(id))
                ..orderBy([
                  (x) => OrderingTerm.desc(x.createdAt),
                  (x) => OrderingTerm.desc(x.id),
                ]))
              .get(),
      attachments:
          await (_db.select(_db.cardAttachments)
                ..where((x) => x.cardId.equals(id))
                ..orderBy([(x) => OrderingTerm.asc(x.createdAt)]))
              .get(),
      task: await _linkedTask(card),
    );
  }

  // -------------------------------------------------------------------------
  // Checklists
  // -------------------------------------------------------------------------

  Future<int> addChecklist(int cardId, String title) =>
      _db.transaction(() async {
        final existing = await (_db.select(
          _db.cardChecklists,
        )..where((x) => x.cardId.equals(cardId))).get();
        final now = _clock();
        final id = await _db
            .into(_db.cardChecklists)
            .insert(
              CardChecklistsCompanion.insert(
                cardId: cardId,
                title: title.trim(),
                position: Value(existing.length + 1.0),
                createdAt: Value(now),
                updatedAt: Value(now),
              ),
            );
        await _log(cardId, 'Criou a checklist "${title.trim()}"');
        return id;
      });

  Future<void> renameChecklist(int id, String title) =>
      (_db.update(_db.cardChecklists)..where((x) => x.id.equals(id))).write(
        CardChecklistsCompanion(
          title: Value(title.trim()),
          updatedAt: Value(_clock()),
        ),
      );

  Future<void> deleteChecklist(int id) => _db.transaction(() async {
    final c = await (_db.select(
      _db.cardChecklists,
    )..where((x) => x.id.equals(id))).getSingleOrNull();
    if (c == null) return;
    await _deleteChecklistRow(c, _clock());
    await _log(c.cardId, 'Apagou a checklist "${c.title}"');
  });

  Future<void> _deleteChecklistRow(CardChecklist c, DateTime now) async {
    for (final i in await (_db.select(
      _db.checklistItems,
    )..where((x) => x.checklistId.equals(c.id))).get()) {
      await (_db.delete(
        _db.checklistItems,
      )..where((x) => x.id.equals(i.id))).go();
      await _tomb(i.syncId, 'item', i.updatedAt, now);
    }
    await (_db.delete(
      _db.cardChecklists,
    )..where((x) => x.id.equals(c.id))).go();
    await _tomb(c.syncId, 'checklist', c.updatedAt, now);
  }

  Future<int> addChecklistItem(int checklistId, String text) async {
    final items = await (_db.select(
      _db.checklistItems,
    )..where((x) => x.checklistId.equals(checklistId))).get();
    final last = items.fold<double>(
      0,
      (m, i) => i.position > m ? i.position : m,
    );
    final now = _clock();
    return _db
        .into(_db.checklistItems)
        .insert(
          ChecklistItemsCompanion.insert(
            checklistId: checklistId,
            content: text.trim(),
            position: Value(last + 1),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
  }

  Future<void> setChecklistItemDone(int itemId, bool done) => _db.transaction(
    () async {
      final item = await (_db.select(
        _db.checklistItems,
      )..where((x) => x.id.equals(itemId))).getSingleOrNull();
      if (item == null || item.done == done) return;
      await (_db.update(
        _db.checklistItems,
      )..where((x) => x.id.equals(itemId))).write(
        ChecklistItemsCompanion(done: Value(done), updatedAt: Value(_clock())),
      );
      final checklist = await (_db.select(
        _db.cardChecklists,
      )..where((x) => x.id.equals(item.checklistId))).getSingleOrNull();
      if (checklist != null) {
        await _log(
          checklist.cardId,
          done ? 'Concluiu "${item.content}"' : 'Desmarcou "${item.content}"',
        );
      }
    },
  );

  Future<void> renameChecklistItem(int itemId, String text) =>
      (_db.update(_db.checklistItems)..where((x) => x.id.equals(itemId))).write(
        ChecklistItemsCompanion(
          content: Value(text.trim()),
          updatedAt: Value(_clock()),
        ),
      );

  Future<void> deleteChecklistItem(int itemId) => _db.transaction(() async {
    final item = await (_db.select(
      _db.checklistItems,
    )..where((x) => x.id.equals(itemId))).getSingleOrNull();
    if (item == null) return;
    await (_db.delete(
      _db.checklistItems,
    )..where((x) => x.id.equals(itemId))).go();
    await _tomb(item.syncId, 'item', item.updatedAt, _clock());
  });

  // -------------------------------------------------------------------------
  // Comentários
  // -------------------------------------------------------------------------

  Future<int> addComment(int cardId, String body) {
    final now = _clock();
    return _db
        .into(_db.cardComments)
        .insert(
          CardCommentsCompanion.insert(
            cardId: cardId,
            body: body.trim(),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
  }

  Future<void> editComment(int id, String body) =>
      (_db.update(_db.cardComments)..where((x) => x.id.equals(id))).write(
        CardCommentsCompanion(
          body: Value(body.trim()),
          updatedAt: Value(_clock()),
        ),
      );

  Future<void> deleteComment(int id) => _db.transaction(() async {
    final c = await (_db.select(
      _db.cardComments,
    )..where((x) => x.id.equals(id))).getSingleOrNull();
    if (c == null) return;
    await (_db.delete(_db.cardComments)..where((x) => x.id.equals(id))).go();
    await _tomb(c.syncId, 'comentario', c.updatedAt, _clock());
  });

  // -------------------------------------------------------------------------
  // Anexos
  // -------------------------------------------------------------------------

  /// Grava o arquivo na pasta de anexos e liga ao cartão. Se for a
  /// primeira imagem do cartão e ele não tiver capa, ela vira a capa. Lança
  /// [AttachmentTooBig] se passar de [maxAttachmentBytes].
  Future<int> addAttachment(
    int cardId,
    String fileName,
    Stream<List<int>> content, {
    int? knownSize,
  }) async {
    if ((knownSize ?? 0) > maxAttachmentBytes) throw const AttachmentTooBig();
    final syncId = newSyncId();
    final (_, size) = await files.save(syncId, fileName, content);
    return _db.transaction(() async {
      final now = _clock();
      final id = await _db
          .into(_db.cardAttachments)
          .insert(
            CardAttachmentsCompanion.insert(
              syncId: Value(syncId),
              cardId: cardId,
              name: fileName,
              size: Value(size),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      await _log(cardId, 'Anexou "$fileName"');
      final card = await getCard(cardId);
      if (card != null &&
          card.coverAttachmentId == null &&
          card.coverColor == null &&
          AttachmentStore.isImage(fileName)) {
        await _writeCard(
          cardId,
          BoardCardsCompanion(coverAttachmentId: Value(id)),
        );
      }
      return id;
    });
  }

  /// Arquivo do anexo neste aparelho (pode ainda não ter chegado pela
  /// sincronização: confira `exists()`).
  Future<File> fileOf(CardAttachment a) => files.fileFor(a.syncId, a.name);

  Future<void> deleteAttachment(int id) => _db.transaction(() async {
    final a = await (_db.select(
      _db.cardAttachments,
    )..where((x) => x.id.equals(id))).getSingleOrNull();
    if (a == null) return;
    await _deleteAttachmentRow(a, _clock());
    final card = await getCard(a.cardId);
    if (card != null && card.coverAttachmentId == id) {
      await _writeCard(
        card.id,
        const BoardCardsCompanion(coverAttachmentId: Value(null)),
      );
    }
    await _log(a.cardId, 'Apagou o anexo "${a.name}"');
  });

  Future<void> _deleteAttachmentRow(CardAttachment a, DateTime now) async {
    await (_db.delete(
      _db.cardAttachments,
    )..where((x) => x.id.equals(a.id))).go();
    await _tomb(a.syncId, 'anexo', a.updatedAt, now);
    try {
      await files.delete(a.syncId, a.name);
    } on FileSystemException {
      // Arquivo preso ou já sumiu: fica para trás, não atrapalha.
    }
  }

  // -------------------------------------------------------------------------
  // Agenda
  // -------------------------------------------------------------------------

  /// Cartões com entrega em `[from, to)` que não têm task ligada (esses
  /// aparecem pela task).
  Future<List<DueCard>> dueBetween(DateTime from, DateTime to) async {
    final cards =
        await (_db.select(_db.boardCards)..where(
              (c) =>
                  c.dueAt.isBiggerOrEqualValue(from) &
                  c.dueAt.isSmallerThanValue(to),
            ))
            .get();
    if (cards.isEmpty) return const [];
    final existingTasks = {
      for (final t in await _db.select(_db.tasks).get()) t.id,
    };
    final lists = {
      for (final l in await _db.select(_db.boardLists).get()) l.id: l,
    };
    final boards = {
      for (final b in await _db.select(_db.boards).get()) b.id: b,
    };
    return [
      for (final c in cards)
        if (!existingTasks.contains(c.taskId) &&
            lists[c.listId] != null &&
            boards[lists[c.listId]!.boardId] != null)
          DueCard(c, boards[lists[c.listId]!.boardId]!, lists[c.listId]!),
    ];
  }

  // -------------------------------------------------------------------------
  // Apoio
  // -------------------------------------------------------------------------

  Future<Set<int>> _doneTaskIds() async => {
    for (final t in await (_db.select(
      _db.tasks,
    )..where((t) => t.completedAt.isNotNull())).get())
      t.id,
  };

  static DateTime _dueMoment(BoardCard c) {
    final d = c.dueAt!;
    return c.dueHasTime ? d : DateTime(d.year, d.month, d.day + 1);
  }

  Future<CardActivity?> _lastActivity(int cardId) =>
      (_db.select(_db.cardActivities)
            ..where((x) => x.cardId.equals(cardId))
            ..orderBy([
              (x) => OrderingTerm.desc(x.createdAt),
              (x) => OrderingTerm.desc(x.id),
            ])
            ..limit(1))
          .getSingleOrNull();

  Future<void> _log(int cardId, String text) {
    final now = _clock();
    return _db
        .into(_db.cardActivities)
        .insert(
          CardActivitiesCompanion.insert(
            cardId: cardId,
            description: text,
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
  }

  /// Marca de apagado que vence a última edição conhecida do item.
  Future<void> _tomb(
    String syncId,
    String kind,
    DateTime updatedAt,
    DateTime now,
  ) => _db.markDeleted(syncId, kind, updatedAt.isAfter(now) ? updatedAt : now);
}

/// `05/12/2026 14:30` (ou só a data, sem horário).
String formatDue(DateTime d, {required bool hasTime}) {
  String two(int n) => n.toString().padLeft(2, '0');
  final day = '${two(d.day)}/${two(d.month)}/${d.year}';
  return hasTime ? '$day ${two(d.hour)}:${two(d.minute)}' : day;
}
