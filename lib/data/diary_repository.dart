import 'package:drift/drift.dart';

import 'database.dart';

/// Único ponto de acesso ao diário. As telas não falam com o banco direto.
class DiaryRepository {
  DiaryRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  /// Entradas, as mais recentes primeiro. Com [search], só as que contêm o
  /// texto (sem diferenciar maiúsculas).
  Stream<List<DiaryEntry>> watchAll({String search = ''}) {
    final q = _db.select(_db.diaryEntries);
    final term = search.trim().toLowerCase();
    if (term.isNotEmpty) {
      q.where((e) => e.body.lower().contains(term));
    }
    q.orderBy([
      (e) => OrderingTerm.desc(e.writtenAt),
      (e) => OrderingTerm.desc(e.id),
    ]);
    return q.watch();
  }

  Future<DiaryEntry?> getById(int id) => (_db.select(
    _db.diaryEntries,
  )..where((e) => e.id.equals(id))).getSingleOrNull();

  /// Cria uma entrada (vazia ou não) e devolve o id.
  Future<int> add({String body = '', DateTime? writtenAt}) {
    final now = _clock();
    return _db
        .into(_db.diaryEntries)
        .insert(
          DiaryEntriesCompanion.insert(
            body: Value(body),
            writtenAt: writtenAt ?? now,
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
  }

  /// Salva o texto e/ou a data. Não mexe em nada se não mudou (para não
  /// gerar sincronização à toa a cada tecla).
  Future<void> update(int id, {String? body, DateTime? writtenAt}) =>
      _db.transaction(() async {
        final entry = await getById(id);
        if (entry == null) return;
        final newBody = body ?? entry.body;
        final newDate = writtenAt ?? entry.writtenAt;
        if (newBody == entry.body && newDate == entry.writtenAt) return;
        await (_db.update(
          _db.diaryEntries,
        )..where((e) => e.id.equals(id))).write(
          DiaryEntriesCompanion(
            body: Value(newBody),
            writtenAt: Value(newDate),
            updatedAt: Value(_clock()),
          ),
        );
      });

  Future<void> delete(int id) => _db.transaction(() async {
    final entry = await getById(id);
    if (entry == null) return;
    final now = _clock();
    await (_db.delete(_db.diaryEntries)..where((e) => e.id.equals(id))).go();
    // Marca de apagado para a sincronização.
    await _db.markDeleted(
      entry.syncId,
      'diary',
      entry.updatedAt.isAfter(now) ? entry.updatedAt : now,
    );
  });

  /// Apaga a entrada se ficou vazia (abriu "Escrever" e saiu sem digitar).
  Future<void> discardIfEmpty(int id) async {
    final entry = await getById(id);
    if (entry == null || entry.body.trim().isNotEmpty) return;
    await delete(id);
  }

  /// Recoloca uma entrada apagada (para o "Desfazer").
  Future<void> restore(DiaryEntry entry) => _db.transaction(() async {
    final stamp = await _db.unmarkDeleted(entry.syncId, _clock());
    await _db
        .into(_db.diaryEntries)
        .insert(
          entry.copyWith(updatedAt: stamp),
          mode: InsertMode.insertOrReplace,
        );
  });
}
