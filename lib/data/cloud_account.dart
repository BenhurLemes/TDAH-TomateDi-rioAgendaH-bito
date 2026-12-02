import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'attachment_store.dart';
import 'database.dart';
import 'sync_repository.dart';

/// Comando SQL que cria a tabela da sincronização no Supabase.
///
/// Cada linha é o "arquivo" de um aparelho (o mesmo JSON da sincronização por
/// pasta). A segurança por linha (RLS) faz cada conta ver só as suas linhas:
/// mesmo com a chave pública, ninguém lê o diário de outra pessoa.
const supabaseSetupSql = '''
create table if not exists public.tdah_sync (
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  device_id text not null,
  device_name text not null,
  data jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (user_id, device_id)
);

alter table public.tdah_sync enable row level security;

drop policy if exists "tdah_sync_dono" on public.tdah_sync;
create policy "tdah_sync_dono" on public.tdah_sync
  for all to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

grant select, insert, update, delete on public.tdah_sync to authenticated;

create or replace function public.tdah_sync_hora()
returns trigger language plpgsql set search_path = '' as \$\$
begin
  new.updated_at := now();
  return new;
end;
\$\$;

drop trigger if exists tdah_sync_hora on public.tdah_sync;
create trigger tdah_sync_hora before insert or update on public.tdah_sync
  for each row execute function public.tdah_sync_hora();

-- Anexos dos cartões (Quadros): arquivos guardados no Storage, numa pasta
-- por usuário (só o dono lê e grava). Limite de 25 MB por arquivo.
insert into storage.buckets (id, name, public, file_size_limit)
values ('tdah-anexos', 'tdah-anexos', false, 26214400)
on conflict (id) do nothing;

drop policy if exists "tdah_anexos_dono" on storage.objects;
create policy "tdah_anexos_dono" on storage.objects
  for all to authenticated
  using (bucket_id = 'tdah-anexos'
    and (storage.foldername(name))[1] = (select auth.uid())::text)
  with check (bucket_id = 'tdah-anexos'
    and (storage.foldername(name))[1] = (select auth.uid())::text);
''';

/// Só a parte nova do SQL (anexos dos Quadros), para quem já rodou o
/// comando da sincronização antes.
const supabaseAttachmentsSql = '''
insert into storage.buckets (id, name, public, file_size_limit)
values ('tdah-anexos', 'tdah-anexos', false, 26214400)
on conflict (id) do nothing;

drop policy if exists "tdah_anexos_dono" on storage.objects;
create policy "tdah_anexos_dono" on storage.objects
  for all to authenticated
  using (bucket_id = 'tdah-anexos'
    and (storage.foldername(name))[1] = (select auth.uid())::text)
  with check (bucket_id = 'tdah-anexos'
    and (storage.foldername(name))[1] = (select auth.uid())::text);
''';

/// Conta na nuvem (Supabase): entra com e-mail e senha e troca os dados dos
/// aparelhos pela tabela `tdah_sync`.
///
/// Fala direto com a API do Supabase (Auth e REST), sem SDK. Guarda no banco
/// local só o endereço, a chave pública, o e-mail e o "refresh token" (nunca
/// a senha). O token de acesso fica só na memória e é renovado sozinho.
class CloudAccount implements SyncTransport {
  CloudAccount(this._db, {http.Client? client, DateTime Function()? clock})
    : _client = client ?? http.Client(),
      _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final http.Client _client;
  final DateTime Function() _clock;

  static const table = 'tdah_sync';
  static const bucket = 'tdah-anexos';
  static const _urlKey = 'nuvem.url';
  static const _apiKeyKey = 'nuvem.chave';
  static const _emailKey = 'nuvem.email';
  static const _userKey = 'nuvem.usuario';
  static const _refreshKey = 'nuvem.refresh';
  static const _rememberKey = 'nuvem.lembrar';
  static const _passwordKey = 'nuvem.senha';
  static const _timeout = Duration(seconds: 30);

  String? _accessToken;
  DateTime? _accessExpiresAt;

  /// `updated_at` de cada aparelho já juntado aqui (só na memória: ao abrir o
  /// app baixa tudo uma vez).
  final Map<String, String> _seen = {};
  final Map<String, String> _pendingSeen = {};

  /// Último conteúdo enviado (para não reenviar o que não mudou).
  String? _lastSent;
  String? _pendingSent;

  /// E-mail da conta conectada; nulo = fora da nuvem.
  Future<String?> email() async =>
      await _refresh() == null ? null : await _db.getSetting(_emailKey);

  Future<bool> signedIn() async => await _refresh() != null;

  /// "Manter conectado" desligado: a sessão vale só enquanto o app está
  /// aberto (o refresh token fica só na memória).
  String? _memoryRefresh;

  Future<bool> _remember() async => await _db.getSetting(_rememberKey) != '0';

  Future<String?> _refresh() async =>
      await _remember() ? _db.getSetting(_refreshKey) : _memoryRefresh;

  Future<void> _setRefresh(String? token) async {
    if (await _remember()) {
      await _db.setSetting(_refreshKey, token);
    } else {
      _memoryRefresh = token;
      await _db.setSetting(_refreshKey, null);
    }
  }

  /// O que já foi usado para entrar (preenche a tela de entrar):
  /// endereço, chave, e-mail e se é para manter conectado.
  Future<({String? url, String? apiKey, String? email, bool remember})>
  savedLogin() async => (
    url: await _db.getSetting(_urlKey),
    apiKey: await _db.getSetting(_apiKeyKey),
    email: await _db.getSetting(_emailKey),
    remember: await _remember(),
  );

  /// Endereço e chave salvos (para preencher a tela de entrar de novo).
  Future<(String?, String?)> savedProject() async =>
      (await _db.getSetting(_urlKey), await _db.getSetting(_apiKeyKey));

  /// `abcd.supabase.co`, `https://abcd.supabase.co/` → `https://abcd.supabase.co`.
  static String normalizeUrl(String raw) {
    var url = raw.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    if (url.isEmpty) return url;
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'https://$url';
    }
    return url;
  }

  /// Entra na conta. Lança [SyncException] com a mensagem para a tela.
  ///
  /// Com [remember] ("Manter conectado"), tudo fica salvo neste aparelho,
  /// inclusive a senha: se a sessão do Supabase vencer, o app entra de novo
  /// sozinho. Sem ele, a sessão dura só até fechar o app.
  Future<void> signIn({
    required String url,
    required String apiKey,
    required String email,
    required String password,
    bool remember = true,
  }) async {
    final base = normalizeUrl(url);
    final key = apiKey.trim();
    if (Uri.tryParse(base)?.host.isEmpty ?? true) {
      throw const SyncException('Endereço do projeto inválido.');
    }
    if (key.isEmpty) {
      throw const SyncException('Cole a chave pública do projeto.');
    }
    final body = await _passwordGrant(base, key, email.trim(), password);
    await _db.setSetting(_urlKey, base);
    await _db.setSetting(_apiKeyKey, key);
    await _db.setSetting(_emailKey, email.trim());
    await _db.setSetting(_rememberKey, remember ? '1' : '0');
    await _db.setSetting(_passwordKey, remember ? password : null);
    await _saveSession(body);
    _seen.clear();
    _lastSent = null;
  }

  Future<Map<String, dynamic>> _passwordGrant(
    String base,
    String key,
    String email,
    String password,
  ) async {
    final res = await _send(
      () => _client.post(
        Uri.parse('$base/auth/v1/token?grant_type=password'),
        headers: _headers(key, null),
        body: jsonEncode({'email': email, 'password': password}),
      ),
    );
    if (res.statusCode != 200) {
      final code = _errorCode(res);
      throw SyncException(switch (code) {
        'email_not_confirmed' =>
          'Este e-mail ainda não foi confirmado. No Supabase, crie o usuário '
              'com "Auto Confirm User" marcado.',
        'invalid_credentials' => 'E-mail ou senha incorretos.',
        _ when res.statusCode == 401 =>
          'A chave pública não confere com este projeto.',
        _ when res.statusCode == 404 =>
          'Não achei um projeto Supabase nesse endereço.',
        _ => 'O Supabase recusou a entrada (${res.statusCode}).',
      });
    }
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  /// Sai da conta (os dados continuam neste aparelho e na nuvem). Endereço,
  /// chave e e-mail continuam salvos para entrar de novo; a senha não.
  Future<void> signOut() async {
    final refresh = await _refresh();
    final token = _accessToken;
    _memoryRefresh = null;
    await _db.setSetting(_refreshKey, null);
    await _db.setSetting(_passwordKey, null);
    await _db.setSetting(_userKey, null);
    _accessToken = null;
    _accessExpiresAt = null;
    _seen.clear();
    _lastSent = null;
    if (refresh == null || token == null) return;
    // Avisa o Supabase, mas sem travar se estiver sem internet.
    try {
      final (base, key) = await savedProject();
      await _client
          .post(
            Uri.parse('$base/auth/v1/logout?scope=local'),
            headers: _headers(key!, token),
          )
          .timeout(const Duration(seconds: 5));
    } on Object {
      // Tudo bem: o token expira sozinho.
    }
  }

  // ---------------------------------------------------------------------
  // SyncTransport
  // ---------------------------------------------------------------------

  /// Corpo da resposta sempre como UTF-8 (emojis e acentos do diário), mesmo
  /// se o servidor não disser o `charset`.
  static String _utf8(http.Response res) => utf8.decode(res.bodyBytes);

  @override
  Future<List<RemoteSnapshot>> readOthers(String myId) async {
    _pendingSeen.clear();
    final list = await _rest(
      'GET',
      '$table?select=device_id,device_name,updated_at'
          '&device_id=neq.${Uri.encodeQueryComponent(myId)}',
    );
    final rows = (jsonDecode(_utf8(list)) as List).cast<Map<String, dynamic>>();
    final changed = [
      for (final r in rows)
        if (_seen[r['device_id']] != r['updated_at']) r['device_id'] as String,
    ];
    final data = <String, String>{};
    if (changed.isNotEmpty) {
      final ids = changed.map((id) => '"$id"').join(',');
      final full = await _rest(
        'GET',
        '$table?select=device_id,data'
            '&device_id=in.(${Uri.encodeQueryComponent(ids)})',
      );
      for (final r
          in (jsonDecode(_utf8(full)) as List).cast<Map<String, dynamic>>()) {
        data[r['device_id'] as String] = jsonEncode(r['data']);
      }
    }
    return [
      for (final r in rows)
        RemoteSnapshot(
          label: r['device_name'] as String,
          deviceName: r['device_name'] as String,
          writtenAt: DateTime.tryParse(r['updated_at'] as String)?.toLocal(),
          content: changed.contains(r['device_id'])
              ? (data[r['device_id']] ?? '')
              : null,
          onApplied: () => _pendingSeen[r['device_id'] as String] =
              r['updated_at'] as String,
        ),
    ];
  }

  @override
  Future<void> writeOwn(String myId, String deviceName, String content) async {
    _pendingSent = content;
    if (content == _lastSent) return;
    final user = await _db.getSetting(_userKey);
    await _rest(
      'POST',
      '$table?on_conflict=user_id,device_id',
      prefer: 'resolution=merge-duplicates,return=minimal',
      body:
          '{"user_id":${jsonEncode(user)},"device_id":${jsonEncode(myId)},'
          '"device_name":${jsonEncode(deviceName)},"data":$content}',
    );
  }

  @override
  void committed() {
    _seen.addAll(_pendingSeen);
    _pendingSeen.clear();
    _lastSent = _pendingSent;
  }

  // ---------------------------------------------------------------------
  // HTTP
  // ---------------------------------------------------------------------

  /// A chave pública vai só no `apikey`: as chaves novas
  /// (`sb_publishable_…`) não são aceitas como `Bearer`.
  Map<String, String> _headers(String apiKey, String? token) => {
    'apikey': apiKey,
    'Authorization': ?(token == null ? null : 'Bearer $token'),
    'Content-Type': 'application/json',
  };

  /// Chama a API REST (tabela) com o token da conta; renova o token se
  /// precisar.
  Future<http.Response> _rest(
    String method,
    String path, {
    String? body,
    String? prefer,
  }) async {
    final res = await _authed(method, 'rest/v1/$path', (req) {
      if (prefer != null) req.headers['Prefer'] = prefer;
      if (body != null) req.body = body;
    });
    if (res.statusCode >= 200 && res.statusCode < 300) return res;
    final code = _errorCode(res);
    if (code == 'PGRST205' || code == '42P01' || res.statusCode == 404) {
      throw const SyncException(
        'A tabela da sincronização não existe no Supabase. Rode o comando '
        'SQL do guia (Ajustes > Como criar o projeto) no SQL Editor.',
      );
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw const SyncException(
        'O Supabase negou o acesso. Confira se rodou o comando SQL inteiro '
        'do guia, ou saia e entre de novo.',
      );
    }
    throw SyncException('A nuvem respondeu com erro (${res.statusCode}).');
  }

  /// Faz um pedido autenticado (`path` a partir do endereço do projeto);
  /// renova o token e tenta de novo uma vez se ele vencer antes da hora.
  Future<http.Response> _authed(
    String method,
    String path,
    void Function(http.Request req) fill,
  ) async {
    final (base, key) = await savedProject();
    if (base == null || key == null || !await signedIn()) {
      throw const SyncException('Entre na conta da nuvem primeiro.');
    }
    Future<http.Response> call(String token) => _send(() {
      final req = http.Request(method, Uri.parse('$base/$path'))
        ..headers.addAll(_headers(key, token));
      fill(req);
      return _client.send(req).then(http.Response.fromStream);
    });

    var res = await call(await _token(base, key));
    if (res.statusCode == 401) {
      // Token vencido antes da hora (ex.: relógio errado): renova e tenta
      // de novo uma vez.
      _accessToken = null;
      res = await call(await _token(base, key));
    }
    return res;
  }

  // ---------------------------------------------------------------------
  // Anexos (Supabase Storage)
  // ---------------------------------------------------------------------

  Future<String> _userFolder() async {
    final user = await _db.getSetting(_userKey);
    if (user == null) {
      throw const SyncException('Entre na conta da nuvem de novo.');
    }
    return user;
  }

  static String _enc(String name) => Uri.encodeComponent(name);

  /// Erro do Storage com mensagem para a tela.
  static SyncException _storageError(http.Response res) {
    final text = res.body.toLowerCase();
    if (text.contains('bucket not found') ||
        res.statusCode == 403 ||
        text.contains('row-level security')) {
      return const SyncException(
        'Os anexos precisam do comando SQL novo no Supabase (Ajustes > Como '
        'criar o projeto > copiar o comando dos anexos).',
      );
    }
    if (res.statusCode == 413 || text.contains('maximum allowed size')) {
      return const SyncException('Um anexo é grande demais para a nuvem.');
    }
    return SyncException('A nuvem recusou um anexo (erro ${res.statusCode}).');
  }

  @override
  Future<Set<String>> listFiles() async {
    final folder = await _userFolder();
    final out = <String>{};
    for (var offset = 0; ; offset += 1000) {
      final res = await _authed('POST', 'storage/v1/object/list/$bucket', (r) {
        r.body = jsonEncode({
          'prefix': folder,
          'limit': 1000,
          'offset': offset,
          'sortBy': {'column': 'name', 'order': 'asc'},
        });
      });
      if (res.statusCode != 200) throw _storageError(res);
      final rows = (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
      for (final r in rows) {
        // Pastas vêm com `id` nulo.
        if (r['id'] != null) out.add(r['name'] as String);
      }
      if (rows.length < 1000) return out;
    }
  }

  @override
  Future<void> putFile(String name, File file) async {
    final folder = await _userFolder();
    final bytes = await file.readAsBytes();
    final res = await _authed(
      'POST',
      'storage/v1/object/$bucket/$folder/${_enc(name)}',
      (r) {
        r.headers['Content-Type'] = AttachmentStore.mimeOf(name);
        r.headers['x-upsert'] = 'true';
        r.bodyBytes = bytes;
      },
    );
    if (res.statusCode != 200) throw _storageError(res);
  }

  @override
  Future<bool> getFile(String name, File dest) async {
    final folder = await _userFolder();
    final res = await _authed(
      'GET',
      'storage/v1/object/authenticated/$bucket/$folder/${_enc(name)}',
      (_) {},
    );
    if (res.statusCode == 400 || res.statusCode == 404) return false;
    if (res.statusCode != 200) throw _storageError(res);
    final tmp = File('${dest.path}.tmp');
    await tmp.writeAsBytes(res.bodyBytes, flush: true);
    await tmp.rename(dest.path);
    return true;
  }

  @override
  Future<void> deleteFiles(Iterable<String> names) async {
    final list = names.toList();
    if (list.isEmpty) return;
    final folder = await _userFolder();
    final res = await _authed('DELETE', 'storage/v1/object/$bucket', (r) {
      r.body = jsonEncode({
        'prefixes': [for (final n in list) '$folder/$n'],
      });
    });
    if (res.statusCode != 200) throw _storageError(res);
  }

  /// Token de acesso válido (renova com o refresh token se vencido).
  Future<String> _token(String base, String key) async {
    final expires = _accessExpiresAt;
    if (_accessToken != null &&
        expires != null &&
        _clock().isBefore(expires.subtract(const Duration(minutes: 1)))) {
      return _accessToken!;
    }
    final refresh = await _refresh();
    if (refresh == null) {
      throw const SyncException('Entre na conta da nuvem primeiro.');
    }
    final res = await _send(
      () => _client.post(
        Uri.parse('$base/auth/v1/token?grant_type=refresh_token'),
        headers: _headers(key, null),
        body: jsonEncode({'refresh_token': refresh}),
      ),
    );
    if (res.statusCode != 200) {
      if (res.statusCode == 400 || res.statusCode == 401) {
        // Sessão revogada ou vencida. Com "Manter conectado", entra de novo
        // sozinho com a senha salva.
        final email = await _db.getSetting(_emailKey);
        final password = await _db.getSetting(_passwordKey);
        if (email != null && password != null) {
          try {
            await _saveSession(
              await _passwordGrant(base, key, email, password),
            );
            return _accessToken!;
          } on SyncException {
            // Senha trocada no Supabase: aí precisa entrar de novo.
          }
        }
        await _setRefresh(null);
        throw const SyncException(
          'A sessão da nuvem expirou. Entre na conta de novo.',
        );
      }
      throw SyncException('A nuvem respondeu com erro (${res.statusCode}).');
    }
    await _saveSession(jsonDecode(res.body) as Map<String, dynamic>);
    return _accessToken!;
  }

  Future<void> _saveSession(Map<String, dynamic> body) async {
    _accessToken = body['access_token'] as String;
    _accessExpiresAt = _clock().add(
      Duration(seconds: (body['expires_in'] as num?)?.toInt() ?? 3600),
    );
    await _setRefresh(body['refresh_token'] as String);
    final user = body['user'];
    if (user is Map && user['id'] is String) {
      await _db.setSetting(_userKey, user['id'] as String);
    }
  }

  static String? _errorCode(http.Response res) {
    try {
      final j = jsonDecode(res.body);
      if (j is Map) {
        return (j['error_code'] ?? j['code'] ?? j['error'])?.toString();
      }
    } on Object {
      // Corpo que não é JSON.
    }
    return null;
  }

  static Future<http.Response> _send(
    Future<http.Response> Function() request,
  ) async {
    try {
      return await request().timeout(_timeout);
    } on SocketException {
      throw const SyncException(
        'Sem conexão com a nuvem agora. Tento de novo daqui a pouco.',
      );
    } on http.ClientException {
      throw const SyncException(
        'Sem conexão com a nuvem agora. Tento de novo daqui a pouco.',
      );
    } on TimeoutException {
      throw const SyncException(
        'A nuvem demorou demais para responder. Tento de novo daqui a pouco.',
      );
    }
  }
}
