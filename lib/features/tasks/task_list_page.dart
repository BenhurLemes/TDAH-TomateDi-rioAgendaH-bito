import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/task_repository.dart';
import 'task_editor_sheet.dart';
import 'task_tile.dart';

class TaskListPage extends StatelessWidget {
  const TaskListPage({super.key, required this.repo});

  final TaskRepository repo;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: TaskFilter.values.length,
      child: Builder(
        builder: (context) {
          return Scaffold(
            appBar: AppBar(
              title: const Text('Tasks'),
              bottom: TabBar(
                tabs: [
                  for (final f in TaskFilter.values)
                    Tab(
                      child: f == TaskFilter.hoje
                          ? _TodayTabLabel(repo: repo)
                          : Text(f.label),
                    ),
                ],
              ),
            ),
            body: Column(
              children: [
                Expanded(
                  child: TabBarView(
                    children: [
                      for (final f in TaskFilter.values)
                        _TaskListView(repo: repo, filter: f),
                    ],
                  ),
                ),
                _QuickAddBar(repo: repo),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _TodayTabLabel extends StatelessWidget {
  const _TodayTabLabel({required this.repo});

  final TaskRepository repo;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<int>(
      stream: repo.watchTodayCount(),
      builder: (context, snap) {
        final n = snap.data ?? 0;
        return Badge(
          isLabelVisible: n > 0,
          label: Text('$n'),
          offset: const Offset(14, -6),
          child: Text(TaskFilter.hoje.label),
        );
      },
    );
  }
}

class _TaskListView extends StatefulWidget {
  const _TaskListView({required this.repo, required this.filter});

  final TaskRepository repo;
  final TaskFilter filter;

  @override
  State<_TaskListView> createState() => _TaskListViewState();
}

class _TaskListViewState extends State<_TaskListView>
    with AutomaticKeepAliveClientMixin {
  late final Stream<List<Task>> _stream = widget.repo.watch(widget.filter);

  @override
  bool get wantKeepAlive => true;

  void _showUndo(String message, Future<void> Function() undo) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        action: SnackBarAction(label: 'Desfazer', onPressed: undo),
      ),
    );
  }

  Future<void> _toggle(Task task, bool done) async {
    await widget.repo.setDone(task.id, done);
    if (done) {
      _showUndo('Feito! 🎉', () => widget.repo.setDone(task.id, false));
    }
  }

  Future<void> _delete(Task task) async {
    await widget.repo.delete(task.id);
    _showUndo('Task apagada', () => widget.repo.restore(task));
  }

  Future<void> _edit(Task task) async {
    final result = await showTaskEditor(context, widget.repo, task: task);
    if (result == EditorResult.deleted && mounted) {
      _showUndo('Task apagada', () => widget.repo.restore(task));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return StreamBuilder<List<Task>>(
      stream: _stream,
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final tasks = snap.data!;
        if (tasks.isEmpty) return _EmptyState(filter: widget.filter);
        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 8),
          itemCount: tasks.length,
          itemBuilder: (context, i) {
            final task = tasks[i];
            return Dismissible(
              key: ValueKey(task.id),
              direction: DismissDirection.endToStart,
              background: Container(
                color: Theme.of(context).colorScheme.errorContainer,
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: const Icon(Icons.delete_outline),
              ),
              onDismissed: (_) => _delete(task),
              child: TaskTile(
                task: task,
                onToggle: (done) => _toggle(task, done),
                onTap: () => _edit(task),
              ),
            );
          },
        );
      },
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.filter});

  final TaskFilter filter;

  @override
  Widget build(BuildContext context) {
    final (icon, text) = switch (filter) {
      TaskFilter.hoje => (Icons.wb_sunny_outlined, 'Nada para hoje. Respira!'),
      TaskFilter.proximas => (
        Icons.upcoming_outlined,
        'Nenhuma task agendada.',
      ),
      TaskFilter.pendentes => (Icons.inbox_outlined, 'Nenhuma task pendente.'),
      TaskFilter.concluidas => (Icons.done_all, 'Nada concluído ainda.'),
    };
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: color),
          const SizedBox(height: 12),
          Text(text, style: TextStyle(color: color)),
        ],
      ),
    );
  }
}

/// Barra de criação rápida: digita e Enter. Na aba "Hoje" a task já nasce
/// com a data de hoje. O botão de ajustes abre o editor completo.
class _QuickAddBar extends StatefulWidget {
  const _QuickAddBar({required this.repo});

  final TaskRepository repo;

  @override
  State<_QuickAddBar> createState() => _QuickAddBarState();
}

class _QuickAddBarState extends State<_QuickAddBar> {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  DateTime? _defaultDue() {
    final tab = DefaultTabController.of(context).index;
    if (TaskFilter.values[tab] != TaskFilter.hoje) return null;
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  Future<void> _add() async {
    final title = _controller.text.trim();
    if (title.isEmpty) return;
    await widget.repo.add(title: title, dueAt: _defaultDue());
    _controller.clear();
    _focus.requestFocus();
  }

  Future<void> _openEditor() async {
    final result = await showTaskEditor(
      context,
      widget.repo,
      initialDue: _defaultDue(),
    );
    if (result == EditorResult.saved) _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                focusNode: _focus,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  hintText: 'Adicionar task…',
                  prefixIcon: Icon(Icons.add),
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: (_) => _add(),
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Mais detalhes',
              onPressed: _openEditor,
              icon: const Icon(Icons.tune),
            ),
          ],
        ),
      ),
    );
  }
}
