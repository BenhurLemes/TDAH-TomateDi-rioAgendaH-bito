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
- Visual: tema único escuro (azul quase preto, texto sem branco puro) em `lib/ui/app_theme.dart` (`AppColors`, escala `Space` 4/8/12/16/24/32, `Radii`, `buildAppTheme`). Telas usam as cores do `ColorScheme` e os tokens, nada de cor solta; componentes comuns (`EmptyState`, `SectionLabel`, `DeleteSwipeBackground`) em `lib/ui/widgets.dart`. Listas em cartões arredondados.
- Ao mudar o schema: aumente `schemaVersion` e escreva a migração em `AppDatabase.migration`. Nunca apague dados do usuário.
- Repositórios recebem `clock` para testes com data fixa; testes usam `NativeDatabase.memory()`.
- Repetição (rotina) é `Recurrence` em `lib/data/recurrence.dart`, salva como texto. Eventos repetidos geram ocorrências na hora de mostrar (nada é duplicado no banco); "apagar só este dia" vai em `EventExceptions`. Task de rotina: ao concluir, nasce uma task nova na próxima data (`repeatedFromId` aponta para a anterior).
- Subtasks: `Tasks.parentId` aponta para a task "mãe" (sem chave estrangeira; vale qualquer nível). Subtask é task completa (data, tags, pomodoro, avisos, rotina). Concluir a mãe conclui as pendentes com a mesma hora (desfazer volta só essas); apagar a mãe apaga as subtasks pelo repositório (cada uma com marca de apagado) e `restore` traz todas; rotina da mãe copia as subtasks pendentes para a próxima. Na sincronização vai como `parent` (syncId da mãe); arquivo sem o campo mantém a ligação local.
- Em `testWidgets`, leituras diretas do banco precisam de `tester.runAsync`.
- Sincronização (`lib/data/sync_repository.dart`): cada aparelho grava só a sua cópia (JSON com tudo) e junta as dos outros por `syncId` (vale o `updatedAt` mais recente). O meio de troca é um `SyncTransport`: a nuvem `CloudAccount` (`lib/data/cloud_account.dart`, Supabase grátis via API REST, sem SDK; uma linha por aparelho na tabela `tdah_sync` com RLS por usuário; SQL em `supabaseSetupSql`; URL, chave pública e refresh token ficam em `Settings`, nunca no repositório) ou a pasta `FolderTransport` (`TDAH-sync/<aparelho>.json`, Syncthing). Entrar na nuvem desliga a pasta e vice-versa. Por isso: apagar task/evento/entrada do diário/tag sempre pelo repositório, e trocar tags de um item por `TagRepository.setTags` (atualiza o `updatedAt` do item) (deixa marca em `SyncTombstones`), "desfazer" usa `unmarkDeleted`, e mudar dias pulados atualiza o `updatedAt` do evento. Tabela nova que deva sincronizar precisa de `syncId` e entrar no JSON.

## Roadmap
task list ✓ → agenda/calendário ✓ (eventos repetidos + tasks com `dueAt`) → sincronização por pasta ✓ → diário ✓ (`DiaryEntries`, salva sozinho ao digitar) → tags ✓ (`TagRepository`, `TagScope` acima do `MaterialApp`; editores usam `ItemTagsMixin`) → pomodoro ✓ (`PomodoroController` em `PomodoroScope` acima do `MaterialApp`; guarda só a hora em que a fase termina e "alcança" o relógio ao voltar; blocos somam em `completedPomodoros`; tempos e estado ficam em `Settings`, só no aparelho) → notificações ✓ (`NotificationController` + `ReminderRepository`: refaz a lista de avisos dos próximos 14 dias quando tasks/eventos/pomodoro mudam e entrega só a diferença ao `SystemNotifier`; Android e Windows agendam no sistema e avisam com o app fechado, Linux usa `Timer` e só avisa com o app rodando, por isso lá fechar a janela só esconde o app na bandeja (`lib/features/tray/`, `tray_manager`/`window_manager`, nativo só no Linux via `hooks.user_defines`; `--bandeja` começa escondido; o runner GTK é de instância única); ajustes em `Settings`, só no aparelho). → atualização ✓ (`lib/features/update/`: na main o CI publica a Release `v1.0.<run_number>` com `tdah-android.apk`, `tdah-windows.zip` e `tdah-linux.tar.gz`; o app compara com `APP_BUILD` (`--dart-define`, 0 fora do CI) e se atualiza: Android abre o instalador (canal `tdah/atualizacao` + FileProvider), Windows/Linux trocam os arquivos na mesma pasta por um script que espera o app fechar e reabre; APK assinado com a chave fixa dos segredos `ANDROID_KEYSTORE_*`).
