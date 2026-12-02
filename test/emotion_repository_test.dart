import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/diary_repository.dart';
import 'package:tdah_app/data/emotion_repository.dart';
import 'package:tdah_app/data/tag_repository.dart';

void main() {
  late AppDatabase db;
  late DiaryRepository diary;
  late EmotionRepository emotions;
  var now = DateTime(2026, 12, 2, 9);

  setUp(() {
    now = DateTime(2026, 12, 2, 9);
    db = AppDatabase(NativeDatabase.memory());
    diary = DiaryRepository(db, clock: () => now);
    emotions = diary.emotions;
  });

  tearDown(() => db.close());

  test('o app já vem com emoções sugeridas, em ordem', () async {
    final all = await emotions.all();
    expect(all.map((e) => e.name), [
      for (final (name, _, _) in AppDatabase.defaultEmotions) name,
    ]);
    expect(all.first.emoji, '😊');
    // Separadas das tags: nenhuma tag é criada.
    expect(await db.select(db.tags).get(), isEmpty);
  });

  test('criar, renomear e não repetir nome', () async {
    final id = await emotions.create('  Saudade ', emoji: '🥺', color: 1);
    final created = (await emotions.getById(id))!;
    expect(created.name, 'Saudade');
    expect((await emotions.all()).last.id, id);

    expect(
      () => emotions.create('saudade', color: 1),
      throwsA(isA<DuplicateEmotionException>()),
    );
    expect(
      () => emotions.update(id, name: 'alegria'),
      throwsA(isA<DuplicateEmotionException>()),
    );

    now = now.add(const Duration(minutes: 1));
    await emotions.update(id, name: 'Nostalgia', emoji: '');
    final changed = (await emotions.getById(id))!;
    expect(changed.name, 'Nostalgia');
    expect(changed.emoji, '');
    expect(changed.updatedAt, now);
  });

  test('marcar emoções na página atualiza a página', () async {
    final entry = await diary.add(body: 'dia bom');
    final alegria = (await emotions.findByName('Alegria'))!.id;
    final calma = (await emotions.findByName('Calma'))!.id;

    now = now.add(const Duration(minutes: 1));
    await emotions.setFor(entry, [calma, alegria]);
    expect((await emotions.of(entry)).map((e) => e.name), ['Alegria', 'Calma']);
    expect((await diary.getById(entry))!.updatedAt, now);

    // Mesmas emoções: nada muda (nem o updatedAt).
    final before = now;
    now = now.add(const Duration(minutes: 1));
    await emotions.setFor(entry, [alegria, calma]);
    expect((await diary.getById(entry))!.updatedAt, before);
  });

  test('filtrar páginas por emoção', () async {
    final good = await diary.add(body: 'dia bom');
    final bad = await diary.add(body: 'dia ruim');
    await diary.add(body: 'sem emoção');
    final alegria = (await emotions.findByName('Alegria'))!.id;
    final raiva = (await emotions.findByName('Raiva'))!.id;
    final calma = (await emotions.findByName('Calma'))!.id;
    await emotions.setFor(good, [alegria, calma]);
    await emotions.setFor(bad, [raiva]);

    Future<List<String>> bodies(Set<int> ids) async =>
        [for (final e in await diary.watchAll(emotionIds: ids).first) e.body]
          ..sort();

    expect(await bodies({alegria}), ['dia bom']);
    expect(await bodies({alegria, raiva}), ['dia bom', 'dia ruim']);
    expect(await bodies({}), hasLength(3));
    expect([
      for (final e
          in await diary.watchAll(search: 'ruim', emotionIds: {alegria}).first)
        e.body,
    ], isEmpty);

    // A lista filtrada acompanha quando a página ganha a emoção.
    final stream = diary.watchAll(emotionIds: {calma});
    final seen = <int>[];
    final sub = stream.listen((l) => seen.add(l.length));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await emotions.setFor(bad, [raiva, calma]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await sub.cancel();
    expect(seen.last, 2);
  });

  test('apagar emoção tira das páginas e o desfazer devolve', () async {
    final entry = await diary.add(body: 'x');
    final id = await emotions.create('Saudade', color: 1);
    await emotions.setFor(entry, [id]);
    final emotion = (await emotions.getById(id))!;

    final pages = await emotions.delete(id);
    expect(pages, [entry]);
    expect(await emotions.of(entry), isEmpty);
    expect(await diary.getById(entry), isNotNull);
    final tomb = (await db.select(db.syncTombstones).get()).single;
    expect(tomb.kind, 'emocao');

    await emotions.restore(emotion, entryIds: pages);
    expect((await emotions.of(entry)).map((e) => e.name), ['Saudade']);
    expect(await db.select(db.syncTombstones).get(), isEmpty);
  });

  test('desfazer página apagada devolve as emoções dela', () async {
    final entry = await diary.add(body: 'x');
    final calma = (await emotions.findByName('Calma'))!.id;
    await emotions.setFor(entry, [calma]);
    final row = (await diary.getById(entry))!;

    await diary.delete(entry);
    expect(await db.select(db.diaryEmotions).get(), isEmpty);
    await diary.restore(row, emotionIds: [calma]);
    expect((await emotions.of(entry)).map((e) => e.name), ['Calma']);
  });

  test('migração da versão 7: tags do diário viram emoções', () async {
    final dir = await Directory.systemTemp.createTemp('tdah_emocoes_');
    final file = File('${dir.path}/v7.sqlite');
    final old = AppDatabase(NativeDatabase(file));
    final oldDiary = DiaryRepository(old);
    final tags = TagRepository(old);
    final entry = await oldDiary.add(body: 'dia pesado');
    final other = await oldDiary.add(body: 'sem tag');
    final anxious = await tags.create('ansiedade', color: 0xFF123456);
    final work = await tags.create('Trabalho', color: 0xFF654321);
    await tags.setTags(TagTarget.diary, entry, [anxious, work]);
    // Volta o banco para como era na versão 7 (sem emoções).
    for (final sql in [
      'DROP TABLE diary_emotions',
      'DROP TABLE emotions',
      'PRAGMA user_version = 7',
    ]) {
      await old.customStatement(sql);
    }
    await old.close();

    final migrated = AppDatabase(NativeDatabase(file));
    final repo = EmotionRepository(migrated);
    final all = await repo.all();
    // As do app + "Trabalho" (a "ansiedade" já existia como "Ansiedade").
    expect(all, hasLength(AppDatabase.defaultEmotions.length + 1));
    expect(all.last.name, 'Trabalho');
    expect(all.last.color, 0xFF654321);
    expect((await repo.of(entry)).map((e) => e.name), [
      'Ansiedade',
      'Trabalho',
    ]);
    expect(await repo.of(other), isEmpty);
    // Nada apagado: as tags e as ligações antigas continuam lá.
    expect(await migrated.select(migrated.tags).get(), hasLength(2));
    expect(await migrated.select(migrated.diaryTags).get(), hasLength(2));
    await migrated.close();
    await dir.delete(recursive: true);
  });
}
