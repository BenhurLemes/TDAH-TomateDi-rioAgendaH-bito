import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';

import 'cloud_account.dart';
import 'database.dart';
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

/// Sincroniza tasks, eventos, o diário e as tags pela nuvem (Supabase) ou por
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
  }) : _clock = clock ?? DateTime.now,
       _deviceName = deviceName ?? _defaultDeviceName();

  final AppDatabase _db;

  /// Conta na nuvem (Supabase). Nula = só a pasta (ex.: nos testes).
  final CloudAccount? cloud;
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
      _db.syncTombstones,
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
        for (final item in [...snap.tasks, ...snap.events, ...snap.diary]) {
          _tagIdsOf(item);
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
      for (final t in snap.tombstones) {
        final target = switch (t.kind) {
          'event' => bestEvents,
          'diary' => bestDiary,
          'tag' => bestTags,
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
    }
    return changed;
  });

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
          d.syncId: _Version.row(_diaryJson(d, diaryTags[d.id] ?? const [])),
      },
      tags: {for (final t in tagRows) t.syncId: _Version.row(_tagJson(t))},
      tombstones: {
        for (final t in tombs)
          t.syncId: _Version.deleted(t.syncId, t.deletedAt),
      },
      tombstoneKinds: {for (final t in tombs) t.syncId: t.kind},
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
    final tombs = local.tombstones.values.toList()
      ..sort((a, b) => a.syncId.compareTo(b.syncId));

    return const JsonEncoder.withIndent(' ').convert({
      'formato': formatVersion,
      'aparelho': {'id': myId, 'nome': _deviceName},
      'tasks': tasks,
      'eventos': events,
      'diario': diary,
      'tags': tagList,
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

  static Map<String, dynamic> _diaryJson(DiaryEntry d, List<String> tags) => {
    'syncId': d.syncId,
    'body': d.body,
    'writtenAt': _ms(d.writtenAt),
    'tags': [...tags]..sort(),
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
    required this.tombstones,
    required this.tombstoneKinds,
  });

  final Map<String, _Version> tasks;
  final Map<String, _Version> events;
  final Map<String, _Version> diary;
  final Map<String, _Version> tags;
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
    required this.tombstones,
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
  final List<_Tomb> tombstones;
}
