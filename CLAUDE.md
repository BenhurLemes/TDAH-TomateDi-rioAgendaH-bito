# CLAUDE.md

App pessoal em Flutter (Android, Windows, Linux). Usuário fala português: textos da
interface, comentários e mensagens em pt-BR.

## Comandos
- `flutter pub get`
- `dart run build_runner build --delete-conflicting-outputs` após mudar tabelas em `lib/data/database.dart` (o `database.g.dart` gerado é commitado).
- `flutter analyze` e `flutter test` antes de commitar.

## Arquitetura
- Material vem de `package:material_ui/material_ui.dart` (não `package:flutter/material.dart`).
- Banco local com drift (SQLite). Telas só acessam dados por repositórios em `lib/data/`.
- Cada função do app vive em `lib/features/<nome>/`.
- Ao mudar o schema: aumente `schemaVersion` e escreva a migração em `AppDatabase.migration`. Nunca apague dados do usuário.
- Repositórios recebem `clock` para testes com data fixa; testes usam `NativeDatabase.memory()`.
- Repetição (rotina) é `Recurrence` em `lib/data/recurrence.dart`, salva como texto. Eventos repetidos geram ocorrências na hora de mostrar (nada é duplicado no banco); "apagar só este dia" vai em `EventExceptions`. Task de rotina: ao concluir, nasce uma task nova na próxima data (`repeatedFromId` aponta para a anterior).
- Em `testWidgets`, leituras diretas do banco precisam de `tester.runAsync`.

## Roadmap
task list ✓ → agenda/calendário ✓ (eventos repetidos + tasks com `dueAt`) → notificações → pomodoro (`estimatedPomodoros`/`completedPomodoros`) → tags (`Tags`/`TaskTags` já existem) → diário.
