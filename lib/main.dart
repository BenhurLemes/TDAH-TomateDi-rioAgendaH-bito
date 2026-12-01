import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'data/agenda_repository.dart';
import 'data/database.dart';
import 'data/diary_repository.dart';
import 'data/pomodoro_repository.dart';
import 'data/sync_repository.dart';
import 'data/tag_repository.dart';
import 'data/task_repository.dart';
import 'features/pomodoro/pomodoro_controller.dart';
import 'features/sync/sync_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('pt_BR');
  final db = AppDatabase();
  final sync = SyncController(SyncRepository(db));
  await sync.start();
  final tasks = TaskRepository(db);
  final pomodoro = PomodoroController(PomodoroRepository(db, tasks));
  await pomodoro.load();
  runApp(
    TdahApp(
      agenda: AgendaRepository(db, tasks),
      diary: DiaryRepository(db),
      tags: TagRepository(db),
      sync: sync,
      pomodoro: pomodoro,
    ),
  );
}
