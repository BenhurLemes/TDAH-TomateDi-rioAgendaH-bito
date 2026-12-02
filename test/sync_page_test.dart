import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tdah_app/data/cloud_account.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/sync_repository.dart';
import 'package:tdah_app/features/sync/sync_controller.dart';
import 'package:tdah_app/features/sync/sync_page.dart';

import 'cloud_sync_test.dart' show FakeSupabase, apiKey, url;

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));

  testWidgets('mostra a pasta, o estado e os outros aparelhos', (tester) async {
    // O teste abre um segundo banco ("celular") de propósito.
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    final controller = SyncController(
      SyncRepository(db, deviceName: 'Desktop'),
    );
    await tester.pumpWidget(
      MaterialApp(home: SyncPage(controller: controller)),
    );
    expect(find.text('Escolher pasta'), findsOneWidget);
    expect(find.text('Este aparelho: Desktop'), findsOneWidget);

    final folder = await tester.runAsync(
      () => Directory.systemTemp.createTemp('tdah_sync_page_'),
    );
    // Um "celular" que já gravou o arquivo dele na pasta.
    await tester.runAsync(() async {
      final other = AppDatabase(NativeDatabase.memory());
      final repo = SyncRepository(other, deviceName: 'Celular');
      await repo.setFolder(folder!.path);
      await repo.syncNow();
      await other.close();
      await controller.setFolder(folder.path);
    });
    await tester.pump();

    expect(find.text('Trocar pasta'), findsOneWidget);
    expect(find.text(folder!.path), findsOneWidget);
    expect(find.textContaining('Sincronizado em'), findsOneWidget);
    expect(find.text('Celular'), findsOneWidget);

    controller.dispose();
    await tester.runAsync(() async {
      await db.close();
      await folder.delete(recursive: true);
    });
  });

  testWidgets('nuvem: entrar mostra a conta e o estado', (tester) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final server = FakeSupabase()..users['eu@exemplo.com'] = ('123', 'u1');
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    final controller = SyncController(
      SyncRepository(
        db,
        deviceName: 'Desktop',
        cloud: CloudAccount(db, client: server.client),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: SyncPage(controller: controller)),
    );
    expect(find.text('Nuvem (Supabase)'), findsOneWidget);
    expect(find.text('Desconectada'), findsOneWidget);

    await tester.tap(find.text('Entrar'));
    await tester.pumpAndSettle();
    expect(find.text('Entrar na nuvem'), findsOneWidget);

    await tester.runAsync(
      () => controller.signIn(
        url: url,
        apiKey: apiKey,
        email: 'eu@exemplo.com',
        password: '123',
      ),
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Conectada como eu@exemplo.com'), findsOneWidget);
    expect(controller.error, isNull);
    expect(controller.lastSyncAt, isNotNull);
    expect(server.rows.keys.single.$1, 'u1');
    expect(find.text('Sair da conta'), findsOneWidget);

    controller.dispose();
    await tester.runAsync(db.close);
  });
}
