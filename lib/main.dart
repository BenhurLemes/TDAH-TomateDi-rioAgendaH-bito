import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'data/agenda_repository.dart';
import 'data/database.dart';
import 'data/task_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('pt_BR');
  final db = AppDatabase();
  runApp(TdahApp(agenda: AgendaRepository(db, TaskRepository(db))));
}
