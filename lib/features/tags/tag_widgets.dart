import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/tag_repository.dart';
import '../../ui/widgets.dart';
import 'tag_scope.dart';
import 'tags_page.dart';

/// Etiqueta pequena e colorida com o nome da tag.
class TagPill extends StatelessWidget {
  const TagPill({super.key, required this.tag});

  final Tag tag;

  @override
  Widget build(BuildContext context) {
    final color = Color(tag.color);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.20 : 0.16),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        tag.name,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          // Cor da tag clareada, para ler bem no fundo escuro (nunca
          // letra escura).
          color: Color.lerp(color, Colors.white, 0.45),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Tags de um item (só leitura), para listas. Não ocupa espaço se não
/// houver tags.
class TagPills extends StatefulWidget {
  const TagPills({
    super.key,
    required this.target,
    required this.itemId,
    this.padding = const EdgeInsets.only(top: 4),
  });

  final TagTarget target;
  final int itemId;
  final EdgeInsets padding;

  @override
  State<TagPills> createState() => _TagPillsState();
}

class _TagPillsState extends State<TagPills> {
  Stream<List<Tag>>? _stream;
  TagRepository? _repo;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resubscribe();
  }

  @override
  void didUpdateWidget(TagPills old) {
    super.didUpdateWidget(old);
    if (old.itemId != widget.itemId || old.target != widget.target) {
      _repo = null;
      _resubscribe();
    }
  }

  void _resubscribe() {
    final repo = TagScope.maybeOf(context);
    if (repo == _repo && _stream != null) return;
    _repo = repo;
    _stream = repo?.watchTagsOf(widget.target, widget.itemId);
  }

  @override
  Widget build(BuildContext context) {
    final stream = _stream;
    if (stream == null) return const SizedBox.shrink();
    return StreamBuilder<List<Tag>>(
      stream: stream,
      builder: (context, snap) {
        final tags = snap.data ?? const [];
        if (tags.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: widget.padding,
          child: Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [for (final t in tags) TagPill(tag: t)],
          ),
        );
      },
    );
  }
}

/// Campo de tags para editores: mostra as escolhidas e um botão para
/// escolher/criar. Não aparece se o app não tiver [TagScope].
class TagSelector extends StatelessWidget {
  const TagSelector({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  /// Ids das tags escolhidas.
  final Set<int> selected;
  final ValueChanged<Set<int>> onChanged;

  @override
  Widget build(BuildContext context) {
    final repo = TagScope.maybeOf(context);
    if (repo == null) return const SizedBox.shrink();
    return StreamBuilder<List<Tag>>(
      stream: repo.watchAll(),
      builder: (context, snap) {
        final all = snap.data ?? const <Tag>[];
        final chosen = [
          for (final t in all)
            if (selected.contains(t.id)) t,
        ];
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final t in chosen)
              InputChip(
                avatar: CircleAvatar(backgroundColor: Color(t.color)),
                label: Text(t.name),
                onDeleted: () => onChanged({...selected}..remove(t.id)),
              ),
            ActionChip(
              avatar: const Icon(Icons.sell_outlined),
              label: Text(chosen.isEmpty ? 'Tags' : 'Mudar tags'),
              onPressed: () async {
                final result = await showTagPicker(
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

/// Folha para marcar/desmarcar tags e criar uma nova pelo nome.
/// Devolve as escolhidas (ou nulo se fechou sem confirmar).
Future<Set<int>?> showTagPicker(
  BuildContext context,
  TagRepository repo, {
  required Set<int> selected,
}) {
  return showModalBottomSheet<Set<int>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _TagPickerSheet(repo: repo, initial: selected),
  );
}

class _TagPickerSheet extends StatefulWidget {
  const _TagPickerSheet({required this.repo, required this.initial});

  final TagRepository repo;
  final Set<int> initial;

  @override
  State<_TagPickerSheet> createState() => _TagPickerSheetState();
}

class _TagPickerSheetState extends State<_TagPickerSheet> {
  late final Set<int> _selected = {...widget.initial};
  late final Stream<List<Tag>> _stream = widget.repo.watchAll();
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    int id;
    try {
      id = await widget.repo.create(name);
    } on DuplicateTagException catch (e) {
      // Já existe: só marca a que existe.
      id = e.existing.id;
    }
    _name.clear();
    setState(() => _selected.add(id));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + sheetBottomInset(context)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Tags', style: theme.textTheme.titleLarge)),
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => TagsPage(repo: widget.repo),
                  ),
                ),
                child: const Text('Gerenciar'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Flexible(
            child: StreamBuilder<List<Tag>>(
              stream: _stream,
              builder: (context, snap) {
                final tags = snap.data ?? const <Tag>[];
                if (tags.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Nenhuma tag ainda. Crie a primeira abaixo.',
                      style: TextStyle(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  );
                }
                return SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final t in tags)
                        FilterChip(
                          avatar: _selected.contains(t.id)
                              ? null
                              : CircleAvatar(backgroundColor: Color(t.color)),
                          label: Text(t.name),
                          selected: _selected.contains(t.id),
                          onSelected: (on) => setState(
                            () => on
                                ? _selected.add(t.id)
                                : _selected.remove(t.id),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _name,
                  maxLength: TagRepository.maxNameLength,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    hintText: 'Nova tag…',
                    prefixIcon: Icon(Icons.add),
                    border: OutlineInputBorder(),
                    isDense: true,
                    counterText: '',
                  ),
                  onSubmitted: (_) => _create(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => Navigator.pop(context, _selected),
                child: const Text('Pronto'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Diálogo de criar/editar tag: nome e cor. Devolve `true` se salvou.
Future<bool?> showTagDialog(
  BuildContext context,
  TagRepository repo, {
  Tag? tag,
}) {
  return showDialog<bool>(
    context: context,
    builder: (_) => _TagDialog(repo: repo, tag: tag),
  );
}

class _TagDialog extends StatefulWidget {
  const _TagDialog({required this.repo, this.tag});

  final TagRepository repo;
  final Tag? tag;

  @override
  State<_TagDialog> createState() => _TagDialogState();
}

class _TagDialogState extends State<_TagDialog> {
  late final _name = TextEditingController(text: widget.tag?.name ?? '');
  int? _color;
  String? _error;

  @override
  void initState() {
    super.initState();
    _color = widget.tag?.color;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Digite um nome.');
      return;
    }
    try {
      final tag = widget.tag;
      if (tag == null) {
        await widget.repo.create(name, color: _color);
      } else {
        await widget.repo.update(tag.id, name: name, color: _color);
      }
      if (mounted) Navigator.pop(context, true);
    } on DuplicateTagException catch (e) {
      setState(() => _error = 'Já existe a tag "${e.existing.name}".');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.tag == null ? 'Nova tag' : 'Editar tag'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            maxLength: TagRepository.maxNameLength,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: 'Nome',
              border: const OutlineInputBorder(),
              errorText: _error,
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 8),
          Text('Cor', style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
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
                            color: Theme.of(context).colorScheme.onPrimary,
                          )
                        : null,
                  ),
                ),
            ],
          ),
        ],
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

/// Para editores (task, evento, diário): carrega as tags do item e salva
/// depois. Use [tagIds] no [TagSelector] e chame [saveTags] ao salvar.
mixin ItemTagsMixin<T extends StatefulWidget> on State<T> {
  TagRepository? tagRepo;
  Set<int> tagIds = {};
  bool _tagsReady = false;
  bool _tagsTouched = false;

  TagTarget get tagTarget;

  /// Id do item que já existe (nulo = item novo).
  int? get tagItemId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_tagsReady) return;
    _tagsReady = true;
    final repo = tagRepo = TagScope.maybeOf(context);
    final id = tagItemId;
    if (repo == null || id == null) return;
    repo.tagsOf(tagTarget, id).then((tags) {
      if (!mounted || _tagsTouched) return;
      setState(() => tagIds = {for (final t in tags) t.id});
    });
  }

  void setTagIds(Set<int> ids) {
    _tagsTouched = true;
    setState(() => tagIds = ids);
  }

  Future<void> saveTags(int itemId) async =>
      tagRepo?.setTags(tagTarget, itemId, tagIds);
}
