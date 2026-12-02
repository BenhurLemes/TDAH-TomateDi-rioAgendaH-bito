import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/data/attachment_store.dart';
import 'package:tdah_app/data/board_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/sync_repository.dart';
import 'package:tdah_app/data/task_repository.dart';

/// Um "aparelho" com quadros: banco, relógio e pasta de anexos próprios.
class Device {
  Device(String name, this.folder, Directory root)
    : db = AppDatabase(NativeDatabase.memory()),
      files = Directory('${root.path}/$name') {
    tasks = TaskRepository(db, clock: () => now);
    final store = AttachmentStore(() async => files);
    boards = BoardRepository(db, tasks, clock: () => now, files: store);
    sync = SyncRepository(db, clock: () => now, deviceName: name, files: store);
  }

  final AppDatabase db;
  final Directory folder;
  final Directory files;
  late final TaskRepository tasks;
  late final BoardRepository boards;
  late final SyncRepository sync;
  DateTime now = DateTime(2026, 12, 1, 10);

  Future<void> setUp() => sync.setFolder(folder.path);

  void tick([int seconds = 5]) => now = now.add(Duration(seconds: seconds));

  Future<BoardView> only() async {
    final all = await boards.loadBoards();
    return (await boards.loadBoard(all.single.board.id))!;
  }
}

void main() {
  late Directory root;
  late Directory folder;
  late Device a;
  late Device b;

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() async {
    root = await Directory.systemTemp.createTemp('tdah_quadros_');
    folder = Directory('${root.path}/pasta')..createSync();
    a = Device('Desktop', folder, root);
    b = Device('Celular', folder, root);
    await a.setUp();
    await b.setUp();
  });

  tearDown(() async {
    await a.db.close();
    await b.db.close();
    await root.delete(recursive: true);
  });

  Future<void> roundTrip() async {
    await a.sync.syncNow();
    await b.sync.syncNow();
    await a.sync.syncNow();
  }

  test('quadro inteiro chega no outro aparelho', () async {
    final id = await a.boards.addBoard('Reforma', color: boardColors[2]);
    final v = (await a.boards.loadBoard(id))!;
    final card = await a.boards.addCard(v.columns[0].list.id, 'Pintar sala');
    await a.boards.updateLabel(v.labels[3].id, name: 'Urgente', color: 1);
    await a.boards.toggleCardLabel(card, v.labels[3].id);
    await a.boards.setDue(card, DateTime(2026, 12, 5, 9), reminderMinutes: 60);
    final list = await a.boards.addChecklist(card, 'Material');
    await a.boards.addChecklistItem(list, 'Tinta');
    await a.boards.addComment(card, 'Cor: gelo');
    await roundTrip();

    final got = await b.only();
    expect(got.board.name, 'Reforma');
    expect(got.board.color, boardColors[2]);
    expect(got.columns.map((c) => c.list.name), defaultListNames);
    expect(got.labels, hasLength(6));
    final s = got.columns[0].cards.single;
    expect(s.card.title, 'Pintar sala');
    expect(s.card.dueAt, DateTime(2026, 12, 5, 9));
    expect(s.card.reminderMinutes, 60);
    expect(s.labels.single.name, 'Urgente');
    expect((s.checkDone, s.checkTotal), (0, 1));
    expect(s.comments, 1);
    final d = (await b.boards.loadCard(s.card.id))!;
    expect(d.activities.length, greaterThanOrEqualTo(3));
  });

  test('mover no celular volta para o desktop', () async {
    final id = await a.boards.addBoard('P');
    final v = (await a.boards.loadBoard(id))!;
    await a.boards.addCard(v.columns[0].list.id, 'X');
    await roundTrip();

    b.tick();
    final bv = await b.only();
    await b.boards.moveCard(
      bv.columns[0].cards.single.card.id,
      bv.columns[2].list.id,
      0,
    );
    await b.sync.syncNow();
    await a.sync.syncNow();

    final av = await a.only();
    expect(av.columns[0].cards, isEmpty);
    expect(av.columns[2].cards.single.card.title, 'X');
    final d = (await a.boards.loadCard(av.columns[2].cards.single.card.id))!;
    expect(d.activities.first.description, 'Moveu de A fazer para Feito');
  });

  test('apagar o quadro apaga no outro aparelho', () async {
    final id = await a.boards.addBoard('P');
    final v = (await a.boards.loadBoard(id))!;
    await a.boards.addCard(v.columns[0].list.id, 'X');
    await roundTrip();

    a.tick();
    await a.boards.deleteBoard(id);
    await roundTrip();
    expect(await b.boards.loadBoards(), isEmpty);
    expect(await b.db.select(b.db.boardCards).get(), isEmpty);
    expect(await b.db.select(b.db.cardActivities).get(), isEmpty);
  });

  test('cartão criado numa lista apagada no outro aparelho some', () async {
    final id = await a.boards.addBoard('P');
    await roundTrip();

    // Ao mesmo tempo: A apaga "Fazendo", B cria um cartão nela.
    a.tick();
    b.tick();
    final doingA = (await a.boards.loadBoard(id))!.columns[1].list.id;
    await a.boards.deleteList(doingA);
    final bv = await b.only();
    await b.boards.addCard(bv.columns[1].list.id, 'Órfão');

    await roundTrip();
    await b.sync.syncNow();
    for (final d in [a, b]) {
      final view = await d.only();
      expect(view.columns.map((c) => c.list.name), ['A fazer', 'Feito']);
      expect(await d.db.select(d.db.boardCards).get(), isEmpty);
    }
  });

  test('arquivo do anexo viaja pela pasta e a capa vem junto', () async {
    final id = await a.boards.addBoard('P');
    final v = (await a.boards.loadBoard(id))!;
    final card = await a.boards.addCard(v.columns[0].list.id, 'Foto');
    final bytes = List.generate(300, (i) => i % 256);
    await a.boards.addAttachment(card, 'planta.jpg', Stream.value(bytes));
    await roundTrip();

    final got = await b.only();
    final s = got.columns[0].cards.single;
    expect(s.coverImage?.name, 'planta.jpg');
    final file = await b.boards.fileOf(s.coverImage!);
    expect(await file.readAsBytes(), bytes);

    // Apagar o anexo tira o arquivo da pasta também.
    b.tick();
    await b.boards.deleteAttachment(s.coverImage!.id);
    await roundTrip();
    expect(await a.db.select(a.db.cardAttachments).get(), isEmpty);
    final shared = Directory(
      '${folder.path}/${SyncRepository.subfolder}/anexos',
    );
    expect(shared.listSync(), isEmpty);
  });

  test('task ligada ao cartão continua ligada no outro aparelho', () async {
    final id = await a.boards.addBoard('P');
    final v = (await a.boards.loadBoard(id))!;
    final card = await a.boards.addCard(v.columns[0].list.id, 'Com task');
    await a.boards.createLinkedTask(card);
    await roundTrip();

    final s = (await b.only()).columns[0].cards.single;
    expect(s.task?.title, 'Com task');
  });
}
