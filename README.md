# TDAH 🍅

> [!IMPORTANT]
> **Este projeto foi feito com IA.** Todo o código, os testes e a documentação foram
> escritos com o [Claude Code](https://claude.com/claude-code), o agente de programação
> da Anthropic, conversando em português e revisando cada entrega por pull request.

## Por que este projeto existe

Além de ser um app que eu uso no dia a dia, ele é um **laboratório para aprender a
trabalhar com agentes de IA**. O objetivo é praticar:

- **Harness engineering**: montar o ambiente em volta do agente (instruções,
  comandos, testes, CI) para que ele trabalhe sozinho com segurança e qualidade.
- **Skills**: pacotes de instruções reutilizáveis para tarefas que se repetem.
- **Agents e subagentes**: dividir o trabalho entre agentes, cada um com seu papel
  e contexto, coordenados por uma sessão principal.
- **Spec-driven development**: descrever primeiro o que deve ser feito (regras,
  arquitetura, roadmap) e deixar o agente implementar a partir dessa especificação.

O arquivo [`CLAUDE.md`](CLAUDE.md) é o coração disso: guarda as regras de
arquitetura, os comandos e o roadmap que o agente segue a cada mudança.

## Sobre o app

App pessoal de produtividade: tasks, agenda, diário, pomodoro e tags.
Feito em **Flutter** para rodar no **Android**, **Windows** e **Linux (CachyOS)**,
com os dados salvos no próprio aparelho (SQLite). Sem servidor e sem custo.

## O que já funciona

**Task list**
- Abas **Hoje** (inclui atrasadas, com contador), **Próximas**, **Todas** e **Feitas**.
- Barra de criação rápida: digite e aperte Enter. Na aba Hoje a task já nasce para hoje.
- Editor completo (botão ⚙ da barra ou tocando numa task): notas, data, horário,
  prioridade e pomodoros estimados.
- Concluir com o checkbox, apagar arrastando para a esquerda, e **Desfazer** nos dois.

## Próximos passos

Agenda/calendário · notificações · pomodoro · tags · diário.
O banco já tem as tabelas de tags e as tasks têm data e pomodoros para isso.

## Como rodar

Instale o [Flutter](https://docs.flutter.dev/get-started/install) (canal stable) e:

```bash
flutter pub get
flutter run -d linux      # CachyOS
flutter run -d windows    # Windows
flutter run               # celular Android conectado via USB
```

No CachyOS: `sudo pacman -S flutter-bin clang cmake ninja gtk3` (ou instale pelo site).

### Baixar pronto (sem instalar o Flutter)

Cada push na `main` gera os instaláveis na aba **Actions** do GitHub
(artefatos `tdah-app-android`, `tdah-app-linux`, `tdah-app-windows`).
No celular, instale o `.apk` permitindo "fontes desconhecidas".

## Desenvolvimento

```bash
dart run build_runner build   # depois de mudar lib/data/database.dart
flutter analyze
flutter test
```

Estrutura:

```
lib/
  main.dart                 abre o banco e inicia o app
  app.dart                  tema, idioma (pt-BR) e tela inicial
  data/
    database.dart           tabelas (drift): tasks, tags, task_tags
    task_repository.dart    consultas e ações das tasks
  features/tasks/           telas da task list
test/                       testes do repositório e da tela
```
