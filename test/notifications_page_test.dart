import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tdah_app/data/agenda_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/reminder_repository.dart';
import 'package:tdah_app/data/task_repository.dart';
import 'package:tdah_app/features/notifications/notification_controller.dart';
import 'package:tdah_app/features/notifications/notifications_page.dart';

import 'notification_controller_test.dart' show FakeNotifier;

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));

  testWidgets('desligar "Compromissos" salva o ajuste', (tester) async {
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    final tasks = TaskRepository(db);
    final repo = ReminderRepository(db, AgendaRepository(db, tasks));
    final c = NotificationController(
      repo,
      FakeNotifier(),
      debounce: Duration.zero,
    );
    await tester.runAsync(() => c.start(watchLifecycle: false));

    await tester.pumpWidget(
      MaterialApp(home: NotificationsPage(controller: c)),
    );
    expect(find.text('Avisos ligados'), findsOneWidget);
    expect(find.textContaining('mesmo com o app fechado'), findsOneWidget);

    await tester.tap(find.text('Compromissos da agenda'));
    await tester.pump();
    await tester.runAsync(() => c.flush());
    expect(c.settings.events, isFalse);
    expect(
      await tester.runAsync(() => repo.loadSettings()),
      const ReminderSettings(events: false),
    );

    c.dispose();
    await tester.runAsync(db.close);
  });
}
