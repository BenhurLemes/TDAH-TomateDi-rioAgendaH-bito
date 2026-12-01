import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/task_repository.dart';

void main() {
  late AppDatabase db;
  late TaskRepository repo;
  final now = DateTime(2026, 11, 30, 15, 0);

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = TaskRepository(db, clock: () => now);
  });

  tearDown(() => db.close());

  Future<List<String>> titles(TaskFilter f) async =>
      (await repo.watch(f).first).map((t) => t.title).toList();

  test('separa as tasks nas abas Hoje, Próximas e Todas', () async {
    await repo.add(title: 'atrasada', dueAt: DateTime(2026, 11, 28));
    await repo.add(
      title: 'hoje',
      dueAt: DateTime(2026, 11, 30, 18),
      dueHasTime: true,
    );
    await repo.add(title: 'amanhã', dueAt: DateTime(2026, 12, 1));
    await repo.add(title: 'sem data');

    expect(await titles(TaskFilter.hoje), ['atrasada', 'hoje']);
    expect(await titles(TaskFilter.proximas), ['amanhã']);
    expect(await titles(TaskFilter.pendentes), [
      'atrasada',
      'hoje',
      'amanhã',
      'sem data',
    ]);
    expect(await repo.watchTodayCount().first, 2);
  });

  test('concluir move a task para Feitas e desfazer traz de volta', () async {
    final id = await repo.add(title: 'lavar louça', dueAt: now);

    await repo.setDone(id, true);
    expect(await titles(TaskFilter.hoje), isEmpty);
    expect(await titles(TaskFilter.concluidas), ['lavar louça']);
    expect((await repo.getById(id))!.completedAt, now);

    await repo.setDone(id, false);
    expect(await titles(TaskFilter.hoje), ['lavar louça']);
  });

  test('alta prioridade vem primeiro no mesmo dia', () async {
    final day = DateTime(2026, 11, 30);
    await repo.add(title: 'normal', dueAt: day);
    await repo.add(title: 'urgente', dueAt: day, priority: TaskPriority.alta);
    expect(await titles(TaskFilter.hoje), ['urgente', 'normal']);
  });

  test('sem horário guarda só o dia; notas vazias viram nulo', () async {
    final id = await repo.add(
      title: '  ir ao médico  ',
      notes: '   ',
      dueAt: DateTime(2026, 12, 5, 9, 45),
    );
    final t = (await repo.getById(id))!;
    expect(t.title, 'ir ao médico');
    expect(t.notes, isNull);
    expect(t.dueAt, DateTime(2026, 12, 5));
    expect(t.dueHasTime, isFalse);
  });

  test('salvar edição e apagar com desfazer', () async {
    final id = await repo.add(title: 'estudar', estimatedPomodoros: 2);
    final t = (await repo.getById(id))!;

    await repo.save(
      t.copyWith(title: 'estudar Flutter', estimatedPomodoros: 4),
    );
    final edited = (await repo.getById(id))!;
    expect(edited.title, 'estudar Flutter');
    expect(edited.estimatedPomodoros, 4);

    await repo.delete(id);
    expect(await repo.getById(id), isNull);

    await repo.restore(edited);
    expect((await repo.getById(id))!.title, 'estudar Flutter');
  });
}
