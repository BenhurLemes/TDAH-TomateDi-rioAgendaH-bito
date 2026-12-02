import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/data/agenda_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/diary_repository.dart';
import 'package:tdah_app/data/sync_repository.dart';
import 'package:tdah_app/data/tag_repository.dart';
import 'package:tdah_app/data/task_repository.dart';

/// Um "aparelho": banco próprio, relógio próprio, mesma pasta.
class Device {
  Device(String name, Directory folder)
    : db = AppDatabase(NativeDatabase.memory()) {
    tasks = TaskRepository(db, clock: () => now);
    agenda = AgendaRepository(db, tasks, clock: () => now);
    diary = DiaryRepository(db, clock: () => now);
    tags = TagRepository(db, clock: () => now);
    sync = SyncRepository(db, clock: () => now, deviceName: name);
    _folder = folder.path;
  }

  final AppDatabase db;
  late final TaskRepository tasks;
  late final AgendaRepository agenda;
  late final DiaryRepository diary;
  late final TagRepository tags;
  late final SyncRepository sync;
  late final String _folder;
  DateTime now = DateTime(2026, 12, 1, 10);

  Future<void> setUp() => sync.setFolder(_folder);

  /// Avança o relógio (o banco guarda segundos).
  void tick([int seconds = 5]) => now = now.add(Duration(seconds: seconds));

  Future<List<DiaryEntry>> allDiary() => db.select(db.diaryEntries).get();

  Future<List<Task>> allTasks() =>
      (db.select(db.tasks)..orderBy([(t) => OrderingTerm.asc(t.dueAt)])).get();
}

void main() {
  late Directory folder;
  late Device a;
  late Device b;

  // Cada aparelho do teste tem o seu banco, de propósito.
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('tdah_sync_');
    a = Device('Desktop', folder);
    b = Device('Celular', folder);
    await a.setUp();
    await b.setUp();
  });

  tearDown(() async {
    await a.db.close();
    await b.db.close();
    await folder.delete(recursive: true);
  });

  /// A grava, B lê e grava, A lê.
  Future<void> roundTrip() async {
    await a.sync.syncNow();
    await b.sync.syncNow();
    await a.sync.syncNow();
  }

  test('task criada num aparelho aparece no outro, e a edição volta', () async {
    final id = await a.tasks.add(
      title: 'comprar pão',
      dueAt: DateTime(2026, 12, 2),
    );
    await roundTrip();

    final inB = await b.allTasks();
    expect(inB.map((t) => t.title), ['comprar pão']);
    expect(inB.single.dueAt, DateTime(2026, 12, 2));
    expect(inB.single.syncId, (await a.tasks.getById(id))!.syncId);

    b.tick();
    await b.tasks.save(inB.single.copyWith(title: 'comprar pão e leite'));
    await b.sync.syncNow();
    final result = await a.sync.syncNow();

    expect(result.received, 1);
    expect(result.devices.map((d) => d.name), ['Celular']);
    expect((await a.tasks.getById(id))!.title, 'comprar pão e leite');
  });

  test('edição nos dois aparelhos: vale a mais recente', () async {
    final id = await a.tasks.add(title: 'original');
    await roundTrip();
    final inB = (await b.allTasks()).single;

    a.tick(5);
    await a.tasks.save((await a.tasks.getById(id))!.copyWith(title: 'do A'));
    b.tick(10);
    await b.tasks.save(inB.copyWith(title: 'do B'));
    await roundTrip();

    expect((await a.allTasks()).single.title, 'do B');
    expect((await b.allTasks()).single.title, 'do B');
  });

  test('apagar passa para o outro aparelho e não volta', () async {
    final id = await a.tasks.add(title: 'apagar');
    await roundTrip();
    expect(await b.allTasks(), hasLength(1));

    a.tick();
    final before = (await a.tasks.getById(id))!;
    await a.tasks.delete(id);
    await roundTrip();
    await b.sync.syncNow();

    expect(await a.allTasks(), isEmpty);
    expect(await b.allTasks(), isEmpty);

    // Desfazer no mesmo segundo do apagar ainda vence a marca de apagado.
    await a.tasks.restore(before);
    await roundTrip();
    expect((await b.allTasks()).map((t) => t.title), ['apagar']);
  });

  test('rotina concluída nos dois aparelhos não duplica a próxima', () async {
    await a.tasks.add(
      title: 'remédio',
      dueAt: DateTime(2026, 12, 1),
      recurrence: Recurrence(frequency: RepeatFrequency.diaria),
    );
    await roundTrip();

    a.tick();
    await a.tasks.setDone((await a.allTasks()).single.id, true);
    b.tick(7);
    await b.tasks.setDone((await b.allTasks()).single.id, true);
    await roundTrip();
    await b.sync.syncNow();

    for (final d in [a, b]) {
      final all = await d.allTasks();
      expect(all, hasLength(2));
      expect(all.first.completedAt, isNotNull);
      expect(all.last.dueAt, DateTime(2026, 12, 2));
      expect(all.last.repeatedFromId, all.first.id);
    }
  });

  test('subtasks chegam ligadas à task e apagar a mãe leva todas', () async {
    final mae = await a.tasks.add(title: 'mudança');
    final sub = await a.tasks.add(title: 'caixas', parentId: mae);
    await a.tasks.add(title: 'fita', parentId: sub);
    await roundTrip();

    Future<Map<String, String?>> parents(Device d) async {
      final all = await d.db.select(d.db.tasks).get();
      final title = {for (final t in all) t.id: t.title};
      return {for (final t in all) t.title: title[t.parentId]};
    }

    expect(await parents(b), {
      'mudança': null,
      'caixas': 'mudança',
      'fita': 'caixas',
    });

    // Editar a subtask no outro aparelho não solta ela da mãe.
    b.tick();
    final inB = (await b.allTasks()).firstWhere((t) => t.title == 'caixas');
    await b.tasks.save(inB.copyWith(title: 'caixas grandes'));
    await roundTrip();
    expect((await parents(a))['caixas grandes'], 'mudança');

    a.tick();
    expect(await a.tasks.delete(mae), 2);
    await roundTrip();
    expect(await b.allTasks(), isEmpty);
  });

  test('subtask criada enquanto a mãe era apagada vira task normal', () async {
    final mae = await a.tasks.add(title: 'mãe');
    await roundTrip();
    final maeEmB = (await b.allTasks()).single.id;
    b.tick();
    await b.tasks.add(title: 'filha', parentId: maeEmB);
    a.tick(10);
    await a.tasks.delete(mae);
    await a.sync.syncNow();
    await b.sync.syncNow();
    await a.sync.syncNow();

    for (final d in [a, b]) {
      final all = await d.allTasks();
      expect(all.map((t) => t.title), ['filha']);
      expect(all.single.parentId, isNull);
    }
  });

  test('arquivo de versão antiga (sem "parent") não solta a subtask', () async {
    final mae = await a.tasks.add(title: 'mãe');
    final sub = await a.tasks.add(title: 'filha', parentId: mae);
    await roundTrip();
    // B "vira" uma versão antiga: o JSON dele perde o campo novo.
    b.tick();
    final inB = (await b.allTasks()).firstWhere((t) => t.title == 'filha');
    await b.tasks.save(inB.copyWith(title: 'filha editada'));
    await b.sync.syncNow();
    final file = File(
      '${folder.path}/TDAH-sync/${await b.sync.deviceId()}.json',
    );
    final text = await file.readAsString();
    await file.writeAsString(
      text.replaceAll(RegExp(r'\n\s*"parent": [^\n]*,'), ''),
    );
    expect(await file.readAsString(), isNot(contains('"parent"')));
    await a.sync.syncNow();
    final filha = (await a.tasks.getById(sub))!;
    expect(filha.title, 'filha editada');
    expect(filha.parentId, mae);
  });

  test('evento repetido e "apagar só este dia" passam para o outro', () async {
    final id = await a.agenda.addEvent(
      title: 'academia',
      startAt: DateTime(2026, 12, 1, 7),
      recurrence: Recurrence(frequency: RepeatFrequency.diaria),
    );
    a.tick();
    await a.agenda.deleteEvent(
      (await a.agenda.getEvent(id))!,
      occurrence: DateTime(2026, 12, 2, 7),
      scope: DeleteScope.thisOne,
    );
    await roundTrip();

    Future<List<int>> days(Device d) async {
      final map = await d.agenda.loadRange(
        DateTime(2026, 12, 1),
        DateTime(2026, 12, 4),
      );
      return (map.keys.map((k) => k.day).toList())..sort();
    }

    expect(await days(b), [1, 3]);

    b.tick();
    final inB = (await b.db.select(b.db.events).get()).single;
    await b.agenda.unskip(inB.id, DateTime(2026, 12, 2, 7));
    await b.sync.syncNow();
    await a.sync.syncNow();
    expect(await days(a), [1, 2, 3]);
  });

  test('diário: criar, editar e apagar passam para o outro', () async {
    final id = await a.diary.add(body: 'dia difícil');
    await roundTrip();
    expect((await b.allDiary()).map((d) => d.body), ['dia difícil']);

    b.tick();
    final inB = (await b.allDiary()).single;
    await b.diary.update(inB.id, body: 'dia difícil, mas passou');
    await b.sync.syncNow();
    await a.sync.syncNow();
    expect((await a.diary.getById(id))!.body, 'dia difícil, mas passou');

    a.tick();
    await a.diary.delete(id);
    await roundTrip();
    expect(await a.allDiary(), isEmpty);
    expect(await b.allDiary(), isEmpty);
  });

  test('tags e as ligações passam para o outro aparelho', () async {
    final taskId = await a.tasks.add(title: 'relatório');
    final entryId = await a.diary.add(body: 'cansado');
    final work = await a.tags.create('Trabalho');
    final mood = await a.tags.create('Humor');
    a.tick();
    await a.tags.setTags(TagTarget.task, taskId, [work]);
    await a.tags.setTags(TagTarget.diary, entryId, [work, mood]);
    await roundTrip();

    final taskB = (await b.allTasks()).single;
    final entryB = (await b.allDiary()).single;
    expect((await b.tags.tagsOf(TagTarget.task, taskB.id)).map((t) => t.name), [
      'Trabalho',
    ]);
    expect(
      (await b.tags.tagsOf(TagTarget.diary, entryB.id)).map((t) => t.name),
      ['Humor', 'Trabalho'],
    );

    // Renomear no B chega no A; apagar no A some no B (e sai dos itens).
    b.tick();
    final workB = (await b.tags.findByName('trabalho'))!;
    await b.tags.update(workB.id, name: 'Serviço');
    await b.sync.syncNow();
    await a.sync.syncNow();
    expect((await a.tags.getById(work))!.name, 'Serviço');

    a.tick();
    await a.tags.delete(mood);
    await roundTrip();
    expect(
      (await b.tags.tagsOf(TagTarget.diary, entryB.id)).map((t) => t.name),
      ['Serviço'],
    );
    expect((await b.db.select(b.db.tags).get()).map((t) => t.name), [
      'Serviço',
    ]);
  });

  test(
    'emoções do diário e as marcas nas páginas passam para o outro',
    () async {
      // As que vêm no app são as mesmas nos dois: nada duplica.
      await roundTrip();
      expect(
        await b.db.select(b.db.emotions).get(),
        hasLength(AppDatabase.defaultEmotions.length),
      );

      final entryId = await a.diary.add(body: 'saudade de casa');
      final saudade = await a.diary.emotions.create(
        'Saudade',
        emoji: '🥺',
        color: 0xFF5B7A99,
      );
      final calma = (await a.diary.emotions.findByName('calma'))!.id;
      a.tick();
      await a.diary.emotions.setFor(entryId, [saudade, calma]);
      await roundTrip();

      final entryB = (await b.allDiary()).single;
      expect((await b.diary.emotions.of(entryB.id)).map((e) => e.name), [
        'Calma',
        'Saudade',
      ]);
      expect((await b.diary.emotions.findByName('saudade'))!.emoji, '🥺');

      // Mudar no B chega no A; apagar no A sai da página no B.
      b.tick();
      final saudadeB = (await b.diary.emotions.findByName('saudade'))!;
      await b.diary.emotions.update(saudadeB.id, emoji: '💭');
      await b.sync.syncNow();
      await a.sync.syncNow();
      expect((await a.diary.emotions.getById(saudade))!.emoji, '💭');

      a.tick();
      await a.diary.emotions.delete(saudade);
      await roundTrip();
      expect((await b.diary.emotions.of(entryB.id)).map((e) => e.name), [
        'Calma',
      ]);
      expect(await b.diary.emotions.findByName('saudade'), isNull);
    },
  );

  test('página vinda de versão antiga (sem emoções) mantém as daqui', () async {
    final entryId = await a.diary.add(body: 'antigo');
    final calma = (await a.diary.emotions.findByName('calma'))!.id;
    await a.diary.emotions.setFor(entryId, [calma]);
    await roundTrip();
    final entryB = (await b.allDiary()).single;

    // B "volta" a ser uma versão antiga: edita e grava sem o campo.
    b.tick();
    await b.diary.update(entryB.id, body: 'antigo, editado');
    await b.sync.syncNow();
    final file = File(
      '${folder.path}/${SyncRepository.subfolder}/${await b.sync.deviceId()}.json',
    );
    await file.writeAsString(
      (await file.readAsString()).replaceAll(
        RegExp(r'"emocoes": \[[^\]]*\],?'),
        '',
      ),
    );

    await a.sync.syncNow();
    expect((await a.diary.getById(entryId))!.body, 'antigo, editado');
    expect((await a.diary.emotions.of(entryId)).map((e) => e.name), ['Calma']);
  });

  test('mesma tag criada nos dois aparelhos vira uma só', () async {
    await a.tags.create('Saúde');
    await b.tags.create('saúde');
    await roundTrip();
    await b.sync.syncNow();
    expect(await a.db.select(a.db.tags).get(), hasLength(1));
    expect(await b.db.select(b.db.tags).get(), hasLength(1));
  });

  test('arquivo ilegível vira aviso, sem quebrar', () async {
    await a.tasks.add(title: 'ok');
    await a.sync.syncNow();
    await File('${folder.path}/${SyncRepository.subfolder}/estragado.json')
        .writeAsString('{ metade');

    final result = await b.sync.syncNow();
    expect(result.warnings, hasLength(1));
    expect((await b.allTasks()).map((t) => t.title), ['ok']);
  });

  test('sem pasta escolhida dá erro explicado', () async {
    await a.sync.setFolder(null);
    expect(a.sync.syncNow(), throwsA(isA<SyncException>()));
  });

  test('migração da versão 2 mantém os dados e cria os códigos', () async {
    final file = File('${folder.path}/v2.sqlite');
    final v3 = AppDatabase(NativeDatabase(file));
    final tasks = TaskRepository(v3);
    await tasks.add(title: 'antiga 1');
    await tasks.add(title: 'antiga 2');
    // Volta o banco para como era na versão 2.
    for (final sql in [
      'DROP INDEX tasks_sync_id',
      'DROP INDEX events_sync_id',
      'ALTER TABLE tasks DROP COLUMN sync_id',
      'ALTER TABLE events DROP COLUMN sync_id',
      'DROP TABLE sync_tombstones',
      'DROP TABLE settings',
      'DROP TABLE diary_tags',
      'DROP TABLE diary_entries',
      'DROP INDEX tags_sync_id',
      'DROP INDEX tasks_parent',
      'ALTER TABLE tasks DROP COLUMN parent_id',
      'PRAGMA user_version = 2',
    ]) {
      await v3.customStatement(sql);
    }
    await v3.close();

    final migrated = AppDatabase(NativeDatabase(file));
    final rows = await migrated.select(migrated.tasks).get();
    expect(rows.map((t) => t.title), ['antiga 1', 'antiga 2']);
    expect(rows.map((t) => t.syncId).toSet(), hasLength(2));
    expect(rows.first.syncId, hasLength(32));
    await migrated.setSetting('x', 'y');
    expect(await migrated.getSetting('x'), 'y');
    await migrated.close();
  });
}
