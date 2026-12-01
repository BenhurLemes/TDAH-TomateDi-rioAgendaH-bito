import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/agenda_repository.dart';
import '../tasks/task_editor_sheet.dart';
import 'agenda_item_tile.dart';
import 'event_editor_sheet.dart';

enum AgendaView { mes, semana }

/// Calendário com eventos (inclusive os que se repetem) e tasks com data.
class AgendaPage extends StatefulWidget {
  const AgendaPage({super.key, required this.repo, this.clock});

  final AgendaRepository repo;

  /// Para testes com data fixa.
  final DateTime Function()? clock;

  @override
  State<AgendaPage> createState() => _AgendaPageState();
}

class _AgendaPageState extends State<AgendaPage> {
  AgendaView _view = AgendaView.mes;
  late DateTime _selected;

  /// Intervalo carregado e o stream dele.
  (DateTime, DateTime)? _range;
  Stream<Map<DateTime, List<AgendaItem>>>? _stream;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _selected = dayOf(_now());
  }

  /// 0 = domingo, como no calendário brasileiro.
  int get _firstWeekday =>
      MaterialLocalizations.of(context).firstDayOfWeekIndex;

  DateTime _weekStart(DateTime d) {
    final offset = (d.weekday % 7 - _firstWeekday) % 7;
    return DateTime(d.year, d.month, d.day - offset);
  }

  /// Primeiro dia mostrado na grade do mês (completa a 1ª semana).
  DateTime get _gridStart =>
      _weekStart(DateTime(_selected.year, _selected.month, 1));

  (DateTime, DateTime) get _visibleRange {
    if (_view == AgendaView.semana) {
      final s = _weekStart(_selected);
      return (s, DateTime(s.year, s.month, s.day + 7));
    }
    final s = _gridStart;
    return (s, DateTime(s.year, s.month, s.day + 42));
  }

  Stream<Map<DateTime, List<AgendaItem>>> _streamFor((DateTime, DateTime) r) {
    if (_range != r || _stream == null) {
      _range = r;
      _stream = widget.repo.watchRange(r.$1, r.$2);
    }
    return _stream!;
  }

  void _move(int delta) {
    setState(() {
      if (_view == AgendaView.semana) {
        _selected = DateTime(
          _selected.year,
          _selected.month,
          _selected.day + 7 * delta,
        );
      } else {
        // Mantém o dia, limitado ao fim do mês novo.
        final m = DateTime(_selected.year, _selected.month + delta, 1);
        final last = DateTime(m.year, m.month + 1, 0).day;
        _selected = DateTime(
          m.year,
          m.month,
          _selected.day > last ? last : _selected.day,
        );
      }
    });
  }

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

  Future<void> _newEvent() async {
    await showEventEditor(context, widget.repo, initialDay: _selected);
  }

  Future<void> _newTask() async {
    await showTaskEditor(context, widget.repo.tasks, initialDue: _selected);
  }

  Future<void> _open(AgendaItem item) async {
    switch (item) {
      case EventOccurrence(:final event, :final start):
        final result = await showEventEditor(
          context,
          widget.repo,
          event: event,
          occurrence: start,
        );
        if (result is EventDeleted && mounted) {
          final before = result.before;
          switch (result.scope) {
            case DeleteScope.thisOne:
              _showUndo(
                'Apagado só neste dia',
                () => widget.repo.unskip(before.id, result.occurrence!),
              );
            case DeleteScope.thisAndFollowing:
              _showUndo(
                'Repetições a partir deste dia apagadas',
                () => widget.repo.saveEvent(before),
              );
            case DeleteScope.all:
              _showUndo(
                'Evento apagado',
                () => widget.repo.restoreEvent(before),
              );
          }
        }
      case TaskOccurrence(:final task):
        final result = await showTaskEditor(
          context,
          widget.repo.tasks,
          task: task,
        );
        if (result == EditorResult.deleted && mounted) {
          _showUndo('Task apagada', () => widget.repo.tasks.restore(task));
        }
    }
  }

  Future<void> _toggleTask(TaskOccurrence item, bool done) async {
    await widget.repo.tasks.setDone(item.task.id, done);
    if (done && mounted) {
      _showUndo(
        item.task.recurrence != null
            ? 'Feito! A próxima já está na agenda 🔁'
            : 'Feito! 🎉',
        () => widget.repo.tasks.setDone(item.task.id, false),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final range = _visibleRange;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Agenda'),
        actions: [
          TextButton(
            onPressed: () => setState(() => _selected = dayOf(_now())),
            child: const Text('Hoje'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newEvent,
        icon: const Icon(Icons.add),
        label: const Text('Evento'),
      ),
      body: StreamBuilder<Map<DateTime, List<AgendaItem>>>(
        stream: _streamFor(range),
        builder: (context, snap) {
          final byDay = snap.data ?? const {};
          return Column(
            children: [
              _Header(
                title: _title(),
                view: _view,
                onPrev: () => _move(-1),
                onNext: () => _move(1),
                onView: (v) => setState(() => _view = v),
              ),
              Expanded(
                child: _view == AgendaView.mes
                    ? _monthLayout(byDay)
                    : _WeekList(
                        start: range.$1,
                        today: dayOf(_now()),
                        selected: _selected,
                        byDay: byDay,
                        onSelect: (d) => setState(() => _selected = d),
                        onOpen: _open,
                        onToggle: _toggleTask,
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  String _title() {
    if (_view == AgendaView.mes) {
      return _capitalize(DateFormat('MMMM y', 'pt_BR').format(_selected));
    }
    final s = _weekStart(_selected);
    final e = DateTime(s.year, s.month, s.day + 6);
    final f = DateFormat('d/M', 'pt_BR');
    return '${f.format(s)} – ${f.format(e)}';
  }

  Widget _monthLayout(Map<DateTime, List<AgendaItem>> byDay) {
    final grid = _MonthGrid(
      gridStart: _gridStart,
      month: _selected.month,
      today: dayOf(_now()),
      selected: _selected,
      firstWeekday: _firstWeekday,
      byDay: byDay,
      onSelect: (d) => setState(() => _selected = d),
    );
    final day = _DayPanel(
      day: _selected,
      items: byDay[_selected] ?? const [],
      onOpen: _open,
      onToggle: _toggleTask,
      onAddTask: _newTask,
    );
    return LayoutBuilder(
      builder: (context, c) {
        // Tela larga (desktop): grade à esquerda, dia à direita.
        if (c.maxWidth >= 840) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: grid),
              const VerticalDivider(width: 1),
              Expanded(flex: 2, child: day),
            ],
          );
        }
        return Column(
          children: [
            // A grade ocupa no máximo metade da altura no celular.
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: c.maxHeight * 0.55),
              child: grid,
            ),
            const Divider(height: 1),
            Expanded(child: day),
          ],
        );
      },
    );
  }
}

String _capitalize(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.view,
    required this.onPrev,
    required this.onNext,
    required this.onView,
  });

  final String title;
  final AgendaView view;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final ValueChanged<AgendaView> onView;

  @override
  Widget build(BuildContext context) {
    final isMonth = view == AgendaView.mes;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 12, 4),
      child: Row(
        children: [
          IconButton(
            tooltip: isMonth ? 'Mês anterior' : 'Semana anterior',
            onPressed: onPrev,
            icon: const Icon(Icons.chevron_left),
          ),
          Expanded(
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            tooltip: isMonth ? 'Próximo mês' : 'Próxima semana',
            onPressed: onNext,
            icon: const Icon(Icons.chevron_right),
          ),
          const SizedBox(width: 8),
          SegmentedButton<AgendaView>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: AgendaView.mes, label: Text('Mês')),
              ButtonSegment(value: AgendaView.semana, label: Text('Semana')),
            ],
            selected: {view},
            onSelectionChanged: (s) => onView(s.first),
          ),
        ],
      ),
    );
  }
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.gridStart,
    required this.month,
    required this.today,
    required this.selected,
    required this.firstWeekday,
    required this.byDay,
    required this.onSelect,
  });

  final DateTime gridStart;
  final int month;
  final DateTime today;
  final DateTime selected;
  final int firstWeekday;
  final Map<DateTime, List<AgendaItem>> byDay;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final names = MaterialLocalizations.of(context).narrowWeekdays;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        children: [
          Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Center(
                    child: Text(
                      names[(firstWeekday + i) % 7],
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Expanded(
            child: Column(
              children: [
                for (var w = 0; w < 6; w++)
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < 7; i++)
                          Expanded(child: _dayCell(context, w * 7 + i)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _dayCell(BuildContext context, int index) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final d = DateTime(gridStart.year, gridStart.month, gridStart.day + index);
    final items = byDay[d] ?? const <AgendaItem>[];
    final inMonth = d.month == month;
    final isToday = d == today;
    final isSelected = d == selected;

    final numberColor = isToday
        ? scheme.onPrimary
        : inMonth
        ? scheme.onSurface
        : scheme.onSurfaceVariant.withValues(alpha: 0.5);

    return Semantics(
      button: true,
      selected: isSelected,
      label:
          '${DateFormat("d 'de' MMMM", 'pt_BR').format(d)}, '
          '${items.length} ${items.length == 1 ? 'item' : 'itens'}',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => onSelect(d),
        child: Container(
          margin: const EdgeInsets.all(1),
          decoration: BoxDecoration(
            color: isSelected ? scheme.secondaryContainer : null,
            borderRadius: BorderRadius.circular(8),
          ),
          child: LayoutBuilder(
            builder: (context, c) {
              // Cabe texto? Em telas grandes mostra os títulos; senão, pontos.
              final showTitles = c.maxHeight >= 64 && c.maxWidth >= 72;
              return Column(
                children: [
                  const SizedBox(height: 2),
                  Container(
                    width: 24,
                    height: 24,
                    alignment: Alignment.center,
                    decoration: isToday
                        ? BoxDecoration(
                            color: scheme.primary,
                            shape: BoxShape.circle,
                          )
                        : null,
                    child: Text(
                      '${d.day}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: numberColor,
                        fontWeight: isToday ? FontWeight.bold : null,
                      ),
                    ),
                  ),
                  if (items.isNotEmpty)
                    Expanded(
                      child: showTitles
                          ? _titles(context, items, c.maxHeight)
                          : _dots(context, items),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _dots(BuildContext context, List<AgendaItem> items) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 2,
        runSpacing: 2,
        children: [
          for (final item in items.take(4))
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: itemColor(context, item),
                shape: BoxShape.circle,
              ),
            ),
        ],
      ),
    );
  }

  Widget _titles(BuildContext context, List<AgendaItem> items, double h) {
    final fit = ((h - 30) / 16).floor().clamp(1, 6);
    final shown = items.length > fit ? fit - 1 : items.length;
    final style = Theme.of(context).textTheme.labelSmall;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in items.take(shown))
            Container(
              height: 15,
              margin: const EdgeInsets.only(top: 1),
              padding: const EdgeInsets.symmetric(horizontal: 3),
              decoration: BoxDecoration(
                color: itemColor(context, item).withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style?.copyWith(
                  decoration: item is TaskOccurrence && item.done
                      ? TextDecoration.lineThrough
                      : null,
                ),
              ),
            ),
          if (shown < items.length)
            Text('+${items.length - shown}', style: style),
        ],
      ),
    );
  }
}

/// Lista do dia escolhido.
class _DayPanel extends StatelessWidget {
  const _DayPanel({
    required this.day,
    required this.items,
    required this.onOpen,
    required this.onToggle,
    required this.onAddTask,
  });

  final DateTime day;
  final List<AgendaItem> items;
  final ValueChanged<AgendaItem> onOpen;
  final void Function(TaskOccurrence, bool) onToggle;
  final VoidCallback onAddTask;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _capitalize(
                    DateFormat("EEEE, d 'de' MMMM", 'pt_BR').format(day),
                  ),
                  style: theme.textTheme.titleSmall,
                ),
              ),
              TextButton.icon(
                onPressed: onAddTask,
                icon: const Icon(Icons.add_task),
                label: const Text('Task'),
              ),
            ],
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Text(
                    'Dia livre.',
                    style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.only(bottom: 88),
                  children: [
                    for (final item in items)
                      AgendaItemTile(
                        item: item,
                        onTap: () => onOpen(item),
                        onToggle: item is TaskOccurrence
                            ? (v) => onToggle(item, v)
                            : null,
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// Semana como lista: um bloco por dia, bom no celular e no desktop.
class _WeekList extends StatelessWidget {
  const _WeekList({
    required this.start,
    required this.today,
    required this.selected,
    required this.byDay,
    required this.onSelect,
    required this.onOpen,
    required this.onToggle,
  });

  final DateTime start;
  final DateTime today;
  final DateTime selected;
  final Map<DateTime, List<AgendaItem>> byDay;
  final ValueChanged<DateTime> onSelect;
  final ValueChanged<AgendaItem> onOpen;
  final void Function(TaskOccurrence, bool) onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListView(
      padding: const EdgeInsets.only(bottom: 88),
      children: [
        for (var i = 0; i < 7; i++)
          Builder(
            builder: (context) {
              final d = DateTime(start.year, start.month, start.day + i);
              final items = byDay[d] ?? const <AgendaItem>[];
              final isToday = d == today;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InkWell(
                    onTap: () => onSelect(d),
                    child: Container(
                      color: d == selected ? scheme.secondaryContainer : null,
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                      child: Text(
                        _capitalize(
                              DateFormat("EEEE, d/M", 'pt_BR').format(d),
                            ) +
                            (isToday ? ' · hoje' : ''),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: isToday ? scheme.primary : null,
                        ),
                      ),
                    ),
                  ),
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                      child: Text(
                        '—',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  for (final item in items)
                    AgendaItemTile(
                      item: item,
                      onTap: () => onOpen(item),
                      onToggle: item is TaskOccurrence
                          ? (v) => onToggle(item, v)
                          : null,
                    ),
                  const Divider(height: 1),
                ],
              );
            },
          ),
      ],
    );
  }
}
