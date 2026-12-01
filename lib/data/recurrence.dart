import 'package:drift/drift.dart';

/// De quanto em quanto tempo algo se repete.
enum RepeatFrequency {
  diaria('dia', 'dias'),
  semanal('semana', 'semanas'),
  mensal('mês', 'meses'),
  anual('ano', 'anos');

  const RepeatFrequency(this.singular, this.plural);
  final String singular;
  final String plural;
}

/// Regra de repetição de um evento ou task (a "rotina").
///
/// A data de início (a âncora) fica no próprio evento/task; a regra só diz
/// como gerar as próximas ocorrências a partir dela.
///
/// - [interval]: a cada N dias/semanas/meses/anos.
/// - [weekdays]: só para [RepeatFrequency.semanal]; dias da semana no padrão
///   do Dart (1 = segunda … 7 = domingo). Vazio = o dia da semana da âncora.
/// - [until]: último dia (inclusive) em que pode haver ocorrência.
///
/// Mensal/anual: se o dia não existe no mês (ex.: 31 em abril, 29/2), a
/// ocorrência cai no último dia do mês, para a rotina nunca "sumir".
class Recurrence {
  Recurrence({
    required this.frequency,
    this.interval = 1,
    Set<int> weekdays = const {},
    DateTime? until,
  }) : assert(interval >= 1),
       weekdays = Set.unmodifiable(weekdays),
       until = until == null ? null : _day(until);

  final RepeatFrequency frequency;
  final int interval;
  final Set<int> weekdays;
  final DateTime? until;

  Recurrence copyWith({
    RepeatFrequency? frequency,
    int? interval,
    Set<int>? weekdays,
    DateTime? Function()? until,
  }) => Recurrence(
    frequency: frequency ?? this.frequency,
    interval: interval ?? this.interval,
    weekdays: weekdays ?? this.weekdays,
    until: until == null ? this.until : until(),
  );

  /// Dias da semana efetivos para uma âncora.
  Set<int> _weekdaysFor(DateTime anchor) =>
      weekdays.isEmpty ? {anchor.weekday} : weekdays;

  /// Ocorrências que começam em `[from, to)`, em ordem.
  ///
  /// A primeira ocorrência possível é a própria [anchor] (se ela fizer parte
  /// da regra). O horário de todas é o da âncora.
  Iterable<DateTime> occurrences(
    DateTime anchor, {
    required DateTime from,
    required DateTime to,
  }) sync* {
    final anchorDay = _day(anchor);
    // Último instante permitido pelo "até".
    final limit = until == null
        ? to
        : _minDate(to, DateTime(until!.year, until!.month, until!.day + 1));
    if (!limit.isAfter(anchorDay)) return;

    // Pula direto para perto de `from` em vez de andar desde a âncora.
    final fromDay = _day(from);
    switch (frequency) {
      case RepeatFrequency.diaria:
        var n = 0;
        if (fromDay.isAfter(anchorDay)) {
          n = _daysBetween(anchorDay, fromDay) ~/ interval - 1;
          if (n < 0) n = 0;
        }
        while (true) {
          final d = _at(
            anchor,
            anchorDay.year,
            anchorDay.month,
            anchorDay.day + n * interval,
          );
          if (!d.isBefore(limit)) return;
          if (!d.isBefore(from)) yield d;
          n++;
        }

      case RepeatFrequency.semanal:
        final days = _weekdaysFor(anchor).toList()..sort();
        // Semanas contadas a partir da segunda-feira da semana da âncora.
        final week0 = DateTime(
          anchorDay.year,
          anchorDay.month,
          anchorDay.day - (anchorDay.weekday - 1),
        );
        var w = 0;
        if (fromDay.isAfter(week0)) {
          w = (_daysBetween(week0, fromDay) ~/ 7) ~/ interval - 1;
          if (w < 0) w = 0;
        }
        while (true) {
          final weekStart = DateTime(
            week0.year,
            week0.month,
            week0.day + w * interval * 7,
          );
          if (!weekStart.isBefore(limit)) return;
          for (final wd in days) {
            final d = _at(
              anchor,
              weekStart.year,
              weekStart.month,
              weekStart.day + wd - 1,
            );
            if (d.isBefore(anchorDay) || _day(d).isBefore(anchorDay)) continue;
            if (!d.isBefore(limit)) return;
            if (!d.isBefore(from)) yield d;
          }
          w++;
        }

      case RepeatFrequency.mensal:
      case RepeatFrequency.anual:
        final step = frequency == RepeatFrequency.mensal
            ? interval
            : interval * 12;
        final anchorMonth = anchorDay.year * 12 + anchorDay.month - 1;
        var n = 0;
        if (fromDay.isAfter(anchorDay)) {
          final fromMonth = fromDay.year * 12 + fromDay.month - 1;
          n = (fromMonth - anchorMonth) ~/ step - 1;
          if (n < 0) n = 0;
        }
        while (true) {
          final m = anchorMonth + n * step;
          final year = m ~/ 12;
          final month = m % 12 + 1;
          final day = _clampDay(year, month, anchorDay.day);
          final d = _at(anchor, year, month, day);
          if (!d.isBefore(limit)) return;
          if (!d.isBefore(from)) yield d;
          n++;
        }
    }
  }

  /// Primeira ocorrência estritamente depois do dia de [after]
  /// (usada ao concluir uma task que se repete). Nulo se a regra acabou.
  DateTime? nextAfter(DateTime anchor, DateTime after) {
    final from = DateTime(after.year, after.month, after.day + 1);
    // Um ano e pouco basta para qualquer regra; anual com intervalo grande
    // precisa de mais.
    final years = frequency == RepeatFrequency.anual ? interval + 1 : 2;
    final to = DateTime(from.year + years, from.month, from.day + 1);
    for (final d in occurrences(anchor, from: from, to: to)) {
      return d;
    }
    return null;
  }

  /// Texto curto para a interface: "Toda semana (seg, qua)", "A cada 2 meses".
  String describe() {
    final base = interval == 1
        ? switch (frequency) {
            RepeatFrequency.diaria => 'Todo dia',
            RepeatFrequency.semanal => 'Toda semana',
            RepeatFrequency.mensal => 'Todo mês',
            RepeatFrequency.anual => 'Todo ano',
          }
        : 'A cada $interval ${frequency.plural}';
    final parts = <String>[base];
    if (frequency == RepeatFrequency.semanal && weekdays.isNotEmpty) {
      final sorted = weekdays.toList()..sort();
      parts.add('(${sorted.map((d) => weekdayShort[d]).join(', ')})');
    }
    if (until != null) {
      final u = until!;
      parts.add('até ${u.day}/${u.month}/${u.year}');
    }
    return parts.join(' ');
  }

  /// Formato salvo no banco: `f=semanal;i=1;d=1,3,5;u=2027-01-31`.
  String encode() {
    final parts = ['f=${frequency.name}', 'i=$interval'];
    if (weekdays.isNotEmpty) {
      parts.add('d=${(weekdays.toList()..sort()).join(',')}');
    }
    if (until != null) {
      final u = until!;
      parts.add(
        'u=${u.year.toString().padLeft(4, '0')}-'
        '${u.month.toString().padLeft(2, '0')}-'
        '${u.day.toString().padLeft(2, '0')}',
      );
    }
    return parts.join(';');
  }

  static Recurrence decode(String s) {
    final map = <String, String>{};
    for (final part in s.split(';')) {
      final i = part.indexOf('=');
      if (i > 0) map[part.substring(0, i)] = part.substring(i + 1);
    }
    final freq = RepeatFrequency.values.firstWhere(
      (f) => f.name == map['f'],
      orElse: () => RepeatFrequency.semanal,
    );
    final days = (map['d'] ?? '')
        .split(',')
        .where((x) => x.isNotEmpty)
        .map(int.parse)
        .where((d) => d >= 1 && d <= 7)
        .toSet();
    final u = map['u'];
    return Recurrence(
      frequency: freq,
      interval: int.tryParse(map['i'] ?? '') ?? 1,
      weekdays: days,
      until: u == null ? null : DateTime.parse(u),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Recurrence && other.encode() == encode();

  @override
  int get hashCode => encode().hashCode;

  @override
  String toString() => 'Recurrence(${encode()})';

  static const weekdayShort = {
    1: 'seg',
    2: 'ter',
    3: 'qua',
    4: 'qui',
    5: 'sex',
    6: 'sáb',
    7: 'dom',
  };
}

/// Salva [Recurrence] numa coluna de texto.
class RecurrenceConverter extends TypeConverter<Recurrence, String> {
  const RecurrenceConverter();

  @override
  Recurrence fromSql(String fromDb) => Recurrence.decode(fromDb);

  @override
  String toSql(Recurrence value) => value.encode();
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

DateTime _minDate(DateTime a, DateTime b) => a.isBefore(b) ? a : b;

/// Mesmo horário da âncora em outro dia (construído por campos, imune a
/// horário de verão).
DateTime _at(DateTime anchor, int y, int m, int d) =>
    DateTime(y, m, d, anchor.hour, anchor.minute);

/// Diferença em dias de calendário (UTC evita erro com horário de verão).
int _daysBetween(DateTime a, DateTime b) => DateTime.utc(
  b.year,
  b.month,
  b.day,
).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

int _clampDay(int year, int month, int day) {
  final last = DateTime(year, month + 1, 0).day;
  return day > last ? last : day;
}
