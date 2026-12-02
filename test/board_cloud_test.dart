import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/data/attachment_store.dart';
import 'package:tdah_app/data/board_repository.dart';
import 'package:tdah_app/data/cloud_account.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/sync_repository.dart';
import 'package:tdah_app/data/task_repository.dart';

import 'cloud_sync_test.dart' show FakeSupabase, apiKey, url;

class Device {
  Device(String name, FakeSupabase server, Directory root)
    : db = AppDatabase(NativeDatabase.memory()) {
    final store = AttachmentStore(() async => Directory('${root.path}/$name'));
    boards = BoardRepository(
      db,
      TaskRepository(db, clock: () => now),
      clock: () => now,
      files: store,
    );
    cloud = CloudAccount(db, client: server.client, clock: () => now);
    sync = SyncRepository(
      db,
      clock: () => now,
      deviceName: name,
      cloud: cloud,
      files: store,
    );
  }

  final AppDatabase db;
  late final BoardRepository boards;
  late final CloudAccount cloud;
  late final SyncRepository sync;
  DateTime now = DateTime(2026, 12, 1, 10);

  Future<void> signIn() => cloud.signIn(
    url: url,
    apiKey: apiKey,
    email: 'eu@exemplo.com',
    password: '123',
  );
}

void main() {
  late Directory root;
  late FakeSupabase server;
  late Device a;
  late Device b;

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() async {
    root = await Directory.systemTemp.createTemp('tdah_nuvem_');
    server = FakeSupabase()..users['eu@exemplo.com'] = ('123', 'user-1');
    a = Device('Desktop', server, root);
    b = Device('Celular', server, root);
    await a.signIn();
    await b.signIn();
  });

  tearDown(() async {
    await a.db.close();
    await b.db.close();
    await root.delete(recursive: true);
  });

  test('quadro e anexo passam pela nuvem (Storage)', () async {
    final id = await a.boards.addBoard('Viagem');
    final v = (await a.boards.loadBoard(id))!;
    final card = await a.boards.addCard(v.columns[0].list.id, 'Passagens');
    await a.boards.addAttachment(card, 'bilhete.pdf', Stream.value([1, 2, 3]));
    await a.sync.syncNow();
    expect(server.objects.keys.single, startsWith('user-1/'));

    final result = await b.sync.syncNow();
    expect(result.warnings, isEmpty);
    final boards = await b.boards.loadBoards();
    expect(boards.single.board.name, 'Viagem');
    final view = (await b.boards.loadBoard(boards.single.board.id))!;
    final d = (await b.boards.loadCard(view.columns[0].cards.single.card.id))!;
    final file = await b.boards.fileOf(d.attachments.single);
    expect(await file.readAsBytes(), [1, 2, 3]);

    // Apagar o anexo apaga o arquivo da nuvem.
    b.now = b.now.add(const Duration(seconds: 5));
    await b.boards.deleteAttachment(d.attachments.single.id);
    await b.sync.syncNow();
    expect(server.objects, isEmpty);
  });

  test('sem o SQL dos anexos: dados sincronizam e avisa do comando', () async {
    server.bucketExists = false;
    final id = await a.boards.addBoard('P');
    final v = (await a.boards.loadBoard(id))!;
    final card = await a.boards.addCard(v.columns[0].list.id, 'X');
    await a.boards.addAttachment(card, 'a.txt', Stream.value([1]));
    final result = await a.sync.syncNow();
    expect(result.warnings.single, contains('comando SQL novo'));

    await b.sync.syncNow();
    expect((await b.boards.loadBoards()).single.board.name, 'P');
  });
}
