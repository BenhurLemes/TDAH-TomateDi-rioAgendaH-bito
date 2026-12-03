import 'dart:async';

import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'data/agenda_repository.dart';
import 'data/appearance_repository.dart';
import 'data/attachment_store.dart';
import 'data/board_repository.dart';
import 'data/database.dart';
import 'data/diary_repository.dart';
import 'data/pomodoro_repository.dart';
import 'data/reminder_repository.dart';
import 'data/cloud_account.dart';
import 'data/sync_repository.dart';
import 'data/tag_repository.dart';
import 'data/task_repository.dart';
import 'features/appearance/appearance_controller.dart';
import 'features/notifications/notification_controller.dart';
import 'features/notifications/system_notifier.dart';
import 'features/pomodoro/pomodoro_controller.dart';
import 'features/tray/autostart.dart';
import 'features/tray/desktop_tray.dart';
import 'features/sync/sync_controller.dart';
import 'features/update/update_checker.dart';
import 'features/update/update_controller.dart';
import 'features/update/update_installer.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('pt_BR');
  final db = AppDatabase();
  // Anexos dos cartões dos quadros (a sincronização leva os arquivos junto).
  final files = AttachmentStore();
  final sync = SyncController(
    SyncRepository(db, cloud: CloudAccount(db), files: files),
  );
  await sync.start();
  final tasks = TaskRepository(db);
  final pomodoro = PomodoroController(PomodoroRepository(db, tasks));
  await pomodoro.load();
  final agenda = AgendaRepository(
    db,
    tasks,
    boards: BoardRepository(db, tasks, files: files),
  );
  final appearance = AppearanceController(AppearanceRepository(db));
  await appearance.load();
  // Linux: ícone na bandeja para o app seguir rodando (e avisando) com a
  // janela fechada.
  late final SystemNotifier notifier;
  final tray = DesktopTray(
    onFirstHide: () => notifier.showNow(
      PlannedReminder(
        id: 4,
        at: DateTime.now(),
        title: 'O TDAH continua na bandeja',
        body:
            'Os avisos seguem chegando. Para fechar de vez, use "Sair" no '
            'ícone perto do relógio.',
        channel: ReminderChannel.lembretes,
      ),
    ),
  )..start();
  notifier = SystemNotifier(onOpen: tray.show);
  final notifications = NotificationController(
    ReminderRepository(db, agenda),
    notifier,
    pomodoro: pomodoro,
    autostart: DesktopTray.supported ? Autostart() : null,
    trayActive: tray.active,
  );
  // Atualização pelo GitHub (Android, Windows e Linux).
  final updatePlatform = UpdatePlatform.current;
  final updates = updatePlatform == null
      ? null
      : UpdateController(
          checker: UpdateChecker(platform: updatePlatform),
          installer: SystemUpdateInstaller(updatePlatform),
        );
  runApp(
    TdahApp(
      agenda: agenda,
      diary: DiaryRepository(db),
      tags: TagRepository(db),
      sync: sync,
      pomodoro: pomodoro,
      appearance: appearance,
      notifications: notifications,
      updates: updates,
    ),
  );
  // Depois de abrir a tela: no Android 13+ pode aparecer o pedido de
  // permissão para mandar avisos.
  unawaited(notifications.start());
  unawaited(updates?.start());
}
