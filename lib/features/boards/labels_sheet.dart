import 'package:material_ui/material_ui.dart';

import '../../data/board_repository.dart';
import '../../data/database.dart';
import '../../ui/app_theme.dart';
import '../../ui/widgets.dart';
import 'board_widgets.dart';

/// Etiquetas do quadro: criar, renomear, mudar a cor e apagar.
Future<void> showLabelsManager(
  BuildContext context,
  BoardRepository repo,
  int boardId,
) => _show(context, repo, boardId: boardId);

/// Escolher as etiquetas de um cartão (e editar as do quadro).
Future<void> showCardLabels(
  BuildContext context,
  BoardRepository repo,
  int cardId,
) => _show(context, repo, cardId: cardId);

Future<void> _show(
  BuildContext context,
  BoardRepository repo, {
  int? boardId,
  int? cardId,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _LabelsSheet(repo: repo, boardId: boardId, cardId: cardId),
);

class _LabelsSheet extends StatelessWidget {
  const _LabelsSheet({required this.repo, this.boardId, this.cardId});

  final BoardRepository repo;
  final int? boardId;
  final int? cardId;

  Stream<(int, List<BoardLabel>, Set<int>)?> _stream() {
    final card = cardId;
    if (card != null) {
      return repo
          .watchCard(card)
          .map(
            (d) => d == null ? null : (d.board.id, d.boardLabels, d.labelIds),
          );
    }
    return repo
        .watchBoard(boardId!)
        .map((v) => v == null ? null : (v.board.id, v.labels, <int>{}));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return StreamBuilder(
      stream: _stream(),
      builder: (context, snap) {
        final data = snap.data;
        if (data == null) return const SizedBox(height: 160);
        final (board, labels, selected) = data;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.8,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: EdgeInsets.fromLTRB(
              Space.lg,
              0,
              Space.lg,
              Space.lg + sheetBottomInset(context),
            ),
            children: [
              Text('Etiquetas', style: theme.textTheme.titleLarge),
              const SizedBox(height: Space.xs),
              Text(
                cardId == null
                    ? 'Cada quadro tem as suas. Toque para editar.'
                    : 'Toque para pôr ou tirar do cartão.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: Space.md),
              for (final l in labels)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.sm),
                  child: Row(
                    children: [
                      if (cardId != null)
                        Checkbox(
                          value: selected.contains(l.id),
                          onChanged: (_) => repo.toggleCardLabel(cardId!, l.id),
                        ),
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(Radii.sm),
                          onTap: cardId != null
                              ? () => repo.toggleCardLabel(cardId!, l.id)
                              : () => _edit(context, board, l),
                          child: SizedBox(
                            height: 36,
                            child: Container(
                              alignment: Alignment.centerLeft,
                              padding: const EdgeInsets.symmetric(
                                horizontal: Space.md,
                              ),
                              decoration: BoxDecoration(
                                color: Color(l.color).withValues(alpha: 0.85),
                                borderRadius: BorderRadius.circular(Radii.sm),
                              ),
                              child: Text(
                                l.name,
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: theme.colorScheme.surface,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Editar etiqueta',
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () => _edit(context, board, l),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: Space.sm),
              OutlinedButton.icon(
                onPressed: () => _edit(context, board, null),
                icon: const Icon(Icons.add),
                label: const Text('Nova etiqueta'),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _edit(BuildContext context, int board, BoardLabel? label) async {
    final name = TextEditingController(text: label?.name ?? '');
    var color = label?.color ?? boardColors[6];
    final result = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(label == null ? 'Nova etiqueta' : 'Editar etiqueta'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: name,
                  autofocus: true,
                  maxLength: 40,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Nome (opcional)',
                    hintText: 'Ex.: Urgente, Cliente, Ideia',
                    counterText: '',
                  ),
                ),
                const SectionLabel('Cor'),
                ColorChoices(
                  selected: color,
                  onSelected: (c) => setState(() => color = c),
                ),
              ],
            ),
          ),
          actions: [
            if (label != null)
              TextButton(
                onPressed: () => Navigator.pop(context, 'apagar'),
                child: Text(
                  'Apagar',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, 'salvar'),
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    switch (result) {
      case 'salvar':
        if (label == null) {
          await repo.addLabel(board, name: name.text, color: color);
        } else {
          await repo.updateLabel(label.id, name: name.text, color: color);
        }
      case 'apagar':
        await repo.deleteLabel(label!.id);
    }
  }
}
