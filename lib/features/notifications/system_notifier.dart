import 'dart:async';
import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../data/reminder_repository.dart';

/// Situação das permissões de aviso neste aparelho.
enum NotifierStatus {
  /// Ainda não sabe (iniciando).
  desconhecido,

  /// Tudo certo: avisos chegam na hora.
  ok,

  /// Android: chegam, mas podem atrasar alguns minutos (sem alarme exato).
  semHorarioExato,

  /// O usuário bloqueou as notificações do app.
  bloqueado,

  /// O sistema não tem como mostrar avisos (ex.: Linux sem servidor de
  /// notificações).
  indisponivel,
}

/// Quem entrega os avisos ao sistema. Separado para os testes usarem um
/// falso.
abstract class Notifier {
  /// O sistema guarda os avisos sozinho (chegam com o app fechado)? Se não,
  /// eles só aparecem enquanto o app estiver aberto.
  bool get worksWhenClosed;

  /// Dá para deixar a contagem do pomodoro fixa na barra (Android).
  bool get hasTimer;

  Future<NotifierStatus> init();

  /// Pede para o usuário liberar os avisos (Android 13+).
  Future<NotifierStatus> requestPermission();

  /// Deixa agendados exatamente estes avisos (tira os que sobraram).
  Future<void> sync(List<PlannedReminder> wanted);

  /// Mostra um aviso agora (botão "testar").
  Future<void> showNow(PlannedReminder r);

  /// Deixa fixa na barra de notificações a contagem do pomodoro (ou tira,
  /// com `null`). Só faz algo onde o sistema tem contagem (Android).
  Future<void> showTimer(PomodoroTimerNotice? notice);
}

/// Avisos de verdade, pelo `flutter_local_notifications`.
///
/// - Android e Windows: o próprio sistema guarda o agendamento (alarme no
///   Android, "toast agendado" no Windows), então o aviso chega mesmo com o
///   app fechado.
/// - Linux: não existe agendador de avisos no sistema; o app conta o tempo
///   enquanto está aberto (pode estar minimizado) e mostra na hora.
class SystemNotifier implements Notifier {
  SystemNotifier({DateTime Function()? clock, this.onOpen})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  /// Clicaram num aviso com o app rodando (ex.: trazer a janela de volta da
  /// bandeja no Linux).
  final void Function()? onOpen;
  final _plugin = FlutterLocalNotificationsPlugin();

  /// O que já foi entregue ao sistema, por número. `null` até a primeira
  /// sincronização (aí limpa o que tiver ficado de uma execução anterior).
  Map<int, PlannedReminder>? _applied;
  final _timers = <int, Timer>{};
  bool _ready = false;
  bool _exact = true;
  Future<void> _queue = Future.value();

  bool get _isAndroid => Platform.isAndroid;

  @override
  bool get worksWhenClosed => Platform.isAndroid || Platform.isWindows;

  @override
  bool get hasTimer => Platform.isAndroid;

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  @override
  Future<NotifierStatus> init() async {
    try {
      final ok = await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_notificacao'),
          linux: LinuxInitializationSettings(defaultActionName: 'Abrir'),
          windows: WindowsInitializationSettings(
            appName: 'TDAH',
            appUserModelId: 'BenhurLemes.TDAH.App',
            guid: '38e2077c-bcd5-4dff-809c-66b016567507',
          ),
        ),
        onDidReceiveNotificationResponse: (r) {
          // "Dispensar" só fecha o aviso; o resto traz o app.
          if (r.actionId == _dismissAction) return;
          onOpen?.call();
        },
      );
      _ready = ok ?? true;
    } on Object {
      _ready = false;
    }
    return status();
  }

  /// Confere de novo as permissões (o usuário pode ter mudado nos ajustes).
  Future<NotifierStatus> status() async {
    if (!_ready) return NotifierStatus.indisponivel;
    if (!_isAndroid) return NotifierStatus.ok;
    final android = _android;
    if (android == null) return NotifierStatus.ok;
    final enabled = await android.areNotificationsEnabled() ?? true;
    if (!enabled) return NotifierStatus.bloqueado;
    final exact = await android.canScheduleExactNotifications() ?? true;
    if (exact != _exact) {
      _exact = exact;
      // O modo mudou: agenda tudo de novo no modo novo.
      final applied = _applied;
      if (applied != null) {
        _applied = {};
        await sync(applied.values.toList());
      }
    }
    return exact ? NotifierStatus.ok : NotifierStatus.semHorarioExato;
  }

  @override
  Future<NotifierStatus> requestPermission() async {
    if (!_ready) return NotifierStatus.indisponivel;
    if (_isAndroid) await _android?.requestNotificationsPermission();
    return status();
  }

  @override
  Future<void> sync(List<PlannedReminder> wanted) {
    // Uma de cada vez, na ordem em que foram pedidas.
    final run = _queue.then((_) => _sync(wanted));
    _queue = run.catchError((Object _) {});
    return run;
  }

  Future<void> _sync(List<PlannedReminder> wanted) async {
    if (!_ready) return;
    final now = _clock();
    // O Windows recusa agendar no passado; uma folguinha evita a corrida.
    final soon = now.add(const Duration(seconds: 2));
    final next = {
      for (final r in wanted)
        if (r.at.isAfter(soon)) r.id: r,
    };

    var applied = _applied;
    if (applied == null) {
      applied = {};
      if (worksWhenClosed) {
        // Sobras da última vez que o app rodou: o conteúdo pode ter mudado.
        for (final p in await _plugin.pendingNotificationRequests()) {
          await _plugin.cancel(id: p.id);
        }
      }
    }

    for (final MapEntry(key: id, value: old) in applied.entries) {
      if (next[id] == old) continue;
      // Só cancela o que ainda não apareceu: cancelar um aviso que já foi
      // mostrado apagaria ele da bandeja de notificações. E o que está para
      // aparecer agora fica: quando o foco acaba com o app aberto, a lista
      // é refeita no mesmo segundo e não pode levar junto o aviso do fim.
      if (old.at.isAfter(soon)) await _cancel(id);
    }
    for (final r in next.values) {
      if (applied[r.id] == r) continue;
      await _schedule(r);
    }
    _applied = next;
  }

  Future<void> _cancel(int id) async {
    if (worksWhenClosed) {
      await _plugin.cancel(id: id);
    } else {
      _timers.remove(id)?.cancel();
    }
  }

  Future<void> _schedule(PlannedReminder r) async {
    if (!worksWhenClosed) {
      _timers.remove(r.id)?.cancel();
      _timers[r.id] = Timer(r.at.difference(_clock()), () {
        _timers.remove(r.id);
        unawaited(showNow(r).catchError((Object _) {}));
      });
      return;
    }
    await _plugin.zonedSchedule(
      id: r.id,
      // Hora absoluta: a conversão para o fuso local já foi feita no app.
      scheduledDate: tz.TZDateTime.from(r.at, tz.UTC),
      title: r.title,
      body: r.body,
      notificationDetails: _details(r.channel),
      androidScheduleMode: _exact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }

  @override
  Future<void> showNow(PlannedReminder r) async {
    if (!_ready) return;
    await _plugin.show(
      id: r.id,
      title: r.title,
      body: r.body,
      notificationDetails: _details(r.channel),
    );
  }

  PomodoroTimerNotice? _timer;
  bool _timerSent = false;

  @override
  Future<void> showTimer(PomodoroTimerNotice? notice) {
    final run = _queue.then((_) => _showTimer(notice));
    _queue = run.catchError((Object _) {});
    return run;
  }

  Future<void> _showTimer(PomodoroTimerNotice? notice) async {
    if (!_ready || !_isAndroid) return;
    // A primeira vez sempre aplica: tira uma contagem que tenha sobrado de
    // quando o app foi fechado.
    if (_timerSent && notice == _timer) return;
    _timerSent = true;
    _timer = notice;
    if (notice == null) {
      await _plugin.cancel(id: pomodoroTimerId);
      return;
    }
    final ends = notice.endsAt;
    final left = ends?.difference(_clock());
    await _plugin.show(
      id: pomodoroTimerId,
      title: notice.title,
      body: notice.body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'pomodoro_contagem',
          'Pomodoro: contagem',
          channelDescription:
              'Tempo do foco ou da pausa, fixo na barra enquanto corre',
          // Discreto: sem som nem vibração; quem apita é o aviso do fim.
          importance: Importance.low,
          priority: Priority.low,
          category: AndroidNotificationCategory.progress,
          ongoing: true,
          autoCancel: false,
          onlyAlertOnce: true,
          silent: true,
          showWhen: ends != null,
          when: ends?.millisecondsSinceEpoch,
          usesChronometer: ends != null,
          chronometerCountDown: ends != null,
          // Some sozinha no fim, mesmo se o app tiver sido fechado.
          timeoutAfter: left == null || left.isNegative
              ? null
              : left.inMilliseconds,
        ),
      ),
    );
  }

  /// Botão do aviso do Windows que só fecha o aviso.
  static const _dismissAction = 'dispensar';

  /// No Windows o aviso comum aparece uns 5 segundos no canto e vai para a
  /// central (fácil de perder: às vezes só se ouve o som). Por isso os avisos
  /// usam o cenário de lembrete/alarme: abrem grandes e ficam na tela até
  /// clicar num botão, e passam pelo "Não incomodar" quando o Windows está
  /// configurado para deixar lembretes e alarmes passarem (o padrão). O
  /// Windows só respeita o cenário se o aviso tiver ao menos um botão.
  static const _windowsButtons = [
    WindowsAction(content: 'Abrir', arguments: 'abrir'),
    WindowsAction(content: 'Dispensar', arguments: _dismissAction),
  ];

  static NotificationDetails _details(ReminderChannel channel) =>
      switch (channel) {
        ReminderChannel.lembretes => NotificationDetails(
          android: const AndroidNotificationDetails(
            'lembretes',
            'Tasks e agenda',
            channelDescription: 'Lembretes de tasks e compromissos',
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.reminder,
          ),
          windows: WindowsNotificationDetails(
            scenario: WindowsNotificationScenario.reminder,
            actions: _windowsButtons,
            audio: WindowsNotificationAudio.preset(
              sound: WindowsNotificationSound.reminder,
            ),
          ),
        ),
        ReminderChannel.pomodoro => NotificationDetails(
          android: const AndroidNotificationDetails(
            'pomodoro',
            'Pomodoro',
            channelDescription: 'Fim do foco e fim da pausa',
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.alarm,
          ),
          // Alarme: fica na tela e toca em repetição até dispensar.
          windows: const WindowsNotificationDetails(
            scenario: WindowsNotificationScenario.alarm,
            actions: _windowsButtons,
          ),
        ),
      };
}
