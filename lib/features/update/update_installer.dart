import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'curl_fallback.dart';
import 'update_checker.dart';

/// Recebe de 0 a 1 enquanto baixa (nulo se o tamanho é desconhecido).
typedef DownloadProgress = void Function(double? fraction);

/// Baixa e instala uma versão nova.
abstract interface class UpdateInstaller {
  /// No Android abre o instalador do sistema; no Windows/Linux troca os
  /// arquivos na mesma pasta e reinicia o app (não volta).
  Future<void> install(AppRelease release, DownloadProgress onProgress);

  /// Se a última troca de arquivos (Windows/Linux) falhou, o motivo; lê uma
  /// vez só. Nulo se deu certo ou se não houve troca.
  Future<String?> takeLastFailure();
}

/// Erro com texto para mostrar na tela.
class UpdateException implements Exception {
  const UpdateException(this.message, {this.network = false});

  final String message;

  /// Falha de conexão (vale tentar por outro caminho).
  final bool network;

  @override
  String toString() => message;
}

/// Os dados (banco SQLite, ajustes) ficam na pasta de dados do usuário, fora
/// da pasta do app, por isso trocar os arquivos do app não mexe neles.
class SystemUpdateInstaller implements UpdateInstaller {
  SystemUpdateInstaller(this.platform);

  final UpdatePlatform platform;

  static const _channel = MethodChannel('tdah/atualizacao');

  /// Pasta de trabalho da atualização (dentro da pasta temporária).
  static Future<Directory> _workDir() async {
    final tmp = (await getTemporaryDirectory()).path;
    return Directory(_native('$tmp/atualizacao'));
  }

  /// No Windows, só barras invertidas (caminhos sem mistura).
  static String _native(String path) =>
      Platform.isWindows ? path.replaceAll('/', r'\') : path;

  static const _resultName = 'resultado.txt';

  @override
  Future<String?> takeLastFailure() async {
    if (platform == UpdatePlatform.android) return null;
    if (platform == UpdatePlatform.windows) await removeOldFiles(appDir);
    try {
      final file = File(_native('${(await _workDir()).path}/$_resultName'));
      if (!await file.exists()) return null;
      final text = (await file.readAsString()).trim();
      await file.delete();
      if (text.startsWith('ok')) return null;
      return 'A última atualização não conseguiu trocar os arquivos do app '
          '($text). Feche outras janelas do TDAH e tente de novo.';
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> install(AppRelease release, DownloadProgress onProgress) async {
    final work = await _workDir();
    if (await work.exists()) await work.delete(recursive: true);
    await work.create(recursive: true);

    if (platform != UpdatePlatform.android) await _checkWritable();

    final file = File(_native('${work.path}/${platform.assetName}'));
    await _download(release.download, file, onProgress);

    switch (platform) {
      case UpdatePlatform.android:
        await _channel.invokeMethod<void>('instalarApk', {
          'caminho': file.path,
        });
      case UpdatePlatform.windows || UpdatePlatform.linux:
        final fresh = Directory(_native('${work.path}/nova'));
        await _extract(file, fresh);
        await _restartInto(fresh, work);
    }
  }

  /// Pasta onde o app está (a mesma de sempre: é ela que recebe a versão nova).
  static Directory get appDir => File(Platform.resolvedExecutable).parent;

  static String get _exeName =>
      File(Platform.resolvedExecutable).uri.pathSegments.last;

  Future<void> _checkWritable() async {
    final probe = File('${appDir.path}/.tdah_teste_gravar');
    try {
      await probe.writeAsString('ok');
      await probe.delete();
    } on FileSystemException {
      throw UpdateException(
        'Sem permissão para gravar na pasta do app (${appDir.path}). Mova a '
        'pasta do app para uma pasta sua, como '
        '${Platform.isWindows ? r'C:\Apps\TDAH' : '~/Apps/TDAH'}.',
      );
    }
  }

  /// Pelo `HttpClient` do Dart; no computador, se a conexão dele falhar
  /// (certificado, proxy), tenta de novo pelo `curl` do sistema.
  static Future<void> _download(
    Uri url,
    File to,
    DownloadProgress onProgress,
  ) async {
    try {
      await _dartDownload(url, to, onProgress);
    } on UpdateException catch (e) {
      if (!CurlFallback.available || !e.network) rethrow;
      onProgress(null);
      try {
        await CurlFallback.download(url, to);
      } on Object {
        throw e;
      }
    }
  }

  static Future<void> _dartDownload(
    Uri url,
    File to,
    DownloadProgress onProgress,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.getUrl(url);
      req.headers.set(HttpHeaders.userAgentHeader, 'tdah-app');
      final res = await req.close();
      if (res.statusCode != 200) {
        throw UpdateException('Não deu para baixar (erro ${res.statusCode}).');
      }
      final total = res.contentLength;
      var got = 0;
      final sink = to.openWrite();
      try {
        await for (final chunk in res.timeout(const Duration(seconds: 60))) {
          sink.add(chunk);
          got += chunk.length;
          onProgress(total > 0 ? got / total : null);
        }
      } finally {
        await sink.close();
      }
    } on SocketException {
      throw const UpdateException(
        'Sem internet para baixar a atualização.',
        network: true,
      );
    } on TlsException {
      throw const UpdateException(
        'O sistema não aceitou o certificado do GitHub ao baixar.',
        network: true,
      );
    } on TimeoutException {
      throw const UpdateException(
        'O download parou. Tente de novo.',
        network: true,
      );
    } finally {
      client.close();
    }
  }

  Future<void> _extract(File archive, Directory to) async {
    await to.create(recursive: true);
    final ProcessResult r;
    if (platform == UpdatePlatform.windows) {
      r = await Process.run(_powershell, [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        'Expand-Archive -LiteralPath ${_psQuote(archive.path)} '
            '-DestinationPath ${_psQuote(to.path)} -Force',
      ]);
    } else {
      r = await Process.run('tar', ['-xzf', archive.path, '-C', to.path]);
    }
    if (r.exitCode != 0 ||
        !await File(_native('${to.path}/$_exeName')).exists()) {
      throw const UpdateException(
        'O arquivo baixado não tem o app. Tente de novo mais tarde.',
      );
    }
  }

  /// Windows: troca os arquivos aqui mesmo, com o app aberto (o Windows
  /// deixa renomear o .exe e as DLLs em uso, só não deixa sobrescrever), abre
  /// a versão nova e fecha esta. Não depende de script de fora: antes um
  /// PowerShell esperava o app fechar, mas no Windows ele não chegava a rodar.
  /// Linux: um script espera o app fechar, copia por cima e reabre.
  Future<void> _restartInto(Directory fresh, Directory work) async {
    final dir = appDir.path;
    final exe = Platform.resolvedExecutable;
    if (platform == UpdatePlatform.windows) {
      try {
        await swapFiles(fresh, appDir);
      } on FileSystemException catch (e) {
        throw UpdateException(
          'Não deu para trocar os arquivos do app '
          '(${e.osError?.message ?? e.message}). Nada mudou: o app continua '
          'na versão atual.',
        );
      }
      await Process.start(
        exe,
        const [],
        workingDirectory: dir,
        mode: ProcessStartMode.detached,
      );
      // Dá tempo da versão nova abrir antes de fechar esta.
      await Future<void>.delayed(const Duration(milliseconds: 800));
      exit(0);
    }
    final script = File('${work.path}/atualizar.sh');
    await script.writeAsString(
      linuxScript(
        pid: pid,
        from: fresh.path,
        to: dir,
        exe: exe,
        result: '${work.path}/$_resultName',
      ),
    );
    await Process.start('sh', [script.path], mode: ProcessStartMode.detached);
    exit(0);
  }

  /// Sufixo dos arquivos antigos deixados de lado na troca (apagados na
  /// próxima vez que o app abre).
  static const oldSuffix = '.antigo';

  /// Coloca os arquivos de [from] em [to]: cada arquivo que já existe é
  /// renomeado para `*.antigo` e o novo é copiado no lugar. Se algo falhar no
  /// meio, desfaz tudo e a pasta fica como estava.
  static Future<void> swapFiles(Directory from, Directory to) async {
    final done = <(File, File?)>[];
    try {
      await for (final entity in from.list(recursive: true)) {
        if (entity is! File) continue;
        final rel = entity.path.substring(from.path.length + 1);
        final target = File('${to.path}${Platform.pathSeparator}$rel');
        await target.parent.create(recursive: true);
        File? backup;
        if (await target.exists()) {
          backup = File('${target.path}$oldSuffix');
          if (await backup.exists()) await backup.delete();
          await target.rename(backup.path);
        }
        done.add((target, backup));
        await entity.copy(target.path);
      }
    } on FileSystemException {
      for (final (target, backup) in done.reversed) {
        try {
          if (await target.exists()) await target.delete();
          if (backup != null) await backup.rename(target.path);
        } on FileSystemException {
          // Segue desfazendo o resto.
        }
      }
      rethrow;
    }
  }

  /// Apaga os `*.antigo` que a última troca deixou (já não estão em uso).
  static Future<void> removeOldFiles(Directory dir) async {
    try {
      await for (final entity in dir.list(recursive: true)) {
        if (entity is File && entity.path.endsWith(oldSuffix)) {
          try {
            await entity.delete();
          } on FileSystemException {
            // Ainda em uso: fica para a próxima.
          }
        }
      }
    } on FileSystemException {
      // Pasta sem acesso: nada a limpar.
    }
  }

  /// Caminho completo: não depende do PATH do usuário.
  static String get _powershell {
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final full = '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
    return File(full).existsSync() ? full : 'powershell';
  }

  static String _psQuote(String s) => "'${s.replaceAll("'", "''")}'";

  static String _shQuote(String s) => "'${s.replaceAll("'", r"'\''")}'";

  static String linuxScript({
    required int pid,
    required String from,
    required String to,
    required String exe,
    required String result,
  }) =>
      '''
#!/bin/sh
while kill -0 $pid 2>/dev/null; do sleep 0.3; done
if cp -rf ${_shQuote('$from/.')} ${_shQuote('$to/')}; then
  echo ok > ${_shQuote(result)}
else
  echo "cp terminou com erro" > ${_shQuote(result)}
fi
chmod +x ${_shQuote(exe)}
nohup ${_shQuote(exe)} >/dev/null 2>&1 &
''';
}
