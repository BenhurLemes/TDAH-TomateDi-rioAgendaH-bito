import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Caminho alternativo para falar com o GitHub no computador: o `curl` do
/// sistema.
///
/// O `HttpClient` do Dart às vezes não consegue no Windows (certificado que o
/// Windows ainda não baixou, antivírus que inspeciona HTTPS, proxy do
/// sistema). O `curl.exe` que vem no Windows 10/11 usa a conexão do próprio
/// Windows (Schannel, proxy e certificados do sistema), então passa onde o
/// navegador passa. No Linux também costuma existir.
class CurlFallback {
  const CurlFallback._();

  /// Só no computador (no Android o `HttpClient` já funciona).
  static bool get available => Platform.isWindows || Platform.isLinux;

  static String get _exe => Platform.isWindows ? 'curl.exe' : 'curl';

  /// GET de texto. Nulo em 404; [HttpException] com o código em outros erros.
  static Future<String?> getText(
    Uri url, {
    Map<String, String> headers = const {},
  }) async {
    const marker = '\n__tdah_status__:';
    final r = await _run([
      '-sSL',
      '--max-time',
      '30',
      '-A',
      'tdah-app',
      for (final h in headers.entries) ...['-H', '${h.key}: ${h.value}'],
      '-w',
      '$marker%{http_code}',
      url.toString(),
    ]);
    final out = r.stdout as String;
    final i = out.lastIndexOf(marker);
    if (r.exitCode != 0 || i < 0) {
      throw CurlException(r.exitCode, (r.stderr as String).trim());
    }
    final code = int.tryParse(out.substring(i + marker.length).trim()) ?? 0;
    if (code == 404) return null;
    if (code != 200) {
      throw HttpException('GitHub respondeu $code', uri: url);
    }
    return out.substring(0, i);
  }

  /// Endereço final depois dos redirecionamentos (sem baixar o corpo).
  static Future<Uri> finalUrl(Uri url) async {
    final r = await _run([
      '-sSIL',
      '--max-time',
      '30',
      '-A',
      'tdah-app',
      '-o',
      Platform.isWindows ? 'NUL' : '/dev/null',
      '-w',
      '%{url_effective}',
      url.toString(),
    ]);
    if (r.exitCode != 0) {
      throw CurlException(r.exitCode, (r.stderr as String).trim());
    }
    return Uri.parse((r.stdout as String).trim());
  }

  /// Baixa um arquivo grande para [to].
  static Future<void> download(Uri url, File to) async {
    final r = await _run([
      '-sSfL',
      '--connect-timeout',
      '20',
      '-A',
      'tdah-app',
      '-o',
      to.path,
      url.toString(),
    ], timeout: const Duration(minutes: 15));
    if (r.exitCode != 0) {
      throw CurlException(r.exitCode, (r.stderr as String).trim());
    }
  }

  static Future<ProcessResult> _run(
    List<String> args, {
    Duration timeout = const Duration(seconds: 40),
  }) async {
    try {
      return await Process.run(
        _exe,
        args,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(timeout);
    } on ProcessException catch (e) {
      throw CurlException(-1, 'curl não encontrado (${e.message})');
    }
  }
}

/// O `curl` também falhou (código de saída e mensagem dele).
class CurlException implements Exception {
  const CurlException(this.exitCode, this.message);

  final int exitCode;
  final String message;

  @override
  String toString() => 'curl $exitCode: $message';
}
