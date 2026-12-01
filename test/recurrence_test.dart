import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/data/recurrence.dart';

void main() {
  List<DateTime> occ(
    Recurrence r,
    DateTime anchor,
    DateTime from,
    DateTime to,
  ) => r.occurrences(anchor, from: from, to: to).toList();

  test('diária a cada 2 dias, mantendo o horário', () {
    final r = Recurrence(frequency: RepeatFrequency.diaria, interval: 2);
    final a = DateTime(2026, 12, 1, 7, 30);
    expect(occ(r, a, DateTime(2026, 12, 4), DateTime(2026, 12, 10)), [
      DateTime(2026, 12, 5, 7, 30),
      DateTime(2026, 12, 7, 7, 30),
      DateTime(2026, 12, 9, 7, 30),
    ]);
  });

  test('semanal em seg/qua/sex não volta antes da âncora', () {
    final r = Recurrence(
      frequency: RepeatFrequency.semanal,
      weekdays: {1, 3, 5},
    );
    // 2/12/2026 é quarta.
    final a = DateTime(2026, 12, 2, 18);
    expect(occ(r, a, DateTime(2026, 11, 30), DateTime(2026, 12, 8)), [
      DateTime(2026, 12, 2, 18),
      DateTime(2026, 12, 4, 18),
      DateTime(2026, 12, 7, 18),
    ]);
  });

  test('semanal sem dias escolhidos usa o dia da âncora; a cada 2 semanas', () {
    final r = Recurrence(frequency: RepeatFrequency.semanal, interval: 2);
    final a = DateTime(2026, 12, 1); // terça
    expect(occ(r, a, DateTime(2027, 1, 1), DateTime(2027, 2, 1)), [
      DateTime(2027, 1, 12),
      DateTime(2027, 1, 26),
    ]);
  });

  test('mensal no dia 31 cai no último dia dos meses curtos', () {
    final r = Recurrence(frequency: RepeatFrequency.mensal);
    final a = DateTime(2027, 1, 31, 9);
    expect(occ(r, a, DateTime(2027, 1, 1), DateTime(2027, 5, 1)), [
      DateTime(2027, 1, 31, 9),
      DateTime(2027, 2, 28, 9),
      DateTime(2027, 3, 31, 9),
      DateTime(2027, 4, 30, 9),
    ]);
  });

  test('anual e "até" inclusivo', () {
    final r = Recurrence(
      frequency: RepeatFrequency.anual,
      until: DateTime(2029, 3, 10),
    );
    final a = DateTime(2026, 3, 10);
    expect(occ(r, a, DateTime(2020), DateTime(2040)), [
      DateTime(2026, 3, 10),
      DateTime(2027, 3, 10),
      DateTime(2028, 3, 10),
      DateTime(2029, 3, 10),
    ]);
  });

  test('pular para longe da âncora dá o mesmo resultado', () {
    final r = Recurrence(
      frequency: RepeatFrequency.semanal,
      interval: 3,
      weekdays: {2, 6},
    );
    final a = DateTime(2025, 1, 7, 10);
    final all = occ(r, a, DateTime(2025), DateTime(2028));
    final window = occ(r, a, DateTime(2027, 5, 1), DateTime(2027, 7, 1));
    expect(
      window,
      all
          .where(
            (d) =>
                !d.isBefore(DateTime(2027, 5, 1)) &&
                d.isBefore(DateTime(2027, 7, 1)),
          )
          .toList(),
    );
    expect(window, isNotEmpty);
  });

  test('nextAfter e fim da regra', () {
    final r = Recurrence(
      frequency: RepeatFrequency.semanal,
      weekdays: {1, 4},
      until: DateTime(2026, 12, 10),
    );
    final a = DateTime(2026, 11, 30, 8); // segunda
    expect(r.nextAfter(a, a), DateTime(2026, 12, 3, 8));
    expect(r.nextAfter(a, DateTime(2026, 12, 7)), DateTime(2026, 12, 10, 8));
    expect(r.nextAfter(a, DateTime(2026, 12, 10)), isNull);
  });

  test('codifica, decodifica e descreve', () {
    final r = Recurrence(
      frequency: RepeatFrequency.semanal,
      interval: 2,
      weekdays: {5, 1},
      until: DateTime(2027, 1, 31),
    );
    expect(r.encode(), 'f=semanal;i=2;d=1,5;u=2027-01-31');
    expect(Recurrence.decode(r.encode()), r);
    expect(r.describe(), 'A cada 2 semanas (seg, sex) até 31/1/2027');
    expect(
      Recurrence(frequency: RepeatFrequency.mensal).describe(),
      'Todo mês',
    );
  });
}
