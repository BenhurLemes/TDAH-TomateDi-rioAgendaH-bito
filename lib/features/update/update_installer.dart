import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'update_checker.dart';

/// Recebe de 0 a 1 enquanto baixa (nulo se o tamanho é desconhecido).
typedef DownloadProgress = void Function(double? fraction);

/// Baixa e instala uma versão nova.
abstract interface class UpdateInstaller {
  /// No Android abre o instalador do sistema; no Windows/Linux troca os
  /// arquivos na mesma pasta e reinicia o app (não volta).
  Future<void> install(AppRelease release, DownloadProgress onProgress);
}

/// Erro com texto para mostrar na tela.
class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Os dados (banco SQLite, ajustes) ficam na pasta de dados do usuário, fora
/// da pasta do app, por isso trocar os arquivos do app não mexe neles.
class SystemUpdateInstaller implements UpdateInstaller {
  SystemUpdateInstaller(this.platform);

  final UpdatePlatform platform;

  static const _channel = MethodChannel('tdah/atualizacao');

  @override
  Future<void> install(AppRelease release, DownloadProgress onProgress) async {
    final work = Directory(
      '${(await getTemporaryDirectory()).path}/atualizacao',
    );
    if (await work.exists()) await work.delete(recursive: true);
    await work.create(recursive: true);

    if (platform != UpdatePlatform.android) await _checkWritable();

    final file = File('${work.path}/${platform.assetName}');
    await _download(release.download, file, onProgress);

    switch (platform) {
      case UpdatePlatform.android:
        await _channel.invokeMethod<void>('instalarApk', {
          'caminho': file.path,
        });
      case UpdatePlatform.windows || UpdatePlatform.linux:
        final fresh = Directory('${work.path}/nova');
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

  static Future<void> _download(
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
      throw const UpdateException('Sem internet para baixar a atualização.');
    } on TimeoutException {
      throw const UpdateException('O download parou. Tente de novo.');
    } finally {
      client.close();
    }
  }

  Future<void> _extract(File archive, Directory to) async {
    await to.create(recursive: true);
    final ProcessResult r;
    if (platform == UpdatePlatform.windows) {
      r = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        'Expand-Archive -LiteralPath ${_psQuote(archive.path)} '
            '-DestinationPath ${_psQuote(to.path)} -Force',
      ]);
    } else {
      r = await Process.run('tar', ['-xzf', archive.path, '-C', to.path]);
    }
    if (r.exitCode != 0 || !await File('${to.path}/$_exeName').exists()) {
      throw const UpdateException(
        'O arquivo baixado não tem o app. Tente de novo mais tarde.',
      );
    }
  }

  /// Deixa um script esperando o app fechar; ele copia os arquivos novos por
  /// cima dos antigos (mesma pasta) e abre o app de novo.
  Future<void> _restartInto(Directory fresh, Directory work) async {
    final dir = appDir.path;
    final exe = Platform.resolvedExecutable;
    if (platform == UpdatePlatform.windows) {
      final script = File('${work.path}/atualizar.ps1');
      await script.writeAsString(
        windowsScript(
          pid: pid,
          from: fresh.path,
          to: dir,
          exe: exe,
          log: '${work.path}/atualizar.log',
        ),
      );
      await Process.start('powershell', [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        script.path,
      ], mode: ProcessStartMode.detached);
    } else {
      final script = File('${work.path}/atualizar.sh');
      await script.writeAsString(
        linuxScript(pid: pid, from: fresh.path, to: dir, exe: exe),
      );
      await Process.start('sh', [script.path], mode: ProcessStartMode.detached);
    }
    exit(0);
  }

  static String _psQuote(String s) => "'${s.replaceAll("'", "''")}'";

  static String _shQuote(String s) => "'${s.replaceAll("'", r"'\''")}'";

  static String windowsScript({
    required int pid,
    required String from,
    required String to,
    required String exe,
    required String log,
  }) =>
      '''
\$ErrorActionPreference = 'SilentlyContinue'
Wait-Process -Id $pid -Timeout 60
\$ok = \$false
for (\$i = 0; \$i -lt 30 -and -not \$ok; \$i++) {
  try {
    Copy-Item -Path (Join-Path ${_psQuote(from)} '*') -Destination ${_psQuote(to)} -Recurse -Force -ErrorAction Stop
    \$ok = \$true
  } catch {
    Start-Sleep -Milliseconds 500
  }
}
"Atualizado: \$ok" | Out-File -FilePath ${_psQuote(log)}
Start-Process -FilePath ${_psQuote(exe)}
''';

  static String linuxScript({
    required int pid,
    required String from,
    required String to,
    required String exe,
  }) =>
      '''
#!/bin/sh
while kill -0 $pid 2>/dev/null; do sleep 0.3; done
cp -rf ${_shQuote('$from/.')} ${_shQuote('$to/')}
chmod +x ${_shQuote(exe)}
nohup ${_shQuote(exe)} >/dev/null 2>&1 &
''';
}
