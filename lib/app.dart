import 'package:material_ui/material_ui.dart';

import 'data/agenda_repository.dart';
import 'data/diary_repository.dart';
import 'data/tag_repository.dart';
import 'features/home/home_shell.dart';
import 'features/notifications/notification_controller.dart';
import 'features/pomodoro/pomodoro_controller.dart';
import 'features/pomodoro/pomodoro_scope.dart';
import 'features/sync/sync_controller.dart';
import 'features/tags/tag_scope.dart';

class TdahApp extends StatelessWidget {
  const TdahApp({
    super.key,
    required this.agenda,
    required this.diary,
    required this.tags,
    required this.sync,
    required this.pomodoro,
    this.notifications,
  });

  /// Dá acesso aos eventos e às tasks (`agenda.tasks`).
  final AgendaRepository agenda;

  /// Entradas do diário.
  final DiaryRepository diary;

  /// Tags (ficam disponíveis em todo o app pelo [TagScope]).
  final TagRepository tags;

  /// Sincronização por pasta (Syncthing).
  final SyncController sync;

  /// Temporizador do pomodoro (fica disponível pelo [PomodoroScope]).
  final PomodoroController pomodoro;

  /// Avisos do sistema (tasks, agenda e pomodoro). Fica de fora nos testes.
  final NotificationController? notifications;

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) => ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF56708A), // azul acinzentado (ardósia)
        brightness: b,
      ),
    );

    return PomodoroScope(
      controller: pomodoro,
      child: TagScope(
        repo: tags,
        child: MaterialApp(
          title: 'TDAH',
          debugShowCheckedModeBanner: false,
          theme: theme(Brightness.light),
          darkTheme: theme(Brightness.dark),
          locale: const Locale('pt', 'BR'),
          supportedLocales: const [Locale('pt', 'BR')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: HomeShell(
            agenda: agenda,
            diary: diary,
            sync: sync,
            pomodoro: pomodoro,
            notifications: notifications,
          ),
        ),
      ),
    );
  }
}
