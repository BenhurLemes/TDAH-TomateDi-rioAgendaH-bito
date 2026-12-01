import 'package:drift/drift.dart' show Value;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/tag_repository.dart';
import '../../data/task_repository.dart';
import '../agenda/recurrence_picker.dart';
import '../tags/tag_widgets.dart';

/// O que aconteceu no editor.
enum EditorResult { saved, deleted }

/// Abre o editor de task (nova se [task] for nulo).
Future<EditorResult?> showTaskEditor(
  BuildContext context,
  TaskRepository repo, {
  Task? task,
  DateTime? initialDue,
}) {
  return showModalBottomSheet<EditorResult>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) =>
        TaskEditorSheet(repo: repo, task: task, initialDue: initialDue),
  );
}

class TaskEditorSheet extends StatefulWidget {
  const TaskEditorSheet({
    super.key,
    required this.repo,
    this.task,
    this.initialDue,
  });

  final TaskRepository repo;
  final Task? task;
  final DateTime? initialDue;

  @override
  State<TaskEditorSheet> createState() => _TaskEditorSheetState();
}

class _TaskEditorSheetState extends State<TaskEditorSheet> with ItemTagsMixin {
  late final TextEditingController _title;
  late final TextEditingController _notes;
  late TaskPriority _priority;
  DateTime? _date;
  TimeOfDay? _time;
  late int _pomodoros;
  Recurrence? _recurrence;

  /// Campo "Adicionar subtask…".
  final _subtaskField = TextEditingController();

  /// Task nova: subtasks ficam aqui até salvar.
  final _newSubtasks = <String>[];

  /// Task existente: subtasks salvas direto no banco.
  Stream<List<TaskItem>>? _subtasks;

  /// Última subtask apagada aqui (para o "Desfazer" dentro do editor).
  Task? _deletedSubtask;

  /// Nome da task "mãe", se esta for uma subtask.
  Future<String?>? _parentTitle;

  bool get _isNew => widget.task == null;

  @override
  TagTarget get tagTarget => TagTarget.task;

  @override
  int? get tagItemId => widget.task?.id;

  @override
  void initState() {
    super.initState();
    final t = widget.task;
    _title = TextEditingController(text: t?.title ?? '');
    _notes = TextEditingController(text: t?.notes ?? '');
    _priority = t?.priority ?? TaskPriority.normal;
    _date = t?.dueAt ?? widget.initialDue;
    if (t != null && t.dueAt != null && t.dueHasTime) {
      _time = TimeOfDay.fromDateTime(t.dueAt!);
    }
    _pomodoros = t?.estimatedPomodoros ?? 0;
    _recurrence = t?.recurrence;
    if (t != null) {
      _subtasks = widget.repo.watchSubtasks(t.id);
      final parentId = t.parentId;
      if (parentId != null) {
        _parentTitle = widget.repo.getById(parentId).then((p) => p?.title);
      }
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    _subtaskField.dispose();
    super.dispose();
  }

  DateTime? get _dueAt {
    final d = _date;
    if (d == null) return null;
    final t = _time;
    return DateTime(d.year, d.month, d.day, t?.hour ?? 0, t?.minute ?? 0);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 5),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _time ?? TimeOfDay.now(),
    );
    if (picked != null) {
      setState(() {
        _time = picked;
        _date ??= DateTime.now();
      });
    }
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) return;
    final t = widget.task;
    final int id;
    if (t == null) {
      id = await widget.repo.add(
        title: title,
        notes: _notes.text,
        priority: _priority,
        dueAt: _dueAt,
        dueHasTime: _time != null,
        estimatedPomodoros: _pomodoros,
        recurrence: _recurrence,
      );
    } else {
      id = t.id;
      await widget.repo.save(
        t.copyWith(
          title: title,
          notes: Value(_notes.text),
          priority: _priority,
          dueAt: Value(_dueAt),
          dueHasTime: _time != null,
          estimatedPomodoros: _pomodoros,
          recurrence: Value(_recurrence),
        ),
      );
    }
    if (t == null) {
      // O que ficou digitado no campo também entra.
      final typed = _subtaskField.text.trim();
      for (final sub in [..._newSubtasks, if (typed.isNotEmpty) typed]) {
        await widget.repo.add(title: sub, parentId: id);
      }
    }
    await saveTags(id);
    if (mounted) Navigator.pop(context, EditorResult.saved);
  }

  Future<void> _addSubtask() async {
    final title = _subtaskField.text.trim();
    if (title.isEmpty) return;
    _subtaskField.clear();
    final t = widget.task;
    if (t == null) {
      setState(() => _newSubtasks.add(title));
    } else {
      await widget.repo.add(title: title, parentId: t.id);
    }
  }

  Future<void> _openSubtask(Task sub) async {
    final result = await showTaskEditor(context, widget.repo, task: sub);
    if (result == EditorResult.deleted && mounted) {
      setState(() => _deletedSubtask = sub);
    }
  }

  Future<void> _deleteSubtask(Task sub) async {
    await widget.repo.delete(sub.id);
    if (mounted) setState(() => _deletedSubtask = sub);
  }

  Future<void> _undoDeleteSubtask() async {
    final sub = _deletedSubtask;
    if (sub == null) return;
    setState(() => _deletedSubtask = null);
    await widget.repo.restore(sub);
  }

  Widget _subtasksSection(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    Widget field() => TextField(
      controller: _subtaskField,
      textCapitalization: TextCapitalization.sentences,
      textInputAction: TextInputAction.done,
      decoration: const InputDecoration(
        hintText: 'Adicionar subtask…',
        prefixIcon: Icon(Icons.subdirectory_arrow_right),
        isDense: true,
      ),
      onSubmitted: (_) => _addSubtask(),
    );

    Widget header(int done, int total) => Row(
      children: [
        Text('Subtasks', style: theme.textTheme.labelLarge),
        const SizedBox(width: 8),
        if (total > 0) ...[
          Expanded(
            child: LinearProgressIndicator(
              value: done / total,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(width: 8),
          Text('$done/$total', style: TextStyle(color: muted)),
        ],
      ],
    );

    if (_subtasks == null) {
      // Task nova: lista simples, salva junto com a task.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header(0, 0),
          for (final (i, sub) in _newSubtasks.indexed)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.check_box_outline_blank),
              title: Text(sub),
              trailing: IconButton(
                tooltip: 'Tirar subtask',
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => _newSubtasks.removeAt(i)),
              ),
            ),
          field(),
        ],
      );
    }

    return StreamBuilder<List<TaskItem>>(
      stream: _subtasks,
      builder: (context, snap) {
        final subs = snap.data ?? const <TaskItem>[];
        final done = subs.where((s) => s.task.completedAt != null).length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header(done, subs.length),
            for (final sub in subs)
              ListTile(
                key: ValueKey(sub.task.id),
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Checkbox(
                  value: sub.task.completedAt != null,
                  onChanged: (v) =>
                      widget.repo.setDone(sub.task.id, v ?? false),
                ),
                title: Text(
                  sub.task.title,
                  style: sub.task.completedAt != null
                      ? TextStyle(
                          decoration: TextDecoration.lineThrough,
                          color: muted,
                        )
                      : null,
                ),
                subtitle: _subtaskDetails(sub),
                onTap: () => _openSubtask(sub.task),
                trailing: IconButton(
                  tooltip: 'Apagar subtask',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _deleteSubtask(sub.task),
                ),
              ),
            if (_deletedSubtask != null)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '"${_deletedSubtask!.title}" apagada',
                      style: TextStyle(color: muted),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(
                    onPressed: _undoDeleteSubtask,
                    child: const Text('Desfazer'),
                  ),
                ],
              ),
            field(),
          ],
        );
      },
    );
  }

  /// Linha curta com o que a subtask tem de próprio (data, subtasks dela).
  Widget? _subtaskDetails(TaskItem sub) {
    final parts = [
      if (sub.task.dueAt != null)
        DateFormat("d 'de' MMM", 'pt_BR').format(sub.task.dueAt!),
      if (sub.task.recurrence != null) '🔁',
      if (sub.hasSubtasks) '${sub.subtasksDone}/${sub.subtasksTotal} subtasks',
    ];
    return parts.isEmpty ? null : Text(parts.join(' · '));
  }

  Future<void> _delete() async {
    await widget.repo.delete(widget.task!.id);
    if (mounted) Navigator.pop(context, EditorResult.deleted);
  }

  @override
  Widget build(BuildContext context) {
    final dateText = _date == null
        ? 'Sem data'
        : DateFormat("EEE, d 'de' MMM", 'pt_BR').format(_date!);
    final timeText = _time == null ? 'Sem horário' : _time!.format(context);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _isNew
                  ? 'Nova task'
                  : widget.task!.parentId != null
                  ? 'Editar subtask'
                  : 'Editar task',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (_parentTitle != null)
              FutureBuilder<String?>(
                future: _parentTitle,
                builder: (context, snap) => snap.data == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.subdirectory_arrow_right,
                              size: 16,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                'Dentro de "${snap.data}"',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
            const SizedBox(height: 16),
            TextField(
              controller: _title,
              autofocus: _isNew,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'O que precisa ser feito?',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notes,
              minLines: 2,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Notas (opcional)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                InputChip(
                  avatar: const Icon(Icons.event),
                  label: Text(dateText),
                  onPressed: _pickDate,
                  onDeleted: _date == null
                      ? null
                      : () => setState(() {
                          _date = null;
                          _time = null;
                          _recurrence = null;
                        }),
                ),
                InputChip(
                  avatar: const Icon(Icons.schedule),
                  label: Text(timeText),
                  onPressed: _pickTime,
                  onDeleted: _time == null
                      ? null
                      : () => setState(() => _time = null),
                ),
                // Rotina: ao concluir, a task volta na próxima data.
                RecurrenceChip(
                  value: _recurrence,
                  anchor: _date ?? DateTime.now(),
                  onChanged: (r) => setState(() {
                    _recurrence = r;
                    if (r != null) _date ??= DateTime.now();
                  }),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TagSelector(selected: tagIds, onChanged: setTagIds),
            const SizedBox(height: 16),
            Text('Prioridade', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            SegmentedButton<TaskPriority>(
              segments: const [
                ButtonSegment(value: TaskPriority.baixa, label: Text('Baixa')),
                ButtonSegment(
                  value: TaskPriority.normal,
                  label: Text('Normal'),
                ),
                ButtonSegment(value: TaskPriority.alta, label: Text('Alta')),
              ],
              selected: {_priority},
              onSelectionChanged: (s) => setState(() => _priority = s.first),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Icon(Icons.timer_outlined),
                const SizedBox(width: 8),
                const Expanded(child: Text('Pomodoros estimados')),
                IconButton(
                  tooltip: 'Menos',
                  onPressed: _pomodoros > 0
                      ? () => setState(() => _pomodoros--)
                      : null,
                  icon: const Icon(Icons.remove),
                ),
                Text(
                  '$_pomodoros',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                IconButton(
                  tooltip: 'Mais',
                  onPressed: _pomodoros < 20
                      ? () => setState(() => _pomodoros++)
                      : null,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _subtasksSection(context),
            const SizedBox(height: 16),
            Row(
              children: [
                if (!_isNew)
                  TextButton.icon(
                    onPressed: _delete,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Apagar'),
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                    ),
                  ),
                const Spacer(),
                FilledButton(
                  onPressed: _title.text.trim().isEmpty ? null : _save,
                  child: const Text('Salvar'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
