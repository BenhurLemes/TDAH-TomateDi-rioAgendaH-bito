import 'package:material_ui/material_ui.dart';

import '../../data/board_repository.dart';
import '../../ui/app_theme.dart';
import '../../ui/widgets.dart';
import 'board_widgets.dart';
import 'boards_page.dart';
import 'card_page.dart';
import 'labels_sheet.dart';

Future<void> openBoard(BuildContext context, BoardRepository repo, int id) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BoardPage(repo: repo, boardId: id),
      ),
    );

/// Cartão sendo arrastado.
class _Drag {
  const _Drag(this.summary);
  final CardSummary summary;
  int get cardId => summary.card.id;
  int get listId => summary.card.listId;
}

/// Um quadro aberto: colunas lado a lado, cartões arrastáveis entre elas.
class BoardPage extends StatefulWidget {
  const BoardPage({super.key, required this.repo, required this.boardId});

  final BoardRepository repo;
  final int boardId;

  @override
  State<BoardPage> createState() => _BoardPageState();
}

class _BoardPageState extends State<BoardPage> {
  final _scroll = ScrollController();
  late final Stream<BoardView?> _stream = widget.repo.watchBoard(
    widget.boardId,
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Arrastando perto da borda da tela: rola o quadro para o lado.
  void _autoScroll(Offset global) {
    if (!_scroll.hasClients) return;
    final width = MediaQuery.sizeOf(context).width;
    const edge = 56.0;
    double delta = 0;
    if (global.dx < edge) delta = -14;
    if (global.dx > width - edge) delta = 14;
    if (delta == 0) return;
    final p = _scroll.position;
    _scroll.jumpTo((p.pixels + delta).clamp(0, p.maxScrollExtent));
  }

  Future<void> _editBoard(BoardView view) async {
    final r = await showBoardDialog(context, board: view.board);
    if (r == null) return;
    await widget.repo.updateBoard(view.board.id, name: r.$1, color: r.$2);
  }

  Future<void> _deleteBoard(BoardView view) async {
    final n = view.columns.fold<int>(0, (s, c) => s + c.cards.length);
    final ok = await confirmDelete(
      context,
      title: 'Apagar o quadro?',
      message:
          '"${view.board.name}" e ${n == 1 ? 'o cartão' : 'os $n cartões'} '
          'dele (com checklists, comentários e anexos) serão apagados em '
          'todos os aparelhos.',
    );
    if (!ok) return;
    await widget.repo.deleteBoard(view.board.id);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _addList() async {
    final name = await askName(
      context,
      title: 'Nova lista',
      hint: 'Ex.: Revisão',
      confirm: 'Criar',
    );
    if (name == null) return;
    await widget.repo.addList(widget.boardId, name);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<BoardView?>(
      stream: _stream,
      builder: (context, snap) {
        final view = snap.data;
        if (view == null) {
          return Scaffold(
            appBar: AppBar(),
            body: snap.connectionState == ConnectionState.waiting
                ? const SizedBox.shrink()
                : const EmptyState(
                    icon: Icons.view_kanban_outlined,
                    title: 'Este quadro foi apagado.',
                  ),
          );
        }
        final color = Color(view.board.color);
        final scheme = Theme.of(context).colorScheme;
        final width = MediaQuery.sizeOf(context).width;
        final columnWidth = width < 600 ? width * 0.84 : 300.0;
        return Scaffold(
          appBar: AppBar(
            title: Text(view.board.name),
            flexibleSpace: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    color.withValues(alpha: 0.35),
                    color.withValues(alpha: 0.05),
                  ],
                ),
              ),
            ),
            actions: [
              IconButton(
                tooltip: 'Etiquetas do quadro',
                icon: const Icon(Icons.label_outline),
                onPressed: () =>
                    showLabelsManager(context, widget.repo, view.board.id),
              ),
              PopupMenuButton<String>(
                tooltip: 'Mais',
                onSelected: (v) => switch (v) {
                  'lista' => _addList(),
                  'editar' => _editBoard(view),
                  'apagar' => _deleteBoard(view),
                  _ => null,
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'lista', child: Text('Nova lista')),
                  PopupMenuItem(
                    value: 'editar',
                    child: Text('Nome e cor do quadro'),
                  ),
                  PopupMenuItem(value: 'apagar', child: Text('Apagar quadro')),
                ],
              ),
            ],
          ),
          body: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [color.withValues(alpha: 0.08), scheme.surface],
              ),
            ),
            child: ListView(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              padding: withSystemBottom(
                context,
                const EdgeInsets.fromLTRB(
                  Space.md,
                  Space.md,
                  Space.md,
                  Space.md,
                ),
              ),
              children: [
                for (final (i, column) in view.columns.indexed)
                  _ColumnView(
                    key: ValueKey(column.list.id),
                    repo: widget.repo,
                    column: column,
                    width: columnWidth,
                    canMoveLeft: i > 0,
                    canMoveRight: i < view.columns.length - 1,
                    index: i,
                    onDragUpdate: _autoScroll,
                  ),
                SizedBox(
                  width: columnWidth,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: OutlinedButton.icon(
                      onPressed: _addList,
                      icon: const Icon(Icons.add),
                      label: const Text('Adicionar lista'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Uma coluna: cabeçalho, cartões e "Adicionar cartão".
class _ColumnView extends StatefulWidget {
  const _ColumnView({
    super.key,
    required this.repo,
    required this.column,
    required this.width,
    required this.index,
    required this.canMoveLeft,
    required this.canMoveRight,
    required this.onDragUpdate,
  });

  final BoardRepository repo;
  final BoardColumn column;
  final double width;
  final int index;
  final bool canMoveLeft;
  final bool canMoveRight;
  final ValueChanged<Offset> onDragUpdate;

  @override
  State<_ColumnView> createState() => _ColumnViewState();
}

class _ColumnViewState extends State<_ColumnView> {
  /// Onde o cartão arrastado vai cair (índice na coluna), para mostrar o
  /// espaço vazio.
  int? _hover;
  bool _adding = false;
  final _newCard = TextEditingController();
  final _newCardFocus = FocusNode();

  int get _listId => widget.column.list.id;

  @override
  void dispose() {
    _newCard.dispose();
    _newCardFocus.dispose();
    super.dispose();
  }

  Future<void> _drop(_Drag d, int index) async {
    setState(() => _hover = null);
    var target = index;
    if (d.listId == _listId) {
      final from = widget.column.cards.indexWhere((c) => c.card.id == d.cardId);
      if (from >= 0 && from < index) target--;
      if (from == target) return;
    }
    await widget.repo.moveCard(d.cardId, _listId, target);
  }

  Future<void> _submitNewCard() async {
    final title = _newCard.text.trim();
    if (title.isEmpty) {
      setState(() => _adding = false);
      return;
    }
    _newCard.clear();
    await widget.repo.addCard(_listId, title);
    _newCardFocus.requestFocus();
  }

  Future<void> _rename() async {
    final name = await askName(
      context,
      title: 'Renomear lista',
      initial: widget.column.list.name,
    );
    if (name != null) await widget.repo.renameList(_listId, name);
  }

  Future<void> _delete() async {
    final n = widget.column.cards.length;
    final ok = await confirmDelete(
      context,
      title: 'Apagar a lista?',
      message: n == 0
          ? '"${widget.column.list.name}" está vazia.'
          : '"${widget.column.list.name}" e ${n == 1 ? 'o cartão' : 'os $n cartões'} '
                'dela serão apagados.',
    );
    if (ok) await widget.repo.deleteList(_listId);
  }

  Widget _target(int index, Widget child) => DragTarget<_Drag>(
    onWillAcceptWithDetails: (_) {
      if (_hover != index) setState(() => _hover = index);
      return true;
    },
    onLeave: (_) {
      if (_hover == index) setState(() => _hover = null);
    },
    onAcceptWithDetails: (d) => _drop(d.data, index),
    builder: (context, candidates, _) => child,
  );

  Widget _gap() => Container(
    height: 56,
    margin: const EdgeInsets.only(bottom: Space.sm),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(Radii.md),
      border: Border.all(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.5),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cards = widget.column.cards;
    final mobile =
        theme.platform == TargetPlatform.android ||
        theme.platform == TargetPlatform.iOS;

    Widget draggable(CardSummary s) {
      final tile = CardTile(
        repo: widget.repo,
        summary: s,
        onTap: () => openCard(context, widget.repo, s.card.id),
      );
      final feedback = Material(
        color: Colors.transparent,
        child: Transform.rotate(
          angle: 0.03,
          child: SizedBox(
            width: widget.width - Space.lg,
            child: Material(
              elevation: 8,
              borderRadius: Radii.card,
              color: Colors.transparent,
              child: CardTile(repo: widget.repo, summary: s),
            ),
          ),
        ),
      );
      final ghost = Opacity(opacity: 0.3, child: tile);
      final data = _Drag(s);
      if (mobile) {
        return LongPressDraggable<_Drag>(
          data: data,
          feedback: feedback,
          childWhenDragging: ghost,
          onDragUpdate: (d) => widget.onDragUpdate(d.globalPosition),
          child: tile,
        );
      }
      return Draggable<_Drag>(
        data: data,
        feedback: feedback,
        childWhenDragging: ghost,
        onDragUpdate: (d) => widget.onDragUpdate(d.globalPosition),
        child: tile,
      );
    }

    return Container(
      width: widget.width,
      margin: const EdgeInsets.only(right: Space.md),
      alignment: Alignment.topCenter,
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: Radii.card,
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, 0, 0),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: _rename,
                      borderRadius: BorderRadius.circular(Radii.sm),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: Space.sm),
                        child: Text(
                          widget.column.list.name,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Text(
                    '${cards.length}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Opções da lista',
                    icon: const Icon(Icons.more_horiz),
                    onSelected: (v) => switch (v) {
                      'renomear' => _rename(),
                      'esquerda' => widget.repo.moveList(
                        _listId,
                        widget.index - 1,
                      ),
                      'direita' => widget.repo.moveList(
                        _listId,
                        widget.index + 1,
                      ),
                      'apagar' => _delete(),
                      _ => null,
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'renomear',
                        child: Text('Renomear'),
                      ),
                      if (widget.canMoveLeft)
                        const PopupMenuItem(
                          value: 'esquerda',
                          child: Text('Mover para a esquerda'),
                        ),
                      if (widget.canMoveRight)
                        const PopupMenuItem(
                          value: 'direita',
                          child: Text('Mover para a direita'),
                        ),
                      const PopupMenuItem(
                        value: 'apagar',
                        child: Text('Apagar lista'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                children: [
                  for (final (i, s) in cards.indexed)
                    _target(
                      i,
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_hover == i) _gap(),
                          Padding(
                            padding: const EdgeInsets.only(bottom: Space.sm),
                            child: draggable(s),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            _target(
              cards.length,
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.sm,
                  0,
                  Space.sm,
                  Space.sm,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_hover == cards.length) _gap(),
                    if (_adding)
                      TextField(
                        controller: _newCard,
                        focusNode: _newCardFocus,
                        autofocus: true,
                        maxLength: 300,
                        textCapitalization: TextCapitalization.sentences,
                        textInputAction: TextInputAction.done,
                        decoration: InputDecoration(
                          hintText: 'Título do cartão',
                          counterText: '',
                          suffixIcon: IconButton(
                            tooltip: 'Fechar',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() => _adding = false),
                          ),
                        ),
                        onSubmitted: (_) => _submitNewCard(),
                        onTapOutside: (_) {
                          if (_newCard.text.trim().isEmpty) {
                            setState(() => _adding = false);
                          }
                        },
                      )
                    else
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          alignment: Alignment.centerLeft,
                          foregroundColor: scheme.onSurfaceVariant,
                        ),
                        onPressed: () => setState(() => _adding = true),
                        icon: const Icon(Icons.add),
                        label: const Text('Adicionar cartão'),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Cartão na coluna: capa, etiquetas, título e selos (entrega, checklist,
/// comentários, anexos).
class CardTile extends StatelessWidget {
  const CardTile({
    super.key,
    required this.repo,
    required this.summary,
    this.onTap,
  });

  final BoardRepository repo;
  final CardSummary summary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final card = summary.card;
    final muted = scheme.onSurfaceVariant;

    Widget counter(IconData icon, String text, {Color? color, String? label}) =>
        Semantics(
          label: label,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: color ?? muted),
              const SizedBox(width: 3),
              Text(
                text,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: color ?? muted,
                ),
              ),
            ],
          ),
        );

    final badges = <Widget>[
      if (card.dueAt != null) DueBadge(card: card, done: summary.done),
      if (summary.task != null)
        Icon(
          summary.task!.completedAt != null
              ? Icons.task_alt
              : Icons.check_circle_outline,
          size: 16,
          color: muted,
          semanticLabel: 'Ligado a uma task',
        ),
      if (card.description.trim().isNotEmpty)
        Icon(Icons.notes, size: 16, color: muted, semanticLabel: 'Descrição'),
      if (summary.checkTotal > 0)
        counter(
          Icons.checklist,
          '${summary.checkDone}/${summary.checkTotal}',
          color: summary.checkDone == summary.checkTotal
              ? scheme.success
              : null,
          label: 'Checklist',
        ),
      if (summary.comments > 0)
        counter(
          Icons.chat_bubble_outline,
          '${summary.comments}',
          label: 'Comentários',
        ),
      if (summary.attachments > 0)
        counter(Icons.attach_file, '${summary.attachments}', label: 'Anexos'),
    ];

    final cover = summary.coverImage;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: scheme.surfaceContainerHigh,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (cover != null)
              SizedBox(
                height: 120,
                child: AttachmentImage(repo: repo, attachment: cover),
              )
            else if (card.coverColor != null)
              Container(height: 28, color: Color(card.coverColor!)),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.md,
                Space.sm + 2,
                Space.md,
                Space.sm + 2,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (summary.labels.isNotEmpty) ...[
                    Wrap(
                      spacing: Space.xs,
                      runSpacing: Space.xs,
                      children: [
                        for (final l in summary.labels) LabelChip(label: l),
                      ],
                    ),
                    const SizedBox(height: 6),
                  ],
                  Text(
                    card.title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (badges.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: Space.md,
                      runSpacing: Space.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: badges,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
