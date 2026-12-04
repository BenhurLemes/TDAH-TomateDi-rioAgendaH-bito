import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/pomodoro_repository.dart';
import 'package:tdah_app/data/task_repository.dart';
import 'package:tdah_app/features/pomodoro/pomodoro_controller.dart';

void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late PomodoroRepository repo;
  late DateTime now;
  final controllers = <PomodoroController>[];

  PomodoroController make() {
    final c = PomodoroController(repo, clock: () => now);
    controllers.add(c);
    return c;
  }

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 1, 9);
    tasks = TaskRepository(db, clock: () => now);
    repo = PomodoroRepository(db, tasks);
  });

  tearDown(() async {
    for (final c in controllers) {
      await c.flush();
      c.dispose();
    }
    controllers.clear();
    await db.close();
  });

  Future<int> blocksOf(int id) async =>
      (await tasks.getById(id))!.completedPomodoros;

  test('foco, pausa curta e, depois de alguns blocos, pausa longa', () async {
    await repo.saveSettings(const PomodoroSettings(blocksBeforeLongBreak: 2));
    final id = await tasks.add(title: 'estudar', estimatedPomodoros: 3);
    final c = make();
    await c.load();
    final ended = <PomodoroPhase>[];
    c.phaseEnded.listen(ended.add);

    c.selectTask(id);
    c.startFocus();
    expect(c.phase, PomodoroPhase.foco);
    expect(c.remaining, const Duration(minutes: 25));

    now = now.add(const Duration(minutes: 10));
    c.tick();
    expect(c.remaining, const Duration(minutes: 15));

    now = now.add(const Duration(minutes: 15));
    c.tick();
    await c.flush();
    expect(c.phase, PomodoroPhase.pausaCurta);
    expect(c.blocksInCycle, 1);
    expect(await blocksOf(id), 1);

    now = now.add(const Duration(minutes: 5));
    c.tick();
    expect(c.phase, PomodoroPhase.parado);

    c.startFocus();
    now = now.add(const Duration(minutes: 25));
    c.tick();
    await c.flush();
    expect(c.phase, PomodoroPhase.pausaLonga);
    expect(c.remaining, const Duration(minutes: 15));
    expect(await blocksOf(id), 2);

    now = now.add(const Duration(minutes: 15));
    c.tick();
    expect(c.phase, PomodoroPhase.parado);
    expect(c.blocksInCycle, 0, reason: 'a pausa longa fecha o ciclo');

    await Future<void>.delayed(Duration.zero);
    expect(ended, [
      PomodoroPhase.foco,
      PomodoroPhase.pausaCurta,
      PomodoroPhase.foco,
      PomodoroPhase.pausaLonga,
    ]);
  });

  test('blocos de tasks diferentes somam no mesmo ciclo', () async {
    await repo.saveSettings(const PomodoroSettings(blocksBeforeLongBreak: 2));
    final a = await tasks.add(title: 'a');
    final b = await tasks.add(title: 'b');
    final c = make();
    await c.load();

    c.selectTask(a);
    c.startFocus();
    now = now.add(const Duration(minutes: 30));
    c.tick();
    expect(c.phase, PomodoroPhase.parado);

    c.selectTask(b);
    c.startFocus();
    now = now.add(const Duration(minutes: 25));
    c.tick();
    await c.flush();
    expect(c.phase, PomodoroPhase.pausaLonga);
    expect(await blocksOf(a), 1);
    expect(await blocksOf(b), 1);
  });

  test('pausar segura o tempo; parar no foco não conta o bloco', () async {
    final id = await tasks.add(title: 'ler');
    final c = make();
    await c.load();
    c.selectTask(id);
    c.startFocus();

    now = now.add(const Duration(minutes: 5));
    c.pause();
    now = now.add(const Duration(hours: 1));
    c.tick();
    expect(c.phase, PomodoroPhase.foco);
    expect(c.remaining, const Duration(minutes: 20));

    c.resume();
    now = now.add(const Duration(minutes: 19));
    c.tick();
    expect(c.remaining, const Duration(minutes: 1));

    c.stop();
    await c.flush();
    expect(c.phase, PomodoroPhase.parado);
    expect(await blocksOf(id), 0);
  });

  test('app fechado no meio do foco: ao abrir, conta o bloco', () async {
    final id = await tasks.add(title: 'escrever');
    final first = make();
    await first.load();
    first.selectTask(id);
    first.startFocus();
    await first.flush();

    // Volta 27 minutos depois: o foco acabou e a pausa curta está correndo.
    now = now.add(const Duration(minutes: 27));
    final second = make();
    await second.load();
    await second.flush();
    expect(second.phase, PomodoroPhase.pausaCurta);
    expect(second.remaining, const Duration(minutes: 3));
    expect(second.taskId, id);
    expect(await blocksOf(id), 1);
  });

  test('pular a pausa começa o próximo foco', () async {
    final c = make();
    await c.load();
    c.startFocus();
    now = now.add(const Duration(minutes: 25));
    c.tick();
    expect(c.phase, PomodoroPhase.pausaCurta);
    c.startFocus();
    expect(c.phase, PomodoroPhase.foco);
    expect(c.remaining, const Duration(minutes: 25));
  });

  test('pausa curta à mão: não conta bloco e volta a parado', () async {
    final id = await tasks.add(title: 'ler');
    final c = make();
    await c.load();
    c.selectTask(id);
    c.startBreak(PomodoroPhase.pausaCurta);
    expect(c.phase, PomodoroPhase.pausaCurta);
    expect(c.remaining, const Duration(minutes: 5));
    final ended = <PomodoroPhase>[];
    c.phaseEnded.listen(ended.add);
    now = now.add(const Duration(minutes: 5));
    c.tick();
    await c.flush();
    expect(c.phase, PomodoroPhase.parado);
    expect(c.blocksInCycle, 0);
    expect(await blocksOf(id), 0);
    await Future<void>.delayed(Duration.zero);
    expect(ended, [PomodoroPhase.pausaCurta]);
  });

  test('pausa longa à mão fecha o ciclo', () async {
    await repo.saveSettings(const PomodoroSettings(blocksBeforeLongBreak: 3));
    final c = make();
    await c.load();
    c.startFocus();
    now = now.add(const Duration(minutes: 25));
    c.tick();
    c.stop();
    expect(c.blocksInCycle, 1);
    c.startBreak(PomodoroPhase.pausaLonga);
    expect(c.remaining, const Duration(minutes: 15));
    now = now.add(const Duration(minutes: 15));
    c.tick();
    expect(c.phase, PomodoroPhase.parado);
    expect(c.blocksInCycle, 0);
  });

  test('ajustes ficam salvos', () async {
    final c = make();
    await c.load();
    await c.saveSettings(
      const PomodoroSettings(focusMinutes: 50, shortBreakMinutes: 10),
    );
    final again = make();
    await again.load();
    expect(again.settings.focusMinutes, 50);
    expect(again.settings.shortBreakMinutes, 10);
    expect(again.settings.blocksBeforeLongBreak, 4);
  });
}
