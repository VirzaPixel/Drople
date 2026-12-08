import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';

import '../l10n/l10n.dart';
import '../services/personal_chat.dart';
import '../theme/app_theme.dart';
import '../widgets/chat_doodle_background.dart';
import '../widgets/ui.dart';

class PersonalChatScreen extends StatefulWidget {
  const PersonalChatScreen({super.key});

  @override
  State<PersonalChatScreen> createState() => _PersonalChatScreenState();
}

class _PersonalChatScreenState extends State<PersonalChatScreen> {
  List<File> _files = const [];
  List<PersonalChatMessage> _messages = const [];
  int _unseenFiles = 0;
  int _deletedCount = 0;
  bool _loading = true;
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  late final FocusNode _messageFocus = FocusNode(onKeyEvent: _onMessageKey);

  @override
  void initState() {
    super.initState();
    _load(scrollToBottom: true);
  }

  Future<void> _load({bool scrollToBottom = false}) async {
    try {
      final results = await Future.wait([
        PersonalChat.listFiles(),
        PersonalChat.listMessages(),
        PersonalChat.unseenFileCount(),
        PersonalChat.unseenDeletedCount(),
      ]);
      if (!mounted) return;
      setState(() {
        _files = results[0] as List<File>;
        _messages = results[1] as List<PersonalChatMessage>;
        _unseenFiles = results[2] as int;
        _deletedCount = results[3] as int;
        _loading = false;
      });
      if (scrollToBottom) _scrollToBottom(animate: false);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _scrollToBottom({bool animate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      if (!_scrollController.position.hasContentDimensions) return;
      final target = _scrollController.position.minScrollExtent;
      if ((_scrollController.offset - target).abs() < 1) return;
      if (animate) {
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        );
      } else {
        _scrollController.jumpTo(target);
      }
    });
  }

  Future<void> _addFiles() async {
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty) return;
    try {
      final added = await PersonalChat.addFiles(picked);
      for (final file in added) {
        await PersonalChat.addAttachmentMessage(file.uri.pathSegments.last);
      }
      await _load(scrollToBottom: true);
      if (mounted) _toast(context.l10n.t('personalChat.saved'));
    } catch (_) {
      if (mounted) _toast(context.l10n.t('personalChat.failed'));
    }
  }

  Future<void> _open(File file) async {
    final result = await OpenFilex.open(file.path);
    if (!mounted) return;
    if (result.type != ResultType.done) _toast(result.message);
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;
    _messageController.clear();
    await PersonalChat.addMessage(text);
    await _load();
    _scrollToBottom();
    if (mounted) _messageFocus.requestFocus();
  }

  KeyEventResult _onMessageKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.enter &&
        HardwareKeyboard.instance.isShiftPressed) {
      final value = _messageController.value;
      final selection = value.selection;
      final start = selection.isValid ? selection.start : value.text.length;
      final end = selection.isValid ? selection.end : start;
      final text = value.text.replaceRange(start, end, '\n');
      _messageController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: start + 1),
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _showFiles() async {
    await PersonalChat.markFilesViewed();
    if (!mounted) return;
    setState(() => _unseenFiles = 0);
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const PersonalChatFilesScreen()),
    );
    if (!mounted) return;
    await _load();
  }

  Future<void> _showTrash() async {
    await PersonalChat.markTrashViewed();
    if (!mounted) return;
    setState(() => _deletedCount = 0);
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const PersonalChatTrashScreen()),
    );
    if (!mounted) return;
    await _load();
  }

  Future<void> _showMessageActions(PersonalChatMessage message) async {
    final l = context.l10n;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (message.text.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: Text(l.t('personalChat.copyText')),
                onTap: () {
                  Navigator.of(ctx).pop();
                  Clipboard.setData(ClipboardData(text: message.text));
                  _toast(l.t('personalChat.copied'));
                },
              ),
            ListTile(
              leading: const Icon(
                Icons.delete_outline_rounded,
                color: AppColors.danger,
              ),
              title: Text(
                l.t('personalChat.deleteChatMessage'),
                style: const TextStyle(color: AppColors.danger),
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                _deleteMessage(message);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteMessage(PersonalChatMessage message) async {
    await PersonalChat.deleteMessage(message.id);
    await _load();
    if (!mounted) return;
    final l = context.l10n;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.surfaceContainerHighest,
          content: Text(
            l.t('personalChat.messageDeleted'),
            style: const TextStyle(color: AppColors.onSurface),
          ),
          action: SnackBarAction(
            label: l.t('personalChat.restore'),
            textColor: AppColors.primary,
            onPressed: () async {
              await PersonalChat.restoreMessage(message.id);
              await _load();
            },
          ),
        ),
      );
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.surfaceContainerHighest,
          content: Text(
            message,
            style: const TextStyle(color: AppColors.onSurface),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.t('peers.archiveTitle')),
        actions: [
          IconButton(
            tooltip: l.t('personalChat.viewFiles'),
            onPressed: _showFiles,
            icon: Badge(
              smallSize: 9,
              backgroundColor: AppColors.danger,
              isLabelVisible: _unseenFiles > 0,
              child: const Icon(Icons.folder_outlined),
            ),
          ),
          IconButton(
            tooltip: l.t('personalChat.trashTitle'),
            onPressed: _showTrash,
            icon: Badge.count(
              count: _deletedCount,
              isLabelVisible: _deletedCount > 0,
              backgroundColor: AppColors.amber,
              textColor: Colors.black,
              child: const Icon(Icons.delete_outline_rounded),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  const Positioned.fill(child: ChatDoodleBackground()),
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 900),
                      child: _loading
                          ? const Center(child: CircularProgressIndicator())
                          : RefreshIndicator(
                              onRefresh: _load,
                              child: ListView(
                                controller: _scrollController,
                                reverse: _messages.isNotEmpty,
                                physics:
                                    const AlwaysScrollableScrollPhysics(),
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  10,
                                  16,
                                  20,
                                ),
                                children: [
                                  if (_messages.isEmpty) ...[
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 28,
                                      ),
                                      child: Text(
                                        l.t('personalChat.chatEmpty'),
                                        textAlign: TextAlign.center,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: AppColors.onSurfaceVariant,
                                            ),
                                      ),
                                    ),
                                    SectionHeader(
                                      title: l.t('personalChat.chatTitle'),
                                      subtitle: l.t('personalChat.chatSubtitle'),
                                    ),
                                  ] else ...[
                                    ..._chatEntries(l).reversed,
                                    SectionHeader(
                                      title: l.t('personalChat.chatTitle'),
                                      subtitle: l.t('personalChat.chatSubtitle'),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
            _composer(l),
          ],
        ),
      ),
    );
  }

  List<Widget> _chatEntries(L10n l) {
    final entries = <Widget>[];
    int? lastDay;
    for (final message in _messages) {
      final date = DateTime.fromMillisecondsSinceEpoch(
        message.createdAt,
      ).toLocal();
      final day = DateTime(date.year, date.month, date.day);
      final dayKey = day.millisecondsSinceEpoch;
      if (dayKey != lastDay) {
        entries.add(_dateSeparator(day, l));
        lastDay = dayKey;
      }
      entries.add(_messageBubble(message));
    }
    return entries;
  }

  Widget _dateSeparator(DateTime day, L10n l) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(day).inDays;
    final label = switch (diff) {
      0 => l.t('personalChat.today'),
      1 => l.t('personalChat.yesterday'),
      _ => '${day.day}/${day.month}/${day.year}',
    };
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 12),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: AppColors.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  Widget _messageBubble(PersonalChatMessage message) {
    final theme = Theme.of(context);
    final attachmentFile = message.attachmentName == null
        ? null
        : _findFile(message.attachmentName!);
    final time = TimeOfDay.fromDateTime(
      DateTime.fromMillisecondsSinceEpoch(message.createdAt),
    ).format(context);
    return Align(
      alignment: Alignment.centerRight,
      child: GestureDetector(
        onLongPress: () => _showMessageActions(message),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 600),
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(14, 10, 12, 7),
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              AppColors.primary.withValues(alpha: 0.18),
              AppColors.surfaceContainer,
            ),
            border: Border.all(
              color: AppColors.primary.withValues(alpha: 0.22),
            ),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(18),
              bottomRight: Radius.circular(5),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (message.attachmentName != null)
                _attachmentCard(message.attachmentName!, attachmentFile),
              if (message.text.isNotEmpty) ...[
                if (message.attachmentName != null) const SizedBox(height: 6),
                Text(
                  message.text,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: AppColors.onSurface,
                  ),
                ),
              ],
              const SizedBox(height: 3),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    time,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: AppColors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 4),
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _showMessageActions(message),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Icon(
                        Icons.more_horiz_rounded,
                        size: 14,
                        color: AppColors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _attachmentCard(String name, File? file) {
    if (file != null && _isImageFileName(name)) {
      return _imageAttachmentPreview(name, file);
    }
    return _fileAttachmentCard(name, file);
  }

  Widget _imageAttachmentPreview(String name, File file) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: 120,
          maxWidth: 240,
          maxHeight: 240,
        ),
        child: Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _showImagePreview(file, name),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  file,
                  fit: BoxFit.contain,
                  cacheWidth: 640,
                  errorBuilder: (_, _, _) => _fileAttachmentCard(name, file),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showImagePreview(File file, String name) async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.92),
      builder: (ctx) => _ImagePreviewDialog(
        file: file,
        name: name,
        sizeLabel: _formatSize(file.lengthSync()),
        onOpenExternal: () {
          Navigator.of(ctx).pop();
          _open(file);
        },
      ),
    );
  }

  Widget _fileAttachmentCard(String name, File? file) {
    final theme = Theme.of(context);
    final available = file != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: AppColors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: available ? () => _open(file) : null,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: (available ? AppColors.primary : AppColors.amber)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    Icons.insert_drive_file_outlined,
                    color: available ? AppColors.primary : AppColors.amber,
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: AppColors.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        available
                            ? '${_formatSize(file.lengthSync())} · ${context.l10n.t('personalChat.openFile')}'
                            : context.l10n.t('personalChat.fileMissing'),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: available
                              ? AppColors.onSurfaceVariant
                              : AppColors.amber,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  available
                      ? Icons.open_in_new_rounded
                      : Icons.warning_amber_rounded,
                  size: 18,
                  color: available ? AppColors.primary : AppColors.amber,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  File? _findFile(String name) {
    for (final file in _files) {
      if (file.uri.pathSegments.last == name) return file;
    }
    return null;
  }

  Widget _composer(L10n l) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: const Border(
          top: BorderSide(color: AppColors.surfaceContainerHigh),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              IconButton(
                tooltip: l.t('personalChat.attach'),
                onPressed: _addFiles,
                icon: const Icon(Icons.attach_file_rounded),
              ),
              Expanded(
                child: TextField(
                  controller: _messageController,
                  focusNode: _messageFocus,
                  minLines: 1,
                  maxLines: 5,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _sendMessage(),
                  decoration: InputDecoration(
                    hintText: l.t('personalChat.messageHint'),
                    filled: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: l.t('personalChat.send'),
                onPressed: _sendMessage,
                icon: const Icon(Icons.send_rounded),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    _messageFocus.dispose();
    super.dispose();
  }
}

class PersonalChatFilesScreen extends StatefulWidget {
  const PersonalChatFilesScreen({super.key});

  @override
  State<PersonalChatFilesScreen> createState() => _PersonalChatFilesScreenState();
}

class _PersonalChatFilesScreenState extends State<PersonalChatFilesScreen> {
  List<File> _files = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await PersonalChat.markFilesViewed();
    final files = await PersonalChat.listFiles();
    if (!mounted) return;
    setState(() {
      _files = files;
      _loading = false;
    });
  }

  Future<void> _open(File file) async {
    final result = await OpenFilex.open(file.path);
    if (!mounted || result.type == ResultType.done) return;
    _toast(result.message);
  }

  Future<void> _delete(File file) async {
    final name = file.uri.pathSegments.last;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.t('personalChat.deleteTitle')),
        content: Text(ctx.l10n.t('personalChat.deleteMessage', {'file': name})),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.l10n.t('personalChat.cancel')),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.l10n.t('personalChat.delete')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await PersonalChat.deleteFile(file);
    await _load();
  }

  IconData _icon(File file) {
    final name = file.path.toLowerCase();
    if (name.endsWith('.pdf')) return Icons.picture_as_pdf_outlined;
    if (RegExp(r'\.(png|jpe?g|gif|webp)$').hasMatch(name)) {
      return Icons.image_outlined;
    }
    if (RegExp(r'\.(zip|rar|7z)$').hasMatch(name)) {
      return Icons.folder_zip_outlined;
    }
    return Icons.insert_drive_file_outlined;
  }

  String _size(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.surfaceContainerHighest,
          content: Text(
            message,
            style: const TextStyle(color: AppColors.onSurface),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l.t('personalChat.viewFiles'))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _files.isEmpty
                ? EmptyState(
                    icon: Icons.folder_outlined,
                    title: l.t('personalChat.emptyTitle'),
                    message: l.t('personalChat.emptyMessage'),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                    children: [
                      SectionHeader(
                        title: l.t('personalChat.viewFiles'),
                        subtitle: l.t('personalChat.subtitle', {
                          'count': '${_files.length}',
                        }),
                      ),
                      ..._files.map((file) {
                        final name = file.uri.pathSegments.last;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Material(
                            color: AppColors.surfaceContainer,
                            borderRadius: BorderRadius.circular(16),
                            clipBehavior: Clip.antiAlias,
                            child: ListTile(
                              leading: _isImageFileName(name)
                                  ? Container(
                                      width: 42,
                                      height: 42,
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: Image.file(
                                        file,
                                        width: 42,
                                        height: 42,
                                        fit: BoxFit.cover,
                                        cacheWidth: 128,
                                        errorBuilder: (_, _, _) => Icon(
                                          _icon(file),
                                          color: AppColors.primary,
                                        ),
                                      ),
                                    )
                                  : Icon(
                                      _icon(file),
                                      color: AppColors.primary,
                                    ),
                              title: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(_size(file.lengthSync())),
                              onTap: () => _open(file),
                              trailing: IconButton(
                                tooltip: l.t('personalChat.delete'),
                                onPressed: () => _delete(file),
                                icon: const Icon(Icons.delete_outline_rounded),
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class PersonalChatTrashScreen extends StatefulWidget {
  const PersonalChatTrashScreen({super.key});

  @override
  State<PersonalChatTrashScreen> createState() =>
      _PersonalChatTrashScreenState();
}

class _PersonalChatTrashScreenState extends State<PersonalChatTrashScreen> {
  List<PersonalChatMessage> _messages = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final messages = await PersonalChat.listDeletedMessages();
    if (!mounted) return;
    setState(() {
      _messages = messages;
      _loading = false;
    });
  }

  Future<void> _restore(PersonalChatMessage message) async {
    await PersonalChat.restoreMessage(message.id);
    await _load();
    if (!mounted) return;
    _toast(context.l10n.t('personalChat.messageRestored'));
  }

  Future<void> _deletePermanently(PersonalChatMessage message) async {
    await PersonalChat.deleteMessagePermanently(message.id);
    await _load();
  }

  Future<void> _emptyTrash() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.t('personalChat.emptyTrash')),
        content: Text(ctx.l10n.t('personalChat.emptyTrashConfirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.l10n.t('personalChat.cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.l10n.t('personalChat.emptyTrash')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await PersonalChat.emptyTrash();
    await _load();
  }

  String _formatTimestamp(BuildContext context, int millis) {
    final dt = DateTime.fromMillisecondsSinceEpoch(millis).toLocal();
    final time = TimeOfDay.fromDateTime(dt).format(context);
    return '${dt.day}/${dt.month}/${dt.year} · $time';
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.surfaceContainerHighest,
          content: Text(
            message,
            style: const TextStyle(color: AppColors.onSurface),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l.t('personalChat.trashTitle')),
        actions: [
          if (_messages.isNotEmpty)
            TextButton.icon(
              onPressed: _emptyTrash,
              icon: const Icon(
                Icons.delete_forever_rounded,
                color: AppColors.danger,
                size: 18,
              ),
              label: Text(
                l.t('personalChat.emptyTrash'),
                style: const TextStyle(color: AppColors.danger),
              ),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _messages.isEmpty
                ? EmptyState(
                    icon: Icons.delete_outline_rounded,
                    title: l.t('personalChat.trashEmptyTitle'),
                    message: l.t('personalChat.trashEmptyMessage'),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: SectionHeader(
                              title: l.t('personalChat.trashTitle'),
                              subtitle: l.t('personalChat.trashSubtitle', {
                                'count': '${_messages.length}',
                              }),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: _emptyTrash,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.danger,
                              side: BorderSide(
                                color: AppColors.danger.withValues(alpha: 0.45),
                              ),
                            ),
                            icon: const Icon(
                              Icons.delete_forever_rounded,
                              size: 18,
                            ),
                            label: Text(l.t('personalChat.emptyTrash')),
                          ),
                        ],
                      ),
                      ..._messages.map((message) {
                        final deletedTime = _formatTimestamp(
                          context,
                          message.deletedAt ?? message.createdAt,
                        );
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Material(
                            color: AppColors.surfaceContainer,
                            borderRadius: BorderRadius.circular(16),
                            clipBehavior: Clip.antiAlias,
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (message.attachmentName != null)
                                    Container(
                                      margin: EdgeInsets.only(
                                        bottom: message.text.isNotEmpty ? 8 : 0,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color:
                                            AppColors.surfaceContainerHighest,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.attach_file_rounded,
                                            size: 16,
                                            color: AppColors.primary,
                                          ),
                                          const SizedBox(width: 6),
                                          Flexible(
                                            child: Text(
                                              message.attachmentName!,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                    color: AppColors.onSurface,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  if (message.text.isNotEmpty)
                                    Text(
                                      message.text,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(color: AppColors.onSurface),
                                    ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          deletedTime,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color:
                                                    AppColors.onSurfaceVariant,
                                              ),
                                        ),
                                      ),
                                      TextButton.icon(
                                        onPressed: () => _restore(message),
                                        icon: const Icon(
                                          Icons.restore_rounded,
                                          size: 18,
                                        ),
                                        label: Text(
                                          l.t('personalChat.restore'),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      IconButton(
                                        tooltip: l.t(
                                          'personalChat.deleteForever',
                                        ),
                                        onPressed: () =>
                                            _deletePermanently(message),
                                        icon: const Icon(
                                          Icons.delete_forever_rounded,
                                          color: AppColors.danger,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

bool _isImageFileName(String name) {
  final lower = name.toLowerCase();
  return lower.endsWith('.png') ||
      lower.endsWith('.jpg') ||
      lower.endsWith('.jpeg') ||
      lower.endsWith('.webp') ||
      lower.endsWith('.gif') ||
      lower.endsWith('.bmp');
}

class _ImagePreviewDialog extends StatelessWidget {
  const _ImagePreviewDialog({
    required this.file,
    required this.name,
    required this.sizeLabel,
    required this.onOpenExternal,
  });

  final File file;
  final String name;
  final String sizeLabel;
  final VoidCallback onOpenExternal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog.fullscreen(
      backgroundColor: Colors.transparent,
      child: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              color: Colors.black.withValues(alpha: 0.45),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          sizeLabel,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: context.l10n.t('personalChat.openFile'),
                    onPressed: onOpenExternal,
                    icon: const Icon(
                      Icons.open_in_new_rounded,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                behavior: HitTestBehavior.translucent,
                child: Center(
                  child: InteractiveViewer(
                    minScale: 0.8,
                    maxScale: 4.0,
                    child: Container(
                      margin: const EdgeInsets.all(20),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.file(file, fit: BoxFit.contain),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
