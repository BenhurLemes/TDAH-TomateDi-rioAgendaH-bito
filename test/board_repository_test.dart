import 'dart:io';

import 'package:drift/drift.dart' show TableInfo, Table;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:tdah_app/data/agenda_repository.dart';
import 'package:tdah_app/data/attachment_store.dart';
import 'package:tdah_app/data/board_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/reminder_repository.dart';
import 'package:tdah_app/data/task_repository.dart';

void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late BoardRepository boards;
  late AgendaRepository agenda;
  late Directory dir;
  var now = DateTime(2026, 12, 1, 10);

  setUpAll(() => initializeDateFormatting('pt_BR'));

  setUp(() async {
    now = DateTime(2026, 12, 1, 10);
    dir = await Directory.systemTemp.createTemp('tdah_anexos_');
    db = AppDatabase(NativeDatabase.memory());
    tasks = TaskRepository(db, clock: () => now);
    boards = BoardRepository(
      db,
      tasks,
      clock: () => now,
      files: AttachmentStore(() async => dir),
    );
    agenda = AgendaRepository(db, tasks, clock: () => now, boards: boards);
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  void tick([int s = 5]) => now = now.add(Duration(seconds: s));

  Future<List<String>> titles(BoardView v, int column) async => [
    for (final c in v.columns[column].cards) c.card.title,
  ];

  test('quadro novo vem com A fazer, Fazendo, Feito e 6 etiquetas', () async {
    final id = await boards.addBoard('Casa nova');
    final v = (await boards.loadBoard(id))!;
    expect(v.columns.map((c) => c.list.name), defaultListNames);
    expect(v.labels, hasLength(6));
    expect(v.labels.every((l) => l.name.isEmpty), isTrue);
  });

  test('cartão se move entre colunas e o histórico registra', () async {
    final id = await boards.addBoard('Projeto');
    var v = (await boards.loadBoard(id))!;
    final todo = v.columns[0].list.id;
    final doing = v.columns[1].list.id;
    final a = await boards.addCard(todo, 'A');
    await boards.addCard(todo, 'B');
    await boards.addCard(todo, 'C');
    tick();

    await boards.moveCard(a, doing, 0);
    v = (await boards.loadBoard(id))!;
    expect(await titles(v, 0), ['B', 'C']);
    expect(await titles(v, 1), ['A']);

    final detail = (await boards.loadCard(a))!;
    expect(detail.activities.map((x) => x.description), [
      'Moveu de A fazer para Fazendo',
      'Criou o cartão em A fazer',
    ]);

    // Reordenar dentro da coluna: C para o topo.
    final c = v.columns[0].cards[1].card.id;
    await boards.moveCard(c, todo, 0);
    v = (await boards.loadBoard(id))!;
    expect(await titles(v, 0), ['C', 'B']);
  });

  test('muitas trocas no mesmo lugar renumeram sem bagunçar', () async {
    final id = await boards.addBoard('P');
    final todo = (await boards.loadBoard(id))!.columns[0].list.id;
    final ids = [
      for (final t in ['a', 'b', 'c']) await boards.addCard(todo, t),
    ];
    // Sempre põe o último entre o 1º e o 2º: o espaço vai diminuindo.
    for (var i = 0; i < 70; i++) {
      final v = (await boards.loadBoard(id))!;
      await boards.moveCard(v.columns[0].cards.last.card.id, todo, 1);
    }
    final v = (await boards.loadBoard(id))!;
    expect(v.columns[0].cards, hasLength(3));
    expect(v.columns[0].cards.map((c) => c.card.id).toSet(), ids.toSet());
  });

  test('etiquetas, checklist e comentários aparecem no resumo', () async {
    final id = await boards.addBoard('P');
    var v = (await boards.loadBoard(id))!;
    final card = await boards.addCard(v.columns[0].list.id, 'Orçamento');
    await boards.updateLabel(v.labels.first.id, name: 'Urgente', color: 1);
    await boards.toggleCardLabel(card, v.labels.first.id);
    final list = await boards.addChecklist(card, 'Passos');
    final i1 = await boards.addChecklistItem(list, 'Pedir preço');
    await boards.addChecklistItem(list, 'Comparar');
    await boards.setChecklistItemDone(i1, true);
    await boards.addComment(card, 'Liguei hoje');

    v = (await boards.loadBoard(id))!;
    final s = v.columns[0].cards.single;
    expect(s.labels.single.name, 'Urgente');
    expect((s.checkDone, s.checkTotal), (1, 2));
    expect(s.comments, 1);

    final d = (await boards.loadCard(card))!;
    expect(d.checklists.single.done, 1);
    expect(
      d.activities.map((a) => a.description),
      contains('Concluiu "Pedir preço"'),
    );

    // Tirar a etiqueta.
    await boards.toggleCardLabel(card, v.labels.first.id);
    v = (await boards.loadBoard(id))!;
    expect(v.columns[0].cards.single.labels, isEmpty);
  });

  test('apagar o quadro apaga tudo e deixa marcas de apagado', () async {
    final id = await boards.addBoard('P');
    final v = (await boards.loadBoard(id))!;
    final card = await boards.addCard(v.columns[0].list.id, 'X');
    final list = await boards.addChecklist(card, 'L');
    await boards.addChecklistItem(list, 'i');
    await boards.addComment(card, 'c');
    final f = File('${dir.path}/../origem_${dir.hashCode}.txt');
    await f.writeAsString('oi');
    await boards.addAttachment(card, 'nota.txt', f.openRead());
    await f.delete();

    await boards.deleteBoard(id);
    expect(await boards.loadBoards(), isEmpty);
    for (final TableInfo<Table, dynamic> t in [
      db.boardLists,
      db.boardLabels,
      db.boardCards,
      db.cardChecklists,
      db.checklistItems,
      db.cardComments,
      db.cardActivities,
      db.cardAttachments,
    ]) {
      expect(await db.select(t).get(), isEmpty);
    }
    final kinds = {
      for (final t in await db.select(db.syncTombstones).get()) t.kind,
    };
    expect(kinds, {
      'quadro',
      'lista',
      'etiqueta',
      'cartao',
      'checklist',
      'item',
      'comentario',
      'historico',
      'anexo',
    });
    expect(dir.listSync(), isEmpty);
  });

  test('cartão com entrega aparece na agenda e avisa antes', () async {
    final id = await boards.addBoard('Trabalho');
    final v = (await boards.loadBoard(id))!;
    final card = await boards.addCard(v.columns[0].list.id, 'Relatório');
    await boards.setDue(card, DateTime(2026, 12, 3, 14), reminderMinutes: 60);

    final days = await agenda.loadRange(
      DateTime(2026, 12, 1),
      DateTime(2026, 12, 8),
    );
    final item = days[DateTime(2026, 12, 3)]!.single as CardOccurrence;
    expect(item.title, 'Relatório');
    expect(item.due.board.name, 'Trabalho');

    final plan = await ReminderRepository(
      db,
      agenda,
      clock: () => now,
    ).planAgenda(const ReminderSettings());
    expect(plan.single.at, DateTime(2026, 12, 3, 13));
    expect(plan.single.body, contains('Trabalho › A fazer'));

    // Entrega feita: some dos avisos.
    await boards.setDueDone(card, true);
    final after = await ReminderRepository(
      db,
      agenda,
      clock: () => now,
    ).planAgenda(const ReminderSettings());
    expect(after, isEmpty);
  });

  test('task ligada: agenda mostra a task e concluir acompanha', () async {
    final id = await boards.addBoard('P');
    final v = (await boards.loadBoard(id))!;
    final card = await boards.addCard(v.columns[0].list.id, 'Entregar');
    await boards.setDue(card, DateTime(2026, 12, 2), hasTime: false);
    final taskId = await boards.createLinkedTask(card);

    final task = (await tasks.getById(taskId))!;
    expect(task.title, 'Entregar');
    expect(task.dueAt, DateTime(2026, 12, 2));

    final days = await agenda.loadRange(
      DateTime(2026, 12, 1),
      DateTime(2026, 12, 8),
    );
    expect(days[DateTime(2026, 12, 2)]!.single, isA<TaskOccurrence>());

    // Mudar a entrega muda a data da task.
    await boards.setDue(card, DateTime(2026, 12, 4, 9));
    expect((await tasks.getById(taskId))!.dueAt, DateTime(2026, 12, 4, 9));

    // Concluir a task conta como entrega feita no cartão.
    await tasks.setDone(taskId, true);
    final s = (await boards.loadBoard(id))!.columns[0].cards.single;
    expect(s.done, isTrue);

    // E marcar no cartão reabre a task.
    await boards.setDueDone(card, false);
    expect((await tasks.getById(taskId))!.completedAt, isNull);
  });

  test('anexo: imagem vira capa, apagar tira a capa e o arquivo', () async {
    final id = await boards.addBoard('P');
    final v = (await boards.loadBoard(id))!;
    final card = await boards.addCard(v.columns[0].list.id, 'Com foto');
    final src = File('${Directory.systemTemp.path}/foto_${dir.hashCode}.png');
    await src.writeAsBytes(List.filled(100, 7));
    final att = await boards.addAttachment(card, 'foto.png', src.openRead());
    await src.delete();

    var d = (await boards.loadCard(card))!;
    expect(d.coverImage?.id, att);
    expect(d.attachments.single.size, 100);
    expect(await (await boards.fileOf(d.attachments.single)).exists(), isTrue);

    await boards.deleteAttachment(att);
    d = (await boards.loadCard(card))!;
    expect(d.card.coverAttachmentId, isNull);
    expect(dir.listSync(), isEmpty);
  });

  test('anexo grande demais é recusado', () async {
    final id = await boards.addBoard('P');
    final v = (await boards.loadBoard(id))!;
    final card = await boards.addCard(v.columns[0].list.id, 'X');
    expect(
      boards.addAttachment(
        card,
        'grande.bin',
        Stream.value(List.filled(10, 0)),
        knownSize: maxAttachmentBytes + 1,
      ),
      throwsA(isA<AttachmentTooBig>()),
    );
  });

  test('apagar uma lista apaga os cartões dela', () async {
    final id = await boards.addBoard('P');
    final v = (await boards.loadBoard(id))!;
    await boards.addCard(v.columns[1].list.id, 'X');
    await boards.deleteList(v.columns[1].list.id);
    final after = (await boards.loadBoard(id))!;
    expect(after.columns.map((c) => c.list.name), ['A fazer', 'Feito']);
    expect(await db.select(db.boardCards).get(), isEmpty);
  });

  test('mover lista para a esquerda', () async {
    final id = await boards.addBoard('P');
    final v = (await boards.loadBoard(id))!;
    await boards.moveList(v.columns[2].list.id, 0);
    final after = (await boards.loadBoard(id))!;
    expect(after.columns.map((c) => c.list.name), [
      'Feito',
      'A fazer',
      'Fazendo',
    ]);
  });
}
