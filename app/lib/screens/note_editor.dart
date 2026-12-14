import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../models/note.dart';
import '../services/drople_core.dart';
import '../services/note_export.dart';
import '../theme/app_theme.dart';
import '../widgets/markdown_editor.dart';
import '../widgets/note_canvas.dart';

class NoteEditorScreen extends StatefulWidget {
  const NoteEditorScreen({
    super.key,
    required this.core,
    this.note,
    required this.onSaved,
  });

  final DropleCore core;
  final NoteSummary? note;
  final VoidCallback onSaved;

  @override
  State<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends State<NoteEditorScreen> {
  late final TextEditingController _title;
  late final MarkdownEditingController _content;
  late final NoteCanvasData _canvasData;
  final FocusNode _contentFocus = FocusNode();
  Timer? _autoSave;
  bool _favorite = false;
  bool _canvasMode = false;
  bool _dirty = false;
  bool _saved = false;
  bool _deleted = false;
  bool _exporting = false;
  String? _noteId;

  @override
  void initState() {
    super.initState();
    final note = widget.note;
    _noteId = note?.id;
    _favorite = (note?.isFavorite ?? 0) == 1;
    if (note != null) {
      final data = widget.core.getNote(note.id);
      final parsed = splitNoteContent(data.content);
      _title = TextEditingController(text: data.title);
      _content = MarkdownEditingController(text: parsed.text);
      _canvasData = parsed.canvas;
      if (parsed.text.trim().isEmpty && parsed.canvas.isNotEmpty) {
        _canvasMode = true;
      }
    } else {
      _title = TextEditingController();
      _content = MarkdownEditingController();
      _canvasData = NoteCanvasData();
    }
    _title.addListener(_markDirty);
    _content.addListener(_markDirty);
  }

  void _markDirty() {
    if (_deleted || _dirty) return;
    _dirty = true;
    _saved = false;
    _autoSave?.cancel();
    _autoSave = Timer(const Duration(milliseconds: 900), _save);
  }

  void _save() {
    if (_deleted) return;
    final title = _title.text.trim();
    final rawText = _content.text;
    final existing = _noteId;
    final isEmpty =
        title.isEmpty && rawText.trim().isEmpty && _canvasData.strokes.isEmpty;
    if (existing == null && isEmpty) {
      return;
    }
    final resolvedTitle = title.isNotEmpty ? title : firstWordFromText(rawText);
    final content = mergeNoteContent(rawText, _canvasData);

    try {
      if (existing == null) {
        final id = widget.core.createNote(resolvedTitle, content);
        _noteId = id;
        widget.core.setFavorite(id, _favorite);
      } else {
        widget.core.updateNote(existing, resolvedTitle, content);
        widget.core.setFavorite(existing, _favorite);
      }
      _dirty = false;
      _saved = true;
      widget.onSaved();
    } catch (_) {}
  }

  Future<void> _close() async {
    _autoSave?.cancel();
    if (_dirty) _save();
    _dirty = false;
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    final id = _noteId;
    if (id == null) return;
    final l = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.t('notes.deleteTitle')),
        content: Text(
          _title.text.trim().isEmpty
              ? ctx.l10n.t('notes.untitledNote')
              : _title.text.trim(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.l10n.t('notes.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            child: Text(ctx.l10n.t('notes.delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    _autoSave?.cancel();
    _deleted = true;
    _dirty = false;
    try {
      widget.core.deleteNote(id);
      widget.onSaved();
    } catch (_) {
      _deleted = false;
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l.t('notes.deleteFailed'))));
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _exportTxt() async {
    final l = context.l10n;
    final title = _title.text.trim().isEmpty
        ? l.t('notes.untitled')
        : _title.text.trim();
    setState(() => _exporting = true);
    try {
      final result = await exportNoteAsTxt(
        title: title,
        rawContent: _content.text,
        dialogTitle: l.t('notes.exportTxt'),
      );
      if (!mounted) return;
      switch (result.outcome) {
        case NoteExportOutcome.empty:
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(content: Text(l.t('notes.exportTxtEmpty'))),
            );
        case NoteExportOutcome.cancelled:
          break;
        case NoteExportOutcome.saved:
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  l.t('notes.exportTxtSaved', {
                    'name': result.fileName ?? title,
                  }),
                ),
              ),
            );
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l.t('notes.exportTxtFailed'))));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _setContent(String newText, int start, int end) {
    _content.value = TextEditingValue(
      text: newText,
      selection: TextSelection(baseOffset: start, extentOffset: end),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _contentFocus.requestFocus();
    });
  }

  void _wrapSelection(String before, String after) {
    final value = _content.value;
    final text = value.text;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : start;
    final selected = text.substring(start, end);
    final body = selected.isEmpty
        ? context.l10n.t('editor.placeholder')
        : selected;
    final insert = '$before$body$after';
    final newText = text.replaceRange(start, end, insert);
    final bodyStart = start + before.length;
    _setContent(newText, bodyStart, bodyStart + body.length);
  }

  void _applyLinePrefix(String? prefix) {
    final value = _content.value;
    final text = value.text;
    final selection = value.selection;
    final cursor = selection.isValid ? selection.start : text.length;
    final lineStart = cursor > 0 ? text.lastIndexOf('\n', cursor - 1) + 1 : 0;
    final lineBreak = text.indexOf('\n', cursor);
    final lineEnd = lineBreak == -1 ? text.length : lineBreak;
    final line = text.substring(lineStart, lineEnd);
    final indent = RegExp(r'^\s*').firstMatch(line)!.group(0) ?? '';
    var body = line.substring(indent.length);

    const prefixes = [
      '### ',
      '## ',
      '# ',
      '- [ ] ',
      '- [x] ',
      '> ',
      '- ',
      '* ',
    ];
    String? current;
    for (final candidate in prefixes) {
      if (body.startsWith(candidate)) {
        current = candidate;
        break;
      }
    }

    if (current != null) body = body.substring(current.length);
    final newLine = current == prefix
        ? '$indent$body'
        : '$indent${prefix ?? ''}$body';
    final newText = text.replaceRange(lineStart, lineEnd, newLine);
    final delta = newLine.length - line.length;
    final newCursor = (cursor + delta).clamp(
      lineStart,
      lineStart + newLine.length,
    );
    _setContent(newText, newCursor, newCursor);
  }

  Widget _formatBar(ThemeData theme) {
    final l = context.l10n;
    Widget action(IconData icon, String tooltip, VoidCallback onPressed) {
      return IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        visualDensity: VisualDensity.compact,
        iconSize: 20,
        color: theme.colorScheme.onSurfaceVariant,
        icon: Icon(icon),
      );
    }

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.45,
        ),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            action(
              Icons.format_bold_rounded,
              l.t('editor.bold'),
              () => _wrapSelection('**', '**'),
            ),
            action(
              Icons.format_italic_rounded,
              l.t('editor.italic'),
              () => _wrapSelection('*', '*'),
            ),
            action(
              Icons.code_rounded,
              l.t('editor.code'),
              () => _wrapSelection('`', '`'),
            ),
            Container(
              width: 1,
              height: 20,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              color: theme.colorScheme.outlineVariant,
            ),
            action(
              Icons.title_rounded,
              l.t('editor.heading'),
              () => _applyLinePrefix('## '),
            ),
            action(
              Icons.format_list_bulleted_rounded,
              l.t('editor.list'),
              () => _applyLinePrefix('- '),
            ),
            action(
              Icons.checklist_rounded,
              l.t('editor.checklist'),
              () => _applyLinePrefix('- [ ] '),
            ),
            action(
              Icons.format_quote_rounded,
              l.t('editor.quote'),
              () => _applyLinePrefix('> '),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final isNew = widget.note == null;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _autoSave?.cancel();
          _save();
          _dirty = false;
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: _close,
          ),
          title: Text(isNew ? l.t('editor.new') : l.t('editor.edit')),
          actions: [
            if (!isNew)
              IconButton(
                tooltip: l.t('editor.delete'),
                onPressed: _delete,
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  color: AppColors.danger,
                ),
              ),
            IconButton(
              tooltip: _favorite
                  ? l.t('editor.favoriteOn')
                  : l.t('editor.favoriteOff'),
              onPressed: () {
                setState(() => _favorite = !_favorite);
                _dirty = true;
                _autoSave?.cancel();
                _autoSave = Timer(const Duration(milliseconds: 300), _save);
              },
              icon: Icon(
                _favorite ? Icons.star_rounded : Icons.star_border_rounded,
                color: _favorite ? AppColors.amber : null,
              ),
            ),
            PopupMenuButton<String>(
              tooltip: l.t('notes.exportTxt'),
              enabled: !_exporting,
              icon: _exporting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.more_vert_rounded),
              onSelected: (value) {
                if (value == 'exportTxt') _exportTxt();
              },
              itemBuilder: (ctx) => [
                PopupMenuItem(
                  value: 'exportTxt',
                  child: Row(
                    children: [
                      const Icon(Icons.save_alt_rounded, size: 18),
                      const SizedBox(width: 10),
                      Text(ctx.l10n.t('notes.exportTxt')),
                    ],
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                onPressed: () {
                  _autoSave?.cancel();
                  _save();
                  Navigator.of(context).pop();
                },
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: Text(
                    _saved ? l.t('editor.saved') : l.t('editor.save'),
                    key: ValueKey(_saved),
                  ),
                ),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _title,
                      autofocus: isNew,
                      style: theme.textTheme.displaySmall?.copyWith(
                        fontSize: 30,
                      ),
                      maxLines: null,
                      decoration: InputDecoration(
                        hintText: l.t('editor.titleHint'),
                        hintStyle: theme.textTheme.displaySmall?.copyWith(
                          fontSize: 30,
                          height: 1.2,
                          fontWeight: FontWeight.w600,
                          color: AppColors.onSurfaceVariant.withValues(
                            alpha: 0.78,
                          ),
                        ),
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                    Container(
                      height: 1,
                      margin: const EdgeInsets.symmetric(vertical: 14),
                      color: theme.colorScheme.outlineVariant,
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: SegmentedButton<bool>(
                        showSelectedIcon: false,
                        style: ButtonStyle(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: const WidgetStatePropertyAll(
                            EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          ),
                        ),
                        segments: [
                          ButtonSegment<bool>(
                            value: false,
                            icon: const Icon(Icons.notes_rounded, size: 18),
                            label: Text(l.t('editor.textMode')),
                          ),
                          ButtonSegment<bool>(
                            value: true,
                            icon: const Icon(Icons.draw_rounded, size: 18),
                            label: Text(l.t('editor.canvasMode')),
                          ),
                        ],
                        selected: {_canvasMode},
                        onSelectionChanged: (selection) {
                          final next = selection.first;
                          if (next == _canvasMode) return;
                          if (next) {
                            FocusScope.of(context).unfocus();
                          }
                          setState(() => _canvasMode = next);
                        },
                      ),
                    ),
                    Expanded(
                      child: _canvasMode
                          ? NoteCanvas(
                              data: _canvasData,
                              onChanged: _markDirty,
                            )
                          : TextField(
                              controller: _content,
                              focusNode: _contentFocus,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                fontSize: 17,
                                height: 1.75,
                                color: AppColors.onSurface,
                              ),
                              maxLines: null,
                              expands: true,
                              textAlignVertical: TextAlignVertical.top,
                              decoration: InputDecoration(
                                hintText: l.t('editor.contentHint'),
                                hintStyle: theme.textTheme.bodyLarge?.copyWith(
                                  fontSize: 17,
                                  height: 1.75,
                                  color: AppColors.onSurfaceVariant.withValues(
                                    alpha: 0.9,
                                  ),
                                ),
                                filled: false,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                    ),
                    if (!_canvasMode) _formatBar(theme),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _autoSave?.cancel();
    _title.dispose();
    _content.dispose();
    _contentFocus.dispose();
    super.dispose();
  }
}
