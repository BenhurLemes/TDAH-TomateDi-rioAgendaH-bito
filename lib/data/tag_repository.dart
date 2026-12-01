import 'package:drift/drift.dart';

import 'database.dart';

/// Onde uma tag pode ser usada.
enum TagTarget { task, event, diary }

/// Cores para escolher na tag.
const tagColors = <int>[
  0xFF5B7A99, // azul acinzentado
  0xFF3F7FBF, // azul
  0xFF2E9E8F, // verde-água
  0xFF2E9E6A, // verde
  0xFFE0A100, // amarelo
  0xFFE5533D, // tomate
  0xFFD45D8C, // rosa
  0xFF8E5BC9, // roxo
  0xFF8D6E63, // marrom
  0xFF6D7A86, // cinza
];

/// Já existe outra tag com esse nome.
class DuplicateTagException implements Exception {
  const DuplicateTagException(this.existing);
  final Tag existing;
  @override
  String toString() => 'Já existe a tag "${existing.name}".';
}

/// Tag com quantos itens a usam.
class TagUsage {
  const TagUsage(this.tag, this.count);
  final Tag tag;
  final int count;
}

/// Único ponto de acesso às tags e às ligações com tasks, eventos e diário.
class TagRepository {
  TagRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  static const maxNameLength = 50;

  // -------------------------------------------------------------------
  // Tags
  // -------------------------------------------------------------------

  /// Todas as tags em ordem alfabética.
  Stream<List<Tag>> watchAll() => (_db.select(
    _db.tags,
  )..orderBy([(t) => OrderingTerm.asc(t.name)])).watch().map(_sorted);

  /// Tags com o número de itens (tasks, eventos e diário) que as usam.
  Stream<List<TagUsage>> watchUsage() {
    final counts = _db.customSelect(
      'SELECT t.id AS id, '
      '(SELECT COUNT(*) FROM task_tags WHERE tag_id = t.id) + '
      '(SELECT COUNT(*) FROM event_tags WHERE tag_id = t.id) + '
      '(SELECT COUNT(*) FROM diary_tags WHERE tag_id = t.id) AS n '
      'FROM tags t',
      readsFrom: {_db.tags, _db.taskTags, _db.eventTags, _db.diaryTags},
    );
    return counts.watch().asyncMap((rows) async {
      final byId = {for (final r in rows) r.read<int>('id'): r.read<int>('n')};
      final tags = _sorted(await _db.select(_db.tags).get());
      return [for (final t in tags) TagUsage(t, byId[t.id] ?? 0)];
    });
  }

  Future<Tag?> getById(int id) =>
      (_db.select(_db.tags)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// Tag com esse nome (sem diferenciar maiúsculas e espaços nas pontas).
  Future<Tag?> findByName(String name) async {
    final key = _key(name);
    final all = await _db.select(_db.tags).get();
    for (final t in all) {
      if (_key(t.name) == key) return t;
    }
    return null;
  }

  /// Cria uma tag e devolve o id. Se o nome já existe, lança
  /// [DuplicateTagException] (com a tag que já existe).
  Future<int> create(String name, {int? color}) => _db.transaction(() async {
    final clean = _clean(name);
    final existing = await findByName(clean);
    if (existing != null) throw DuplicateTagException(existing);

    // Mesmo nome criado em dois aparelhos vira a mesma tag na sincronização.
    var syncId = deriveSyncId('tag', _key(clean));
    final taken = await (_db.select(
      _db.tags,
    )..where((t) => t.syncId.equals(syncId))).getSingleOrNull();
    if (taken != null) syncId = newSyncId();
    final now = _clock();
    final stamp = await _db.unmarkDeleted(syncId, now);

    return _db
        .into(_db.tags)
        .insert(
          TagsCompanion.insert(
            syncId: Value(syncId),
            name: clean,
            color: Value(color ?? await _nextColor()),
            createdAt: Value(now),
            updatedAt: Value(stamp),
          ),
        );
  });

  /// Muda nome e/ou cor.
  Future<void> update(int id, {String? name, int? color}) =>
      _db.transaction(() async {
        final tag = await getById(id);
        if (tag == null) return;
        final newName = name == null ? tag.name : _clean(name);
        if (_key(newName) != _key(tag.name)) {
          final existing = await findByName(newName);
          if (existing != null && existing.id != id) {
            throw DuplicateTagException(existing);
          }
        }
        final newColor = color ?? tag.color;
        if (newName == tag.name && newColor == tag.color) return;
        await (_db.update(_db.tags)..where((t) => t.id.equals(id))).write(
          TagsCompanion(
            name: Value(newName),
            color: Value(newColor),
            updatedAt: Value(_clock()),
          ),
        );
      });

  /// Apaga a tag. Ela sai de todas as tasks, eventos e entradas.
  Future<void> delete(int id) => _db.transaction(() async {
    final tag = await getById(id);
    if (tag == null) return;
    final now = _clock();
    await (_db.delete(_db.tags)..where((t) => t.id.equals(id))).go();
    await _db.markDeleted(
      tag.syncId,
      'tag',
      tag.updatedAt.isAfter(now) ? tag.updatedAt : now,
    );
  });

  // -------------------------------------------------------------------
  // Ligações
  // -------------------------------------------------------------------

  /// Tags de um item, em ordem alfabética.
  Stream<List<Tag>> watchTagsOf(TagTarget target, int itemId) {
    final (table, column) = _link(target);
    final q = _db.select(_db.tags).join([
      innerJoin(table, _tagIdOf(target).equalsExp(_db.tags.id)),
    ])..where(column.equals(itemId));
    return q.watch().map(
      (rows) => _sorted([for (final r in rows) r.readTable(_db.tags)]),
    );
  }

  Future<List<Tag>> tagsOf(TagTarget target, int itemId) =>
      watchTagsOf(target, itemId).first;

  /// Troca as tags de um item. Se mudou algo, o item ganha `updatedAt`
  /// novo, para a sincronização levar a mudança.
  Future<void> setTags(TagTarget target, int itemId, Iterable<int> tagIds) =>
      _db.transaction(() async {
        final wanted = tagIds.toSet();
        final current = {for (final t in await tagsOf(target, itemId)) t.id};
        if (current.length == wanted.length && current.containsAll(wanted)) {
          return;
        }
        await _replaceLinks(target, itemId, wanted);
        await _touch(target, itemId);
      });

  /// Troca as ligações sem mexer no `updatedAt` (usado pela sincronização).
  Future<void> replaceLinksForSync(
    TagTarget target,
    int itemId,
    Iterable<int> tagIds,
  ) => _replaceLinks(target, itemId, tagIds.toSet());

  Future<void> _replaceLinks(
    TagTarget target,
    int itemId,
    Set<int> tagIds,
  ) async {
    switch (target) {
      case TagTarget.task:
        await (_db.delete(
          _db.taskTags,
        )..where((l) => l.taskId.equals(itemId))).go();
        for (final tagId in tagIds) {
          await _db
              .into(_db.taskTags)
              .insert(
                TaskTagsCompanion.insert(taskId: itemId, tagId: tagId),
                mode: InsertMode.insertOrIgnore,
              );
        }
      case TagTarget.event:
        await (_db.delete(
          _db.eventTags,
        )..where((l) => l.eventId.equals(itemId))).go();
        for (final tagId in tagIds) {
          await _db
              .into(_db.eventTags)
              .insert(
                EventTagsCompanion.insert(eventId: itemId, tagId: tagId),
                mode: InsertMode.insertOrIgnore,
              );
        }
      case TagTarget.diary:
        await (_db.delete(
          _db.diaryTags,
        )..where((l) => l.entryId.equals(itemId))).go();
        for (final tagId in tagIds) {
          await _db
              .into(_db.diaryTags)
              .insert(
                DiaryTagsCompanion.insert(entryId: itemId, tagId: tagId),
                mode: InsertMode.insertOrIgnore,
              );
        }
    }
  }

  Future<void> _touch(TagTarget target, int itemId) async {
    final now = Value(_clock());
    switch (target) {
      case TagTarget.task:
        await (_db.update(_db.tasks)..where((t) => t.id.equals(itemId))).write(
          TasksCompanion(updatedAt: now),
        );
      case TagTarget.event:
        await (_db.update(_db.events)..where((e) => e.id.equals(itemId))).write(
          EventsCompanion(updatedAt: now),
        );
      case TagTarget.diary:
        await (_db.update(_db.diaryEntries)..where((d) => d.id.equals(itemId)))
            .write(DiaryEntriesCompanion(updatedAt: now));
    }
  }

  (TableInfo<Table, dynamic>, GeneratedColumn<int>) _link(TagTarget target) =>
      switch (target) {
        TagTarget.task => (_db.taskTags, _db.taskTags.taskId),
        TagTarget.event => (_db.eventTags, _db.eventTags.eventId),
        TagTarget.diary => (_db.diaryTags, _db.diaryTags.entryId),
      };

  GeneratedColumn<int> _tagIdOf(TagTarget target) => switch (target) {
    TagTarget.task => _db.taskTags.tagId,
    TagTarget.event => _db.eventTags.tagId,
    TagTarget.diary => _db.diaryTags.tagId,
  };

  /// Próxima cor da paleta (a menos usada), para as tags nascerem variadas.
  Future<int> _nextColor() async {
    final used = (await _db.select(_db.tags).get()).map((t) => t.color);
    final counts = {for (final c in tagColors) c: 0};
    for (final c in used) {
      if (counts.containsKey(c)) counts[c] = counts[c]! + 1;
    }
    var best = tagColors.first;
    for (final c in tagColors) {
      if (counts[c]! < counts[best]!) best = c;
    }
    return best;
  }

  static String _clean(String name) {
    final s = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (s.isEmpty) throw ArgumentError('A tag precisa de um nome.');
    return s.length > maxNameLength ? s.substring(0, maxNameLength) : s;
  }

  static String _key(String name) =>
      name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

  /// Ordem alfabética sem diferenciar maiúsculas.
  static List<Tag> _sorted(List<Tag> tags) =>
      tags..sort((a, b) => _key(a.name).compareTo(_key(b.name)));
}
