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
import 'features/update/update_controller.dart';
import 'ui/app_theme.dart';

class TdahApp extends StatelessWidget {
  const TdahApp({
    super.key,
    required this.agenda,
    required this.diary,
    required this.tags,
    required this.sync,
    required this.pomodoro,
    this.notifications,
    this.updates,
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

  /// Atualização pelo GitHub. Fica de fora nos testes.
  final UpdateController? updates;

  @override
  Widget build(BuildContext context) {
    // Sempre escuro: azul entre o azul e o preto, sem branco puro.
    final theme = buildAppTheme();

    return PomodoroScope(
      controller: pomodoro,
      child: TagScope(
        repo: tags,
        child: MaterialApp(
          title: 'TDAH',
          debugShowCheckedModeBanner: false,
          theme: theme,
          darkTheme: theme,
          themeMode: ThemeMode.dark,
          locale: const Locale('pt', 'BR'),
          supportedLocales: const [Locale('pt', 'BR')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: HomeShell(
            agenda: agenda,
            diary: diary,
            sync: sync,
            pomodoro: pomodoro,
            notifications: notifications,
            updates: updates,
          ),
        ),
      ),
    );
  }
}
