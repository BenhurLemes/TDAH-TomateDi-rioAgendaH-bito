import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/features/tray/autostart.dart';

void main() {
  late Directory tmp;

  setUp(() async => tmp = await Directory.systemTemp.createTemp('autostart'));
  tearDown(() => tmp.delete(recursive: true));

  test('ligar cria o atalho escondido na bandeja; desligar apaga', () async {
    final a = Autostart(
      dir: Directory('${tmp.path}/autostart'),
      executable: '/opt/meu app/tdah_app',
    );
    expect(await a.isEnabled(), isFalse);

    await a.setEnabled(true);
    expect(await a.isEnabled(), isTrue);
    final text = await File('${tmp.path}/autostart/${Autostart.fileName}')
        .readAsString();
    expect(text, contains('Exec="/opt/meu app/tdah_app" --bandeja'));

    await a.setEnabled(false);
    expect(await a.isEnabled(), isFalse);
  });
}
