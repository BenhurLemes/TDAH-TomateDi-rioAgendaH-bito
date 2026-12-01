import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:tdah_app/data/agenda_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/pomodoro_repository.dart';
import 'package:tdah_app/data/reminder_repository.dart';
import 'package:tdah_app/data/task_repository.dart';
import 'package:tdah_app/features/notifications/notification_controller.dart';
import 'package:tdah_app/features/notifications/system_notifier.dart';
import 'package:tdah_app/features/pomodoro/pomodoro_controller.dart';

/// Guarda o que seria entregue ao sistema.
class FakeNotifier implements Notifier {
  final syncs = <List<PlannedReminder>>[];
  final shown = <PlannedReminder>[];
  var permissionAsked = 0;

  List<PlannedReminder> get current => syncs.isEmpty ? const [] : syncs.last;

  @override
  bool get worksWhenClosed => true;

  @override
  Future<NotifierStatus> init() async => NotifierStatus.ok;

  @override
  Future<NotifierStatus> requestPermission() async {
    permissionAsked++;
    return NotifierStatus.ok;
  }

  @override
  Future<void> sync(List<PlannedReminder> wanted) async => syncs.add(wanted);

  @override
  Future<void> showNow(PlannedReminder r) async => shown.add(r);
}

void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late AgendaRepository agenda;
  late PomodoroController pomodoro;
  late FakeNotifier notifier;
  late NotificationController c;
  late DateTime now;

  setUpAll(() => initializeDateFormatting('pt_BR'));

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 1, 9);
    tasks = TaskRepository(db, clock: () => now);
    agenda = AgendaRepository(db, tasks, clock: () => now);
    pomodoro = PomodoroController(
      PomodoroRepository(db, tasks),
      clock: () => now,
    );
    await pomodoro.load();
    notifier = FakeNotifier();
    c = NotificationController(
      ReminderRepository(db, agenda, clock: () => now),
      notifier,
      pomodoro: pomodoro,
      clock: () => now,
      debounce: const Duration(milliseconds: 10),
    );
    await c.start(watchLifecycle: false);
  });

  tearDown(() async {
    c.dispose();
    await pomodoro.flush();
    pomodoro.dispose();
    await db.close();
  });

  Future<void> settle() async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await c.flush();
  }

  test('nova task com horário vira aviso; apagar tira o aviso', () async {
    expect(notifier.permissionAsked, 1);
    final id = await tasks.add(
      title: 'Ligar pro médico',
      dueAt: DateTime(2026, 12, 1, 15),
      dueHasTime: true,
    );
    await settle();
    expect(notifier.current.map((r) => r.title), ['Ligar pro médico']);

    await tasks.delete(id);
    await settle();
    expect(notifier.current, isEmpty);
  });

  test(
    'pomodoro: começar agenda, pausar cancela, sem reenviar a cada segundo',
    () async {
      final id = await tasks.add(title: 'Estudar');
      final task = (await tasks.getById(id))!;
      await settle();
      final before = notifier.syncs.length;

      pomodoro.focusOn(task);
      await settle();
      expect(notifier.current.map((r) => r.at), [
        DateTime(2026, 12, 1, 9, 25),
        DateTime(2026, 12, 1, 9, 30),
      ]);
      expect(notifier.current.first.body, contains('"Estudar"'));
      final afterStart = notifier.syncs.length;
      expect(afterStart, greaterThan(before));

      // O relógio anda: a lista é a mesma, nada é reenviado.
      now = now.add(const Duration(seconds: 5));
      pomodoro.tick();
      await settle();
      expect(notifier.syncs.length, afterStart);

      pomodoro.pause();
      await settle();
      expect(notifier.current, isEmpty);
    },
  );

  test('desligar o pomodoro nos ajustes tira os avisos dele', () async {
    pomodoro.startFocus();
    await settle();
    expect(notifier.current, hasLength(2));

    await c.saveSettings(c.settings.copyWith(pomodoro: false));
    await settle();
    expect(notifier.current, isEmpty);
  });

  test('testar aviso mostra na hora', () async {
    await c.test();
    expect(notifier.shown.single.title, 'Teste de aviso');
  });
}
