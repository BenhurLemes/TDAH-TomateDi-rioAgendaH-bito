import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tdah_app/data/cloud_account.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/diary_repository.dart';
import 'package:tdah_app/data/sync_repository.dart';
import 'package:tdah_app/data/task_repository.dart';

const url = 'https://teste.supabase.co';
const apiKey = 'chave-publica';

/// Um Supabase de mentira: Auth (senha e refresh token) e a tabela
/// `tdah_sync` com a regra "cada conta só vê as suas linhas".
class FakeSupabase {
  final users = <String, (String password, String id)>{};
  final _access = <String, String>{};
  final _refresh = <String, String>{};
  final rows = <(String, String), Map<String, dynamic>>{};
  final requests = <String>[];
  bool tableExists = true;

  /// Storage (anexos): `<usuário>/<arquivo>` → bytes.
  final objects = <String, List<int>>{};
  bool bucketExists = true;
  int _counter = 0;
  int _clock = 0;

  late final client = MockClient(_handle);

  Map<String, dynamic> _session(String userId) {
    final access = 'a${_counter++}';
    final refresh = 'r${_counter++}';
    _access[access] = userId;
    _refresh[refresh] = userId;
    return {
      'access_token': access,
      'refresh_token': refresh,
      'expires_in': 3600,
      'user': {'id': userId},
    };
  }

  /// Revoga todas as sessões (ex.: senha trocada).
  void revokeAll() {
    _access.clear();
    _refresh.clear();
  }

  Future<http.Response> _handle(http.Request req) async {
    final path = req.url.path;
    final query = req.url.query;
    requests.add('${req.method} $path?$query');
    if (req.headers['apikey'] != apiKey) {
      return http.Response('{"message":"Invalid API key"}', 401);
    }
    if (path == '/auth/v1/token') {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      if (req.url.queryParameters['grant_type'] == 'password') {
        final user = users[body['email']];
        if (user == null || user.$1 != body['password']) {
          return http.Response('{"error_code":"invalid_credentials"}', 400);
        }
        return http.Response(jsonEncode(_session(user.$2)), 200);
      }
      final userId = _refresh.remove(body['refresh_token']);
      if (userId == null) {
        return http.Response('{"error_code":"refresh_token_not_found"}', 400);
      }
      return http.Response(jsonEncode(_session(userId)), 200);
    }
    if (path == '/auth/v1/logout') return http.Response('', 204);
    if (path.startsWith('/storage/v1/')) return _storage(req);
    if (path != '/rest/v1/tdah_sync') return http.Response('', 404);
    if (!tableExists) {
      return http.Response('{"code":"PGRST205"}', 404);
    }
    final token = req.headers['Authorization']!.substring('Bearer '.length);
    final user = _access[token];
    if (user == null) return http.Response('{"code":"PGRST301"}', 401);

    if (req.method == 'GET') {
      final params = req.url.queryParameters;
      final fields = params['select']!.split(',');
      bool keep(String device) {
        final f = params['device_id']!;
        if (f.startsWith('neq.')) return device != f.substring(4);
        final ids = f
            .substring(4, f.length - 1)
            .split(',')
            .map((s) => s.replaceAll('"', ''));
        return ids.contains(device);
      }

      return http.Response.bytes(
        utf8.encode(
          jsonEncode([
            for (final MapEntry(:key, :value) in rows.entries)
              if (key.$1 == user && keep(key.$2))
                {for (final f in fields) f: value[f]},
          ]),
        ),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }
    final body = jsonDecode(req.body) as Map<String, dynamic>;
    if (body['user_id'] != user) return http.Response('{"code":"42501"}', 403);
    rows[(user, body['device_id'] as String)] = {
      'device_id': body['device_id'],
      'device_name': body['device_name'],
      'data': body['data'],
      'updated_at': DateTime.utc(
        2026,
        12,
        1,
        12,
        0,
        _clock++,
      ).toIso8601String(),
    };
    return http.Response('', 201);
  }
}

extension on FakeSupabase {
  /// Storage com a regra "cada conta só mexe na própria pasta".
  http.Response _storage(http.Request req) {
    final token = req.headers['Authorization']!.substring('Bearer '.length);
    final user = _access[token];
    if (user == null) return http.Response('{"error":"Unauthorized"}', 401);
    if (!bucketExists) {
      return http.Response('{"error":"Bucket not found"}', 404);
    }
    const base = '/storage/v1/object/';
    final rest = Uri.decodeFull(req.url.path.substring(base.length));
    if (rest == 'list/tdah-anexos') {
      final prefix = (jsonDecode(req.body) as Map)['prefix'] as String;
      if (prefix != user) return http.Response('[]', 200);
      return http.Response(
        jsonEncode([
          for (final k in objects.keys)
            if (k.startsWith('$user/'))
              {'name': k.substring(user.length + 1), 'id': k},
        ]),
        200,
      );
    }
    if (req.method == 'DELETE' && rest == 'tdah-anexos') {
      for (final p in (jsonDecode(req.body) as Map)['prefixes'] as List) {
        if ((p as String).startsWith('$user/')) objects.remove(p);
      }
      return http.Response('[]', 200);
    }
    final key = rest
        .replaceFirst('authenticated/', '')
        .replaceFirst('tdah-anexos/', '');
    if (!key.startsWith('$user/')) {
      return http.Response('{"error":"row-level security"}', 403);
    }
    if (req.method == 'POST') {
      objects[key] = req.bodyBytes;
      return http.Response('{"Key":"$key"}', 200);
    }
    final data = objects[key];
    if (data == null) return http.Response('{"error":"not_found"}', 400);
    return http.Response.bytes(data, 200);
  }
}

class Device {
  Device(String name, FakeSupabase server)
    : db = AppDatabase(NativeDatabase.memory()) {
    tasks = TaskRepository(db, clock: () => now);
    diary = DiaryRepository(db, clock: () => now);
    cloud = CloudAccount(db, client: server.client, clock: () => now);
    sync = SyncRepository(db, clock: () => now, deviceName: name, cloud: cloud);
  }

  final AppDatabase db;
  late final TaskRepository tasks;
  late final DiaryRepository diary;
  late final CloudAccount cloud;
  late final SyncRepository sync;
  DateTime now = DateTime(2026, 12, 1, 10);

  Future<void> signIn({
    String email = 'eu@exemplo.com',
    String pass = '123',
    bool remember = true,
  }) => cloud.signIn(
    url: url,
    apiKey: apiKey,
    email: email,
    password: pass,
    remember: remember,
  );

  void tick([int seconds = 5]) => now = now.add(Duration(seconds: seconds));

  Future<List<Task>> allTasks() => db.select(db.tasks).get();
}

void main() {
  late FakeSupabase server;
  late Device a;
  late Device b;

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() {
    server = FakeSupabase()
      ..users['eu@exemplo.com'] = ('123', 'user-1')
      ..users['outra@exemplo.com'] = ('456', 'user-2');
    a = Device('Desktop', server);
    b = Device('Celular', server);
  });

  tearDown(() async {
    await a.db.close();
    await b.db.close();
  });

  test('task e diário passam de um aparelho ao outro pela nuvem', () async {
    await a.signIn();
    await b.signIn();
    final id = await a.tasks.add(title: 'comprar pão');
    await a.diary.add(body: 'dia bom');
    await a.sync.syncNow();

    final result = await b.sync.syncNow();
    expect(result.received, 2);
    expect(result.devices.single.name, 'Desktop');
    expect((await b.allTasks()).single.title, 'comprar pão');
    expect((await b.db.select(b.db.diaryEntries).get()).single.body, 'dia bom');

    // Volta: concluir no celular aparece no desktop.
    b.tick();
    await b.tasks.setDone((await b.allTasks()).single.id, true);
    await b.sync.syncNow();
    await a.sync.syncNow();
    final back = await (a.db.select(
      a.db.tasks,
    )..where((t) => t.id.equals(id))).getSingle();
    expect(back.completedAt, isNotNull);
  });

  test('outra conta não vê os dados', () async {
    await a.signIn();
    await b.signIn(email: 'outra@exemplo.com', pass: '456');
    await a.tasks.add(title: 'segredo');
    await a.sync.syncNow();
    final result = await b.sync.syncNow();
    expect(result.devices, isEmpty);
    expect(await b.allTasks(), isEmpty);
  });

  test('senha errada dá mensagem clara e não conecta', () async {
    await expectLater(
      a.signIn(pass: 'errada'),
      throwsA(
        isA<SyncException>().having(
          (e) => e.message,
          'mensagem',
          'E-mail ou senha incorretos.',
        ),
      ),
    );
    expect(await a.cloud.signedIn(), isFalse);
  });

  test('nada mudou: não baixa nem envia de novo', () async {
    await a.signIn();
    await b.signIn();
    await a.tasks.add(title: 'x');
    await a.sync.syncNow();
    await b.sync.syncNow();
    await a.sync.syncNow();

    server.requests.clear();
    await a.sync.syncNow();
    await b.sync.syncNow();
    expect(server.requests.where((r) => r.contains('data')), isEmpty);
    expect(server.requests.where((r) => r.startsWith('POST /rest')), isEmpty);
  });

  test('renova o token sozinho depois de uma hora', () async {
    await a.signIn();
    await a.sync.syncNow();
    a.now = a.now.add(const Duration(hours: 2));
    await a.tasks.add(title: 'mais tarde');
    server.requests.clear();
    await a.sync.syncNow();
    expect(
      server.requests.where((r) => r.contains('grant_type=refresh_token')),
      hasLength(1),
    );
    expect(await a.cloud.signedIn(), isTrue);
  });

  test(
    'sessão revogada sem "manter conectado" pede para entrar de novo',
    () async {
      await a.signIn(remember: false);
      await a.sync.syncNow();
      server.revokeAll();
      a.now = a.now.add(const Duration(hours: 2));
      await expectLater(
        a.sync.syncNow(),
        throwsA(
          isA<SyncException>().having(
            (e) => e.message,
            'mensagem',
            contains('Entre na conta de novo'),
          ),
        ),
      );
      expect(await a.cloud.signedIn(), isFalse);
    },
  );

  test('sem a tabela, explica que falta rodar o SQL', () async {
    server.tableExists = false;
    await a.signIn();
    await expectLater(
      a.sync.syncNow(),
      throwsA(
        isA<SyncException>().having(
          (e) => e.message,
          'mensagem',
          contains('comando SQL'),
        ),
      ),
    );
  });

  test('endereço sem https e com barra no fim é aceito', () {
    expect(
      CloudAccount.normalizeUrl(' teste.supabase.co/ '),
      'https://teste.supabase.co',
    );
  });

  test('manter conectado: ao reabrir o app continua na conta', () async {
    await a.signIn();
    // "Reabre o app": conta nova sobre o mesmo banco.
    final reopened = CloudAccount(a.db, client: server.client);
    expect(await reopened.signedIn(), isTrue);
    expect(await reopened.email(), 'eu@exemplo.com');
    final saved = await reopened.savedLogin();
    expect(saved.url, url);
    expect(saved.apiKey, apiKey);
    expect(saved.remember, isTrue);
  });

  test(
    'sem manter conectado: ao reabrir sai, mas lembra endereço e e-mail',
    () async {
      await a.signIn(remember: false);
      expect(await a.cloud.signedIn(), isTrue);
      final reopened = CloudAccount(a.db, client: server.client);
      expect(await reopened.signedIn(), isFalse);
      final saved = await reopened.savedLogin();
      expect(saved.email, 'eu@exemplo.com');
      expect(saved.url, url);
      expect(saved.remember, isFalse);
    },
  );

  test('manter conectado: sessão revogada entra de novo sozinho', () async {
    await a.signIn();
    await a.sync.syncNow();
    server.revokeAll();
    a.now = a.now.add(const Duration(hours: 2));
    await a.tasks.add(title: 'depois');
    await a.sync.syncNow();
    expect(await a.cloud.signedIn(), isTrue);
  });

  test('sair apaga a senha salva', () async {
    await a.signIn();
    await a.cloud.signOut();
    expect(await a.db.getSetting('nuvem.senha'), isNull);
    expect((await a.cloud.savedLogin()).email, 'eu@exemplo.com');
  });
}
