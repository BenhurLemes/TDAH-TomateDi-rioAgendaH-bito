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

  final timers = <PomodoroTimerNotice?>[];

  @override
  bool get hasTimer => true;

  @override
  Future<void> showTimer(PomodoroTimerNotice? notice) async =>
      timers.add(notice);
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

  test('fim do foco com o app aberto: a pausa não toma o lugar do aviso do '
      'foco', () async {
    pomodoro.startFocus();
    await settle();
    final focusEnd = notifier.current.first;
    expect(focusEnd.id, pomodoroFocusEndId);
    expect(focusEnd.at, DateTime(2026, 12, 1, 9, 25));
    final breakEnd = notifier.current.last;
    expect(breakEnd.id, pomodoroBreakEndId);

    // O foco acaba enquanto o app conta: a lista nova só tem o fim da pausa,
    // com o mesmo número e hora de antes (nada é trocado no sistema).
    now = DateTime(2026, 12, 1, 9, 25);
    pomodoro.tick();
    await settle();
    expect(pomodoro.phase, PomodoroPhase.pausaCurta);
    expect(notifier.current, [breakEnd]);
    expect(notifier.current.where((r) => r.id == pomodoroFocusEndId), isEmpty);
  });

  test('contagem na barra: corre, pausa, para e pode ser desligada', () async {
    final id = await tasks.add(title: 'Estudar');
    final task = (await tasks.getById(id))!;
    await settle();

    pomodoro.focusOn(task);
    await settle();
    final running = notifier.timers.last!;
    expect(running.title, 'Foco: Estudar');
    expect(running.endsAt, DateTime(2026, 12, 1, 9, 25));
    final sent = notifier.timers.length;

    // O relógio anda: a contagem é a mesma, nada é reenviado.
    now = now.add(const Duration(seconds: 5));
    pomodoro.tick();
    await settle();
    expect(notifier.timers.length, sent);

    pomodoro.pause();
    await settle();
    expect(notifier.timers.last!.endsAt, isNull);
    expect(notifier.timers.last!.title, contains('pausado'));
    expect(notifier.timers.last!.body, contains('25 min'));

    pomodoro.resume();
    await settle();
    expect(notifier.timers.last!.endsAt, isNotNull);

    await c.saveSettings(c.settings.copyWith(pomodoroTimer: false));
    await settle();
    expect(notifier.timers.last, isNull);

    await c.saveSettings(c.settings.copyWith(pomodoroTimer: true));
    await settle();
    expect(notifier.timers.last, isNotNull);

    pomodoro.stop();
    await settle();
    expect(notifier.timers.last, isNull);
  });

  test('testar aviso mostra na hora', () async {
    await c.test();
    expect(notifier.shown.single.title, 'Teste de aviso');
  });
}
