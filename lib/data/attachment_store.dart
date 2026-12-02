import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Tamanho máximo de um anexo (o plano grátis do Supabase aceita até 50 MB
/// por arquivo; 25 MB deixa folga e não pesa na sincronização).
const maxAttachmentBytes = 25 * 1024 * 1024;

/// Pasta onde ficam os arquivos anexados aos cartões, um por anexo, com o
/// nome `<syncId><extensão>` (o mesmo em todos os aparelhos).
class AttachmentStore {
  AttachmentStore([Future<Directory> Function()? root])
    : _root = root ?? _defaultRoot;

  final Future<Directory> Function() _root;
  Directory? _dir;

  static Future<Directory> _defaultRoot() async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}${Platform.pathSeparator}anexos');
  }

  Future<Directory> directory() async {
    final dir = _dir ??= await _root();
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Nome do arquivo guardado: `<syncId><extensão do nome original>`.
  static String storedName(String syncId, String originalName) =>
      '$syncId${extensionOf(originalName)}';

  /// `.pdf` de `Orçamento.PDF` (vazio se não tiver; só letras e números).
  static String extensionOf(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    final ext = name.substring(dot + 1).toLowerCase();
    if (ext.length > 8 || !RegExp(r'^[a-z0-9]+$').hasMatch(ext)) return '';
    return '.$ext';
  }

  static const _imageExtensions = {
    '.png',
    '.jpg',
    '.jpeg',
    '.gif',
    '.webp',
    '.bmp',
  };

  /// Se dá para mostrar como imagem (miniatura, capa).
  static bool isImage(String name) =>
      _imageExtensions.contains(extensionOf(name));

  static String mimeOf(String name) => switch (extensionOf(name)) {
    '.png' => 'image/png',
    '.jpg' || '.jpeg' => 'image/jpeg',
    '.gif' => 'image/gif',
    '.webp' => 'image/webp',
    '.bmp' => 'image/bmp',
    '.pdf' => 'application/pdf',
    '.txt' => 'text/plain',
    _ => 'application/octet-stream',
  };

  Future<File> fileFor(String syncId, String originalName) async {
    final dir = await directory();
    return File(
      '${dir.path}${Platform.pathSeparator}${storedName(syncId, originalName)}',
    );
  }

  /// Grava o conteúdo na pasta de anexos (num temporário, renomeado no
  /// fim). Devolve o arquivo e o tamanho.
  Future<(File, int)> save(
    String syncId,
    String originalName,
    Stream<List<int>> content,
  ) async {
    final dest = await fileFor(syncId, originalName);
    final tmp = File('${dest.path}.tmp');
    final sink = tmp.openWrite();
    var size = 0;
    try {
      await for (final chunk in content) {
        size += chunk.length;
        if (size > maxAttachmentBytes) throw const AttachmentTooBig();
        sink.add(chunk);
      }
      await sink.close();
    } on Object {
      await sink.close();
      if (await tmp.exists()) await tmp.delete();
      rethrow;
    }
    return (await tmp.rename(dest.path), size);
  }

  Future<void> delete(String syncId, String originalName) async {
    final f = await fileFor(syncId, originalName);
    if (await f.exists()) await f.delete();
  }
}

class AttachmentTooBig implements Exception {
  const AttachmentTooBig();
  @override
  String toString() =>
      'O arquivo passa de ${formatBytes(maxAttachmentBytes)}, o limite dos '
      'anexos.';
}

/// Texto curto do tamanho de um arquivo: `820 KB`, `3,4 MB`.
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  final mb = bytes / (1024 * 1024);
  return '${mb.toStringAsFixed(1).replaceAll('.', ',')} MB';
}
