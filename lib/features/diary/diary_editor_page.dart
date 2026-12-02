import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/diary_repository.dart';
import 'emotion_widgets.dart';

/// O que o editor devolve para a lista.
sealed class DiaryEditorResult {
  const DiaryEditorResult();
}

/// A entrada foi apagada no editor (a lista oferece "Desfazer").
class DiaryEntryDeleted extends DiaryEditorResult {
  const DiaryEntryDeleted(this.entry, {this.emotionIds = const []});
  final DiaryEntry entry;

  /// Emoções que a página tinha (voltam com o "Desfazer").
  final List<int> emotionIds;
}

/// Editor de uma entrada, em tela cheia, como um bloco de notas.
///
/// Salva sozinho enquanto você escreve e ao sair; não há botão "Salvar".
class DiaryEditorPage extends StatefulWidget {
  const DiaryEditorPage({
    super.key,
    required this.repo,
    required this.entryId,
    this.isNew = false,
  });

  final DiaryRepository repo;
  final int entryId;

  /// Entrada recém-criada: se sair sem escrever nada, ela é descartada.
  final bool isNew;

  @override
  State<DiaryEditorPage> createState() => _DiaryEditorPageState();
}

class _DiaryEditorPageState extends State<DiaryEditorPage> {
  final _controller = TextEditingController();
  Set<int> _emotionIds = {};
  DateTime? _writtenAt;
  bool _loaded = false;
  bool _dirty = false;
  bool _deleted = false;
  Timer? _debounce;

  static const _saveDelay = Duration(milliseconds: 800);

  /// As emoções valem na hora (como o texto).
  void _changeEmotions(Set<int> ids) {
    setState(() => _emotionIds = ids);
    widget.repo.emotions.setFor(widget.entryId, ids);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final entry = await widget.repo.getById(widget.entryId);
    final emotions = await widget.repo.emotions.of(widget.entryId);
    if (!mounted) return;
    setState(() {
      _emotionIds = {for (final e in emotions) e.id};
      _controller.text = entry?.body ?? '';
      _writtenAt = entry?.writtenAt ?? DateTime.now();
      _loaded = true;
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    if (!_deleted) {
      // Termina de salvar mesmo com a tela já fechada.
      final repo = widget.repo;
      final id = widget.entryId;
      final isNew = widget.isNew;
      _flush().then((_) {
        if (isNew) return repo.discardIfEmpty(id);
      });
    }
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String _) {
    if (!_dirty) setState(() => _dirty = true);
    _debounce?.cancel();
    _debounce = Timer(_saveDelay, _flush);
  }

  Future<void> _flush() async {
    _debounce?.cancel();
    if (!_loaded) return;
    final body = _controller.text;
    await widget.repo.update(widget.entryId, body: body);
    if (mounted && _controller.text == body) setState(() => _dirty = false);
  }

  Future<void> _pickDate() async {
    final current = _writtenAt ?? DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'Dia desta entrada',
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
      helpText: 'Hora',
    );
    if (!mounted) return;
    final t = time ?? TimeOfDay.fromDateTime(current);
    final when = DateTime(day.year, day.month, day.day, t.hour, t.minute);
    setState(() => _writtenAt = when);
    await widget.repo.update(widget.entryId, writtenAt: when);
  }

  Future<void> _delete() async {
    await _flush();
    final entry = await widget.repo.getById(widget.entryId);
    if (entry == null) return;
    final emotions = await widget.repo.emotions.of(entry.id);
    _deleted = true;
    await widget.repo.delete(entry.id);
    if (!mounted) return;
    // Entrada nova e vazia some sem aviso; as outras ganham "Desfazer".
    final silent = widget.isNew && entry.body.trim().isEmpty;
    Navigator.of(context).pop(
      silent
          ? null
          : DiaryEntryDeleted(
              entry,
              emotionIds: [for (final e in emotions) e.id],
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final when = _writtenAt;
    final title = when == null
        ? ''
        : _capitalize(
            DateFormat(
              "EEEE, d 'de' MMMM 'de' y · HH:mm",
              'pt_BR',
            ).format(when),
          );
    return Scaffold(
      appBar: AppBar(
        title: InkWell(
          onTap: _loaded ? _pickDate : null,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleMedium,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  _dirty ? 'Salvando…' : 'Salvo · toque para mudar a data',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Apagar entrada',
            onPressed: _loaded ? _delete : null,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              top: false,
              child: Center(
                // Em telas largas, uma coluna confortável de ler.
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _controller,
                          autofocus: widget.isNew,
                          expands: true,
                          maxLines: null,
                          minLines: null,
                          keyboardType: TextInputType.multiline,
                          textCapitalization: TextCapitalization.sentences,
                          textAlignVertical: TextAlignVertical.top,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            height: 1.5,
                          ),
                          decoration: const InputDecoration(
                            hintText: 'Como foi o dia? Escreva o que quiser…',
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.fromLTRB(20, 16, 20, 24),
                          ),
                          onChanged: _onChanged,
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: EmotionSelector(
                            repo: widget.repo.emotions,
                            selected: _emotionIds,
                            onChanged: _changeEmotions,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  static String _capitalize(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}
