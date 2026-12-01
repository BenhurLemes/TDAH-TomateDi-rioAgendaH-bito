import 'package:material_ui/material_ui.dart';

import 'data/task_repository.dart';
import 'features/tasks/task_list_page.dart';

class TdahApp extends StatelessWidget {
  const TdahApp({super.key, required this.tasks});

  final TaskRepository tasks;

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) => ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFFE5533D), // tomate 🍅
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
      home: TaskListPage(repo: tasks),
    );
  }
}
