import 'package:material_ui/material_ui.dart';

import 'data/agenda_repository.dart';
import 'features/home/home_shell.dart';
import 'features/sync/sync_controller.dart';

class TdahApp extends StatelessWidget {
  const TdahApp({super.key, required this.agenda, required this.sync});

  /// Dá acesso aos eventos e às tasks (`agenda.tasks`).
  final AgendaRepository agenda;

  /// Sincronização por pasta (Syncthing).
  final SyncController sync;

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) => ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF56708A), // azul acinzentado (ardósia)
        brightness: b,
      ),
    );

    return MaterialApp(
      title: 'TDAH',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      locale: const Locale('pt', 'BR'),
      supportedLocales: const [Locale('pt', 'BR')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: HomeShell(agenda: agenda, sync: sync),
    );
  }
}
