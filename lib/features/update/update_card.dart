import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../ui/app_theme.dart';
import 'app_version.dart';
import 'update_controller.dart';
import 'update_installer.dart';

/// Cartão "Atualização" dos Ajustes: versão atual, procurar e instalar.
class UpdateCard extends StatelessWidget {
  const UpdateCard({super.key, required this.controller});

  final UpdateController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _content(context),
    );
  }

  Widget _content(BuildContext context) {
    final c = controller;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final release = c.release;
    final current = controller.currentBuild == 0
        ? 'Versão de desenvolvimento'
        : 'Versão $appVersion';

    final (IconData icon, String text) = switch (c.status) {
      UpdateStatus.idle => (Icons.system_update_outlined, current),
      UpdateStatus.checking => (Icons.system_update_outlined, 'Procurando…'),
      UpdateStatus.upToDate => (
        Icons.verified_outlined,
        '$current: é a mais nova',
      ),
      UpdateStatus.available => (
        Icons.new_releases_outlined,
        'Versão ${release?.version} disponível',
      ),
      UpdateStatus.downloading => (
        Icons.downloading,
        (c.progress ?? 0) >= 1 ? 'Instalando…' : 'Baixando…',
      ),
      UpdateStatus.error => (Icons.error_outline, c.error ?? 'Erro'),
    };

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(Space.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                icon,
                color: c.status == UpdateStatus.error
                    ? theme.colorScheme.error
                    : c.status == UpdateStatus.available
                    ? theme.colorScheme.primary
                    : null,
              ),
              title: Text(text),
              subtitle:
                  c.status == UpdateStatus.idle ||
                      c.status == UpdateStatus.upToDate
                  ? null
                  : Text(current),
            ),
            if (c.status == UpdateStatus.downloading) ...[
              LinearProgressIndicator(value: c.progress),
              const SizedBox(height: Space.md),
            ],
            if (c.status == UpdateStatus.available &&
                release != null &&
                release.notes.isNotEmpty) ...[
              Text(release.notes, style: muted),
              const SizedBox(height: Space.md),
            ],
            Wrap(
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                if (c.status == UpdateStatus.available)
                  FilledButton.icon(
                    onPressed: () => _install(context),
                    icon: const Icon(Icons.download),
                    label: const Text('Atualizar agora'),
                  ),
                OutlinedButton(
                  onPressed: c.busy ? null : c.check,
                  child: const Text('Procurar atualização'),
                ),
              ],
            ),
            const SizedBox(height: Space.md),
            Text(_explain(), style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }

  static String _explain() {
    if (Platform.isAndroid) {
      return 'Baixa a versão nova do GitHub e abre o instalador do Android. Na '
          'primeira vez, o Android pede para permitir que o TDAH instale apps. '
          'Seus dados continuam no aparelho.';
    }
    return 'Baixa a versão nova do GitHub e troca os arquivos nesta mesma '
        'pasta (${SystemUpdateInstaller.appDir.path}). O app fecha e abre '
        'sozinho. Seus dados ficam guardados à parte e não mudam.';
  }

  Future<void> _install(BuildContext context) async {
    if (!Platform.isAndroid) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Atualizar agora?'),
          content: const Text(
            'O app vai baixar a versão nova, fechar e abrir de novo. '
            'Um pomodoro rodando continua de onde estava.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Agora não'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Atualizar'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await controller.install();
  }
}
