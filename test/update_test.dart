import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tdah_app/features/update/update_card.dart';
import 'package:tdah_app/features/update/update_checker.dart';
import 'package:tdah_app/features/update/update_controller.dart';
import 'package:tdah_app/features/update/update_installer.dart';

Map<String, dynamic> _release(String tag, {List<String>? assets}) => {
  'tag_name': tag,
  'body': 'Subtasks e tema novo',
  'assets': [
    for (final name
        in assets ??
            ['tdah-android.apk', 'tdah-windows.zip', 'tdah-linux.tar.gz'])
      {
        'name': name,
        'size': 1000,
        'browser_download_url':
            'https://github.com/x/y/releases/download/$tag/$name',
      },
  ],
};

UpdateChecker _checker(
  Object? json, {
  UpdatePlatform p = UpdatePlatform.linux,
  Uri? page,
}) => UpdateChecker(
  platform: p,
  repo: 'x/y',
  resolve: (url) async {
    expect(url.toString(), 'https://github.com/x/y/releases/latest');
    if (page == null) throw const SocketException('sem rede');
    return page;
  },
  fetch: (url) async {
    expect(url.toString(), 'https://api.github.com/repos/x/y/releases/latest');
    if (json is Exception) throw json;
    return json == null ? null : jsonEncode(json);
  },
);

class _FakeInstaller implements UpdateInstaller {
  AppRelease? installed;
  Object? failWith;
  String? lastFailure;

  @override
  Future<String?> takeLastFailure() async {
    final f = lastFailure;
    lastFailure = null;
    return f;
  }

  @override
  Future<void> install(AppRelease release, DownloadProgress onProgress) async {
    onProgress(0.5);
    if (failWith case final e?) throw e;
    installed = release;
  }
}

void main() {
  group('UpdateChecker', () {
    test('lê o número da versão da tag', () {
      expect(UpdateChecker.buildFromTag('v1.0.42'), 42);
      expect(UpdateChecker.buildFromTag('1.0.7'), 7);
      expect(UpdateChecker.buildFromTag('versao-nova'), isNull);
    });

    test('API falhou: acha a versão pela página releases/latest', () async {
      final r = await _checker(
        const HttpException('GitHub respondeu 403'),
        p: UpdatePlatform.windows,
        page: Uri.parse('https://github.com/x/y/releases/tag/v1.0.59'),
      ).latest();
      expect(r!.build, 59);
      expect(r.version, '1.0.59');
      expect(
        r.download.toString(),
        'https://github.com/x/y/releases/download/v1.0.59/tdah-windows.zip',
      );
    });

    test('os dois caminhos falham: erro com o motivo da API', () async {
      await expectLater(
        _checker(const HttpException('GitHub respondeu 403')).latest(),
        throwsA(
          isA<UpdateCheckException>().having(
            (e) => e.reason,
            'reason',
            contains('limitou'),
          ),
        ),
      );
      expect(
        UpdateChecker.describeError(const HandshakeException('x')),
        contains('certificado'),
      );
    });

    test('escolhe o arquivo do sistema', () async {
      final r = await _checker(
        _release('v1.0.42'),
        p: UpdatePlatform.windows,
      ).latest();
      expect(r!.build, 42);
      expect(r.version, '1.0.42');
      expect(r.download.path, endsWith('/tdah-windows.zip'));
      expect(r.notes, 'Subtasks e tema novo');
      expect(r.size, 1000);
    });

    test('sem Release ou sem arquivo do sistema: nada', () async {
      expect(await _checker(null).latest(), isNull);
      expect(
        await _checker(_release('v1.0.3', assets: ['tdah-android.apk']))
            .latest(),
        isNull,
      );
    });
  });

  group('UpdateController', () {
    test('avisa uma vez quando acha versão mais nova', () async {
      final c = UpdateController(
        checker: _checker(_release('v1.0.10')),
        installer: _FakeInstaller(),
        currentBuild: 9,
      );
      final found = <AppRelease>[];
      final sub = c.found.listen(found.add);
      await c.check();
      await c.check();
      await Future<void>.delayed(Duration.zero);
      expect(c.status, UpdateStatus.available);
      expect(c.release!.build, 10);
      expect(found, hasLength(1));
      await sub.cancel();
      c.dispose();
    });

    test('mesma versão ou mais velha: está em dia', () async {
      final c = UpdateController(
        checker: _checker(_release('v1.0.10')),
        installer: _FakeInstaller(),
        currentBuild: 10,
      );
      await c.check();
      expect(c.status, UpdateStatus.upToDate);
      expect(c.release, isNull);
      c.dispose();
    });

    test('sem internet: mostra o motivo', () async {
      final c = UpdateController(
        checker: _checker(
          const SocketException('x', osError: OSError('Host desconhecido')),
        ),
        installer: _FakeInstaller(),
        currentBuild: 1,
      );
      await c.check();
      expect(c.status, UpdateStatus.error);
      expect(
        c.error,
        'Não deu para procurar atualização: sem conexão com o GitHub '
        '(Host desconhecido).',
      );
      c.dispose();
    });

    test('instala a versão achada e mostra o erro do instalador', () async {
      final installer = _FakeInstaller();
      final c = UpdateController(
        checker: _checker(_release('v1.0.5')),
        installer: installer,
        currentBuild: 1,
      );
      await c.check();
      installer.failWith = const UpdateException('Sem permissão na pasta');
      await c.install();
      expect(c.status, UpdateStatus.error);
      expect(c.error, 'Sem permissão na pasta');

      await c.check();
      installer.failWith = null;
      await c.install();
      expect(installer.installed!.build, 5);
      expect(c.status, UpdateStatus.available);
      c.dispose();
    });

    test('build de desenvolvimento não procura sozinho', () async {
      var calls = 0;
      final c = UpdateController(
        checker: UpdateChecker(
          platform: UpdatePlatform.linux,
          fetch: (_) async {
            calls++;
            return null;
          },
        ),
        installer: _FakeInstaller(),
        currentBuild: 0,
      )..start();
      await Future<void>.delayed(Duration.zero);
      expect(calls, 0);
      c.dispose();
    });
  });

  group('scripts de troca dos arquivos', () {
    test('Linux espera o app fechar, copia na mesma pasta e reabre', () {
      final s = SystemUpdateInstaller.linuxScript(
        pid: 123,
        from: '/tmp/atualizacao/nova',
        to: "/home/eu/Apps/TDAH d'ouro",
        exe: "/home/eu/Apps/TDAH d'ouro/tdah_app",
        result: '/tmp/atualizacao/resultado.txt',
      );
      expect(s, contains('kill -0 123'));
      expect(
        s,
        contains(
          r"cp -rf '/tmp/atualizacao/nova/.' '/home/eu/Apps/TDAH d'\''ouro/'",
        ),
      );
      expect(s, contains(r"nohup '/home/eu/Apps/TDAH d'\''ouro/tdah_app'"));
    });

    test('Windows troca os arquivos com o app aberto e limpa depois', () async {
      final base = await Directory.systemTemp.createTemp('tdah_troca_');
      final from = Directory('${base.path}/nova');
      final to = Directory('${base.path}/app');
      await File('${from.path}/data/app.so').create(recursive: true);
      await File('${from.path}/data/app.so').writeAsString('novo so');
      await File('${from.path}/tdah_app.exe').writeAsString('novo exe');
      await File('${to.path}/data/app.so').create(recursive: true);
      await File('${to.path}/data/app.so').writeAsString('velho so');
      await File('${to.path}/tdah_app.exe').writeAsString('velho exe');
      await File('${to.path}/sobra.dll').writeAsString('fica');

      await SystemUpdateInstaller.swapFiles(from, to);
      expect(await File('${to.path}/tdah_app.exe').readAsString(), 'novo exe');
      expect(await File('${to.path}/data/app.so').readAsString(), 'novo so');
      expect(await File('${to.path}/sobra.dll').readAsString(), 'fica');
      expect(
        await File('${to.path}/tdah_app.exe.antigo').readAsString(),
        'velho exe',
      );

      await SystemUpdateInstaller.removeOldFiles(to);
      expect(await File('${to.path}/tdah_app.exe.antigo').exists(), isFalse);
      expect(await File('${to.path}/data/app.so.antigo').exists(), isFalse);
      await base.delete(recursive: true);
    });

    test('se a troca falha no meio, a pasta volta como estava', () async {
      final base = await Directory.systemTemp.createTemp('tdah_troca_');
      final from = Directory('${base.path}/nova');
      final to = Directory('${base.path}/app');
      await File('${from.path}/a.txt').create(recursive: true);
      await File('${from.path}/a.txt').writeAsString('novo');
      await File('${from.path}/b.txt').writeAsString('novo');
      await File('${to.path}/a.txt').create(recursive: true);
      await File('${to.path}/a.txt').writeAsString('velho');
      // Uma pasta com o nome do arquivo impede a cópia de "b.txt".
      await Directory('${to.path}/b.txt').create();

      await expectLater(
        SystemUpdateInstaller.swapFiles(from, to),
        throwsA(isA<FileSystemException>()),
      );
      expect(await File('${to.path}/a.txt').readAsString(), 'velho');
      expect(await File('${to.path}/a.txt.antigo').exists(), isFalse);
      await base.delete(recursive: true);
    });
  });

  test('mostra quando a última troca de arquivos falhou', () async {
    final installer = _FakeInstaller()..lastFailure = 'Não trocou os arquivos';
    var calls = 0;
    final c = UpdateController(
      checker: UpdateChecker(
        platform: UpdatePlatform.windows,
        fetch: (_) async {
          calls++;
          return null;
        },
      ),
      installer: installer,
      currentBuild: 40,
    );
    await c.start();
    expect(c.status, UpdateStatus.error);
    expect(c.error, 'Não trocou os arquivos');
    expect(calls, 0);
    c.dispose();
  });

  testWidgets('cartão mostra a versão nova e o botão de atualizar', (
    tester,
  ) async {
    final c = UpdateController(
      checker: _checker(_release('v1.0.8')),
      installer: _FakeInstaller(),
      currentBuild: 3,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: UpdateCard(controller: c)),
      ),
    );
    expect(find.text('Procurar atualização'), findsOneWidget);
    expect(find.text('Atualizar agora'), findsNothing);

    await tester.runAsync(c.check);
    await tester.pump();
    expect(find.text('Versão 1.0.8 disponível'), findsOneWidget);
    expect(find.text('Subtasks e tema novo'), findsOneWidget);
    expect(find.text('Atualizar agora'), findsOneWidget);
    c.dispose();
  });
}
