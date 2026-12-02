import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/attachment_store.dart';
import '../../data/board_repository.dart';
import '../../data/database.dart';
import '../../ui/app_theme.dart';
import '../../ui/widgets.dart';
import '../tasks/task_editor_sheet.dart';
import 'board_widgets.dart';
import 'labels_sheet.dart';

Future<void> openCard(BuildContext context, BoardRepository repo, int id) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CardPage(repo: repo, cardId: id),
      ),
    );

/// Tudo de um cartão: capa, etiquetas, entrega, descrição, task ligada,
/// checklists, anexos, comentários e histórico.
class CardPage extends StatefulWidget {
  const CardPage({super.key, required this.repo, required this.cardId});

  final BoardRepository repo;
  final int cardId;

  @override
  State<CardPage> createState() => _CardPageState();
}

class _CardPageState extends State<CardPage> {
  late final Stream<CardDetail?> _stream = widget.repo.watchCard(widget.cardId);
  final _title = TextEditingController();
  final _titleFocus = FocusNode();
  final _description = TextEditingController();
  final _comment = TextEditingController();
  Timer? _descriptionSave;
  bool _loaded = false;
  bool _allHistory = false;

  BoardRepository get repo => widget.repo;
  int get cardId => widget.cardId;

  @override
  void initState() {
    super.initState();
    _titleFocus.addListener(() {
      if (!_titleFocus.hasFocus) _saveTitle();
    });
  }

  @override
  void dispose() {
    if (_descriptionSave?.isActive ?? false) {
      _descriptionSave!.cancel();
      unawaited(repo.setDescription(cardId, _description.text));
    }
    _title.dispose();
    _titleFocus.dispose();
    _description.dispose();
    _comment.dispose();
    super.dispose();
  }

  void _fill(CardDetail d) {
    if (_loaded) return;
    _loaded = true;
    _title.text = d.card.title;
    _description.text = d.card.description;
  }

  void _saveTitle() {
    final t = _title.text.trim();
    if (t.isEmpty) return;
    unawaited(repo.renameCard(cardId, t));
  }

  /// Descrição salva sozinha ao digitar (como o diário).
  void _onDescriptionChanged(String _) {
    _descriptionSave?.cancel();
    _descriptionSave = Timer(
      const Duration(milliseconds: 700),
      () => repo.setDescription(cardId, _description.text),
    );
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(timedSnackBar(content: Text(text)));
  }

  Future<void> _move(CardDetail d) async {
    final target = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Mover para a lista'),
        children: [
          for (final l in d.lists)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, l.id),
              child: Row(
                children: [
                  Icon(
                    l.id == d.list.id
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    size: 20,
                  ),
                  const SizedBox(width: Space.md),
                  Text(l.name),
                ],
              ),
            ),
        ],
      ),
    );
    if (target == null || target == d.list.id) return;
    await repo.moveCard(cardId, target, 1 << 30);
  }

  Future<void> _delete(CardDetail d) async {
    final ok = await confirmDelete(
      context,
      title: 'Apagar o cartão?',
      message:
          '"${d.card.title}" será apagado com checklists, comentários, '
          'anexos e histórico.',
    );
    if (!ok) return;
    await repo.deleteCard(cardId);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _editDue(CardDetail d) async {
    final result = await showModalBottomSheet<_DueResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _DueSheet(card: d.card),
    );
    if (result == null) return;
    await repo.setDue(
      cardId,
      result.due,
      hasTime: result.hasTime,
      reminderMinutes: result.reminder,
    );
  }

  Future<void> _editCover(CardDetail d) async {
    final images = [
      for (final a in d.attachments)
        if (AttachmentStore.isImage(a.name)) a,
    ];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => Padding(
        padding: EdgeInsets.fromLTRB(
          Space.lg,
          0,
          Space.lg,
          Space.lg + sheetBottomInset(context),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Capa', style: Theme.of(context).textTheme.titleLarge),
            const SectionLabel('Cor'),
            ColorChoices(
              selected: d.card.coverColor,
              onSelected: (c) {
                Navigator.pop(context);
                repo.setCover(cardId, color: c);
              },
            ),
            const SectionLabel('Imagem'),
            if (images.isEmpty)
              Text(
                'Anexe uma imagem ao cartão para usar como capa.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              )
            else
              Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                children: [
                  for (final a in images)
                    InkWell(
                      borderRadius: BorderRadius.circular(Radii.sm),
                      onTap: () {
                        Navigator.pop(context);
                        repo.setCover(cardId, attachmentId: a.id);
                      },
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(Radii.sm),
                        child: SizedBox(
                          width: 96,
                          height: 64,
                          child: AttachmentImage(repo: repo, attachment: a),
                        ),
                      ),
                    ),
                ],
              ),
            const SizedBox(height: Space.lg),
            if (d.card.coverColor != null || d.card.coverAttachmentId != null)
              TextButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  repo.setCover(cardId);
                },
                icon: const Icon(Icons.hide_image_outlined),
                label: const Text('Tirar a capa'),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _addChecklist() async {
    final name = await askName(
      context,
      title: 'Nova checklist',
      initial: 'Checklist',
      confirm: 'Criar',
      maxLength: 200,
    );
    if (name != null) await repo.addChecklist(cardId, name);
  }

  Future<void> _attach() async {
    final List<PlatformFile> picked;
    try {
      picked = await FilePicker.pickFiles(dialogTitle: 'Anexar arquivo');
    } on Object {
      _toast('Não consegui abrir a escolha de arquivos.');
      return;
    }
    for (final f in picked) {
      try {
        await repo.addAttachment(
          cardId,
          f.name,
          f.readAsByteStream(),
          knownSize: f.lengthSync(),
        );
      } on AttachmentTooBig catch (e) {
        _toast('${f.name}: $e');
      } on Object {
        _toast('Não consegui anexar ${f.name}.');
      }
    }
  }

  Future<void> _openAttachment(CardAttachment a) async {
    final file = await repo.fileOf(a);
    if (!await file.exists()) {
      _toast(
        'Este anexo ainda não chegou neste aparelho. Ele vem na próxima '
        'sincronização.',
      );
      return;
    }
    if (!mounted) return;
    if (AttachmentStore.isImage(a.name)) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _ImageViewer(repo: repo, attachment: a),
        ),
      );
      return;
    }
    try {
      await openExternally(file, a.name);
    } on Object {
      _toast('Nenhum app deste aparelho abre "${a.name}".');
    }
  }

  Future<void> _sendComment() async {
    final text = _comment.text.trim();
    if (text.isEmpty) return;
    _comment.clear();
    await repo.addComment(cardId, text);
  }

  Future<void> _editComment(CardComment c) async {
    final text = await askName(
      context,
      title: 'Editar comentário',
      initial: c.body,
      hint: 'Comentário',
      maxLength: 5000,
    );
    if (text != null) await repo.editComment(c.id, text);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<CardDetail?>(
      stream: _stream,
      builder: (context, snap) {
        final d = snap.data;
        if (d == null) {
          return Scaffold(
            appBar: AppBar(),
            body: snap.connectionState == ConnectionState.waiting
                ? const SizedBox.shrink()
                : const EmptyState(
                    icon: Icons.view_kanban_outlined,
                    title: 'Este cartão foi apagado.',
                  ),
          );
        }
        _fill(d);
        return Scaffold(
          appBar: AppBar(
            title: Text(
              d.board.name,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            actions: [
              IconButton(
                tooltip: 'Mover para outra lista',
                icon: const Icon(Icons.drive_file_move_outline),
                onPressed: () => _move(d),
              ),
              PopupMenuButton<String>(
                tooltip: 'Mais',
                onSelected: (v) => switch (v) {
                  'capa' => _editCover(d),
                  'apagar' => _delete(d),
                  _ => null,
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'capa', child: Text('Capa')),
                  PopupMenuItem(value: 'apagar', child: Text('Apagar cartão')),
                ],
              ),
            ],
          ),
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                padding: withSystemBottom(
                  context,
                  const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.xxl),
                ),
                children: _content(context, d),
              ),
            ),
          ),
        );
      },
    );
  }

  List<Widget> _content(BuildContext context, CardDetail d) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    final cover = d.coverImage;
    final labels = [
      for (final l in d.boardLabels)
        if (d.labelIds.contains(l.id)) l,
    ];

    return [
      // Capa
      if (cover != null)
        Padding(
          padding: const EdgeInsets.only(top: Space.sm),
          child: ClipRRect(
            borderRadius: Radii.card,
            child: SizedBox(
              height: 180,
              child: InkWell(
                onTap: () => _editCover(d),
                child: AttachmentImage(repo: repo, attachment: cover),
              ),
            ),
          ),
        )
      else if (d.card.coverColor != null)
        Padding(
          padding: const EdgeInsets.only(top: Space.sm),
          child: InkWell(
            onTap: () => _editCover(d),
            borderRadius: Radii.card,
            child: Container(
              height: 56,
              decoration: BoxDecoration(
                color: Color(d.card.coverColor!),
                borderRadius: Radii.card,
              ),
            ),
          ),
        ),

      // Título e lista
      TextField(
        controller: _title,
        focusNode: _titleFocus,
        maxLength: 300,
        maxLines: null,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        style: theme.textTheme.headlineSmall,
        decoration: const InputDecoration(
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          counterText: '',
          hintText: 'Título do cartão',
          contentPadding: EdgeInsets.symmetric(vertical: Space.md),
        ),
        onSubmitted: (_) => _saveTitle(),
      ),
      Row(
        children: [
          Text(
            'na lista ',
            style: theme.textTheme.bodyMedium?.copyWith(color: muted),
          ),
          ActionChip(
            label: Text(d.list.name),
            avatar: const Icon(Icons.view_column_outlined, size: 18),
            onPressed: () => _move(d),
          ),
        ],
      ),
      const SizedBox(height: Space.md),

      // Atalhos
      Wrap(
        spacing: Space.sm,
        runSpacing: Space.sm,
        children: [
          ActionChip(
            avatar: const Icon(Icons.label_outline, size: 18),
            label: const Text('Etiquetas'),
            onPressed: () => showCardLabels(context, repo, cardId),
          ),
          ActionChip(
            avatar: const Icon(Icons.schedule, size: 18),
            label: const Text('Entrega'),
            onPressed: () => _editDue(d),
          ),
          ActionChip(
            avatar: const Icon(Icons.checklist, size: 18),
            label: const Text('Checklist'),
            onPressed: _addChecklist,
          ),
          ActionChip(
            avatar: const Icon(Icons.attach_file, size: 18),
            label: const Text('Anexo'),
            onPressed: _attach,
          ),
          ActionChip(
            avatar: const Icon(Icons.image_outlined, size: 18),
            label: const Text('Capa'),
            onPressed: () => _editCover(d),
          ),
        ],
      ),

      // Etiquetas
      if (labels.isNotEmpty) ...[
        const SectionLabel('Etiquetas'),
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            for (final l in labels)
              InkWell(
                onTap: () => showCardLabels(context, repo, cardId),
                child: LabelChip(label: l, large: true),
              ),
            SizedBox(
              width: 36,
              height: 28,
              child: IconButton.filledTonal(
                tooltip: 'Etiquetas',
                padding: EdgeInsets.zero,
                iconSize: 18,
                style: IconButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(Radii.sm),
                  ),
                ),
                icon: const Icon(Icons.add),
                onPressed: () => showCardLabels(context, repo, cardId),
              ),
            ),
          ],
        ),
      ],

      // Entrega
      if (d.card.dueAt != null) ...[
        const SectionLabel('Entrega'),
        Row(
          children: [
            Checkbox(
              value: d.done,
              semanticLabel: d.done
                  ? 'Marcar entrega como pendente'
                  : 'Marcar entrega como feita',
              onChanged: (v) => repo.setDueDone(cardId, v ?? false),
            ),
            InkWell(
              borderRadius: BorderRadius.circular(Radii.sm),
              onTap: () => _editDue(d),
              child: DueBadge(card: d.card, done: d.done, large: true),
            ),
            const SizedBox(width: Space.md),
            Flexible(
              child: Text(
                d.card.reminderMinutes == null
                    ? 'Sem lembrete'
                    : 'Lembrete ${reminderLabel(d.card.reminderMinutes).toLowerCase()}',
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ),
          ],
        ),
      ],

      // Descrição
      const SectionLabel('Descrição'),
      TextField(
        controller: _description,
        minLines: 3,
        maxLines: null,
        textCapitalization: TextCapitalization.sentences,
        keyboardType: TextInputType.multiline,
        decoration: const InputDecoration(
          hintText: 'Detalhes, links, o que precisa ser feito…',
        ),
        onChanged: _onDescriptionChanged,
      ),

      // Task ligada
      const SectionLabel('Task'),
      _taskSection(context, d),

      // Checklists
      for (final c in d.checklists) _ChecklistView(repo: repo, view: c),

      // Anexos
      const SectionLabel('Anexos'),
      for (final a in d.attachments)
        _AttachmentRow(
          repo: repo,
          attachment: a,
          isCover: d.card.coverAttachmentId == a.id,
          onOpen: () => _openAttachment(a),
          onCover: () => repo.setCover(cardId, attachmentId: a.id),
          onDelete: () async {
            final ok = await confirmDelete(
              context,
              title: 'Apagar o anexo?',
              message: '"${a.name}" sai do cartão em todos os aparelhos.',
            );
            if (ok) await repo.deleteAttachment(a.id);
          },
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _attach,
          icon: const Icon(Icons.attach_file),
          label: const Text('Anexar arquivo'),
        ),
      ),

      // Comentários
      const SectionLabel('Comentários'),
      TextField(
        controller: _comment,
        minLines: 1,
        maxLines: 5,
        maxLength: 5000,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          hintText: 'Escreva um comentário…',
          counterText: '',
          suffixIcon: IconButton(
            tooltip: 'Enviar comentário',
            icon: const Icon(Icons.send),
            onPressed: _sendComment,
          ),
        ),
      ),
      const SizedBox(height: Space.sm),
      for (final c in d.comments)
        _CommentView(
          comment: c,
          onEdit: () => _editComment(c),
          onDelete: () async {
            final ok = await confirmDelete(
              context,
              title: 'Apagar o comentário?',
              message: 'Ele sai do cartão em todos os aparelhos.',
            );
            if (ok) await repo.deleteComment(c.id);
          },
        ),

      // Histórico
      const SectionLabel('Histórico'),
      for (final a in _allHistory ? d.activities : d.activities.take(5))
        _ActivityRow(activity: a),
      if (d.activities.length > 5)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() => _allHistory = !_allHistory),
            child: Text(
              _allHistory
                  ? 'Mostrar menos'
                  : 'Ver tudo (${d.activities.length})',
            ),
          ),
        ),
    ];
  }

  Widget _taskSection(BuildContext context, CardDetail d) {
    final theme = Theme.of(context);
    final task = d.task;
    if (task == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Ligue a uma task para usar o pomodoro, subtasks e ver na lista '
            'de tasks. A entrega do cartão vira a data da task.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: Space.sm),
          OutlinedButton.icon(
            onPressed: () async {
              await repo.createLinkedTask(cardId);
              _toast('Task criada. Ela está na aba Tasks.');
            },
            icon: const Icon(Icons.add_task),
            label: const Text('Criar task ligada'),
          ),
        ],
      );
    }
    final done = task.completedAt != null;
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: Icon(
          done ? Icons.task_alt : Icons.radio_button_unchecked,
          color: done ? theme.colorScheme.success : null,
        ),
        title: Text(
          task.title,
          style: done
              ? const TextStyle(decoration: TextDecoration.lineThrough)
              : null,
        ),
        subtitle: Text(
          [
            done ? 'Concluída' : 'Pendente',
            if (task.completedPomodoros > 0) '${task.completedPomodoros} 🍅',
          ].join(' · '),
        ),
        onTap: () => showTaskEditor(context, repo.tasks, task: task),
        trailing: IconButton(
          tooltip: 'Desligar a task',
          icon: const Icon(Icons.link_off),
          onPressed: () => repo.unlinkTask(cardId),
        ),
      ),
    );
  }
}

class _DueResult {
  const _DueResult(this.due, this.hasTime, this.reminder);
  final DateTime? due;
  final bool hasTime;
  final int? reminder;
}

/// Data de entrega, horário e lembrete.
class _DueSheet extends StatefulWidget {
  const _DueSheet({required this.card});

  final BoardCard card;

  @override
  State<_DueSheet> createState() => _DueSheetState();
}

class _DueSheetState extends State<_DueSheet> {
  late DateTime _day;
  late TimeOfDay _time;
  late bool _hasTime;
  late int? _reminder;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final due = widget.card.dueAt;
    _day = due ?? DateTime(now.year, now.month, now.day + 1);
    _hasTime = due == null || widget.card.dueHasTime;
    _time = due != null && widget.card.dueHasTime
        ? TimeOfDay.fromDateTime(due)
        : const TimeOfDay(hour: 18, minute: 0);
    _reminder = due == null ? 1440 : widget.card.reminderMinutes;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = DateFormat("EEEE, d 'de' MMMM 'de' y", 'pt_BR').format(_day);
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
          Text('Data de entrega', style: theme.textTheme.titleLarge),
          const SizedBox(height: Space.md),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event),
            title: Text(date),
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: _day,
                firstDate: DateTime(2000),
                lastDate: DateTime(2100),
              );
              if (picked != null) setState(() => _day = picked);
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.schedule),
            title: Text(
              _hasTime ? 'Às ${_time.format(context)}' : 'Sem horário',
            ),
            value: _hasTime,
            onChanged: (v) => setState(() => _hasTime = v),
          ),
          if (_hasTime)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () async {
                  final t = await showTimePicker(
                    context: context,
                    initialTime: _time,
                  );
                  if (t != null) setState(() => _time = t);
                },
                child: const Text('Mudar horário'),
              ),
            ),
          const SizedBox(height: Space.sm),
          DropdownButtonFormField<int?>(
            initialValue: _reminder,
            decoration: const InputDecoration(
              labelText: 'Lembrete',
              prefixIcon: Icon(Icons.notifications_outlined),
            ),
            items: [
              for (final m in reminderOptions)
                DropdownMenuItem(value: m, child: Text(reminderLabel(m))),
            ],
            onChanged: (v) => setState(() => _reminder = v),
          ),
          const SizedBox(height: Space.lg),
          Row(
            children: [
              if (widget.card.dueAt != null)
                TextButton(
                  onPressed: () => Navigator.pop(
                    context,
                    const _DueResult(null, true, null),
                  ),
                  child: const Text('Remover'),
                ),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancelar'),
              ),
              const SizedBox(width: Space.sm),
              FilledButton(
                onPressed: () => Navigator.pop(
                  context,
                  _DueResult(
                    _hasTime
                        ? DateTime(
                            _day.year,
                            _day.month,
                            _day.day,
                            _time.hour,
                            _time.minute,
                          )
                        : DateTime(_day.year, _day.month, _day.day),
                    _hasTime,
                    _reminder,
                  ),
                ),
                child: const Text('Salvar'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Uma checklist: título, barra de progresso, itens e "Adicionar item".
class _ChecklistView extends StatefulWidget {
  const _ChecklistView({required this.repo, required this.view});

  final BoardRepository repo;
  final ChecklistView view;

  @override
  State<_ChecklistView> createState() => _ChecklistViewState();
}

class _ChecklistViewState extends State<_ChecklistView> {
  final _item = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _item.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final t = _item.text.trim();
    if (t.isEmpty) return;
    _item.clear();
    await widget.repo.addChecklistItem(widget.view.checklist.id, t);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final v = widget.view;
    final total = v.items.length;
    final progress = total == 0 ? 0.0 : v.done / total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: SectionLabel(v.checklist.title, color: scheme.onSurface),
            ),
            Padding(
              padding: const EdgeInsets.only(top: Space.sm),
              child: PopupMenuButton<String>(
                tooltip: 'Opções da checklist',
                icon: const Icon(Icons.more_horiz),
                onSelected: (value) async {
                  if (value == 'renomear') {
                    final name = await askName(
                      context,
                      title: 'Renomear checklist',
                      initial: v.checklist.title,
                      maxLength: 200,
                    );
                    if (name != null) {
                      await widget.repo.renameChecklist(v.checklist.id, name);
                    }
                  } else if (value == 'apagar' && context.mounted) {
                    final ok = await confirmDelete(
                      context,
                      title: 'Apagar a checklist?',
                      message: '"${v.checklist.title}" e os $total itens dela.',
                    );
                    if (ok) await widget.repo.deleteChecklist(v.checklist.id);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'renomear', child: Text('Renomear')),
                  PopupMenuItem(value: 'apagar', child: Text('Apagar')),
                ],
              ),
            ),
          ],
        ),
        Row(
          children: [
            SizedBox(
              width: 40,
              child: Text(
                '${(progress * 100).round()}%',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 6,
                  color: progress == 1 ? scheme.success : scheme.primary,
                  backgroundColor: scheme.surfaceContainerHighest,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: Space.xs),
        for (final i in v.items)
          Row(
            children: [
              Checkbox(
                value: i.done,
                onChanged: (d) =>
                    widget.repo.setChecklistItemDone(i.id, d ?? false),
              ),
              Expanded(
                child: InkWell(
                  onTap: () async {
                    final t = await askName(
                      context,
                      title: 'Editar item',
                      initial: i.content,
                      maxLength: 500,
                    );
                    if (t != null) {
                      await widget.repo.renameChecklistItem(i.id, t);
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: Space.sm),
                    child: Text(
                      i.content,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        decoration: i.done ? TextDecoration.lineThrough : null,
                        color: i.done ? scheme.onSurfaceVariant : null,
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Apagar item',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => widget.repo.deleteChecklistItem(i.id),
              ),
            ],
          ),
        Padding(
          padding: const EdgeInsets.only(left: 40),
          child: TextField(
            controller: _item,
            focusNode: _focus,
            maxLength: 500,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              hintText: 'Adicionar item',
              counterText: '',
              isDense: true,
              suffixIcon: IconButton(
                tooltip: 'Adicionar item',
                icon: const Icon(Icons.add),
                onPressed: _add,
              ),
            ),
            onSubmitted: (_) => _add(),
          ),
        ),
      ],
    );
  }
}

class _AttachmentRow extends StatelessWidget {
  const _AttachmentRow({
    required this.repo,
    required this.attachment,
    required this.isCover,
    required this.onOpen,
    required this.onCover,
    required this.onDelete,
  });

  final BoardRepository repo;
  final CardAttachment attachment;
  final bool isCover;
  final VoidCallback onOpen;
  final VoidCallback onCover;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final image = AttachmentStore.isImage(attachment.name);
    final when = DateFormat(
      "d MMM y, HH:mm",
      'pt_BR',
    ).format(attachment.createdAt);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.sm),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.md),
        onTap: onOpen,
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(Radii.sm),
              child: SizedBox(
                width: 72,
                height: 52,
                child: image
                    ? AttachmentImage(repo: repo, attachment: attachment)
                    : ColoredBox(
                        color: scheme.surfaceContainerHighest,
                        child: Icon(
                          attachmentIcon(attachment.name),
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
              ),
            ),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    attachment.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    [
                      formatBytes(attachment.size),
                      when,
                      if (isCover) 'capa',
                    ].join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'Opções do anexo',
              onSelected: (v) => switch (v) {
                'abrir' => onOpen(),
                'capa' => onCover(),
                'apagar' => onDelete(),
                _ => null,
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'abrir', child: Text('Abrir')),
                if (image && !isCover)
                  const PopupMenuItem(
                    value: 'capa',
                    child: Text('Usar como capa'),
                  ),
                const PopupMenuItem(value: 'apagar', child: Text('Apagar')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CommentView extends StatelessWidget {
  const _CommentView({
    required this.comment,
    required this.onEdit,
    required this.onDelete,
  });

  final CardComment comment;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final when = DateFormat(
      "d MMM y, HH:mm",
      'pt_BR',
    ).format(comment.createdAt);
    final edited =
        comment.updatedAt.difference(comment.createdAt).inSeconds > 1;
    return Card(
      margin: const EdgeInsets.only(bottom: Space.sm),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, 0, Space.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    edited ? '$when · editado' : when,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Opções do comentário',
                  icon: const Icon(Icons.more_horiz, size: 20),
                  onSelected: (v) => v == 'editar' ? onEdit() : onDelete(),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'editar', child: Text('Editar')),
                    PopupMenuItem(value: 'apagar', child: Text('Apagar')),
                  ],
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: Space.md),
              child: SelectableText(
                comment.body,
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({required this.activity});

  final CardActivity activity;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final when = DateFormat(
      "d MMM y, HH:mm",
      'pt_BR',
    ).format(activity.createdAt);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6, right: Space.md),
            child: Icon(Icons.circle, size: 8, color: muted),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(activity.description, style: theme.textTheme.bodyMedium),
                Text(
                  when,
                  style: theme.textTheme.labelSmall?.copyWith(color: muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Imagem anexada em tela cheia (com zoom).
class _ImageViewer extends StatelessWidget {
  const _ImageViewer({required this.repo, required this.attachment});

  final BoardRepository repo;
  final CardAttachment attachment;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(attachment.name),
        actions: [
          IconButton(
            tooltip: 'Abrir em outro app',
            icon: const Icon(Icons.open_in_new),
            onPressed: () async {
              try {
                await openExternally(
                  await repo.fileOf(attachment),
                  attachment.name,
                );
              } on Object {
                // Sem app para abrir: fica na visualização daqui.
              }
            },
          ),
        ],
      ),
      body: InteractiveViewer(
        maxScale: 6,
        child: Center(
          child: AttachmentImage(
            repo: repo,
            attachment: attachment,
            fit: BoxFit.contain,
          ),
        ),
      ),
    );
  }
}
