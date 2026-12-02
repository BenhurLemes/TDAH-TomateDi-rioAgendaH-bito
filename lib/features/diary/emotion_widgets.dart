import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/emotion_repository.dart';
import '../../data/tag_repository.dart' show tagColors;
import '../../ui/app_theme.dart';
import '../../ui/widgets.dart';

/// Emojis para escolher numa emoção (dá para digitar outro também).
const emotionEmojis = <String>[
  '😊', '😄', '🥰', '🙏', '😌', '🤩', '💪', '😎', '🌱', '✨', //
  '😴', '🥱', '😰', '😟', '😢', '😭', '😨', '🥺', '😤', '😠', //
  '😕', '😐', '🤯', '😶', '🤒', '💔', '❤️', '🔥', '☁️', '🌧️', //
];

/// Cor de leitura de uma emoção no fundo do tema (clareada no escuro).
Color _ink(BuildContext context, Color color) =>
    Theme.of(context).brightness == Brightness.dark
    ? Color.lerp(color, Colors.white, 0.45)!
    : Color.lerp(color, Colors.black, 0.35)!;

/// Emoji da emoção ou uma bolinha da cor dela.
class EmotionMark extends StatelessWidget {
  const EmotionMark({super.key, required this.emotion, this.size = 14});

  final Emotion emotion;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (emotion.emoji.isNotEmpty) {
      return Text(emotion.emoji, style: TextStyle(fontSize: size, height: 1));
    }
    return Container(
      width: size * 0.7,
      height: size * 0.7,
      decoration: BoxDecoration(
        color: Color(emotion.color),
        shape: BoxShape.circle,
      ),
    );
  }
}

/// Etiqueta pequena com emoji e nome da emoção, na cor dela.
class EmotionPill extends StatelessWidget {
  const EmotionPill({super.key, required this.emotion});

  final Emotion emotion;

  @override
  Widget build(BuildContext context) {
    final color = Color(emotion.color);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 2, 8, 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.20 : 0.16),
        borderRadius: BorderRadius.circular(Radii.xl),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          EmotionMark(emotion: emotion, size: 12),
          const SizedBox(width: Space.xs),
          Text(
            emotion.name,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: _ink(context, color),
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Emoções de uma página (só leitura), para a lista. Não ocupa espaço se a
/// página não tiver emoções.
class EmotionPills extends StatefulWidget {
  const EmotionPills({
    super.key,
    required this.repo,
    required this.entryId,
    this.padding = const EdgeInsets.only(top: 6),
  });

  final EmotionRepository repo;
  final int entryId;
  final EdgeInsets padding;

  @override
  State<EmotionPills> createState() => _EmotionPillsState();
}

class _EmotionPillsState extends State<EmotionPills> {
  late Stream<List<Emotion>> _stream = widget.repo.watchOf(widget.entryId);

  @override
  void didUpdateWidget(EmotionPills old) {
    super.didUpdateWidget(old);
    if (old.entryId != widget.entryId || old.repo != widget.repo) {
      _stream = widget.repo.watchOf(widget.entryId);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Emotion>>(
      stream: _stream,
      builder: (context, snap) {
        final list = snap.data ?? const [];
        if (list.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: widget.padding,
          child: Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [for (final e in list) EmotionPill(emotion: e)],
          ),
        );
      },
    );
  }
}

/// Campo do editor: as emoções escolhidas e o botão "Como você estava?".
class EmotionSelector extends StatelessWidget {
  const EmotionSelector({
    super.key,
    required this.repo,
    required this.selected,
    required this.onChanged,
  });

  final EmotionRepository repo;
  final Set<int> selected;
  final ValueChanged<Set<int>> onChanged;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Emotion>>(
      stream: repo.watchAll(),
      builder: (context, snap) {
        final chosen = [
          for (final e in snap.data ?? const <Emotion>[])
            if (selected.contains(e.id)) e,
        ];
        return Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final e in chosen)
              InputChip(
                avatar: EmotionMark(emotion: e, size: 16),
                label: Text(e.name),
                deleteButtonTooltipMessage: 'Tirar',
                onDeleted: () => onChanged({...selected}..remove(e.id)),
              ),
            ActionChip(
              avatar: const Icon(Icons.mood_outlined),
              label: Text(chosen.isEmpty ? 'Como você estava?' : 'Mudar'),
              onPressed: () async {
                final result = await showEmotionPicker(
                  context,
                  repo,
                  selected: selected,
                );
                if (result != null) onChanged(result);
              },
            ),
          ],
        );
      },
    );
  }
}

/// Folha para marcar emoções (várias). Devolve as escolhidas, ou nulo se
/// fechou sem confirmar. Com [filter], é o filtro da lista (tem "Limpar").
Future<Set<int>?> showEmotionPicker(
  BuildContext context,
  EmotionRepository repo, {
  required Set<int> selected,
  bool filter = false,
}) {
  return showModalBottomSheet<Set<int>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) =>
        _EmotionPickerSheet(repo: repo, initial: selected, filter: filter),
  );
}

class _EmotionPickerSheet extends StatefulWidget {
  const _EmotionPickerSheet({
    required this.repo,
    required this.initial,
    required this.filter,
  });

  final EmotionRepository repo;
  final Set<int> initial;
  final bool filter;

  @override
  State<_EmotionPickerSheet> createState() => _EmotionPickerSheetState();
}

class _EmotionPickerSheetState extends State<_EmotionPickerSheet> {
  late final Set<int> _selected = {...widget.initial};
  late final Stream<List<Emotion>> _stream = widget.repo.watchAll();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        Space.lg,
        0,
        Space.lg,
        Space.lg + sheetBottomInset(context),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.filter ? 'Filtrar por emoção' : 'Como você estava?',
                  style: theme.textTheme.titleLarge,
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => EmotionsPage(repo: widget.repo),
                  ),
                ),
                child: const Text('Editar emoções'),
              ),
            ],
          ),
          Text(
            widget.filter
                ? 'Mostra as páginas com pelo menos uma das marcadas.'
                : 'Marque quantas quiser.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: Space.md),
          Flexible(
            child: StreamBuilder<List<Emotion>>(
              stream: _stream,
              builder: (context, snap) {
                final list = snap.data ?? const <Emotion>[];
                if (snap.hasData && list.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: Space.md),
                    child: Text(
                      'Nenhuma emoção. Crie em "Editar emoções".',
                      style: TextStyle(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  );
                }
                return SingleChildScrollView(
                  child: Wrap(
                    spacing: Space.sm,
                    runSpacing: Space.sm,
                    children: [
                      for (final e in list)
                        FilterChip(
                          avatar: EmotionMark(emotion: e, size: 16),
                          showCheckmark: false,
                          label: Text(e.name),
                          selected: _selected.contains(e.id),
                          selectedColor: Color(e.color).withValues(alpha: 0.30),
                          side: _selected.contains(e.id)
                              ? BorderSide(color: Color(e.color))
                              : null,
                          onSelected: (on) => setState(
                            () => on
                                ? _selected.add(e.id)
                                : _selected.remove(e.id),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: Space.lg),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (_selected.isNotEmpty)
                TextButton(
                  onPressed: () => setState(_selected.clear),
                  child: const Text('Limpar'),
                ),
              const SizedBox(width: Space.sm),
              FilledButton(
                onPressed: () => Navigator.pop(context, _selected),
                child: Text(widget.filter ? 'Filtrar' : 'Pronto'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Lista das emoções do diário: cria, muda nome/emoji/cor e apaga.
class EmotionsPage extends StatelessWidget {
  const EmotionsPage({super.key, required this.repo});

  final EmotionRepository repo;

  Future<void> _delete(BuildContext context, EmotionUsage usage) async {
    final messenger = ScaffoldMessenger.of(context);
    final emotion = usage.emotion;
    final entries = await repo.delete(emotion.id);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      timedSnackBar(
        content: Text('"${emotion.name}" apagada'),
        action: SnackBarAction(
          label: 'Desfazer',
          onPressed: () => repo.restore(emotion, entryIds: entries),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Emoções do diário')),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null,
        onPressed: () => showEmotionDialog(context, repo),
        icon: const Icon(Icons.add),
        label: const Text('Nova emoção'),
      ),
      body: StreamBuilder<List<EmotionUsage>>(
        stream: repo.watchUsage(),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final items = snap.data!;
          if (items.isEmpty) {
            return const EmptyState(
              icon: Icons.mood_outlined,
              title: 'Nenhuma emoção.',
              message:
                  'Crie as emoções que quer marcar nas páginas do diário. '
                  'Elas são só do diário: as tags ficam para tasks e eventos.',
            );
          }
          return ListView(
            padding: withSystemBottom(
              context,
              const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, 96),
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.xs,
                  Space.sm,
                  Space.xs,
                  Space.md,
                ),
                child: Text(
                  'Marque nas páginas como você estava ao escrever. '
                  'São só do diário: as tags ficam para tasks e eventos.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final (i, u) in items.indexed) ...[
                      if (i > 0) const Divider(height: 1),
                      Dismissible(
                        key: ValueKey(u.emotion.id),
                        direction: DismissDirection.endToStart,
                        background: const DeleteSwipeBackground(),
                        onDismissed: (_) => _delete(context, u),
                        child: ListTile(
                          leading: _EmotionAvatar(emotion: u.emotion),
                          title: Text(u.emotion.name),
                          subtitle: Text(_usageText(u.count)),
                          onTap: () => showEmotionDialog(
                            context,
                            repo,
                            emotion: u.emotion,
                          ),
                          trailing: IconButton(
                            tooltip: 'Apagar emoção',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _delete(context, u),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  static String _usageText(int n) => switch (n) {
    0 => 'Em nenhuma página',
    1 => 'Em 1 página',
    _ => 'Em $n páginas',
  };
}

class _EmotionAvatar extends StatelessWidget {
  const _EmotionAvatar({required this.emotion});

  final Emotion emotion;

  @override
  Widget build(BuildContext context) {
    final color = Color(emotion.color);
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      child: EmotionMark(emotion: emotion, size: 20),
    );
  }
}

/// Diálogo de criar/editar emoção: nome, emoji e cor. Devolve `true` se
/// salvou.
Future<bool?> showEmotionDialog(
  BuildContext context,
  EmotionRepository repo, {
  Emotion? emotion,
}) {
  return showDialog<bool>(
    context: context,
    builder: (_) => _EmotionDialog(repo: repo, emotion: emotion),
  );
}

class _EmotionDialog extends StatefulWidget {
  const _EmotionDialog({required this.repo, this.emotion});

  final EmotionRepository repo;
  final Emotion? emotion;

  @override
  State<_EmotionDialog> createState() => _EmotionDialogState();
}

class _EmotionDialogState extends State<_EmotionDialog> {
  late final _name = TextEditingController(text: widget.emotion?.name ?? '');
  late final _emoji = TextEditingController(text: widget.emotion?.emoji ?? '');
  late int _color = widget.emotion?.color ?? tagColors.first;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _emoji.dispose();
    super.dispose();
  }

  /// Só o primeiro símbolo digitado (um emoji pode ter vários códigos).
  String get _emojiValue => _emoji.text.trim().characters.take(1).toString();

  void _pickEmoji(String e) => setState(() => _emoji.text = e);

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Digite um nome.');
      return;
    }
    try {
      final emotion = widget.emotion;
      if (emotion == null) {
        await widget.repo.create(name, emoji: _emojiValue, color: _color);
      } else {
        await widget.repo.update(
          emotion.id,
          name: name,
          emoji: _emojiValue,
          color: _color,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } on DuplicateEmotionException catch (e) {
      setState(() => _error = 'Já existe "${e.existing.name}".');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final current = _emojiValue;
    return AlertDialog(
      title: Text(widget.emotion == null ? 'Nova emoção' : 'Editar emoção'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _name,
                autofocus: widget.emotion == null,
                maxLength: EmotionRepository.maxNameLength,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'Nome',
                  hintText: 'Ex.: Saudade',
                  border: const OutlineInputBorder(),
                  errorText: _error,
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                onSubmitted: (_) => _save(),
              ),
              const SizedBox(height: Space.sm),
              Row(
                children: [
                  Text('Emoji', style: theme.textTheme.labelLarge),
                  const Spacer(),
                  SizedBox(
                    width: 96,
                    child: TextField(
                      controller: _emoji,
                      textAlign: TextAlign.center,
                      decoration: const InputDecoration(
                        hintText: 'outro',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Space.sm),
              Wrap(
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [
                  _EmojiChoice(
                    selected: current.isEmpty,
                    tooltip: 'Sem emoji',
                    onTap: () => _pickEmoji(''),
                    child: Icon(
                      Icons.block,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  for (final e in emotionEmojis)
                    _EmojiChoice(
                      selected: current == e,
                      onTap: () => _pickEmoji(e),
                      child: Text(e, style: const TextStyle(fontSize: 20)),
                    ),
                ],
              ),
              const SizedBox(height: Space.lg),
              Text('Cor', style: theme.textTheme.labelLarge),
              const SizedBox(height: Space.sm),
              Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                children: [
                  for (final c in tagColors)
                    InkResponse(
                      onTap: () => setState(() => _color = c),
                      radius: 20,
                      child: CircleAvatar(
                        radius: 16,
                        backgroundColor: Color(c),
                        child: _color == c
                            ? Icon(
                                Icons.check,
                                size: 18,
                                color: scheme.onSurface,
                              )
                            : null,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(onPressed: _save, child: const Text('Salvar')),
      ],
    );
  }
}

class _EmojiChoice extends StatelessWidget {
  const _EmojiChoice({
    required this.selected,
    required this.onTap,
    required this.child,
    this.tooltip,
  });

  final bool selected;
  final VoidCallback onTap;
  final Widget child;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final box = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Radii.sm),
      child: Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? scheme.primaryContainer : null,
          borderRadius: BorderRadius.circular(Radii.sm),
          border: selected ? Border.all(color: scheme.primary) : null,
        ),
        child: child,
      ),
    );
    return tooltip == null ? box : Tooltip(message: tooltip, child: box);
  }
}
