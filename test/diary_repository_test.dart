import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/diary_repository.dart';

void main() {
  late AppDatabase db;
  late DiaryRepository repo;
  var now = DateTime(2026, 12, 1, 22, 30);

  setUp(() {
    now = DateTime(2026, 12, 1, 22, 30);
    db = AppDatabase(NativeDatabase.memory());
    repo = DiaryRepository(db, clock: () => now);
  });

  tearDown(() => db.close());

  test('nova entrada nasce com a data de agora', () async {
    final id = await repo.add(body: 'hoje foi puxado');
    final e = (await repo.getById(id))!;
    expect(e.body, 'hoje foi puxado');
    expect(e.writtenAt, now);
    expect(e.syncId, hasLength(32));
  });

  test(
    'lista as mais recentes primeiro e busca sem diferenciar maiúsculas',
    () async {
      await repo.add(body: 'Café com a Ana', writtenAt: DateTime(2026, 11, 28));
      await repo.add(body: 'Dormi mal', writtenAt: DateTime(2026, 11, 30));
      await repo.add(body: 'ana ligou', writtenAt: DateTime(2026, 11, 29));

      final all = await repo.watchAll().first;
      expect(all.map((e) => e.body), [
        'Dormi mal',
        'ana ligou',
        'Café com a Ana',
      ]);

      final found = await repo.watchAll(search: 'ANA').first;
      expect(found.map((e) => e.body), ['ana ligou', 'Café com a Ana']);
    },
  );

  test('salvar sem mudança não mexe no updatedAt', () async {
    final id = await repo.add(body: 'igual');
    now = now.add(const Duration(minutes: 5));
    await repo.update(id, body: 'igual');
    expect((await repo.getById(id))!.updatedAt, isNot(now));

    await repo.update(id, body: 'diferente');
    final e = (await repo.getById(id))!;
    expect(e.body, 'diferente');
    expect(e.updatedAt, now);
  });

  test('mudar a data da entrada', () async {
    final id = await repo.add(body: 'sobre ontem');
    await repo.update(id, writtenAt: DateTime(2026, 11, 30, 21));
    expect((await repo.getById(id))!.writtenAt, DateTime(2026, 11, 30, 21));
  });

  test('apagar deixa marca para a sincronização e desfazer tira', () async {
    final id = await repo.add(body: 'segredo');
    final entry = (await repo.getById(id))!;
    await repo.delete(id);
    expect(await repo.getById(id), isNull);
    final tombs = await db.select(db.syncTombstones).get();
    expect(tombs.single.kind, 'diary');

    await repo.restore(entry);
    expect((await repo.getById(id))!.body, 'segredo');
    expect(await db.select(db.syncTombstones).get(), isEmpty);
  });

  test('entrada vazia é descartada, com texto fica', () async {
    final empty = await repo.add();
    final full = await repo.add(body: 'algo');
    await repo.discardIfEmpty(empty);
    await repo.discardIfEmpty(full);
    expect(await repo.getById(empty), isNull);
    expect(await repo.getById(full), isNotNull);
  });

  test('migração da versão 3 cria o diário sem perder tasks', () async {
    final dir = await Directory.systemTemp.createTemp('tdah_diario_');
    final file = File('${dir.path}/v3.sqlite');
    final v4 = AppDatabase(NativeDatabase(file));
    await v4.into(v4.tasks).insert(TasksCompanion.insert(title: 'antiga'));
    await v4.customStatement('DROP TABLE diary_entries');
    await v4.customStatement('DROP INDEX tasks_parent');
    await v4.customStatement('ALTER TABLE tasks DROP COLUMN parent_id');
    await v4.customStatement('PRAGMA user_version = 3');
    await v4.close();

    final migrated = AppDatabase(NativeDatabase(file));
    expect(
      (await migrated.select(migrated.tasks).get()).single.title,
      'antiga',
    );
    final diary = DiaryRepository(migrated, clock: () => now);
    final id = await diary.add(body: 'primeira');
    expect((await diary.getById(id))!.body, 'primeira');
    await migrated.close();
    await dir.delete(recursive: true);
  });
}
