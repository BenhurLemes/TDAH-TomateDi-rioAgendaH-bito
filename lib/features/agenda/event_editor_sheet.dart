import 'package:drift/drift.dart' show Value;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/agenda_repository.dart';
import '../../data/database.dart';
import '../../data/tag_repository.dart';
import '../../ui/widgets.dart';
import '../tags/tag_widgets.dart';
import 'recurrence_picker.dart';

/// Cores para escolher no evento.
const eventColors = <int>[
  0xFF3F7FBF, // azul
  0xFF2E9E6A, // verde
  0xFFE5533D, // tomate
  0xFFE0A100, // amarelo
  0xFF8E5BC9, // roxo
  0xFF6D7A86, // cinza
];

/// O que aconteceu no editor de evento, para o "Desfazer".
sealed class EventEditorResult {
  const EventEditorResult();
}

class EventSaved extends EventEditorResult {
  const EventSaved();
}

class EventDeleted extends EventEditorResult {
  const EventDeleted(this.before, this.scope, this.occurrence);

  /// O evento como era antes de apagar.
  final Event before;
  final DeleteScope scope;
  final DateTime? occurrence;
}

/// Abre o editor de evento. Sem [event], cria um novo em [initialDay].
/// [occurrence] = a ocorrência tocada no calendário (eventos repetidos).
Future<EventEditorResult?> showEventEditor(
  BuildContext context,
  AgendaRepository repo, {
  Event? event,
  DateTime? occurrence,
  DateTime? initialDay,
}) {
  return showModalBottomSheet<EventEditorResult>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => EventEditorSheet(
      repo: repo,
      event: event,
      occurrence: occurrence,
      initialDay: initialDay,
    ),
  );
}

class EventEditorSheet extends StatefulWidget {
  const EventEditorSheet({
    super.key,
    required this.repo,
    this.event,
    this.occurrence,
    this.initialDay,
  });

  final AgendaRepository repo;
  final Event? event;
  final DateTime? occurrence;
  final DateTime? initialDay;

  @override
  State<EventEditorSheet> createState() => _EventEditorSheetState();
}

class _EventEditorSheetState extends State<EventEditorSheet>
    with ItemTagsMixin {
  late final TextEditingController _title;
  late final TextEditingController _notes;
  late DateTime _date;
  late TimeOfDay _start;
  late TimeOfDay _end;
  late bool _allDay;
  late int _color;
  Recurrence? _recurrence;

  bool get _isNew => widget.event == null;

  @override
  TagTarget get tagTarget => TagTarget.event;

  @override
  int? get tagItemId => widget.event?.id;

  @override
  void initState() {
    super.initState();
    final e = widget.event;
    _title = TextEditingController(text: e?.title ?? '');
    _notes = TextEditingController(text: e?.notes ?? '');
    if (e != null) {
      _date = dayOf(e.startAt);
      _start = TimeOfDay.fromDateTime(e.startAt);
      _end = TimeOfDay.fromDateTime(
        e.startAt.add(Duration(minutes: e.durationMinutes)),
      );
      _allDay = e.allDay;
      _color = e.color;
      _recurrence = e.recurrence;
    } else {
      final now = DateTime.now();
      _date = dayOf(widget.initialDay ?? now);
      // Próxima hora cheia.
      final h = (now.hour + 1).clamp(0, 22);
      _start = TimeOfDay(hour: h, minute: 0);
      _end = TimeOfDay(hour: h + 1, minute: 0);
      _allDay = false;
      _color = eventColors.first;
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  int _minutes(TimeOfDay t) => t.hour * 60 + t.minute;

  /// Duração; se o fim for antes do início, o evento passa da meia-noite.
  int get _duration {
    var d = _minutes(_end) - _minutes(_start);
    if (d <= 0) d += 24 * 60;
    return d;
  }

  DateTime get _startAt => _allDay
      ? _date
      : DateTime(
          _date.year,
          _date.month,
          _date.day,
          _start.hour,
          _start.minute,
        );

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(_date.year - 5),
      lastDate: DateTime(_date.year + 10),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _pickStart() async {
    final picked = await showTimePicker(context: context, initialTime: _start);
    if (picked == null) return;
    // Mantém a duração ao mudar o início.
    final duration = _duration;
    final endMin = (_minutes(picked) + duration) % (24 * 60);
    setState(() {
      _start = picked;
      _end = TimeOfDay(hour: endMin ~/ 60, minute: endMin % 60);
    });
  }

  Future<void> _pickEnd() async {
    final picked = await showTimePicker(context: context, initialTime: _end);
    if (picked != null) setState(() => _end = picked);
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) return;
    final e = widget.event;
    final duration = _allDay ? 24 * 60 : _duration;
    final int id;
    if (e == null) {
      id = await widget.repo.addEvent(
        title: title,
        notes: _notes.text,
        startAt: _startAt,
        durationMinutes: duration,
        allDay: _allDay,
        color: _color,
        recurrence: _recurrence,
      );
    } else {
      id = e.id;
      await widget.repo.saveEvent(
        e.copyWith(
          title: title,
          notes: Value(_notes.text),
          startAt: _startAt,
          durationMinutes: duration,
          allDay: _allDay,
          color: _color,
          recurrence: Value(_recurrence),
        ),
      );
    }
    await saveTags(id);
    if (mounted) Navigator.pop(context, const EventSaved());
  }

  Future<void> _delete() async {
    final e = widget.event!;
    var scope = DeleteScope.all;
    if (e.recurrence != null && widget.occurrence != null) {
      final picked = await showDialog<DeleteScope>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Apagar evento repetido'),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, DeleteScope.thisOne),
              child: const Text('Só este dia'),
            ),
            SimpleDialogOption(
              onPressed: () =>
                  Navigator.pop(context, DeleteScope.thisAndFollowing),
              child: const Text('Este e os próximos'),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, DeleteScope.all),
              child: const Text('Todas as repetições'),
            ),
          ],
        ),
      );
      if (picked == null) return;
      scope = picked;
    }
    await widget.repo.deleteEvent(
      e,
      occurrence: widget.occurrence,
      scope: scope,
    );
    if (mounted) {
      Navigator.pop(context, EventDeleted(e, scope, widget.occurrence));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dateText = DateFormat("EEE, d 'de' MMM", 'pt_BR').format(_date);
    final repeatsOnEdit = !_isNew && widget.event!.recurrence != null;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + sheetBottomInset(context)),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _isNew ? 'Novo evento' : 'Editar evento',
              style: theme.textTheme.titleLarge,
            ),
            if (repeatsOnEdit)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'As mudanças valem para todas as repetições.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 16),
            TextField(
              controller: _title,
              autofocus: _isNew,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Compromisso ou evento',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notes,
              minLines: 1,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Notas (opcional)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Dia inteiro'),
              value: _allDay,
              onChanged: (v) => setState(() => _allDay = v),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.event),
                  label: Text(repeatsOnEdit ? 'Começa $dateText' : dateText),
                  onPressed: _pickDate,
                ),
                if (!_allDay) ...[
                  ActionChip(
                    avatar: const Icon(Icons.schedule),
                    label: Text('Das ${_start.format(context)}'),
                    onPressed: _pickStart,
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.schedule_outlined),
                    label: Text('às ${_end.format(context)}'),
                    onPressed: _pickEnd,
                  ),
                ],
                RecurrenceChip(
                  value: _recurrence,
                  anchor: _date,
                  onChanged: (r) => setState(() => _recurrence = r),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TagSelector(selected: tagIds, onChanged: setTagIds),
            const SizedBox(height: 16),
            Text('Cor', style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final c in eventColors)
                  _ColorDot(
                    color: Color(c),
                    selected: c == _color,
                    onTap: () => setState(() => _color = c),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                if (!_isNew)
                  TextButton.icon(
                    onPressed: _delete,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Apagar'),
                    style: TextButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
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

class _ColorDot extends StatelessWidget {
  const _ColorDot({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: selected
                ? Border.all(
                    color: Theme.of(context).colorScheme.onSurface,
                    width: 3,
                  )
                : null,
          ),
          child: selected
              ? Icon(
                  Icons.check,
                  size: 18,
                  color: Theme.of(context).colorScheme.onPrimary,
                )
              : null,
        ),
      ),
    );
  }
}
