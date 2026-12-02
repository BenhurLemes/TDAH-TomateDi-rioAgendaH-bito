import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/diary_repository.dart';
import '../../data/emotion_repository.dart';
import '../../ui/app_theme.dart';
import '../../ui/widgets.dart';
import 'diary_editor_page.dart';
import 'emotion_widgets.dart';

/// Lista das entradas do diário, as mais recentes primeiro.
class DiaryPage extends StatefulWidget {
  const DiaryPage({super.key, required this.repo});

  final DiaryRepository repo;

  @override
  State<DiaryPage> createState() => _DiaryPageState();
}

class _DiaryPageState extends State<DiaryPage> {
  final _searchController = TextEditingController();
  bool _searching = false;

  /// Filtro por emoção (vazio = todas as páginas).
  Set<int> _emotionFilter = {};
  late Stream<List<DiaryEntry>> _stream = widget.repo.watchAll();
  late final Stream<List<Emotion>> _emotions = widget.repo.emotions.watchAll();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _setSearch(String text) => setState(_refresh);

  void _refresh() => _stream = widget.repo.watchAll(
    search: _searchController.text,
    emotionIds: _emotionFilter,
  );

  void _setFilter(Set<int> ids) => setState(() {
    _emotionFilter = ids;
    _refresh();
  });

  Future<void> _pickFilter() async {
    final ids = await showEmotionPicker(
      context,
      widget.repo.emotions,
      selected: _emotionFilter,
      filter: true,
    );
    if (ids != null && mounted) _setFilter(ids);
  }

  void _closeSearch() {
    _searchController.clear();
    setState(() => _searching = false);
    _setSearch('');
  }

  Future<void> _open({int? id}) async {
    final entryId = id ?? await widget.repo.add();
    if (!mounted) return;
    final result = await Navigator.of(context).push<DiaryEditorResult>(
      MaterialPageRoute(
        builder: (_) => DiaryEditorPage(
          repo: widget.repo,
          entryId: entryId,
          isNew: id == null,
        ),
      ),
    );
    if (result is DiaryEntryDeleted && mounted) {
      _showUndo(result.entry, result.emotionIds);
    }
  }

  Future<void> _delete(DiaryEntry entry) async {
    final emotions = await widget.repo.emotions.of(entry.id);
    await widget.repo.delete(entry.id);
    if (mounted) _showUndo(entry, [for (final e in emotions) e.id]);
  }

  void _showUndo(DiaryEntry entry, List<int> emotionIds) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      timedSnackBar(
        content: const Text('Entrada apagada'),
        action: SnackBarAction(
          label: 'Desfazer',
          onPressed: () => widget.repo.restore(entry, emotionIds: emotionIds),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                controller: _searchController,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Buscar no diário…',
                  border: InputBorder.none,
                ),
                onChanged: _setSearch,
              )
            : const Text('Diário'),
        actions: [
          IconButton(
            tooltip: 'Filtrar por emoção',
            onPressed: _pickFilter,
            isSelected: _emotionFilter.isNotEmpty,
            icon: const Icon(Icons.mood_outlined),
            selectedIcon: const Icon(Icons.mood),
          ),
          _searching
              ? IconButton(
                  tooltip: 'Fechar busca',
                  onPressed: _closeSearch,
                  icon: const Icon(Icons.close),
                )
              : IconButton(
                  tooltip: 'Buscar',
                  onPressed: () => setState(() => _searching = true),
                  icon: const Icon(Icons.search),
                ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null,
        onPressed: () => _open(),
        icon: const Icon(Icons.edit_outlined),
        label: const Text('Escrever'),
      ),
      body: Column(
        children: [
          if (_emotionFilter.isNotEmpty)
            _FilterBar(
              emotions: _emotions,
              selected: _emotionFilter,
              onChanged: _setFilter,
              onEdit: _pickFilter,
            ),
          Expanded(child: _list()),
        ],
      ),
    );
  }

  Widget _list() {
    return StreamBuilder<List<DiaryEntry>>(
      stream: _stream,
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final entries = snap.data!;
        if (entries.isEmpty) {
          return _EmptyState(
            searching:
                _searchController.text.isNotEmpty || _emotionFilter.isNotEmpty,
          );
        }
        return ListView.builder(
          // Espaço para o botão "Escrever" não cobrir a última entrada.
          padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, 96),
          itemCount: entries.length,
          itemBuilder: (context, i) {
            final entry = entries[i];
            final newMonth =
                i == 0 ||
                !_sameMonth(entries[i - 1].writtenAt, entry.writtenAt);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (newMonth) _MonthHeader(date: entry.writtenAt),
                Dismissible(
                  key: ValueKey(entry.id),
                  direction: DismissDirection.endToStart,
                  background: const DeleteSwipeBackground(),
                  onDismissed: (_) => _delete(entry),
                  child: DiaryEntryCard(
                    entry: entry,
                    emotions: widget.repo.emotions,
                    onTap: () => _open(id: entry.id),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  static bool _sameMonth(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month;
}

class _MonthHeader extends StatelessWidget {
  const _MonthHeader({required this.date});

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    return SectionLabel(
      DateFormat('MMMM y', 'pt_BR').format(date),
      color: Theme.of(context).colorScheme.primary,
    );
  }
}

/// Cartão de uma entrada: dia grande à esquerda e o começo do texto.
class DiaryEntryCard extends StatelessWidget {
  const DiaryEntryCard({
    super.key,
    required this.entry,
    required this.emotions,
    required this.onTap,
  });

  final DiaryEntry entry;
  final EmotionRepository emotions;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final d = entry.writtenAt;
    final body = entry.body.trim();
    return Card(
      margin: const EdgeInsets.only(bottom: Space.sm),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(Space.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Dia num bloco azul, como uma folha de calendário.
              Container(
                width: 52,
                padding: const EdgeInsets.symmetric(vertical: Space.sm),
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(Radii.md),
                ),
                child: Column(
                  children: [
                    Text(
                      '${d.day}',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: colors.onPrimaryContainer,
                        height: 1.1,
                      ),
                    ),
                    Text(
                      DateFormat(
                        'EEE',
                        'pt_BR',
                      ).format(d).replaceAll('.', '').toUpperCase(),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onPrimaryContainer.withValues(
                          alpha: 0.75,
                        ),
                        letterSpacing: 0.8,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Space.md + 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      DateFormat('HH:mm', 'pt_BR').format(d),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: Space.xs),
                    Text(
                      body.isEmpty ? '(em branco)' : body,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: body.isEmpty
                          ? TextStyle(
                              color: colors.onSurfaceVariant,
                              fontStyle: FontStyle.italic,
                            )
                          : null,
                    ),
                    EmotionPills(repo: emotions, entryId: entry.id),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Emoções do filtro ativo, logo abaixo da barra de cima.
class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.emotions,
    required this.selected,
    required this.onChanged,
    required this.onEdit,
  });

  final Stream<List<Emotion>> emotions;
  final Set<int> selected;
  final ValueChanged<Set<int>> onChanged;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Emotion>>(
      stream: emotions,
      builder: (context, snap) {
        final chosen = [
          for (final e in snap.data ?? const <Emotion>[])
            if (selected.contains(e.id)) e,
        ];
        return SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Space.lg),
            children: [
              for (final e in chosen)
                Padding(
                  padding: const EdgeInsets.only(right: Space.sm),
                  child: InputChip(
                    avatar: EmotionMark(emotion: e, size: 16),
                    label: Text(e.name),
                    deleteButtonTooltipMessage: 'Tirar do filtro',
                    onPressed: onEdit,
                    onDeleted: () => onChanged({...selected}..remove(e.id)),
                  ),
                ),
              Center(
                child: TextButton(
                  onPressed: () => onChanged({}),
                  child: const Text('Limpar filtro'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.searching});

  final bool searching;

  @override
  Widget build(BuildContext context) {
    return searching
        ? const EmptyState(icon: Icons.search_off, title: 'Nada encontrado.')
        : const EmptyState(
            icon: Icons.menu_book_outlined,
            title: 'Seu diário está vazio.',
            message: 'Toque em "Escrever" para desabafar.',
          );
  }
}
