import 'package:drift/drift.dart';

import 'database.dart';

/// Já existe outra emoção com esse nome.
class DuplicateEmotionException implements Exception {
  const DuplicateEmotionException(this.existing);
  final Emotion existing;
  @override
  String toString() => 'Já existe a emoção "${existing.name}".';
}

/// Emoção com quantas páginas do diário a usam.
class EmotionUsage {
  const EmotionUsage(this.emotion, this.count);
  final Emotion emotion;
  final int count;
}

/// Único ponto de acesso às emoções do diário e às suas ligações com as
/// páginas. Separado das tags: as tags são de tasks e eventos.
class EmotionRepository {
  EmotionRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  static const maxNameLength = 40;

  // -------------------------------------------------------------------
  // Emoções
  // -------------------------------------------------------------------

  /// Todas as emoções, na ordem da lista.
  Stream<List<Emotion>> watchAll() =>
      (_db.select(_db.emotions)..orderBy([
            (e) => OrderingTerm.asc(e.position),
            (e) => OrderingTerm.asc(e.name),
          ]))
          .watch();

  Future<List<Emotion>> all() => watchAll().first;

  /// Emoções com o número de páginas que as usam.
  Stream<List<EmotionUsage>> watchUsage() {
    final counts = _db.customSelect(
      'SELECT emotion_id AS id, COUNT(*) AS n FROM diary_emotions '
      'GROUP BY emotion_id',
      readsFrom: {_db.emotions, _db.diaryEmotions},
    );
    return counts.watch().asyncMap((rows) async {
      final byId = {for (final r in rows) r.read<int>('id'): r.read<int>('n')};
      return [for (final e in await all()) EmotionUsage(e, byId[e.id] ?? 0)];
    });
  }

  Future<Emotion?> getById(int id) => (_db.select(
    _db.emotions,
  )..where((e) => e.id.equals(id))).getSingleOrNull();

  /// Emoção com esse nome (sem diferenciar maiúsculas e espaços nas pontas).
  Future<Emotion?> findByName(String name) async {
    final key = _key(name);
    for (final e in await _db.select(_db.emotions).get()) {
      if (_key(e.name) == key) return e;
    }
    return null;
  }

  /// Cria uma emoção no fim da lista e devolve o id. Nome repetido lança
  /// [DuplicateEmotionException].
  Future<int> create(String name, {String emoji = '', required int color}) =>
      _db.transaction(() async {
        final clean = _clean(name);
        final existing = await findByName(clean);
        if (existing != null) throw DuplicateEmotionException(existing);

        // Mesmo nome criado em dois aparelhos vira a mesma emoção.
        var syncId = AppDatabase.emotionSyncId(clean);
        final taken = await (_db.select(
          _db.emotions,
        )..where((e) => e.syncId.equals(syncId))).getSingleOrNull();
        if (taken != null) syncId = newSyncId();
        final now = _clock();
        final stamp = await _db.unmarkDeleted(syncId, now);
        final last =
            await (_db.select(_db.emotions)
                  ..orderBy([(e) => OrderingTerm.desc(e.position)])
                  ..limit(1))
                .getSingleOrNull();

        return _db
            .into(_db.emotions)
            .insert(
              EmotionsCompanion.insert(
                syncId: Value(syncId),
                name: clean,
                emoji: Value(emoji.trim()),
                color: Value(color),
                position: Value((last?.position ?? -1) + 1),
                createdAt: Value(now),
                updatedAt: Value(stamp),
              ),
            );
      });

  /// Muda nome, emoji e/ou cor.
  Future<void> update(int id, {String? name, String? emoji, int? color}) =>
      _db.transaction(() async {
        final emotion = await getById(id);
        if (emotion == null) return;
        final newName = name == null ? emotion.name : _clean(name);
        if (_key(newName) != _key(emotion.name)) {
          final existing = await findByName(newName);
          if (existing != null && existing.id != id) {
            throw DuplicateEmotionException(existing);
          }
        }
        final newEmoji = emoji?.trim() ?? emotion.emoji;
        final newColor = color ?? emotion.color;
        if (newName == emotion.name &&
            newEmoji == emotion.emoji &&
            newColor == emotion.color) {
          return;
        }
        await (_db.update(_db.emotions)..where((e) => e.id.equals(id))).write(
          EmotionsCompanion(
            name: Value(newName),
            emoji: Value(newEmoji),
            color: Value(newColor),
            updatedAt: Value(_clock()),
          ),
        );
      });

  /// Apaga a emoção (ela sai de todas as páginas) e devolve as páginas que
  /// a tinham, para o "Desfazer".
  Future<List<int>> delete(int id) => _db.transaction(() async {
    final emotion = await getById(id);
    if (emotion == null) return const [];
    final entries = [
      for (final l in await (_db.select(
        _db.diaryEmotions,
      )..where((l) => l.emotionId.equals(id))).get())
        l.entryId,
    ];
    final now = _clock();
    await (_db.delete(_db.emotions)..where((e) => e.id.equals(id))).go();
    await _db.markDeleted(
      emotion.syncId,
      'emocao',
      emotion.updatedAt.isAfter(now) ? emotion.updatedAt : now,
    );
    return entries;
  });

  /// Recoloca uma emoção apagada e devolve às páginas [entryIds].
  Future<void> restore(Emotion emotion, {Iterable<int> entryIds = const []}) =>
      _db.transaction(() async {
        final stamp = await _db.unmarkDeleted(emotion.syncId, _clock());
        await _db
            .into(_db.emotions)
            .insert(
              emotion.copyWith(updatedAt: stamp),
              mode: InsertMode.insertOrReplace,
            );
        for (final entryId in entryIds) {
          final entry = await (_db.select(
            _db.diaryEntries,
          )..where((d) => d.id.equals(entryId))).getSingleOrNull();
          if (entry == null) continue;
          await _db
              .into(_db.diaryEmotions)
              .insert(
                DiaryEmotionsCompanion.insert(
                  entryId: entryId,
                  emotionId: emotion.id,
                ),
                mode: InsertMode.insertOrIgnore,
              );
          await _touch(entryId);
        }
      });

  // -------------------------------------------------------------------
  // Páginas do diário
  // -------------------------------------------------------------------

  /// Emoções de uma página, na ordem da lista.
  Stream<List<Emotion>> watchOf(int entryId) {
    final q =
        _db.select(_db.emotions).join([
            innerJoin(
              _db.diaryEmotions,
              _db.diaryEmotions.emotionId.equalsExp(_db.emotions.id),
            ),
          ])
          ..where(_db.diaryEmotions.entryId.equals(entryId))
          ..orderBy([
            OrderingTerm.asc(_db.emotions.position),
            OrderingTerm.asc(_db.emotions.name),
          ]);
    return q.watch().map(
      (rows) => [for (final r in rows) r.readTable(_db.emotions)],
    );
  }

  Future<List<Emotion>> of(int entryId) => watchOf(entryId).first;

  /// Troca as emoções de uma página. Se mudou algo, a página ganha
  /// `updatedAt` novo, para a sincronização levar a mudança.
  Future<void> setFor(int entryId, Iterable<int> emotionIds) =>
      _db.transaction(() async {
        final wanted = emotionIds.toSet();
        final current = {for (final e in await of(entryId)) e.id};
        if (current.length == wanted.length && current.containsAll(wanted)) {
          return;
        }
        await replaceForSync(entryId, wanted);
        await _touch(entryId);
      });

  /// Troca as ligações sem mexer no `updatedAt` (usado pela sincronização e
  /// pelo "Desfazer" de uma página apagada).
  Future<void> replaceForSync(int entryId, Iterable<int> emotionIds) async {
    await (_db.delete(
      _db.diaryEmotions,
    )..where((l) => l.entryId.equals(entryId))).go();
    final existing = {
      for (final e in await _db.select(_db.emotions).get()) e.id,
    };
    for (final id in emotionIds) {
      if (!existing.contains(id)) continue;
      await _db
          .into(_db.diaryEmotions)
          .insert(
            DiaryEmotionsCompanion.insert(entryId: entryId, emotionId: id),
            mode: InsertMode.insertOrIgnore,
          );
    }
  }

  Future<void> _touch(int entryId) =>
      (_db.update(_db.diaryEntries)..where((d) => d.id.equals(entryId))).write(
        DiaryEntriesCompanion(updatedAt: Value(_clock())),
      );

  static String _clean(String name) {
    final clean = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.isEmpty) throw ArgumentError('Nome vazio');
    return clean.length > maxNameLength
        ? clean.substring(0, maxNameLength)
        : clean;
  }

  static String _key(String name) => name.trim().toLowerCase();
}
