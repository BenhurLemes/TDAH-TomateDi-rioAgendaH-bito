import 'dart:convert';
import 'dart:io';

import 'app_version.dart';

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

/// Procura a última Release do repositório no GitHub (sem conta: o
/// repositório é público).
class UpdateChecker {
  UpdateChecker({
    required this.platform,
    TextFetcher? fetch,
    this.repo = appRepo,
  }) : _fetch = fetch ?? _httpGet;

  final UpdatePlatform platform;
  final String repo;
  final TextFetcher _fetch;

  /// A última versão publicada para este sistema, ou nulo se ainda não tem.
  Future<AppRelease?> latest() async {
    final body = await _fetch(
      Uri.https('api.github.com', '/repos/$repo/releases/latest'),
    );
    if (body == null) return null;
    final json = jsonDecode(body);
    if (json is! Map<String, dynamic>) return null;
    return parseRelease(json, platform);
  }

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

  static Future<String?> _httpGet(Uri url) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(url);
      req.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'tdah-app');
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
}
