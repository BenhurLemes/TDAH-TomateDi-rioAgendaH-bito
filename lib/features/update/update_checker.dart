import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'app_version.dart';
import 'curl_fallback.dart';

/// Sistemas que sabem se atualizar sozinhos, cada um com o seu arquivo na
/// Release (os nomes batem com os que o CI publica).
enum UpdatePlatform {
  android('tdah-android.apk'),
  windows('tdah-windows.zip'),
  linux('tdah-linux.tar.gz');

  const UpdatePlatform(this.assetName);

  final String assetName;

  /// O sistema em que o app está rodando (nulo nos que não atualizam).
  static UpdatePlatform? get current {
    if (Platform.isAndroid) return android;
    if (Platform.isWindows) return windows;
    if (Platform.isLinux) return linux;
    return null;
  }
}

/// Uma versão publicada no GitHub, com o arquivo deste sistema.
class AppRelease {
  const AppRelease({
    required this.build,
    required this.version,
    required this.download,
    this.notes = '',
    this.size,
  });

  /// Número que só cresce (o mesmo do `APP_BUILD`).
  final int build;
  final String version;
  final Uri download;
  final String notes;

  /// Tamanho do arquivo em bytes, se o GitHub informou.
  final int? size;
}

/// Baixa o texto de uma URL (troca nos testes). Devolve nulo se não existe (404).
typedef TextFetcher = Future<String?> Function(Uri url);

/// Segue os redirecionamentos de uma página e devolve o endereço final (troca
/// nos testes).
typedef UrlResolver = Future<Uri> Function(Uri url);

/// Não deu para procurar: [reason] já vem em texto para a tela.
class UpdateCheckException implements Exception {
  const UpdateCheckException(this.reason, [this.cause]);

  final String reason;
  final Object? cause;

  @override
  String toString() => reason;
}

/// Procura a última Release do repositório no GitHub (sem conta: o
/// repositório é público).
///
/// Primeiro pela API (traz notas e tamanho). Se ela falhar (limite de 60
/// consultas por hora, rede), tenta a página `releases/latest`, que só
/// redireciona para a tag; o endereço do arquivo sai do nome da tag.
class UpdateChecker {
  UpdateChecker({
    required this.platform,
    TextFetcher? fetch,
    UrlResolver? resolve,
    this.repo = appRepo,
  }) : _fetch = fetch ?? _httpGet,
       _resolve = resolve ?? _finalUrl;

  final UpdatePlatform platform;
  final String repo;
  final TextFetcher _fetch;
  final UrlResolver _resolve;

  /// A última versão publicada para este sistema, ou nulo se ainda não tem.
  ///
  /// Lança [UpdateCheckException] se nenhum dos caminhos respondeu.
  Future<AppRelease?> latest() async {
    final String? body;
    try {
      body = await _fetch(
        Uri.https('api.github.com', '/repos/$repo/releases/latest'),
      );
    } on Object catch (apiError) {
      try {
        return await _latestFromPage();
      } on Object {
        throw UpdateCheckException(describeError(apiError), apiError);
      }
    }
    if (body == null) return null;
    final Object? json;
    try {
      json = jsonDecode(body);
    } on FormatException catch (e) {
      throw UpdateCheckException('o GitHub mandou uma resposta estranha', e);
    }
    if (json is! Map<String, dynamic>) return null;
    return parseRelease(json, platform);
  }

  /// `github.com/<repo>/releases/latest` → `.../releases/tag/v1.0.N`.
  Future<AppRelease?> _latestFromPage() async {
    final end = await _resolve(
      Uri.https('github.com', '/$repo/releases/latest'),
    );
    final segs = end.pathSegments;
    final i = segs.indexOf('tag');
    if (i < 0 || i + 1 >= segs.length) return null;
    final tag = segs[i + 1];
    final build = buildFromTag(tag);
    if (build == null) return null;
    return AppRelease(
      build: build,
      version: tag.startsWith('v') ? tag.substring(1) : tag,
      download: Uri.https(
        'github.com',
        '/$repo/releases/download/$tag/${platform.assetName}',
      ),
    );
  }

  /// Motivo curto, em português, para mostrar na tela.
  static String describeError(Object e) => switch (e) {
    UpdateCheckException(:final reason) => reason,
    HandshakeException() || TlsException() =>
      'o sistema não aceitou o certificado do GitHub '
          '(antivírus ou data/hora do computador?)',
    SocketException(:final osError) =>
      'sem conexão com o GitHub'
          '${osError == null ? '' : ' (${osError.message.trim()})'}',
    HttpException(:final message)
        when message.contains('403') || message.contains('429') =>
      'o GitHub limitou as consultas; tente de novo em 1 hora',
    HttpException(:final message) => message,
    TimeoutException() => 'o GitHub demorou demais para responder',
    CurlException(:final message) => message,
    _ => e.toString(),
  };

  /// Lê a resposta da API do GitHub. Nulo se a tag não tem o formato
  /// `v1.0.N` ou se falta o arquivo deste sistema.
  static AppRelease? parseRelease(
    Map<String, dynamic> json,
    UpdatePlatform platform,
  ) {
    final tag = json['tag_name'];
    if (tag is! String) return null;
    final build = buildFromTag(tag);
    if (build == null) return null;
    final assets = json['assets'];
    if (assets is! List) return null;
    for (final a in assets) {
      if (a is! Map<String, dynamic> || a['name'] != platform.assetName) {
        continue;
      }
      final url = a['browser_download_url'];
      if (url is! String) return null;
      final body = json['body'];
      return AppRelease(
        build: build,
        version: tag.startsWith('v') ? tag.substring(1) : tag,
        download: Uri.parse(url),
        notes: body is String ? body.trim() : '',
        size: a['size'] is int ? a['size'] as int : null,
      );
    }
    return null;
  }

  /// `v1.0.42` → 42 (o último número é o do build).
  static int? buildFromTag(String tag) {
    final m = RegExp(r'^v?\d+\.\d+\.(\d+)$').firstMatch(tag.trim());
    return m == null ? null : int.parse(m.group(1)!);
  }

  static const _apiHeaders = {
    'Accept': 'application/vnd.github+json',
    'User-Agent': 'tdah-app',
  };

  /// Pelo `HttpClient` do Dart; no computador, se ele falhar, pelo `curl` do
  /// sistema. Se os dois falharem, vale o erro do Dart (mais claro).
  static Future<String?> _httpGet(Uri url) async {
    try {
      return await _dartGet(url);
    } on Object catch (dartError, stack) {
      if (!CurlFallback.available) rethrow;
      try {
        return await CurlFallback.getText(
          url,
          headers: {'Accept': _apiHeaders['Accept']!},
        );
      } on Object {
        Error.throwWithStackTrace(dartError, stack);
      }
    }
  }

  static Future<String?> _dartGet(Uri url) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(url);
      _apiHeaders.forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 30));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 404) return null;
      if (res.statusCode != 200) {
        throw HttpException('GitHub respondeu ${res.statusCode}', uri: url);
      }
      return body;
    } finally {
      client.close();
    }
  }

  static Future<Uri> _finalUrl(Uri url) async {
    try {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      try {
        final req = await client.headUrl(url);
        req.headers.set(HttpHeaders.userAgentHeader, 'tdah-app');
        final res = await req.close().timeout(const Duration(seconds: 30));
        await res.drain<void>();
        if (res.statusCode != 200) {
          throw HttpException('GitHub respondeu ${res.statusCode}', uri: url);
        }
        return res.redirects.isEmpty ? url : res.redirects.last.location;
      } finally {
        client.close();
      }
    } on Object {
      if (!CurlFallback.available) rethrow;
      return CurlFallback.finalUrl(url);
    }
  }
}
