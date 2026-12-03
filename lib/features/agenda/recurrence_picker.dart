import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/recurrence.dart';
import '../../ui/app_theme.dart';

/// Chip "Não repete" / "Toda semana (seg, qua)" com atalhos de rotina e um
/// "Personalizar…". Usado no editor de eventos e no de tasks.
class RecurrenceChip extends StatelessWidget {
  const RecurrenceChip({
    super.key,
    required this.value,
    required this.anchor,
    required this.onChanged,
    this.enabled = true,
  });

  final Recurrence? value;

  /// Data de início: define o dia da semana/mês dos atalhos.
  final DateTime anchor;
  final ValueChanged<Recurrence?> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final wd = Recurrence.weekdayShort[anchor.weekday];
    final presets = <(String, Recurrence?)>[
      ('Não repete', null),
      ('Todo dia', Recurrence(frequency: RepeatFrequency.diaria)),
      ('Dias úteis (seg a sex)', weekdaysRule),
      ('Toda semana ($wd)', Recurrence(frequency: RepeatFrequency.semanal)),
      (
        'Todo mês (dia ${anchor.day})',
        Recurrence(frequency: RepeatFrequency.mensal),
      ),
      (
        'Todo ano (${DateFormat("d 'de' MMM", 'pt_BR').format(anchor)})',
        Recurrence(frequency: RepeatFrequency.anual),
      ),
    ];

    return MenuAnchor(
      menuChildren: [
        for (final (label, rule) in presets)
          MenuItemButton(
            leadingIcon: Icon(rule == value ? Icons.check : null, size: 18),
            onPressed: () => onChanged(rule),
            child: Text(label),
          ),
        const Divider(height: 1),
        MenuItemButton(
          leadingIcon: const Icon(Icons.tune, size: 18),
          onPressed: () async {
            final result = await showRecurrenceDialog(
              context,
              initial: value,
              anchor: anchor,
            );
            if (result != null) onChanged(result.value);
          },
          child: const Text('Personalizar…'),
        ),
      ],
      builder: (context, controller, _) => InputChip(
        avatar: const Icon(Icons.repeat),
        label: Text(value?.describe() ?? 'Não repete'),
        isEnabled: enabled,
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        onDeleted: value == null ? null : () => onChanged(null),
      ),
    );
  }

  static final weekdaysRule = Recurrence(
    frequency: RepeatFrequency.semanal,
    weekdays: {1, 2, 3, 4, 5},
  );
}

/// Abre o diálogo completo. Retorna nulo se cancelar; senão, um registro com
/// a regra escolhida (que pode ser nula = "não repete").
Future<({Recurrence? value})?> showRecurrenceDialog(
  BuildContext context, {
  Recurrence? initial,
  required DateTime anchor,
}) {
  return showDialog<({Recurrence? value})>(
    context: context,
    builder: (_) => _RecurrenceDialog(initial: initial, anchor: anchor),
  );
}

class _RecurrenceDialog extends StatefulWidget {
  const _RecurrenceDialog({required this.initial, required this.anchor});

  final Recurrence? initial;
  final DateTime anchor;

  @override
  State<_RecurrenceDialog> createState() => _RecurrenceDialogState();
}

class _RecurrenceDialogState extends State<_RecurrenceDialog> {
  late RepeatFrequency _freq;
  late int _interval;
  late Set<int> _weekdays;
  DateTime? _until;

  @override
  void initState() {
    super.initState();
    final r = widget.initial;
    _freq = r?.frequency ?? RepeatFrequency.semanal;
    _interval = r?.interval ?? 1;
    _weekdays = {...?r?.weekdays};
    if (_weekdays.isEmpty) _weekdays.add(widget.anchor.weekday);
    _until = r?.until;
  }

  Recurrence get _rule => Recurrence(
    frequency: _freq,
    interval: _interval,
    weekdays: _freq == RepeatFrequency.semanal ? _weekdays : const {},
    until: _until,
  );

  Future<void> _pickUntil() async {
    final a = widget.anchor;
    final picked = await showDatePicker(
      context: context,
      initialDate: _until ?? DateTime(a.year, a.month + 1, a.day),
      firstDate: DateTime(a.year, a.month, a.day),
      lastDate: DateTime(a.year + 10),
      helpText: 'Repetir até',
    );
    if (picked != null) setState(() => _until = picked);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Repetir'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Text('A cada'),
                IconButton(
                  tooltip: 'Menos',
                  onPressed: _interval > 1
                      ? () => setState(() => _interval--)
                      : null,
                  icon: const Icon(Icons.remove),
                ),
                Text('$_interval', style: theme.textTheme.titleMedium),
                IconButton(
                  tooltip: 'Mais',
                  onPressed: _interval < 99
                      ? () => setState(() => _interval++)
                      : null,
                  icon: const Icon(Icons.add),
                ),
                const SizedBox(width: 4),
                DropdownButton<RepeatFrequency>(
                  value: _freq,
                  items: [
                    for (final f in RepeatFrequency.values)
                      DropdownMenuItem(
                        value: f,
                        child: Text(_interval == 1 ? f.singular : f.plural),
                      ),
                  ],
                  onChanged: (f) => setState(() => _freq = f!),
                ),
              ],
            ),
            if (_freq == RepeatFrequency.semanal) ...[
              const SizedBox(height: 8),
              Text('Nos dias', style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final d in const [1, 2, 3, 4, 5, 6, 7])
                    FilterChip(
                      label: Text(Recurrence.weekdayShort[d]!),
                      selected: _weekdays.contains(d),
                      showCheckmark: false,
                      selectedColor: theme.colorScheme.primaryFill,
                      labelStyle: TextStyle(
                        color: _weekdays.contains(d)
                            ? theme.colorScheme.onPrimary
                            : null,
                      ),
                      onSelected: (on) => setState(() {
                        if (on) {
                          _weekdays.add(d);
                        } else if (_weekdays.length > 1) {
                          _weekdays.remove(d);
                        }
                      }),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            Text('Termina', style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            InputChip(
              avatar: const Icon(Icons.event_busy),
              label: Text(
                _until == null
                    ? 'Nunca'
                    : 'Em ${DateFormat('d/M/y', 'pt_BR').format(_until!)}',
              ),
              onPressed: _pickUntil,
              onDeleted: _until == null
                  ? null
                  : () => setState(() => _until = null),
            ),
            const SizedBox(height: 16),
            Text(
              _rule.describe(),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (value: _rule)),
          child: const Text('OK'),
        ),
      ],
    );
  }
}
