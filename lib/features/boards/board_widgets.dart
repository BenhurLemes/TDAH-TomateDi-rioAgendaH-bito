import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/attachment_store.dart';
import '../../data/board_repository.dart';
import '../../data/database.dart';
import '../../ui/app_theme.dart';

/// Cor de uma etiqueta clareada, para ler bem sobre o fundo escuro.
Color labelTextColor(Color c) => Color.lerp(c, Colors.white, 0.55)!;

/// Etiqueta de um cartão: faixa colorida (com o nome, se tiver).
class LabelChip extends StatelessWidget {
  const LabelChip({super.key, required this.label, this.large = false});

  final BoardLabel label;

  /// Maior, para a tela do cartão.
  final bool large;

  @override
  Widget build(BuildContext context) {
    final color = Color(label.color);
    final theme = Theme.of(context);
    final empty = label.name.isEmpty;
    return Container(
      constraints: BoxConstraints(
        minWidth: large ? 48 : 36,
        minHeight: large ? 28 : (empty ? 8 : 18),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: empty ? 0 : (large ? Space.md : 6),
        vertical: large ? Space.xs : 1,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(large ? Radii.sm : 4),
      ),
      child: empty
          ? null
          : Text(
              label.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style:
                  (large
                          ? theme.textTheme.labelLarge
                          : theme.textTheme.labelSmall)
                      ?.copyWith(
                        color: theme.colorScheme.surface,
                        fontWeight: FontWeight.w700,
                      ),
            ),
    );
  }
}

/// Situação da entrega: feita, atrasada, perto (menos de 24 h) ou no prazo.
enum DueState { done, overdue, soon, later }

DueState dueState(BoardCard card, {required bool done, DateTime? now}) {
  if (done) return DueState.done;
  final d = card.dueAt!;
  final moment = card.dueHasTime ? d : DateTime(d.year, d.month, d.day + 1);
  final n = now ?? DateTime.now();
  if (moment.isBefore(n)) return DueState.overdue;
  if (moment.difference(n) < const Duration(hours: 24)) return DueState.soon;
  return DueState.later;
}

/// Data de entrega curta: `5 dez`, `5 dez 14:30`.
String shortDue(DateTime d, {required bool hasTime}) {
  const months = [
    'jan',
    'fev',
    'mar',
    'abr',
    'mai',
    'jun',
    'jul',
    'ago',
    'set',
    'out',
    'nov',
    'dez',
  ];
  final now = DateTime.now();
  final year = d.year == now.year ? '' : ' ${d.year}';
  final day = '${d.day} ${months[d.month - 1]}$year';
  if (!hasTime) return day;
  String two(int n) => n.toString().padLeft(2, '0');
  return '$day ${two(d.hour)}:${two(d.minute)}';
}

/// Selo da data de entrega, colorido pela situação.
class DueBadge extends StatelessWidget {
  const DueBadge({
    super.key,
    required this.card,
    required this.done,
    this.large = false,
  });

  final BoardCard card;
  final bool done;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = dueState(card, done: done);
    final (Color bg, Color fg, String? tag) = switch (state) {
      DueState.done => (
        scheme.success.withValues(alpha: 0.22),
        scheme.success,
        'feita',
      ),
      DueState.overdue => (
        scheme.errorContainer,
        scheme.onErrorContainer,
        'atrasada',
      ),
      DueState.soon => (
        scheme.warning.withValues(alpha: 0.2),
        scheme.warning,
        null,
      ),
      DueState.later => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
        null,
      ),
    };
    final text = shortDue(card.dueAt!, hasTime: card.dueHasTime);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: large ? Space.md : 6,
        vertical: large ? 6 : 2,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(large ? Radii.sm : 6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            done ? Icons.check_circle : Icons.schedule,
            size: large ? 18 : 14,
            color: fg,
          ),
          const SizedBox(width: Space.xs),
          Text(
            large && tag != null ? '$text · $tag' : text,
            style:
                (large
                        ? theme.textTheme.labelLarge
                        : theme.textTheme.labelSmall)
                    ?.copyWith(color: fg, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

/// Fileira de bolinhas de cor para escolher (quadros, etiquetas, capa).
class ColorChoices extends StatelessWidget {
  const ColorChoices({
    super.key,
    required this.selected,
    required this.onSelected,
    this.colors = boardColors,
  });

  final int? selected;
  final ValueChanged<int> onSelected;
  final List<int> colors;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: Space.sm,
      runSpacing: Space.sm,
      children: [
        for (final c in colors)
          Semantics(
            button: true,
            selected: c == selected,
            label: 'Cor',
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => onSelected(c),
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Color(c),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: c == selected
                        ? scheme.onSurface
                        : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: c == selected
                    ? Icon(Icons.check, size: 18, color: scheme.surface)
                    : null,
              ),
            ),
          ),
      ],
    );
  }
}

/// Pede um nome (quadro, lista, checklist…). Devolve nulo se cancelar.
Future<String?> askName(
  BuildContext context, {
  required String title,
  String initial = '',
  String hint = 'Nome',
  String confirm = 'Salvar',
  int maxLength = 100,
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) {
      void submit() {
        final v = controller.text.trim();
        if (v.isNotEmpty) Navigator.pop(context, v);
      }

      return AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: maxLength,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(hintText: hint, counterText: ''),
          onSubmitted: (_) => submit(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(onPressed: submit, child: Text(confirm)),
        ],
      );
    },
  );
}

/// Confirmação antes de apagar algo que não dá para desfazer.
Future<bool> confirmDelete(
  BuildContext context, {
  required String title,
  required String message,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Apagar'),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Imagem de um anexo (capa ou miniatura). Se o arquivo ainda não chegou
/// pela sincronização, mostra um ícone no lugar.
class AttachmentImage extends StatelessWidget {
  const AttachmentImage({
    super.key,
    required this.repo,
    required this.attachment,
    this.fit = BoxFit.cover,
  });

  final BoardRepository repo;
  final CardAttachment attachment;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(
        child: Icon(Icons.image_outlined, color: scheme.onSurfaceVariant),
      ),
    );
    return FutureBuilder<File?>(
      future: repo
          .fileOf(attachment)
          .then((f) async => await f.exists() ? f : null),
      builder: (context, snap) {
        final f = snap.data;
        if (f == null) return placeholder;
        return Image.file(
          f,
          fit: fit,
          cacheWidth: 800,
          errorBuilder: (_, _, _) => placeholder,
        );
      },
    );
  }
}

/// Ícone de um anexo pelo tipo do arquivo.
IconData attachmentIcon(String name) {
  final ext = AttachmentStore.extensionOf(name);
  if (AttachmentStore.isImage(name)) return Icons.image_outlined;
  return switch (ext) {
    '.pdf' => Icons.picture_as_pdf_outlined,
    '.doc' ||
    '.docx' ||
    '.odt' ||
    '.txt' ||
    '.md' => Icons.description_outlined,
    '.xls' || '.xlsx' || '.ods' || '.csv' => Icons.table_chart_outlined,
    '.zip' || '.rar' || '.7z' => Icons.folder_zip_outlined,
    '.mp3' || '.wav' || '.ogg' || '.m4a' => Icons.audiotrack_outlined,
    '.mp4' || '.mkv' || '.mov' || '.webm' => Icons.movie_outlined,
    _ => Icons.insert_drive_file_outlined,
  };
}

const _filesChannel = MethodChannel('tdah/atualizacao');

/// Abre o arquivo com o programa padrão do sistema.
Future<void> openExternally(File file, String name) async {
  if (Platform.isAndroid) {
    await _filesChannel.invokeMethod<void>('abrirArquivo', {
      'caminho': file.path,
      'tipo': AttachmentStore.mimeOf(name),
    });
  } else if (Platform.isWindows) {
    await Process.start('explorer.exe', [file.path]);
  } else if (Platform.isMacOS) {
    await Process.start('open', [file.path]);
  } else {
    await Process.start('xdg-open', [file.path]);
  }
}
