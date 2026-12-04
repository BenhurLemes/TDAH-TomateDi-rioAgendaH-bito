import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/pomodoro_repository.dart';

export '../../data/pomodoro_repository.dart' show PomodoroPhase;

/// O temporizador do pomodoro, um só para o app inteiro (continua contando
/// ao trocar de aba).
///
/// Ciclo: foco → pausa curta → foco → … → depois de
/// [PomodoroSettings.blocksBeforeLongBreak] blocos, pausa longa. A pausa
/// começa sozinha quando o foco acaba; o próximo foco espera um toque.
/// Parado, dá para começar uma pausa à mão ([startBreak]).
/// Os blocos contam de qualquer task: trocar de task não zera o ciclo.
///
/// Guarda só a hora em que a fase termina, então nada se perde se o app
/// for para segundo plano ou fechado: ao voltar, ele "alcança" o relógio
/// (conta o bloco que terminou, emenda a pausa etc.).
class PomodoroController extends ChangeNotifier {
  PomodoroController(this.repo, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final PomodoroRepository repo;
  final DateTime Function() _clock;

  PomodoroSettings _settings = const PomodoroSettings();
  PomodoroState _state = const PomodoroState();
  Timer? _ticker;
  Future<void> _pending = Future.value();
  final _phaseEnded = StreamController<PomodoroPhase>.broadcast();
  final _showRequested = StreamController<void>.broadcast();

  PomodoroSettings get settings => _settings;
  PomodoroPhase get phase => _state.phase;
  int? get taskId => _state.taskId;
  int get blocksInCycle => _state.blocksInCycle;
  bool get isPaused => _state.pausedRemaining != null;
  bool get isRunning => _state.endsAt != null;

  /// Fase que acabou de terminar (para tocar um som ou avisar).
  Stream<PomodoroPhase> get phaseEnded => _phaseEnded.stream;

  /// Alguém pediu para mostrar a tela do pomodoro (ex.: botão na task).
  Stream<void> get showRequested => _showRequested.stream;

  /// Duração total da fase atual.
  Duration get total => _settings.durationOf(phase);

  /// Quanto falta na fase atual.
  Duration get remaining {
    if (_state.pausedRemaining != null) return _state.pausedRemaining!;
    final ends = _state.endsAt;
    if (ends == null) return _settings.durationOf(PomodoroPhase.foco);
    final left = ends.difference(_clock());
    return left.isNegative ? Duration.zero : left;
  }

  /// Carrega ajustes e o estado salvo. Chamado uma vez, no `main`.
  Future<void> load() async {
    _settings = await repo.loadSettings();
    _state = await repo.loadState();
    tick();
    _syncTicker();
    notifyListeners();
  }

  /// Espera as gravações pendentes (útil em testes).
  Future<void> flush() => _pending;

  /// Escolhe a task do foco (ou nenhuma, com `null`) sem mexer no tempo.
  void selectTask(int? taskId) {
    _set(_copy(taskId: () => taskId));
  }

  /// Botão "focar" da task: escolhe a task, começa o foco se nada estiver
  /// correndo e pede para mostrar a tela do pomodoro.
  void focusOn(Task task) {
    selectTask(task.id);
    if (phase == PomodoroPhase.parado) startFocus();
    _showRequested.add(null);
  }

  /// Começa um bloco de foco (também serve para encerrar uma pausa antes).
  void startFocus() {
    _set(
      _copy(
        phase: PomodoroPhase.foco,
        endsAt: () => _clock().add(_settings.durationOf(PomodoroPhase.foco)),
        pausedRemaining: () => null,
        // Pular a pausa longa também fecha o ciclo.
        blocksInCycle: phase == PomodoroPhase.pausaLonga ? 0 : null,
      ),
    );
  }

  /// Começa uma pausa à mão (curta ou longa), sem contar bloco de foco.
  /// Se havia um foco correndo, ele termina sem contar.
  void startBreak(PomodoroPhase kind) {
    assert(kind.isBreak);
    if (!kind.isBreak) return;
    _set(
      _copy(
        phase: kind,
        endsAt: () => _clock().add(_settings.durationOf(kind)),
        pausedRemaining: () => null,
      ),
    );
  }

  void pause() {
    if (!isRunning) return;
    _set(_copy(pausedRemaining: () => remaining, endsAt: () => null));
  }

  void resume() {
    final left = _state.pausedRemaining;
    if (left == null) return;
    _set(_copy(endsAt: () => _clock().add(left), pausedRemaining: () => null));
  }

  /// Para tudo. No foco, o bloco não conta; depois de uma pausa longa o
  /// ciclo recomeça.
  void stop() {
    final wasLong = phase == PomodoroPhase.pausaLonga;
    _set(
      _copy(
        phase: PomodoroPhase.parado,
        endsAt: () => null,
        pausedRemaining: () => null,
        blocksInCycle: wasLong ? 0 : null,
      ),
    );
  }

  Future<void> saveSettings(PomodoroSettings s) async {
    _settings = s;
    notifyListeners();
    await repo.saveSettings(s);
  }

  /// Confere o relógio: termina fases vencidas (pode ser mais de uma, se o
  /// app ficou fechado) e redesenha a contagem.
  void tick() {
    final now = _clock();
    final ended = <PomodoroPhase>[];
    var s = _state;
    while (s.endsAt != null && !now.isBefore(s.endsAt!)) {
      final end = s.endsAt!;
      ended.add(s.phase);
      if (s.phase == PomodoroPhase.foco) {
        final taskId = s.taskId;
        _pending = _pending.then((_) => repo.recordFocusBlock(taskId));
        final blocks = s.blocksInCycle + 1;
        final next = blocks >= _settings.blocksBeforeLongBreak
            ? PomodoroPhase.pausaLonga
            : PomodoroPhase.pausaCurta;
        s = _copyOf(
          s,
          phase: next,
          endsAt: () => end.add(_settings.durationOf(next)),
          blocksInCycle: blocks,
        );
      } else {
        s = _copyOf(
          s,
          phase: PomodoroPhase.parado,
          endsAt: () => null,
          blocksInCycle: s.phase == PomodoroPhase.pausaLonga ? 0 : null,
        );
      }
    }
    if (ended.isEmpty) {
      if (isRunning) notifyListeners();
      return;
    }
    _set(s);
    _phaseEnded.add(ended.last);
  }

  void _set(PomodoroState s) {
    _state = s;
    _pending = _pending.then((_) => repo.saveState(s));
    _syncTicker();
    notifyListeners();
  }

  void _syncTicker() {
    if (isRunning) {
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => tick());
    } else {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  PomodoroState _copy({
    PomodoroPhase? phase,
    DateTime? Function()? endsAt,
    Duration? Function()? pausedRemaining,
    int? Function()? taskId,
    int? blocksInCycle,
  }) => _copyOf(
    _state,
    phase: phase,
    endsAt: endsAt,
    pausedRemaining: pausedRemaining,
    taskId: taskId,
    blocksInCycle: blocksInCycle,
  );

  static PomodoroState _copyOf(
    PomodoroState s, {
    PomodoroPhase? phase,
    DateTime? Function()? endsAt,
    Duration? Function()? pausedRemaining,
    int? Function()? taskId,
    int? blocksInCycle,
  }) => PomodoroState(
    phase: phase ?? s.phase,
    endsAt: endsAt != null ? endsAt() : s.endsAt,
    pausedRemaining: pausedRemaining != null
        ? pausedRemaining()
        : s.pausedRemaining,
    taskId: taskId != null ? taskId() : s.taskId,
    blocksInCycle: blocksInCycle ?? s.blocksInCycle,
  );

  @override
  void dispose() {
    _ticker?.cancel();
    _phaseEnded.close();
    _showRequested.close();
    super.dispose();
  }
}
