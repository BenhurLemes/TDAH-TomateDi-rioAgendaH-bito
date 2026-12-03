import 'dart:io';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'notification_controller.dart';
import '../../ui/widgets.dart';

/// Ajustes dos avisos (notificações do sistema).
class NotificationsPage extends StatelessWidget {
  const NotificationsPage({super.key, required this.controller});

  final NotificationController controller;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Avisos')),
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => _Body(controller: controller),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.controller});

  final NotificationController controller;

  static const _beforeOptions = [0, 5, 10, 15, 30, 60, 120];
  static const _hourOptions = [6, 7, 8, 9, 10, 12];
  static final _when = DateFormat("EEE, d 'de' MMM, HH:mm", 'pt_BR');

  String _beforeLabel(int m) => switch (m) {
    0 => 'Na hora',
    < 60 => '$m min antes',
    _ => '${m ~/ 60} h antes',
  };

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = c.settings;
    final theme = Theme.of(context);
    void save(ReminderSettings n) => c.saveSettings(n);

    return ListView(
      padding: withSystemBottom(context, const EdgeInsets.all(16)),
      children: [
        _StatusCard(controller: c),
        if (c.autostart?.available ?? false)
          SwitchListTile(
            secondary: const Icon(Icons.power_settings_new),
            title: const Text('Abrir junto com o computador'),
            subtitle: Text(
              c.trayActive
                  ? 'Começa escondido, só com o ícone na bandeja'
                  : 'Começa com a janela aberta',
            ),
            value: c.autostartEnabled,
            onChanged: c.setAutostart,
          ),
        const SizedBox(height: 16),
        Text('O que avisar', style: theme.textTheme.titleMedium),
        SwitchListTile(
          secondary: const Icon(Icons.check_circle_outline),
          title: const Text('Tasks e cartões com data'),
          value: s.tasks,
          onChanged: (v) => save(s.copyWith(tasks: v)),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.event_outlined),
          title: const Text('Compromissos da agenda'),
          value: s.events,
          onChanged: (v) => save(s.copyWith(events: v)),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.timer_outlined),
          title: const Text('Fim do foco e da pausa (pomodoro)'),
          value: s.pomodoro,
          onChanged: (v) => save(s.copyWith(pomodoro: v)),
        ),
        if (c.notifier.hasTimer)
          SwitchListTile(
            secondary: const Icon(Icons.av_timer),
            title: const Text('Contagem do pomodoro na barra'),
            subtitle: const Text(
              'Mostra o tempo que falta nas notificações enquanto o foco '
              'ou a pausa correm',
            ),
            value: s.pomodoroTimer,
            onChanged: (v) => save(s.copyWith(pomodoroTimer: v)),
          ),
        const SizedBox(height: 16),
        Text('Quando', style: theme.textTheme.titleMedium),
        ListTile(
          leading: const Icon(Icons.event_outlined),
          title: const Text('Compromissos com horário'),
          enabled: s.events,
          trailing: DropdownButton<int>(
            value: s.eventMinutesBefore,
            onChanged: s.events
                ? (v) => save(s.copyWith(eventMinutesBefore: v))
                : null,
            items: [
              for (final m in {..._beforeOptions, s.eventMinutesBefore})
                DropdownMenuItem(value: m, child: Text(_beforeLabel(m))),
            ],
          ),
        ),
        ListTile(
          leading: const Icon(Icons.check_circle_outline),
          title: const Text('Tasks com horário'),
          enabled: s.tasks,
          trailing: DropdownButton<int>(
            value: s.taskMinutesBefore,
            onChanged: s.tasks
                ? (v) => save(s.copyWith(taskMinutesBefore: v))
                : null,
            items: [
              for (final m in {..._beforeOptions, s.taskMinutesBefore})
                DropdownMenuItem(value: m, child: Text(_beforeLabel(m))),
            ],
          ),
        ),
        ListTile(
          leading: const Icon(Icons.wb_sunny_outlined),
          title: const Text('Itens do dia todo'),
          subtitle: const Text('Tasks sem horário e eventos de dia inteiro'),
          enabled: s.tasks || s.events,
          trailing: DropdownButton<int>(
            value: s.allDayHour ?? -1,
            onChanged: s.tasks || s.events
                ? (v) => save(s.copyWith(allDayHour: () => v == -1 ? null : v))
                : null,
            items: [
              const DropdownMenuItem(value: -1, child: Text('Não avisar')),
              for (final h in {..._hourOptions, ?s.allDayHour})
                DropdownMenuItem(value: h, child: Text('Às ${h}h')),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text('Próximos avisos', style: theme.textTheme.titleMedium),
        if (c.upcoming.isEmpty)
          const ListTile(title: Text('Nenhum aviso nos próximos dias'))
        else
          for (final r in c.upcoming.take(5))
            ListTile(
              dense: true,
              leading: const Icon(Icons.notifications_outlined),
              title: Text(r.title),
              subtitle: Text('${_when.format(r.at)} · ${r.body}'),
            ),
      ],
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.controller});

  final NotificationController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final theme = Theme.of(context);
    final (IconData icon, String title, String? detail) = switch (c.status) {
      NotifierStatus.desconhecido => (
        Icons.hourglass_empty,
        'Verificando…',
        null,
      ),
      NotifierStatus.ok => (
        Icons.notifications_active_outlined,
        'Avisos ligados',
        _platformNote(c.worksWhenClosed, c.trayActive),
      ),
      NotifierStatus.semHorarioExato => (
        Icons.notifications_paused_outlined,
        'Avisos podem atrasar alguns minutos',
        'O Android não liberou alarmes no horário exato para o app. '
            'Libere em Ajustes do Android > Apps > TDAH > Alarmes e lembretes.',
      ),
      NotifierStatus.bloqueado => (
        Icons.notifications_off_outlined,
        'Avisos bloqueados',
        'O Android está bloqueando as notificações do app.',
      ),
      NotifierStatus.indisponivel => (
        Icons.error_outline,
        'Este aparelho não consegue mostrar avisos',
        Platform.isLinux
            ? 'Nenhum serviço de notificações respondeu (o KDE, o GNOME e '
                  'a maioria dos painéis têm um).'
            : null,
      ),
    };
    final bad =
        c.status == NotifierStatus.bloqueado ||
        c.status == NotifierStatus.indisponivel;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(icon, color: bad ? theme.colorScheme.error : null),
              title: Text(title),
              subtitle: detail == null ? null : Text(detail),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (c.status == NotifierStatus.bloqueado)
                  FilledButton(
                    onPressed: c.requestPermission,
                    child: const Text('Permitir avisos'),
                  ),
                OutlinedButton.icon(
                  onPressed: bad ? null : c.test,
                  icon: const Icon(Icons.notifications_outlined),
                  label: const Text('Testar aviso'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Sem as faixas ligadas o Windows só toca o som e guarda o aviso na
  /// central de notificações.
  static const _windowsNote =
      '\n\nNo Windows o aviso fica na tela até você clicar em "Abrir" ou '
      '"Dispensar". Se só tocar o som: Configurações do Windows > Sistema > '
      'Notificações > TDAH > ligue "Mostrar faixas de notificação"; e, se o '
      '"Não incomodar" estiver ligado, deixe passar lembretes e alarmes.';

  static String _platformNote(bool worksWhenClosed, bool tray) {
    if (worksWhenClosed) {
      return 'Os avisos chegam mesmo com o app fechado. Eles são preparados '
          'para as próximas 2 semanas toda vez que o app abre; mudanças '
          'feitas em outro aparelho só entram aqui depois que o app abrir '
          'e sincronizar.'
          '${Platform.isWindows ? _windowsNote : ''}';
    }
    if (tray) {
      return 'Neste sistema os avisos só aparecem com o app rodando. Fechar a '
          'janela deixa o app no ícone da bandeja (perto do relógio), e os '
          'avisos continuam. Para fechar de vez, use "Sair" no menu do ícone.';
    }
    return 'Neste sistema os avisos só aparecem enquanto o app está aberto '
        '(pode ficar minimizado). Dica: coloque o app para abrir junto com o '
        'computador.';
  }
}
