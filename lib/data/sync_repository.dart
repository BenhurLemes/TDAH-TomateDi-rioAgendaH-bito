import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';

import 'attachment_store.dart';
import 'cloud_account.dart';
import 'database.dart';
import 'emotion_repository.dart';
import 'tag_repository.dart';

/// Outro aparelho visto na pasta de sincronização.
class SyncDevice {
  const SyncDevice({required this.id, required this.name, this.writtenAt});

  final String id;
  final String name;

  /// Quando aquele aparelho gravou o arquivo dele pela última vez.
  final DateTime? writtenAt;
}

/// Resultado de uma sincronização.
class SyncResult {
  const SyncResult({
    required this.received,
    required this.devices,
    required this.warnings,
  });

  /// Quantos itens (tasks, eventos, entradas do diário, tags ou apagados) vieram de outros
  /// aparelhos e mudaram algo aqui.
  final int received;
  final List<SyncDevice> devices;

  /// Arquivos que não deu para ler (tentamos de novo na próxima vez).
  final List<String> warnings;
}

/// Erro com mensagem pronta para mostrar na tela.
class SyncException implements Exception {
  const SyncException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Sincroniza tasks, eventos, o diário (com as emoções) e as tags pela nuvem (Supabase) ou por
/// uma pasta comum (ex.: Syncthing).
///
/// Como funciona:
/// - cada aparelho grava só a sua cópia (`TDAH-sync/<aparelho>.json` na
///   pasta, ou a linha dele na tabela `tdah_sync` da nuvem), com tudo o que
///   ele tem (inclusive as marcas de apagado). Ninguém escreve na cópia do
///   outro, então nunca há conflito de arquivo;
/// - ao sincronizar, lê as cópias dos outros e junta item por item pelo
///   `syncId`: vale a versão com `updatedAt` mais recente. Uma marca de
///   apagado vence uma edição do mesmo instante;
/// - o banco SQLite nunca vai para a pasta (copiar um banco aberto pode
///   corrompê-lo).
class SyncRepository {
  SyncRepository(
    this._db, {
    DateTime Function()? clock,
    String? deviceName,
    this.cloud,
    this.files,
  }) : _clock = clock ?? DateTime.now,
       _deviceName = deviceName ?? _defaultDeviceName();

  final AppDatabase _db;

  /// Conta na nuvem (Supabase). Nula = só a pasta (ex.: nos testes).
  final CloudAccount? cloud;

  /// Pasta dos anexos dos cartões. Nula = os arquivos não viajam (só os
  /// dados de cada anexo).
  final AttachmentStore? files;
  final DateTime Function() _clock;
  final String _deviceName;

  static const formatVersion = 1;
  static const subfolder = 'TDAH-sync';
  static const _folderKey = 'sync.folder';
  static const _deviceIdKey = 'sync.deviceId';
  static const _lastSyncKey = 'sync.lastAt';

  String get deviceName => _deviceName;

  /// Pasta escolhida (a pasta do Syncthing). Nula = sincronização desligada.
  Future<String?> folder() => _db.getSetting(_folderKey);

  Future<void> setFolder(String? path) =>
      _db.setSetting(_folderKey, path?.trim().isEmpty ?? true ? null : path);

  Future<DateTime?> lastSyncAt() async {
    final v = await _db.getSetting(_lastSyncKey);
    return v == null ? null : DateTime.fromMillisecondsSinceEpoch(int.parse(v));
  }

  /// Código deste aparelho (criado na primeira vez).
  Future<String> deviceId() async {
    final saved = await _db.getSetting(_deviceIdKey);
    if (saved != null) return saved;
    final id = newSyncId();
    await _db.setSetting(_deviceIdKey, id);
    return id;
  }

  /// Avisa quando tasks ou eventos mudam aqui (para sincronizar em seguida).
  Stream<void> localChanges() => _db.tableUpdates(
    TableUpdateQuery.onAllTables([
      _db.tasks,
      _db.events,
      _db.eventExceptions,
      _db.diaryEntries,
      _db.tags,
      _db.taskTags,
      _db.eventTags,
      _db.diaryTags,
      _db.emotions,
      _db.diaryEmotions,
      _db.syncTombstones,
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
    ]),
  );

  /// Lê os outros aparelhos, junta com os dados daqui e grava a cópia deste
  /// aparelho (na nuvem, se a conta estiver conectada; senão, na pasta).
  Future<SyncResult> syncNow() async {
    final transport = await _transport();
    final myId = await deviceId();

    final remotes = <_Snapshot>[];
    final devices = <SyncDevice>[];
    final warnings = <String>[];
    final applied = <RemoteSnapshot>[];
    for (final remote in await transport.readOthers(myId)) {
      final content = remote.content;
      if (content == null) {
        // Nuvem: nada mudou desde a última junção.
        devices.add(
          SyncDevice(
            id: remote.label,
            name: remote.deviceName ?? remote.label,
            writtenAt: remote.writtenAt,
          ),
        );
        continue;
      }
      try {
        final json = jsonDecode(content) as Map<String, dynamic>;
        if ((json['formato'] as int) > formatVersion) {
          warnings.add(
            '${remote.label}: feito por uma versão mais nova do app. '
            'Atualize este aparelho.',
          );
          continue;
        }
        final snap = _Snapshot.fromJson(json);
        // Confere cada item antes de mexer no banco.
        snap.tasks.forEach(_taskCompanion);
        for (final e in snap.events) {
          _eventCompanion(e);
          (e['skipped'] as List).cast<int>().toList();
        }
        snap.diary.forEach(_diaryCompanion);
        snap.tags.forEach(_tagCompanion);
        snap.emotions.forEach(_emotionCompanion);
        for (final item in [...snap.tasks, ...snap.events, ...snap.diary]) {
          _tagIdsOf(item);
        }
        snap.diary.forEach(_emotionIdsOf);
        for (final list in snap.boardParts.values) {
          list.forEach(_checkPart);
        }
        remotes.add(snap);
        applied.add(remote);
        devices.add(
          SyncDevice(
            id: snap.deviceId,
            name: snap.deviceName,
            writtenAt: remote.writtenAt,
          ),
        );
      } on Object {
        // Pode estar no meio de uma cópia: tenta de novo na próxima.
        warnings.add('Não consegui ler ${remote.label} agora.');
      }
    }

    final received = await _merge(remotes);
    for (final r in applied) {
      r.onApplied?.call();
    }

    await transport.writeOwn(myId, _deviceName, await _ownContent(myId));
    transport.committed();
    if (files != null) warnings.addAll(await _syncFiles(transport, files!));
    await _db.setSetting(
      _lastSyncKey,
      _clock().millisecondsSinceEpoch.toString(),
    );
    devices.sort((a, b) => a.name.compareTo(b.name));
    return SyncResult(received: received, devices: devices, warnings: warnings);
  }

  /// Nuvem quando a conta está conectada; senão, a pasta escolhida.
  Future<SyncTransport> _transport() async {
    final account = cloud;
    if (account != null && await account.signedIn()) return account;
    final path = await folder();
    if (path == null) {
      throw const SyncException(
        'Entre na conta da nuvem ou escolha a pasta de sincronização primeiro.',
      );
    }
    return FolderTransport(path);
  }

  // ---------------------------------------------------------------------
  // Junção
  // ---------------------------------------------------------------------

  Future<int> _merge(List<_Snapshot> remotes) => _db.transaction(() async {
    final local = await _readLocal();
    var changed = 0;

    // Melhor versão vinda de fora para cada item.
    final bestTasks = <String, _Version>{};
    final bestEvents = <String, _Version>{};
    final bestDiary = <String, _Version>{};
    final bestTags = <String, _Version>{};
    final bestEmotions = <String, _Version>{};
    final bestParts = {
      for (final p in _boardParts) p.kind: <String, _Version>{},
    };
    for (final snap in remotes) {
      for (final r in snap.tasks) {
        _keepBest(bestTasks, _Version.row(r));
      }
      for (final r in snap.events) {
        _keepBest(bestEvents, _Version.row(r));
      }
      for (final r in snap.diary) {
        _keepBest(bestDiary, _Version.row(r));
      }
      for (final r in snap.tags) {
        _keepBest(bestTags, _Version.row(r));
      }
      for (final r in snap.emotions) {
        _keepBest(bestEmotions, _Version.row(r));
      }
      for (final snapPart in _boardParts) {
        for (final r in snap.boardParts[snapPart.kind] ?? const []) {
          _keepBest(bestParts[snapPart.kind]!, _Version.row(r));
        }
      }
      for (final t in snap.tombstones) {
        final target =
            bestParts[t.kind] ??
            switch (t.kind) {
              'event' => bestEvents,
              'diary' => bestDiary,
              'tag' => bestTags,
              'emocao' => bestEmotions,
              _ => bestTasks,
            };
        _keepBest(target, _Version.deleted(t.syncId, t.deletedAt));
      }
    }

    // Tags primeiro: os itens abaixo apontam para elas.
    for (final remote in bestTags.values) {
      final row = local.tags[remote.syncId];
      final tomb = local.tombstones[remote.syncId];
      if (!_remoteWins(remote, row, tomb)) continue;
      changed++;
      if (remote.deleted) {
        if (row != null) {
          // As ligações com tasks, eventos e diário saem junto (cascade).
          await (_db.delete(
            _db.tags,
          )..where((t) => t.syncId.equals(remote.syncId))).go();
        }
        await _db.markDeleted(remote.syncId, 'tag', remote.stamp);
        continue;
      }
      await _deleteTomb(remote.syncId);
      final companion = _tagCompanion(remote.record!);
      if (row == null) {
        await _db.into(_db.tags).insert(companion);
      } else {
        await (_db.update(
          _db.tags,
        )..where((t) => t.syncId.equals(remote.syncId))).write(companion);
      }
    }
    final tagIdBySyncId = {
      for (final t in await _db.select(_db.tags).get()) t.syncId: t.id,
    };
    final tags = TagRepository(_db, clock: _clock);
    Future<void> link(TagTarget target, int id, Map<String, dynamic> r) =>
        tags.replaceLinksForSync(target, id, [
          for (final s in _tagIdsOf(r))
            if (tagIdBySyncId[s] != null) tagIdBySyncId[s]!,
        ]);

    // Tasks
    final appliedTasks = <Map<String, dynamic>>[];
    for (final remote in bestTasks.values) {
      final row = local.tasks[remote.syncId];
      final tomb = local.tombstones[remote.syncId];
      if (!_remoteWins(remote, row, tomb)) continue;
      changed++;
      if (remote.deleted) {
        if (row != null) {
          await (_db.delete(
            _db.tasks,
          )..where((t) => t.syncId.equals(remote.syncId))).go();
        }
        await _db.markDeleted(remote.syncId, 'task', remote.stamp);
        continue;
      }
      await _deleteTomb(remote.syncId);
      final r = remote.record!;
      final companion = _taskCompanion(r);
      if (row == null) {
        await _db.into(_db.tasks).insert(companion);
      } else {
        await (_db.update(
          _db.tasks,
        )..where((t) => t.syncId.equals(remote.syncId))).write(companion);
      }
      appliedTasks.add(r);
    }
    // Liga cada task de rotina à anterior (depois que todas existem).
    for (final r in appliedTasks) {
      final parent = r['repeatedFrom'] as String?;
      int? parentId;
      if (parent != null) {
        parentId = (await (_db.select(
          _db.tasks,
        )..where((t) => t.syncId.equals(parent))).getSingleOrNull())?.id;
      }
      // Subtask: liga à task "mãe". Arquivo de versão antiga do app não tem
      // o campo; aí fica a ligação que já existe aqui.
      final hasMother = r.containsKey('parent');
      final mother = r['parent'] as String?;
      int? motherId;
      if (mother != null) {
        motherId = (await (_db.select(
          _db.tasks,
        )..where((t) => t.syncId.equals(mother))).getSingleOrNull())?.id;
      }
      await (_db.update(
        _db.tasks,
      )..where((t) => t.syncId.equals(r['syncId'] as String))).write(
        TasksCompanion(
          repeatedFromId: Value(parentId),
          parentId: hasMother ? Value(motherId) : const Value.absent(),
        ),
      );
      final id = (await (_db.select(
        _db.tasks,
      )..where((t) => t.syncId.equals(r['syncId'] as String))).getSingle()).id;
      await link(TagTarget.task, id, r);
    }

    // Subtask cuja mãe foi apagada em outro aparelho (enquanto ela era
    // criada aqui) vira uma task normal em vez de sumir.
    await _db.customUpdate(
      'UPDATE tasks SET parent_id = NULL WHERE parent_id IS NOT NULL '
      'AND parent_id NOT IN (SELECT id FROM tasks)',
      updates: {_db.tasks},
    );

    // Eventos
    for (final remote in bestEvents.values) {
      final row = local.events[remote.syncId];
      final tomb = local.tombstones[remote.syncId];
      if (!_remoteWins(remote, row, tomb)) continue;
      changed++;
      if (remote.deleted) {
        if (row != null) {
          await (_db.delete(
            _db.events,
          )..where((e) => e.syncId.equals(remote.syncId))).go();
        }
        await _db.markDeleted(remote.syncId, 'event', remote.stamp);
        continue;
      }
      await _deleteTomb(remote.syncId);
      final r = remote.record!;
      final companion = _eventCompanion(r);
      final int id;
      if (row == null) {
        id = await _db.into(_db.events).insert(companion);
      } else {
        await (_db.update(
          _db.events,
        )..where((e) => e.syncId.equals(remote.syncId))).write(companion);
        id = (await (_db.select(
          _db.events,
        )..where((e) => e.syncId.equals(remote.syncId))).getSingle()).id;
      }
      await link(TagTarget.event, id, r);
      await (_db.delete(
        _db.eventExceptions,
      )..where((x) => x.eventId.equals(id))).go();
      for (final ms in (r['skipped'] as List).cast<int>()) {
        await _db
            .into(_db.eventExceptions)
            .insert(
              EventExceptionsCompanion.insert(
                eventId: id,
                day: DateTime.fromMillisecondsSinceEpoch(ms),
              ),
              mode: InsertMode.insertOrIgnore,
            );
      }
    }

    // Emoções do diário (antes das páginas, que apontam para elas).
    for (final remote in bestEmotions.values) {
      final row = local.emotions[remote.syncId];
      final tomb = local.tombstones[remote.syncId];
      if (!_remoteWins(remote, row, tomb)) continue;
      changed++;
      if (remote.deleted) {
        if (row != null) {
          // Sai das páginas junto (cascade).
          await (_db.delete(
            _db.emotions,
          )..where((e) => e.syncId.equals(remote.syncId))).go();
        }
        await _db.markDeleted(remote.syncId, 'emocao', remote.stamp);
        continue;
      }
      await _deleteTomb(remote.syncId);
      final companion = _emotionCompanion(remote.record!);
      if (row == null) {
        await _db.into(_db.emotions).insert(companion);
      } else {
        await (_db.update(
          _db.emotions,
        )..where((e) => e.syncId.equals(remote.syncId))).write(companion);
      }
    }
    final emotionIdBySyncId = {
      for (final e in await _db.select(_db.emotions).get()) e.syncId: e.id,
    };
    final emotions = EmotionRepository(_db, clock: _clock);

    // Diário
    for (final remote in bestDiary.values) {
      final row = local.diary[remote.syncId];
      final tomb = local.tombstones[remote.syncId];
      if (!_remoteWins(remote, row, tomb)) continue;
      changed++;
      if (remote.deleted) {
        if (row != null) {
          await (_db.delete(
            _db.diaryEntries,
          )..where((d) => d.syncId.equals(remote.syncId))).go();
        }
        await _db.markDeleted(remote.syncId, 'diary', remote.stamp);
        continue;
      }
      await _deleteTomb(remote.syncId);
      final r = remote.record!;
      final companion = _diaryCompanion(r);
      final int id;
      if (row == null) {
        id = await _db.into(_db.diaryEntries).insert(companion);
      } else {
        await (_db.update(
          _db.diaryEntries,
        )..where((d) => d.syncId.equals(remote.syncId))).write(companion);
        id = (await (_db.select(
          _db.diaryEntries,
        )..where((d) => d.syncId.equals(remote.syncId))).getSingle()).id;
      }
      await link(TagTarget.diary, id, r);
      // Arquivo de versão antiga do app não tem o campo: ficam as emoções
      // que a página já tem aqui.
      if (r.containsKey('emocoes')) {
        await emotions.replaceForSync(id, [
          for (final s in _emotionIdsOf(r))
            if (emotionIdBySyncId[s] != null) emotionIdBySyncId[s]!,
        ]);
      }
    }

    changed += await _mergeBoards(local, bestParts);
    return changed;
  });

  // ---------------------------------------------------------------------
  // Quadros
  // ---------------------------------------------------------------------

  TableInfo<Table, dynamic> _tableNamed(String name) =>
      _db.allTables.firstWhere((t) => t.actualTableName == name);

  /// `syncId → id` de uma tabela dos quadros.
  Future<Map<String, int>> _idsBySync(String table) async => {
    for (final r
        in await _db
            .customSelect(
              'SELECT id, sync_id FROM $table',
              readsFrom: {_tableNamed(table)},
            )
            .get())
      r.read<String>('sync_id'): r.read<int>('id'),
  };

  /// Junta as partes dos quadros, dos pais para os filhos. Um filho cujo
  /// pai não existe aqui (apagado neste aparelho) não entra.
  Future<int> _mergeBoards(
    _Local local,
    Map<String, Map<String, _Version>> best,
  ) async {
    var changed = 0;
    final appliedCards = <Map<String, dynamic>>[];
    for (final part in _boardParts) {
      final table = _tableNamed(part.table);
      final columns = {for (final c in table.$columns) c.$name};
      final parentIds = part.parentKind == null
          ? const <String, int>{}
          : await _idsBySync(_partOf(part.parentKind!).table);
      for (final remote in best[part.kind]!.values) {
        final row = local.boardParts[part.kind]![remote.syncId];
        final tomb = local.tombstones[remote.syncId];
        if (!_remoteWins(remote, row, tomb)) continue;
        if (remote.deleted) {
          changed++;
          if (row != null) {
            await _db.customUpdate(
              'DELETE FROM ${part.table} WHERE sync_id = ?',
              variables: [Variable(remote.syncId)],
              updates: {table},
              updateKind: UpdateKind.delete,
            );
          }
          await _db.markDeleted(remote.syncId, part.kind, remote.stamp);
          continue;
        }
        final r = remote.record!;
        int? parentId;
        if (part.parentColumn != null) {
          parentId = parentIds[r['pai']];
          if (parentId == null) continue;
        }
        changed++;
        await _deleteTomb(remote.syncId);
        final values = <String, Object?>{
          for (final MapEntry(:key, :value)
              in (r['campos'] as Map<String, dynamic>).entries)
            if (columns.contains(key) && !_reservedColumns.contains(key))
              key: value,
          'updated_at': (r['updatedAt'] as int) ~/ 1000,
          'sync_id': remote.syncId,
          if (part.parentColumn != null) part.parentColumn!: parentId,
        };
        final names = values.keys.toList();
        final vars = [for (final n in names) Variable(values[n])];
        if (row == null) {
          await _db.customInsert(
            'INSERT INTO ${part.table} (${names.join(', ')}) '
            'VALUES (${List.filled(names.length, '?').join(', ')})',
            variables: vars,
            updates: {table},
          );
        } else {
          await _db.customUpdate(
            'UPDATE ${part.table} SET '
            '${names.map((n) => '$n = ?').join(', ')} WHERE sync_id = ?',
            variables: [...vars, Variable(remote.syncId)],
            updates: {table},
            updateKind: UpdateKind.update,
          );
        }
        if (part.kind == 'cartao') appliedCards.add(r);
      }
    }

    // Ligações dos cartões: capa, task e etiquetas (depois que tudo existe).
    if (appliedCards.isNotEmpty) {
      final attachments = await _idsBySync('card_attachments');
      final labels = await _idsBySync('board_labels');
      final tasks = {
        for (final t in await _db.select(_db.tasks).get()) t.syncId: t.id,
      };
      final cards = await _idsBySync('board_cards');
      for (final r in appliedCards) {
        final id = cards[r['syncId']];
        if (id == null) continue;
        final refs = (r['refs'] as Map?) ?? const {};
        await (_db.update(_db.boardCards)..where((c) => c.id.equals(id))).write(
          BoardCardsCompanion(
            coverAttachmentId: Value(attachments[refs['capa']]),
            taskId: Value(tasks[refs['task']]),
          ),
        );
        await (_db.delete(
          _db.boardCardLabels,
        )..where((x) => x.cardId.equals(id))).go();
        for (final s in _tagIdsOf(r)) {
          final label = labels[s];
          if (label == null) continue;
          await _db
              .into(_db.boardCardLabels)
              .insert(
                BoardCardLabelsCompanion.insert(cardId: id, labelId: label),
                mode: InsertMode.insertOrIgnore,
              );
        }
      }
    }

    // Filhos cujo pai foi apagado em outro aparelho (enquanto eles eram
    // criados aqui) saem também, com a marca de apagado.
    final now = _clock();
    for (final part in _boardParts) {
      final parent = part.parentKind;
      if (parent == null) continue;
      final parentTable = _partOf(parent).table;
      final table = _tableNamed(part.table);
      final orphans = await _db
          .customSelect(
            'SELECT sync_id FROM ${part.table} WHERE ${part.parentColumn} '
            'NOT IN (SELECT id FROM $parentTable)',
            readsFrom: {table},
          )
          .get();
      for (final o in orphans) {
        final syncId = o.read<String>('sync_id');
        await _db.customUpdate(
          'DELETE FROM ${part.table} WHERE sync_id = ?',
          variables: [Variable(syncId)],
          updates: {table},
          updateKind: UpdateKind.delete,
        );
        await _db.markDeleted(syncId, part.kind, now);
      }
    }
    await _db.customUpdate(
      'UPDATE board_cards SET cover_attachment_id = NULL '
      'WHERE cover_attachment_id IS NOT NULL '
      'AND cover_attachment_id NOT IN (SELECT id FROM card_attachments)',
      updates: {_db.boardCards},
    );
    return changed;
  }

  /// Linhas das partes dos quadros como JSON (`campos` são os valores
  /// crus das colunas; as ligações viram `syncId`).
  Future<Map<String, Map<String, _Version>>> _readBoardParts() async {
    final syncOf = <String, Map<int, String>>{};
    final rowsOf = <String, List<Map<String, Object?>>>{};
    for (final part in _boardParts) {
      final rows = [
        for (final r
            in await _db
                .customSelect(
                  'SELECT * FROM ${part.table}',
                  readsFrom: {_tableNamed(part.table)},
                )
                .get())
          r.data,
      ];
      rowsOf[part.kind] = rows;
      syncOf[part.kind] = {
        for (final r in rows) r['id']! as int: r['sync_id']! as String,
      };
    }
    final taskSync = {
      for (final t in await _db.select(_db.tasks).get()) t.id: t.syncId,
    };
    final cardLabels = <int, List<String>>{};
    for (final l in await _db.select(_db.boardCardLabels).get()) {
      final s = syncOf['etiqueta']![l.labelId];
      if (s != null) (cardLabels[l.cardId] ??= []).add(s);
    }

    final out = <String, Map<String, _Version>>{};
    for (final part in _boardParts) {
      final map = out[part.kind] = <String, _Version>{};
      for (final row in rowsOf[part.kind]!) {
        final record = <String, dynamic>{
          'syncId': row['sync_id'],
          'updatedAt': (row['updated_at']! as int) * 1000,
          if (part.parentColumn != null)
            'pai': syncOf[part.parentKind]![row[part.parentColumn]],
          'campos': {
            for (final MapEntry(:key, :value) in row.entries)
              if (!_reservedColumns.contains(key) && key != part.parentColumn)
                key: value,
          },
          if (part.kind == 'cartao') ...{
            'refs': {
              'capa': syncOf['anexo']![row['cover_attachment_id']],
              'task': taskSync[row['task_id']],
            },
            'tags': [...?cardLabels[row['id']]]..sort(),
          },
        };
        map[record['syncId'] as String] = _Version.row(record);
      }
    }
    return out;
  }

  /// Confere uma parte dos quadros vinda de fora antes de mexer no banco.
  static void _checkPart(Map<String, dynamic> r) {
    r['syncId'] as String;
    r['updatedAt'] as int;
    r['campos'] as Map<String, dynamic>;
    r['pai'] as String?;
    _tagIdsOf(r);
  }

  // ---------------------------------------------------------------------
  // Arquivos dos anexos
  // ---------------------------------------------------------------------

  /// Envia os anexos que só existem aqui, baixa os que faltam aqui e tira
  /// do meio de troca os que foram apagados. Erros viram avisos (os dados
  /// já foram sincronizados).
  Future<List<String>> _syncFiles(
    SyncTransport transport,
    AttachmentStore store,
  ) async {
    try {
      final remote = await transport.listFiles();
      var failed = 0;
      for (final a in await _db.select(_db.cardAttachments).get()) {
        final name = AttachmentStore.storedName(a.syncId, a.name);
        final file = await store.fileFor(a.syncId, a.name);
        try {
          final here = await file.exists();
          if (here && !remote.contains(name)) {
            await transport.putFile(name, file);
          } else if (!here && remote.contains(name)) {
            await transport.getFile(name, file);
          }
        } on SyncException {
          rethrow;
        } on Object {
          failed++;
        }
      }
      final deleted = {
        for (final t in await (_db.select(
          _db.syncTombstones,
        )..where((t) => t.kind.equals('anexo'))).get())
          t.syncId,
      };
      final gone = [
        for (final n in remote)
          if (deleted.contains(n.split('.').first)) n,
      ];
      if (gone.isNotEmpty) await transport.deleteFiles(gone);
      return [
        if (failed > 0)
          failed == 1
              ? 'Um anexo não foi enviado ou baixado agora. Tento de novo na '
                    'próxima.'
              : '$failed anexos não foram enviados ou baixados agora. Tento '
                    'de novo na próxima.',
      ];
    } on SyncException catch (e) {
      return ['Anexos: ${e.message}'];
    } on Object {
      return ['Anexos: não consegui trocar os arquivos agora.'];
    }
  }

  static void _keepBest(Map<String, _Version> map, _Version v) {
    final current = map[v.syncId];
    if (current == null || v.beats(current)) map[v.syncId] = v;
  }

  /// A versão de fora só entra se vencer o que existe aqui.
  static bool _remoteWins(_Version remote, _Version? row, _Version? tomb) {
    for (final mine in [row, tomb]) {
      if (mine != null && !remote.beats(mine)) return false;
    }
    return true;
  }

  Future<void> _deleteTomb(String syncId) => (_db.delete(
    _db.syncTombstones,
  )..where((t) => t.syncId.equals(syncId))).go();

  Future<_Local> _readLocal() async {
    final tasks = await _db.select(_db.tasks).get();
    final events = await _db.select(_db.events).get();
    final exceptions = await _db.select(_db.eventExceptions).get();
    final diary = await _db.select(_db.diaryEntries).get();
    final tagRows = await _db.select(_db.tags).get();
    final tagSync = {for (final t in tagRows) t.id: t.syncId};
    Map<int, List<String>> links(Iterable<(int, int)> pairs) {
      final out = <int, List<String>>{};
      for (final (item, tag) in pairs) {
        final s = tagSync[tag];
        if (s != null) (out[item] ??= []).add(s);
      }
      return out;
    }

    final taskTags = links([
      for (final l in await _db.select(_db.taskTags).get()) (l.taskId, l.tagId),
    ]);
    final eventTags = links([
      for (final l in await _db.select(_db.eventTags).get())
        (l.eventId, l.tagId),
    ]);
    final diaryTags = links([
      for (final l in await _db.select(_db.diaryTags).get())
        (l.entryId, l.tagId),
    ]);
    final emotionRows = await _db.select(_db.emotions).get();
    final emotionSync = {for (final e in emotionRows) e.id: e.syncId};
    final diaryEmotions = <int, List<String>>{};
    for (final l in await _db.select(_db.diaryEmotions).get()) {
      final s = emotionSync[l.emotionId];
      if (s != null) (diaryEmotions[l.entryId] ??= []).add(s);
    }
    final tombs = await _db.select(_db.syncTombstones).get();

    final syncIdOf = {for (final t in tasks) t.id: t.syncId};
    final skipped = <int, List<int>>{};
    for (final x in exceptions) {
      (skipped[x.eventId] ??= []).add(x.day.millisecondsSinceEpoch);
    }
    return _Local(
      tasks: {
        for (final t in tasks)
          t.syncId: _Version.row(
            _taskJson(
              t,
              t.repeatedFromId == null ? null : syncIdOf[t.repeatedFromId],
              t.parentId == null ? null : syncIdOf[t.parentId],
              taskTags[t.id] ?? const [],
            ),
          ),
      },
      events: {
        for (final e in events)
          e.syncId: _Version.row(
            _eventJson(
              e,
              skipped[e.id] ?? const [],
              eventTags[e.id] ?? const [],
            ),
          ),
      },
      diary: {
        for (final d in diary)
          d.syncId: _Version.row(
            _diaryJson(
              d,
              diaryTags[d.id] ?? const [],
              diaryEmotions[d.id] ?? const [],
            ),
          ),
      },
      tags: {for (final t in tagRows) t.syncId: _Version.row(_tagJson(t))},
      emotions: {
        for (final e in emotionRows) e.syncId: _Version.row(_emotionJson(e)),
      },
      tombstones: {
        for (final t in tombs)
          t.syncId: _Version.deleted(t.syncId, t.deletedAt),
      },
      tombstoneKinds: {for (final t in tombs) t.syncId: t.kind},
      boardParts: await _readBoardParts(),
    );
  }

  /// O JSON com tudo o que este aparelho tem (ordem fixa: o mesmo conteúdo
  /// gera sempre o mesmo texto).
  Future<String> _ownContent(String myId) async {
    final local = await _readLocal();
    String sortedBy(Map<String, dynamic> m) => m['syncId'] as String;
    final tasks = [for (final v in local.tasks.values) v.record!]
      ..sort((a, b) => sortedBy(a).compareTo(sortedBy(b)));
    final events = [for (final v in local.events.values) v.record!]
      ..sort((a, b) => sortedBy(a).compareTo(sortedBy(b)));
    final diary = [for (final v in local.diary.values) v.record!]
      ..sort((a, b) => sortedBy(a).compareTo(sortedBy(b)));
    final tagList = [for (final v in local.tags.values) v.record!]
      ..sort((a, b) => sortedBy(a).compareTo(sortedBy(b)));
    final emotionList = [for (final v in local.emotions.values) v.record!]
      ..sort((a, b) => sortedBy(a).compareTo(sortedBy(b)));
    final tombs = local.tombstones.values.toList()
      ..sort((a, b) => a.syncId.compareTo(b.syncId));
    final parts = {
      for (final p in _boardParts)
        p.key: [for (final v in local.boardParts[p.kind]!.values) v.record!]
          ..sort((a, b) => sortedBy(a).compareTo(sortedBy(b))),
    };

    return const JsonEncoder.withIndent(' ').convert({
      'formato': formatVersion,
      'aparelho': {'id': myId, 'nome': _deviceName},
      'tasks': tasks,
      'eventos': events,
      'diario': diary,
      'tags': tagList,
      'emocoes': emotionList,
      'quadros': parts,
      'apagados': [
        for (final t in tombs)
          {
            'syncId': t.syncId,
            'tipo': local.tombstoneKinds[t.syncId],
            'em': t.stamp.millisecondsSinceEpoch,
          },
      ],
    });
  }

  // ---------------------------------------------------------------------
  // Conversão de/para JSON
  // ---------------------------------------------------------------------

  static int? _ms(DateTime? d) => d?.millisecondsSinceEpoch;
  static DateTime? _date(Object? v) =>
      v == null ? null : DateTime.fromMillisecondsSinceEpoch(v as int);

  static Map<String, dynamic> _taskJson(
    Task t,
    String? repeatedFrom,
    String? parent,
    List<String> tags,
  ) => {
    'syncId': t.syncId,
    'title': t.title,
    'notes': t.notes,
    'priority': t.priority.index,
    'dueAt': _ms(t.dueAt),
    'dueHasTime': t.dueHasTime,
    'estimatedPomodoros': t.estimatedPomodoros,
    'completedPomodoros': t.completedPomodoros,
    'recurrence': t.recurrence?.encode(),
    'repeatedFrom': repeatedFrom,
    'parent': parent,
    'tags': [...tags]..sort(),
    'completedAt': _ms(t.completedAt),
    'createdAt': _ms(t.createdAt),
    'updatedAt': _ms(t.updatedAt),
  };

  static TasksCompanion _taskCompanion(Map<String, dynamic> r) {
    final priority = r['priority'] as int;
    final recurrence = r['recurrence'] as String?;
    return TasksCompanion(
      syncId: Value(r['syncId'] as String),
      title: Value(r['title'] as String),
      notes: Value(r['notes'] as String?),
      priority: Value(
        TaskPriority.values[priority.clamp(0, TaskPriority.values.length - 1)],
      ),
      dueAt: Value(_date(r['dueAt'])),
      dueHasTime: Value(r['dueHasTime'] as bool),
      estimatedPomodoros: Value(r['estimatedPomodoros'] as int),
      completedPomodoros: Value(r['completedPomodoros'] as int),
      recurrence: Value(
        recurrence == null ? null : Recurrence.decode(recurrence),
      ),
      completedAt: Value(_date(r['completedAt'])),
      createdAt: Value(_date(r['createdAt'])!),
      updatedAt: Value(_date(r['updatedAt'])!),
    );
  }

  static Map<String, dynamic> _eventJson(
    Event e,
    List<int> skipped,
    List<String> tags,
  ) => {
    'syncId': e.syncId,
    'title': e.title,
    'notes': e.notes,
    'startAt': _ms(e.startAt),
    'durationMinutes': e.durationMinutes,
    'allDay': e.allDay,
    'color': e.color,
    'recurrence': e.recurrence?.encode(),
    'skipped': [...skipped]..sort(),
    'tags': [...tags]..sort(),
    'createdAt': _ms(e.createdAt),
    'updatedAt': _ms(e.updatedAt),
  };

  static EventsCompanion _eventCompanion(Map<String, dynamic> r) {
    final recurrence = r['recurrence'] as String?;
    return EventsCompanion(
      syncId: Value(r['syncId'] as String),
      title: Value(r['title'] as String),
      notes: Value(r['notes'] as String?),
      startAt: Value(_date(r['startAt'])!),
      durationMinutes: Value(r['durationMinutes'] as int),
      allDay: Value(r['allDay'] as bool),
      color: Value(r['color'] as int),
      recurrence: Value(
        recurrence == null ? null : Recurrence.decode(recurrence),
      ),
      createdAt: Value(_date(r['createdAt'])!),
      updatedAt: Value(_date(r['updatedAt'])!),
    );
  }

  static Map<String, dynamic> _diaryJson(
    DiaryEntry d,
    List<String> tags,
    List<String> emotions,
  ) => {
    'syncId': d.syncId,
    'body': d.body,
    'writtenAt': _ms(d.writtenAt),
    'tags': [...tags]..sort(),
    'emocoes': [...emotions]..sort(),
    'createdAt': _ms(d.createdAt),
    'updatedAt': _ms(d.updatedAt),
  };

  static DiaryEntriesCompanion _diaryCompanion(Map<String, dynamic> r) =>
      DiaryEntriesCompanion(
        syncId: Value(r['syncId'] as String),
        body: Value(r['body'] as String),
        writtenAt: Value(_date(r['writtenAt'])!),
        createdAt: Value(_date(r['createdAt'])!),
        updatedAt: Value(_date(r['updatedAt'])!),
      );

  static Map<String, dynamic> _tagJson(Tag t) => {
    'syncId': t.syncId,
    'name': t.name,
    'color': t.color,
    'createdAt': _ms(t.createdAt),
    'updatedAt': _ms(t.updatedAt),
  };

  static TagsCompanion _tagCompanion(Map<String, dynamic> r) => TagsCompanion(
    syncId: Value(r['syncId'] as String),
    name: Value(r['name'] as String),
    color: Value(r['color'] as int),
    createdAt: Value(_date(r['createdAt'])!),
    updatedAt: Value(_date(r['updatedAt'])!),
  );

  static Map<String, dynamic> _emotionJson(Emotion e) => {
    'syncId': e.syncId,
    'name': e.name,
    'emoji': e.emoji,
    'color': e.color,
    'position': e.position,
    'createdAt': _ms(e.createdAt),
    'updatedAt': _ms(e.updatedAt),
  };

  static EmotionsCompanion _emotionCompanion(Map<String, dynamic> r) =>
      EmotionsCompanion(
        syncId: Value(r['syncId'] as String),
        name: Value(r['name'] as String),
        emoji: Value(r['emoji'] as String),
        color: Value(r['color'] as int),
        position: Value((r['position'] as num).toDouble()),
        createdAt: Value(_date(r['createdAt'])!),
        updatedAt: Value(_date(r['updatedAt'])!),
      );

  /// Códigos das emoções de uma página vinda de fora.
  static List<String> _emotionIdsOf(Map<String, dynamic> r) =>
      ((r['emocoes'] as List?) ?? const []).cast<String>().toList();

  /// Códigos das tags de um item vindo de fora (lista vazia se não tiver).
  static List<String> _tagIdsOf(Map<String, dynamic> r) =>
      ((r['tags'] as List?) ?? const []).cast<String>().toList();

  static String _defaultDeviceName() {
    final os = switch (Platform.operatingSystem) {
      'android' => 'Android',
      'windows' => 'Windows',
      'linux' => 'Linux',
      'macos' => 'macOS',
      'ios' => 'iPhone',
      final other => other,
    };
    try {
      return '$os (${Platform.localHostname})';
    } on Object {
      return os;
    }
  }
}

/// Cópia de outro aparelho, como chegou do meio de troca.
class RemoteSnapshot {
  const RemoteSnapshot({
    required this.label,
    this.content,
    this.deviceName,
    this.writtenAt,
    this.onApplied,
  });

  /// Nome do arquivo ou do aparelho (para avisos).
  final String label;

  /// O JSON. Nulo = igual ao da última junção (não precisa juntar de novo).
  final String? content;
  final String? deviceName;
  final DateTime? writtenAt;

  /// Chamado depois que a cópia foi juntada ao banco.
  final void Function()? onApplied;
}

/// Meio de troca entre os aparelhos: a nuvem ([CloudAccount]) ou a pasta
/// ([FolderTransport]).
abstract class SyncTransport {
  /// Cópias dos outros aparelhos. Lança [SyncException].
  Future<List<RemoteSnapshot>> readOthers(String myId);

  /// Grava a cópia deste aparelho. Lança [SyncException].
  Future<void> writeOwn(String myId, String deviceName, String content);

  /// A sincronização terminou bem.
  void committed() {}

  /// Anexos: nomes dos arquivos guardados no meio de troca.
  Future<Set<String>> listFiles();

  /// Envia um anexo. Lança [SyncException].
  Future<void> putFile(String name, File file);

  /// Baixa um anexo para [dest]. Falso se ele não existe lá.
  Future<bool> getFile(String name, File dest);

  /// Tira anexos apagados do meio de troca.
  Future<void> deleteFiles(Iterable<String> names);
}

/// Pasta comum (Syncthing): um arquivo `TDAH-sync/<aparelho>.json` por
/// aparelho.
class FolderTransport extends SyncTransport {
  FolderTransport(this.path);

  final String path;

  Directory get _dir => Directory(
    '${Directory(path).path}${Platform.pathSeparator}'
    '${SyncRepository.subfolder}',
  );

  @override
  Future<List<RemoteSnapshot>> readOthers(String myId) async {
    if (!await Directory(path).exists()) {
      throw SyncException('A pasta "$path" não existe mais.');
    }
    final out = <RemoteSnapshot>[];
    try {
      await _dir.create(recursive: true);
      await for (final entity in _dir.list()) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        // Só arquivos de aparelho. Cópias de conflito do Syncthing
        // (`*.sync-conflict-*`) e temporários ficam de fora.
        if (!name.endsWith('.json') || name.contains('sync-conflict')) {
          continue;
        }
        if (name == '$myId.json') continue;
        var content = '';
        DateTime? writtenAt;
        try {
          content = await entity.readAsString();
          writtenAt = await entity.lastModified();
        } on Object {
          // Fica vazio: vira aviso e tenta de novo na próxima.
        }
        out.add(
          RemoteSnapshot(label: name, content: content, writtenAt: writtenAt),
        );
      }
    } on FileSystemException catch (e) {
      throw SyncException(_fsMessage(e, path));
    }
    return out;
  }

  @override
  Future<void> writeOwn(String myId, String deviceName, String content) async {
    try {
      final dir = _dir;
      await dir.create(recursive: true);
      final file = File('${dir.path}${Platform.pathSeparator}$myId.json');
      // Nada mudou: não regrava (evita tráfego à toa no Syncthing).
      if (await file.exists() && await file.readAsString() == content) return;
      // Grava num temporário e renomeia, para ninguém ler o arquivo pela
      // metade.
      final tmp = File('${dir.path}${Platform.pathSeparator}.$myId.json.tmp');
      await tmp.writeAsString(content, flush: true);
      await tmp.rename(file.path);
    } on FileSystemException catch (e) {
      throw SyncException(_fsMessage(e, path));
    }
  }

  /// Anexos ficam em `TDAH-sync/anexos/`.
  Directory get _files =>
      Directory('${_dir.path}${Platform.pathSeparator}anexos');

  File _fileNamed(String name) =>
      File('${_files.path}${Platform.pathSeparator}$name');

  @override
  Future<Set<String>> listFiles() async {
    try {
      if (!await _files.exists()) return {};
      return {
        await for (final e in _files.list())
          if (e is File &&
              !e.uri.pathSegments.last.startsWith('.') &&
              !e.uri.pathSegments.last.contains('sync-conflict'))
            e.uri.pathSegments.last,
      };
    } on FileSystemException catch (e) {
      throw SyncException(_fsMessage(e, path));
    }
  }

  @override
  Future<void> putFile(String name, File file) async {
    try {
      await _files.create(recursive: true);
      final tmp = File('${_files.path}${Platform.pathSeparator}.$name.tmp');
      await file.copy(tmp.path);
      await tmp.rename(_fileNamed(name).path);
    } on FileSystemException catch (e) {
      throw SyncException(_fsMessage(e, path));
    }
  }

  @override
  Future<bool> getFile(String name, File dest) async {
    final src = _fileNamed(name);
    if (!await src.exists()) return false;
    final tmp = File('${dest.path}.tmp');
    await src.copy(tmp.path);
    await tmp.rename(dest.path);
    return true;
  }

  @override
  Future<void> deleteFiles(Iterable<String> names) async {
    for (final n in names) {
      final f = _fileNamed(n);
      if (await f.exists()) await f.delete();
    }
  }

  static String _fsMessage(FileSystemException e, String path) {
    final denied =
        e.osError?.errorCode == 13 || e.osError?.errorCode == 5; // EACCES
    return denied
        ? 'Sem permissão para usar a pasta "$path".'
        : 'Erro ao usar a pasta "$path": ${e.message}';
  }
}

/// Uma versão de um item: a linha (como JSON) ou uma marca de apagado.
class _Version {
  _Version.row(Map<String, dynamic> this.record)
    : syncId = record['syncId'] as String,
      stamp = DateTime.fromMillisecondsSinceEpoch(record['updatedAt'] as int),
      deleted = false,
      _encoded = jsonEncode(record);

  _Version.deleted(this.syncId, this.stamp)
    : record = null,
      deleted = true,
      _encoded = '';

  final String syncId;
  final DateTime stamp;
  final bool deleted;
  final Map<String, dynamic>? record;
  final String _encoded;

  /// Mais recente vence. Empate: apagado vence; entre duas edições, um
  /// critério fixo (o texto) para todos os aparelhos chegarem ao mesmo.
  bool beats(_Version other) {
    final c = stamp.compareTo(other.stamp);
    if (c != 0) return c > 0;
    if (deleted != other.deleted) return deleted;
    if (deleted) return false;
    return _encoded.compareTo(other._encoded) > 0;
  }
}

class _Local {
  _Local({
    required this.tasks,
    required this.events,
    required this.diary,
    required this.tags,
    required this.emotions,
    required this.tombstones,
    required this.tombstoneKinds,
    required this.boardParts,
  });

  /// Partes dos quadros: tipo (`quadro`, `cartao`…) → `syncId` → versão.
  final Map<String, Map<String, _Version>> boardParts;
  final Map<String, _Version> tasks;
  final Map<String, _Version> events;
  final Map<String, _Version> diary;
  final Map<String, _Version> tags;
  final Map<String, _Version> emotions;
  final Map<String, _Version> tombstones;
  final Map<String, String> tombstoneKinds;
}

class _Tomb {
  _Tomb(this.syncId, this.kind, this.deletedAt);
  final String syncId;
  final String kind;
  final DateTime deletedAt;
}

/// Conteúdo do arquivo de outro aparelho.
class _Snapshot {
  _Snapshot({
    required this.format,
    required this.deviceId,
    required this.deviceName,
    required this.tasks,
    required this.events,
    required this.diary,
    required this.tags,
    required this.emotions,
    required this.tombstones,
    required this.boardParts,
  });

  factory _Snapshot.fromJson(Map<String, dynamic> json) {
    final device = json['aparelho'] as Map<String, dynamic>;
    List<Map<String, dynamic>> list(String key) =>
        ((json[key] as List?) ?? const []).cast<Map<String, dynamic>>();
    return _Snapshot(
      format: json['formato'] as int,
      deviceId: device['id'] as String,
      deviceName: device['nome'] as String,
      tasks: list('tasks'),
      events: list('eventos'),
      diary: list('diario'),
      tags: list('tags'),
      emotions: list('emocoes'),
      boardParts: {
        for (final p in _boardParts)
          p.kind: (((json['quadros'] as Map?)?[p.key] as List?) ?? const [])
              .cast<Map<String, dynamic>>(),
      },
      tombstones: [
        for (final t in list('apagados'))
          _Tomb(
            t['syncId'] as String,
            t['tipo'] as String,
            DateTime.fromMillisecondsSinceEpoch(t['em'] as int),
          ),
      ],
    );
  }

  final int format;
  final String deviceId;
  final String deviceName;
  final List<Map<String, dynamic>> tasks;
  final List<Map<String, dynamic>> events;
  final List<Map<String, dynamic>> diary;
  final List<Map<String, dynamic>> tags;
  final List<Map<String, dynamic>> emotions;
  final List<_Tomb> tombstones;
  final Map<String, List<Map<String, dynamic>>> boardParts;
}

/// Uma parte dos quadros na sincronização (tabela, tipo da marca de apagado
/// e chave no JSON). A ordem da lista importa: pais antes dos filhos.
class _BoardPart {
  const _BoardPart(
    this.kind,
    this.key,
    this.table, {
    this.parentColumn,
    this.parentKind,
  });

  final String kind;
  final String key;
  final String table;
  final String? parentColumn;
  final String? parentKind;
}

const _boardParts = [
  _BoardPart('quadro', 'quadros', 'boards'),
  _BoardPart(
    'lista',
    'listas',
    'board_lists',
    parentColumn: 'board_id',
    parentKind: 'quadro',
  ),
  _BoardPart(
    'etiqueta',
    'etiquetas',
    'board_labels',
    parentColumn: 'board_id',
    parentKind: 'quadro',
  ),
  _BoardPart(
    'cartao',
    'cartoes',
    'board_cards',
    parentColumn: 'list_id',
    parentKind: 'lista',
  ),
  _BoardPart(
    'checklist',
    'checklists',
    'card_checklists',
    parentColumn: 'card_id',
    parentKind: 'cartao',
  ),
  _BoardPart(
    'item',
    'itens',
    'checklist_items',
    parentColumn: 'checklist_id',
    parentKind: 'checklist',
  ),
  _BoardPart(
    'comentario',
    'comentarios',
    'card_comments',
    parentColumn: 'card_id',
    parentKind: 'cartao',
  ),
  _BoardPart(
    'historico',
    'historico',
    'card_activities',
    parentColumn: 'card_id',
    parentKind: 'cartao',
  ),
  _BoardPart(
    'anexo',
    'anexos',
    'card_attachments',
    parentColumn: 'card_id',
    parentKind: 'cartao',
  ),
];

_BoardPart _partOf(String kind) =>
    _boardParts.firstWhere((p) => p.kind == kind);

/// Colunas que não viajam em `campos`: o id é só deste aparelho e as
/// ligações com outros itens vão como `syncId`.
const _reservedColumns = {
  'id',
  'sync_id',
  'updated_at',
  'cover_attachment_id',
  'task_id',
};
