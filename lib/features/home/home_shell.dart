import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/agenda_repository.dart';
import '../../data/diary_repository.dart';
import '../agenda/agenda_page.dart';
import '../boards/boards_page.dart';
import '../diary/diary_page.dart';
import '../notifications/notification_controller.dart';
import '../pomodoro/pomodoro_controller.dart';
import '../pomodoro/pomodoro_page.dart';
import '../sync/sync_controller.dart';
import '../sync/sync_page.dart';
import '../tasks/task_list_page.dart';
import '../update/update_checker.dart';
import '../update/update_controller.dart';
import '../../ui/widgets.dart';

/// Navegação principal: Tasks, Quadros, Foco (pomodoro), Agenda, Diário e
/// Ajustes. Barra embaixo no
/// celular, trilho
/// lateral em telas largas (Windows/Linux).
class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.agenda,
    required this.diary,
    required this.sync,
    required this.pomodoro,
    this.notifications,
    this.updates,
  });

  final AgendaRepository agenda;
  final DiaryRepository diary;
  final SyncController sync;
  final PomodoroController pomodoro;
  final NotificationController? notifications;
  final UpdateController? updates;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  final _subs = <StreamSubscription<void>>[];

  static const _focoIndex = 2;
  static const _ajustesIndex = 5;
  static const _destinations = [
    (Icons.check_circle_outline, Icons.check_circle, 'Tasks'),
    (Icons.view_kanban_outlined, Icons.view_kanban, 'Quadros'),
    (Icons.timer_outlined, Icons.timer, 'Foco'),
    (Icons.calendar_month_outlined, Icons.calendar_month, 'Agenda'),
    (Icons.menu_book_outlined, Icons.menu_book, 'Diário'),
    (Icons.settings_outlined, Icons.settings, 'Ajustes'),
  ];

  @override
  void initState() {
    super.initState();
    _subs
      ..add(
        widget.pomodoro.showRequested.listen((_) {
          if (mounted) setState(() => _index = _focoIndex);
        }),
      )
      ..add(widget.pomodoro.phaseEnded.listen(_onPhaseEnded));
    if (widget.updates case final u?) _subs.add(u.found.listen(_onUpdateFound));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  /// Avisa que uma fase acabou: som, vibração e um recado na tela.
  /// (Avisos com o app fechado chegam junto com as notificações.)
  void _onPhaseEnded(PomodoroPhase ended) {
    if (!mounted) return;
    unawaited(SystemSound.play(SystemSoundType.alert));
    unawaited(HapticFeedback.vibrate());
    final next = widget.pomodoro.phase;
    final text = switch (ended) {
      PomodoroPhase.foco =>
        next == PomodoroPhase.pausaLonga
            ? 'Bloco feito! Hora da pausa longa.'
            : 'Bloco feito! Hora de uma pausa curta.',
      _ => 'Pausa acabou. Bora para o próximo bloco?',
    };
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      timedSnackBar(
        content: Text(text),
        action: _index == _focoIndex
            ? null
            : SnackBarAction(
                label: 'Ver',
                onPressed: () => setState(() => _index = _focoIndex),
              ),
      ),
    );
  }

  /// Versão nova no GitHub: recado com atalho para os Ajustes.
  void _onUpdateFound(AppRelease release) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      timedSnackBar(
        content: Text('Versão nova do app: ${release.version}'),
        duration: const Duration(seconds: 8),
        action: SnackBarAction(
          label: 'Atualizar',
          onPressed: () => setState(() => _index = _ajustesIndex),
        ),
      ),
    );
  }

  /// Rótulo do Foco mostra o tempo que falta enquanto o temporizador corre.
  String _label(int i, String label) {
    final p = widget.pomodoro;
    if (i != _focoIndex || p.phase == PomodoroPhase.parado) return label;
    return formatClock(p.remaining);
  }

  @override
  Widget build(BuildContext context) {
    final pages = IndexedStack(
      index: _index,
      children: [
        TaskListPage(repo: widget.agenda.tasks),
        BoardsPage(repo: widget.agenda.boards),
        PomodoroPage(controller: widget.pomodoro),
        AgendaPage(repo: widget.agenda),
        DiaryPage(repo: widget.diary),
        SyncPage(
          controller: widget.sync,
          notifications: widget.notifications,
          updates: widget.updates,
        ),
      ],
    );
    void select(int i) => setState(() => _index = i);

    final wide = MediaQuery.sizeOf(context).width >= 840;
    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            ListenableBuilder(
              listenable: widget.pomodoro,
              builder: (context, _) => NavigationRail(
                selectedIndex: _index,
                onDestinationSelected: select,
                labelType: NavigationRailLabelType.all,
                destinations: [
                  for (final (i, (icon, selected, label))
                      in _destinations.indexed)
                    NavigationRailDestination(
                      icon: Icon(icon),
                      selectedIcon: Icon(selected),
                      label: Text(_label(i, label)),
                    ),
                ],
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(child: pages),
          ],
        ),
      );
    }
    return Scaffold(
      body: pages,
      bottomNavigationBar: ListenableBuilder(
        listenable: widget.pomodoro,
        builder: (context, _) => NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: select,
          destinations: [
            for (final (i, (icon, selected, label)) in _destinations.indexed)
              NavigationDestination(
                icon: Icon(icon),
                selectedIcon: Icon(selected),
                label: _label(i, label),
              ),
          ],
        ),
      ),
    );
  }
}
