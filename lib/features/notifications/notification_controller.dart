import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import '../../data/reminder_repository.dart';
import '../pomodoro/pomodoro_controller.dart';
import '../tray/autostart.dart';
import 'system_notifier.dart';

export '../../data/reminder_repository.dart'
    show
        ReminderSettings,
        PlannedReminder,
        ReminderChannel,
        PomodoroTimerNotice;
export 'system_notifier.dart' show NotifierStatus;

/// Mantém os avisos do sistema em dia com as tasks, a agenda e o pomodoro.
///
/// Refaz a lista quando algo muda (inclusive pela sincronização), quando o
/// app volta para a frente e de hora em hora, e entrega ao [Notifier] só o
/// que mudou.
class NotificationController extends ChangeNotifier {
  NotificationController(
    this.repo,
    this.notifier, {
    this.pomodoro,
    this.autostart,
    this.trayActive = false,
    DateTime Function()? clock,
    this.debounce = const Duration(seconds: 1),
  }) : _clock = clock ?? DateTime.now;

  final ReminderRepository repo;
  final Notifier notifier;
  final PomodoroController? pomodoro;

  /// Abrir com o computador (só no Linux, onde o app precisa estar rodando
  /// para avisar).
  final Autostart? autostart;

  /// O ícone da bandeja está ativo (fechar a janela só esconde o app).
  final bool trayActive;
  final DateTime Function() _clock;

  /// Espera entre uma mudança e o reagendamento (junta várias mudanças).
  final Duration debounce;

  ReminderSettings _settings = const ReminderSettings();
  NotifierStatus _status = NotifierStatus.desconhecido;
  List<PlannedReminder> _agenda = const [];
  List<PlannedReminder> _pomodoro = const [];
  PomodoroTimerNotice? _timer;
  List<PlannedReminder>? _lastSent;
  final _taskTitles = <int, String?>{};

  StreamSubscription<void>? _changesSub;
  AppLifecycleListener? _lifecycle;
  Timer? _debounceTimer;
  Timer? _hourly;
  Future<void> _pending = Future.value();
  bool _disposed = false;

  bool _autostartEnabled = false;

  ReminderSettings get settings => _settings;

  /// O app abre sozinho com o computador?
  bool get autostartEnabled => _autostartEnabled;
  NotifierStatus get status => _status;

  /// Os avisos chegam com o app fechado neste aparelho?
  bool get worksWhenClosed => notifier.worksWhenClosed;

  /// Próximos avisos da agenda (para mostrar na tela de ajustes).
  List<PlannedReminder> get upcoming => _agenda;

  /// Liga tudo. Chamado uma vez, depois do `runApp`.
  Future<void> start({bool watchLifecycle = true}) async {
    _settings = await repo.loadSettings();
    _status = await notifier.init();
    try {
      _autostartEnabled = await autostart?.isEnabled() ?? false;
    } on Object {
      _autostartEnabled = false;
    }
    _notify();
    if (_disposed) return;

    _changesSub = repo.changes.listen((_) {
      _taskTitles.clear();
      _schedule();
    });
    pomodoro?.addListener(_onPomodoro);
    _hourly = Timer.periodic(const Duration(hours: 1), (_) => _schedule());
    if (watchLifecycle) {
      _lifecycle = AppLifecycleListener(onResume: _onResume);
    }

    await _replan();
    // Android 13+: na primeira vez pergunta se pode mandar avisos.
    if (_status == NotifierStatus.bloqueado) return;
    _status = await notifier.requestPermission();
    _notify();
  }

  /// Espera o reagendamento em andamento (útil em testes).
  Future<void> flush() async {
    if (_debounceTimer?.isActive ?? false) {
      _debounceTimer!.cancel();
      _debounceTimer = null;
      _pending = _pending.then((_) => _replan());
    }
    await _pending;
  }

  Future<void> saveSettings(ReminderSettings s) async {
    _settings = s;
    _notify();
    await repo.saveSettings(s);
    _pending = _pending.then((_) => _replan());
    await _pending;
  }

  Future<void> setAutostart(bool on) async {
    final a = autostart;
    if (a == null) return;
    await a.setEnabled(on);
    _autostartEnabled = await a.isEnabled();
    _notify();
  }

  Future<void> requestPermission() async {
    _status = await notifier.requestPermission();
    _notify();
  }

  /// Mostra um aviso agora, para conferir se está tudo funcionando.
  Future<void> test() => notifier.showNow(
    PlannedReminder(
      id: 3,
      at: _clock(),
      title: 'Teste de aviso',
      body: 'Se você está vendo isto, os avisos estão funcionando.',
      channel: ReminderChannel.lembretes,
    ),
  );

  void _onResume() {
    if (notifier is SystemNotifier) {
      unawaited(
        (notifier as SystemNotifier).status().then((s) {
          _status = s;
          _notify();
        }),
      );
    }
    _schedule();
  }

  void _schedule() {
    if (_disposed) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, () {
      _debounceTimer = null;
      _pending = _pending.then((_) => _replan());
    });
  }

  /// O pomodoro avisa a cada segundo enquanto conta; só reagenda quando a
  /// lista de avisos dele muda de verdade (começou, pausou, trocou de fase).
  void _onPomodoro() {
    _pending = _pending.then((_) => _replanPomodoro());
  }

  Future<void> _replan() async {
    if (_disposed) return;
    try {
      _agenda = await repo.planAgenda(_settings);
    } on Object {
      // Banco fechando etc.: tenta de novo na próxima mudança.
      return;
    }
    await _replanPomodoro(force: true);
    _notify();
  }

  Future<void> _replanPomodoro({bool force = false}) async {
    if (_disposed) return;
    final p = pomodoro;
    var list = const <PlannedReminder>[];
    PomodoroTimerNotice? timer;
    if (p != null && (p.isRunning || p.isPaused)) {
      final id = p.taskId;
      String? title;
      if (id != null) {
        title = _taskTitles.containsKey(id)
            ? _taskTitles[id]
            : _taskTitles[id] = await repo.taskTitle(id);
      }
      if (_disposed) return;
      // Arredonda para o segundo: `remaining` muda um pouquinho a cada
      // conta e não pode parecer uma mudança.
      final endsAt = DateTime.fromMillisecondsSinceEpoch(
        (_clock().add(p.remaining).millisecondsSinceEpoch / 1000).round() *
            1000,
      );
      if (_settings.pomodoro && p.isRunning) {
        list = ReminderRepository.planPomodoro(
          phase: p.phase,
          endsAt: endsAt,
          settings: p.settings,
          blocksInCycle: p.blocksInCycle,
          taskTitle: title,
        );
      }
      if (_settings.pomodoroTimer) {
        timer = PomodoroTimerNotice.of(
          phase: p.phase,
          endsAt: p.isRunning ? endsAt : null,
          pausedRemaining: p.isPaused ? p.remaining : null,
          taskTitle: title,
        );
      }
    }
    if (force || timer != _timer) {
      _timer = timer;
      try {
        await notifier.showTimer(timer);
      } on Object catch (e) {
        debugPrint('Avisos: falha na contagem do pomodoro: $e');
      }
    }
    if (!force && listEquals(list, _pomodoro)) return;
    _pomodoro = list;
    await _send();
  }

  Future<void> _send() async {
    if (_disposed) return;
    final all = [..._pomodoro, ..._agenda];
    if (listEquals(all, _lastSent)) return;
    _lastSent = all;
    try {
      await notifier.sync(all);
    } on Object catch (e) {
      debugPrint('Avisos: falha ao agendar: $e');
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    // A contagem não pode ficar presa na barra com o app saindo.
    if (_timer != null) unawaited(notifier.showTimer(null));
    _changesSub?.cancel();
    pomodoro?.removeListener(_onPomodoro);
    _lifecycle?.dispose();
    _debounceTimer?.cancel();
    _hourly?.cancel();
    super.dispose();
  }
}
