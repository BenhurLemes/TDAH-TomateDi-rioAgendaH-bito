import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../appearance/appearance_controller.dart';
import '../appearance/color_page.dart';
import '../notifications/notification_controller.dart';
import '../notifications/notifications_page.dart';
import '../tags/tag_scope.dart';
import '../tags/tags_page.dart';
import '../update/update_card.dart';
import '../update/update_controller.dart';
import '../../ui/app_theme.dart';
import '../../ui/widgets.dart';
import 'cloud_widgets.dart';
import 'sync_controller.dart';

/// Ajustes: cor do app, tags, avisos, atualização e sincronização (nuvem ou pasta).
class SyncPage extends StatelessWidget {
  const SyncPage({
    super.key,
    required this.controller,
    this.notifications,
    this.updates,
  });

  final SyncController controller;

  /// Avisos do sistema (fica de fora nos testes).
  final NotificationController? notifications;

  /// Atualização pelo GitHub (fica de fora nos testes).
  final UpdateController? updates;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ajustes')),
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => _Body(
          controller: controller,
          notifications: notifications,
          updates: updates,
        ),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.controller, this.notifications, this.updates});

  final SyncController controller;
  final NotificationController? notifications;
  final UpdateController? updates;

  static final _when = DateFormat("d 'de' MMM, HH:mm", 'pt_BR');

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final theme = Theme.of(context);
    final result = c.lastResult;

    final tags = TagScope.maybeOf(context);
    final appearance = AppearanceScope.maybeOf(context);
    return ListView(
      padding: withSystemBottom(
        context,
        const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.xl),
      ),
      children: [
        if (tags != null || notifications != null || appearance != null)
          const SectionLabel('Geral'),
        if (appearance != null) ...[
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.palette_outlined),
              title: const Text('Cor do app'),
              subtitle: const Text('Escolher a cor base da interface'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ColorPage(controller: appearance),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (tags != null) ...[
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.sell_outlined),
              title: const Text('Tags'),
              subtitle: const Text('Criar, renomear e colorir suas tags'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => TagsPage(repo: tags))),
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (notifications case final n?) ...[
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.notifications_outlined),
              title: const Text('Avisos'),
              subtitle: const Text(
                'Lembretes de tasks, compromissos e do pomodoro',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => NotificationsPage(controller: n),
                ),
              ),
            ),
          ),
        ],
        if (updates case final u?) ...[
          const SectionLabel('Atualização'),
          UpdateCard(controller: u),
        ],
        const SectionLabel('Sincronização'),
        Text(
          c.cloudAvailable
              ? 'Para ver as mesmas tasks, eventos, diário e tags no celular e '
                    'no computador, entre com a mesma conta da nuvem em cada '
                    'aparelho. Tudo continua salvo no aparelho (funciona sem '
                    'internet); a nuvem só faz a troca.'
              : 'Para ver as mesmas tasks, eventos, diário e tags no celular e '
                    'no computador, use o Syncthing para manter uma pasta '
                    'igual nos aparelhos e escolha essa pasta aqui, em cada '
                    'um deles.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: Space.md),
        if (c.cloudAvailable) ...[
          CloudCard(controller: c),
          const SizedBox(height: Space.sm),
          const CloudGuide(),
          const SectionLabel('Ou por pasta (Syncthing)'),
        ],
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(Space.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.folder_outlined),
                  title: const Text('Pasta'),
                  subtitle: Text(
                    c.folder ??
                        (c.cloudEmail != null
                            ? 'Nenhuma: usando a nuvem'
                            : 'Nenhuma: os dados ficam só neste aparelho'),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _pickFolder(context),
                      icon: const Icon(Icons.folder_open),
                      label: Text(
                        c.folder != null ? 'Trocar pasta' : 'Escolher pasta',
                      ),
                    ),
                    OutlinedButton(
                      onPressed: () => _typeFolder(context),
                      child: const Text('Digitar caminho'),
                    ),
                    if (c.folder != null)
                      TextButton(
                        onPressed: () => _stop(context),
                        child: const Text('Parar de sincronizar'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (c.enabled) ...[
          const SizedBox(height: 8),
          ListTile(
            leading: c.syncing
                ? const SizedBox.square(
                    dimension: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    c.error == null ? Icons.cloud_done_outlined : Icons.error,
                    color: c.error == null ? null : theme.colorScheme.error,
                  ),
            title: Text(
              c.syncing
                  ? 'Sincronizando…'
                  : c.error ??
                        (c.lastSyncAt == null
                            ? 'Ainda não sincronizou'
                            : 'Sincronizado em ${_when.format(c.lastSyncAt!)}'),
            ),
            subtitle: result == null || result.received == 0
                ? null
                : Text('${result.received} mudança(s) recebida(s)'),
            trailing: IconButton(
              tooltip: 'Sincronizar agora',
              onPressed: c.syncing ? null : c.sync,
              icon: const Icon(Icons.sync),
            ),
          ),
          if (result != null) ...[
            const SizedBox(height: 8),
            const SectionLabel('Outros aparelhos'),
            if (result.devices.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  c.cloudEmail != null
                      ? 'Nenhum ainda. Entre com a mesma conta no outro '
                            'aparelho.'
                      : 'Nenhum ainda. Escolha a mesma pasta no outro '
                            'aparelho e confira se o Syncthing está '
                            'compartilhando ela.',
                ),
              ),
            for (final d in result.devices)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.devices_other),
                title: Text(d.name),
                subtitle: d.writtenAt == null
                    ? null
                    : Text('Enviou em ${_when.format(d.writtenAt!)}'),
              ),
            for (final w in result.warnings)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.warning_amber),
                title: Text(w),
              ),
          ],
        ],
        const SizedBox(height: 8),
        Text(
          'Este aparelho: ${c.repo.deviceName}',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        const ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('Como configurar o Syncthing'),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '1. Instale o Syncthing em cada aparelho: no Windows, o '
              'Syncthing (ou SyncTrayzor); no CachyOS, o pacote "syncthing"; '
              'no Android, o app "Syncthing-Fork" (F-Droid ou Play Store).\n'
              '2. Em um aparelho, crie uma pasta no Syncthing (ex.: "TDAH") e '
              'compartilhe com os outros. Aceite nos outros aparelhos.\n'
              '3. Aqui no app, toque em "Escolher pasta" e escolha essa '
              'pasta. Faça o mesmo em cada aparelho.\n'
              '4. Pronto: o app grava uma subpasta "TDAH-sync" lá dentro. Os '
              'aparelhos trocam os dados quando estão ligados ao mesmo tempo.\n\n'
              'No Android, o app pede "acesso a todos os arquivos" para '
              'conseguir usar a pasta do Syncthing.',
            ),
          ],
        ),
      ],
    );
  }

  /// No Android, ler e gravar fora da pasta do app precisa de permissão.
  Future<bool> _ensurePermission(BuildContext context) async {
    if (!Platform.isAndroid) return true;
    final statuses = await [
      Permission.manageExternalStorage,
      Permission.storage,
    ].request();
    if (statuses.values.any((s) => s.isGranted)) return true;
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Sem "acesso a todos os arquivos" o app não consegue usar a '
            'pasta do Syncthing.',
          ),
        ),
      );
    }
    return false;
  }

  Future<void> _pickFolder(BuildContext context) async {
    if (!await _ensurePermission(context)) return;
    String? path;
    try {
      if (Platform.isAndroid) {
        // Com "acesso a todos os arquivos", o caminho comum funciona.
        // ignore: deprecated_member_use
        path = await FilePicker.getDirectoryPath(
          dialogTitle: 'Pasta do Syncthing',
        );
      } else {
        final uri = await FilePicker.pickDirectory(
          dialogTitle: 'Pasta do Syncthing',
          initialDirectory: controller.folder,
        );
        path = uri?.toFilePath();
      }
    } on Object {
      // Sem seletor de pastas (ex.: Linux sem zenity/kdialog): digita.
      if (context.mounted) await _typeFolder(context);
      return;
    }
    if (path != null) await controller.setFolder(path);
  }

  Future<void> _typeFolder(BuildContext context) async {
    if (!await _ensurePermission(context)) return;
    if (!context.mounted) return;
    final text = TextEditingController(text: controller.folder ?? '');
    final path = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Caminho da pasta'),
        content: TextField(
          controller: text,
          autofocus: true,
          decoration: InputDecoration(
            hintText: Platform.isAndroid
                ? '/storage/emulated/0/TDAH'
                : Platform.isWindows
                ? r'C:\Users\voce\Sync\TDAH'
                : '~/Sync/TDAH',
          ),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, text.text),
            child: const Text('Usar'),
          ),
        ],
      ),
    );
    text.dispose();
    if (path == null || path.trim().isEmpty) return;
    await controller.setFolder(_expandHome(path.trim()));
  }

  static String _expandHome(String path) {
    if (!path.startsWith('~')) return path;
    final home =
        Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    return home == null ? path : '$home${path.substring(1)}';
  }

  Future<void> _stop(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Parar de sincronizar?'),
        content: const Text(
          'Os dados continuam neste aparelho e na pasta. Só deixam de ser '
          'trocados com os outros aparelhos.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Parar'),
          ),
        ],
      ),
    );
    if (ok == true) await controller.setFolder(null);
  }
}
