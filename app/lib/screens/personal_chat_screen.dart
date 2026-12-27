import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
  bool _searchOpen = false;
  int _activeMatchIndex = 0;
  final Map<String, GlobalKey> _messageKeys = {};
  final TextEditingController _messageController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  late final FocusNode _messageFocus = FocusNode(onKeyEvent: _onMessageKey);
  final FocusNode _searchFocus = FocusNode();

  String get _searchQuery => _searchOpen ? _searchController.text.trim() : '';

  List<PersonalChatMessage> get _matchedMessages {
    final q = _searchQuery.toLowerCase();
    if (q.isEmpty) return const [];
    return _messages.where((m) {
      if (m.text.toLowerCase().contains(q)) return true;
      final name = m.attachmentName;
      if (name != null && name.toLowerCase().contains(q)) return true;
      return false;
    }).toList();
  }

  List<PersonalChatMessage> get _pinnedMessages => _messages
      .where((m) => m.pinned && m.deletedAt == null)
      .toList()
      .reversed
      .toList();

  GlobalKey _keyForMessage(String id) =>
      _messageKeys.putIfAbsent(id, GlobalKey.new);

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
    _dismissKeyboard();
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

  void _dismissKeyboard() {
    if (_messageFocus.hasFocus) {
      _messageFocus.unfocus();
    }
    if (_searchFocus.hasFocus) {
      _searchFocus.unfocus();
    }
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _openSearch() {
    _dismissKeyboard();
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _dismissKeyboard();
    setState(() {
      _searchOpen = false;
      _activeMatchIndex = 0;
      _searchController.clear();
    });
  }

  void _onSearchChanged(String _) {
    final matches = _matchedMessages;
    setState(() {
      _activeMatchIndex = matches.isEmpty ? 0 : matches.length - 1;
    });
    _scrollToActiveMatch();
  }

  void _stepSearchMatch(int delta) {
    final matches = _matchedMessages;
    if (matches.isEmpty) return;
    setState(() {
      _activeMatchIndex =
          (_activeMatchIndex + delta + matches.length) % matches.length;
    });
    _scrollToActiveMatch();
  }

  void _scrollToActiveMatch() {
    final matches = _matchedMessages;
    if (matches.isEmpty) return;
    final idx = _activeMatchIndex.clamp(0, matches.length - 1);
    final targetId = matches[idx].id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _messageKeys[targetId]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 240),
          alignment: 0.45,
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  Future<void> _open(File file) async {
    _dismissKeyboard();
    final result = await OpenFilex.open(file.path);
    if (!mounted) return;
    if (result.type != ResultType.done) _toast(result.message);
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty) {
      _messageFocus.requestFocus();
      return;
    }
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
    _dismissKeyboard();
    await PersonalChat.markFilesViewed();
    if (!mounted) return;
    setState(() => _unseenFiles = 0);
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const PersonalChatFilesScreen()),
    );
    if (!mounted) return;
    _dismissKeyboard();
    await _load();
  }

  Future<void> _showTrash() async {
    _dismissKeyboard();
    await PersonalChat.markTrashViewed();
    if (!mounted) return;
    setState(() => _deletedCount = 0);
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const PersonalChatTrashScreen()),
    );
    if (!mounted) return;
    _dismissKeyboard();
    await _load();
  }

  Future<void> _showMessageActions(PersonalChatMessage message) async {
    _dismissKeyboard();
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
            if (message.deletedAt == null)
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(l.t('personalChat.edit')),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _editMessage(message);
                },
              ),
            if (message.deletedAt == null)
              ListTile(
                leading: Icon(
                  message.pinned
                      ? Icons.push_pin_outlined
                      : Icons.push_pin_rounded,
                  color: AppColors.primary,
                ),
                title: Text(
                  l.t(
                    message.pinned
                        ? 'personalChat.unpin'
                        : 'personalChat.pin',
                  ),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _togglePin(message);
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

  Future<void> _editMessage(PersonalChatMessage message) async {
    _dismissKeyboard();
    final l = context.l10n;
    var editedText = message.text;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.t('personalChat.editTitle')),
        content: TextFormField(
          initialValue: message.text,
          autofocus: true,
          minLines: 1,
          maxLines: 8,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          onChanged: (value) => editedText = value,
          decoration: InputDecoration(
            hintText: l.t('personalChat.messageHint'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l.t('personalChat.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l.t('personalChat.saveEdit')),
          ),
        ],
      ),
    );
    final text = editedText.trim();
    if (saved != true) return;
    if (text.isEmpty && message.attachmentName == null) return;
    await PersonalChat.editMessage(message.id, text);
    await _load();
    if (!mounted) return;
    _toast(l.t('personalChat.edited'));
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

  Future<void> _togglePin(PersonalChatMessage message) async {
    final pin = !message.pinned;
    await PersonalChat.setMessagePinned(message.id, pin);
    await _load();
    if (!mounted) return;
    _toast(
      context.l10n.t(
        pin ? 'personalChat.pinnedToast' : 'personalChat.unpinnedToast',
      ),
    );
  }

  Future<void> _unpinMessage(PersonalChatMessage message) async {
    await PersonalChat.setMessagePinned(message.id, false);
    await _load();
    if (!mounted) return;
    _toast(context.l10n.t('personalChat.unpinnedToast'));
  }

  void _jumpToMessage(PersonalChatMessage message) {
    _dismissKeyboard();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _messageKeys[message.id]?.currentContext;
      if (ctx == null) {
        _showPinnedMessageDialog(message);
        return;
      }
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 240),
        alignment: 0.45,
        curve: Curves.easeOutCubic,
      );
    });
  }

  Future<void> _showPinnedMessageDialog(PersonalChatMessage message) async {
    final l = context.l10n;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.t('personalChat.pinnedTitle')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (message.attachmentName != null)
              Row(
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
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            if (message.attachmentName != null && message.text.isNotEmpty)
              const SizedBox(height: 8),
            if (message.text.isNotEmpty) Text(message.text),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _unpinMessage(message);
            },
            child: Text(l.t('personalChat.unpin')),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l.t('personalChat.cancel')),
          ),
        ],
      ),
    );
  }

  Widget _pinnedBanner(L10n l) {
    final pinned = _pinnedMessages;
    final text = Theme.of(context).textTheme;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: const Border(
          bottom: BorderSide(color: AppColors.surfaceContainerHigh),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.push_pin_rounded,
                      size: 14,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      l.t('personalChat.pinnedTitle'),
                      style: text.labelSmall?.copyWith(
                        color: AppColors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 36,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: pinned.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, index) {
                      final message = pinned[index];
                      final preview = message.text.isNotEmpty
                          ? message.text
                          : (message.attachmentName ?? '');
                      return Material(
                        color: AppColors.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(10),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => _jumpToMessage(message),
                          child: Padding(
                            padding: const EdgeInsets.only(left: 10, right: 2),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 220,
                                  ),
                                  child: Text(
                                    preview,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: text.bodySmall?.copyWith(
                                      color: AppColors.onSurface,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () => _unpinMessage(message),
                                  child: Padding(
                                    padding: const EdgeInsets.all(6),
                                    child: Icon(
                                      Icons.close_rounded,
                                      size: 15,
                                      color: AppColors.onSurfaceVariant,
                                      semanticLabel: l.t('personalChat.unpin'),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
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
    final matches = _matchedMessages;
    final hasQuery = _searchQuery.isNotEmpty;
    final safeIndex = matches.isEmpty
        ? 0
        : _activeMatchIndex.clamp(0, matches.length - 1);
    final activeMatchId = matches.isEmpty ? null : matches[safeIndex].id;
    return Scaffold(
      appBar: AppBar(
        leading: _searchOpen
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                onPressed: _closeSearch,
                icon: const Icon(Icons.arrow_back_rounded),
              )
            : null,
        title: _searchOpen
            ? TextField(
                controller: _searchController,
                focusNode: _searchFocus,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: _onSearchChanged,
                onSubmitted: (_) => _stepSearchMatch(-1),
                decoration: InputDecoration(
                  hintText: l.t('personalChat.searchHint'),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  isDense: true,
                ),
              )
            : Text(l.t('peers.archiveTitle')),
        actions: _searchOpen
            ? [
                if (hasQuery)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        matches.isEmpty
                            ? '0/0'
                            : '${safeIndex + 1}/${matches.length}',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: matches.isEmpty
                              ? AppColors.amber
                              : AppColors.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                IconButton(
                  tooltip: l.t('personalChat.searchPrev'),
                  onPressed: matches.isNotEmpty
                      ? () => _stepSearchMatch(-1)
                      : null,
                  icon: const Icon(Icons.keyboard_arrow_up_rounded),
                ),
                IconButton(
                  tooltip: l.t('personalChat.searchNext'),
                  onPressed: matches.isNotEmpty
                      ? () => _stepSearchMatch(1)
                      : null,
                  icon: const Icon(Icons.keyboard_arrow_down_rounded),
                ),
                if (_searchController.text.isNotEmpty)
                  IconButton(
                    onPressed: () {
                      _searchController.clear();
                      _onSearchChanged('');
                    },
                    icon: const Icon(Icons.close_rounded),
                  ),
                const SizedBox(width: 4),
              ]
            : [
                IconButton(
                  tooltip: l.t('personalChat.search'),
                  onPressed: _openSearch,
                  icon: const Icon(Icons.search_rounded),
                ),
                PopupMenuButton<String>(
                  color: AppColors.surfaceContainer,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: const BorderSide(
                      color: AppColors.surfaceContainerHigh,
                    ),
                  ),
                  icon: Badge(
                    smallSize: 8,
                    backgroundColor: _unseenFiles > 0
                        ? AppColors.danger
                        : AppColors.amber,
                    isLabelVisible: _unseenFiles > 0 || _deletedCount > 0,
                    child: const Icon(Icons.more_vert_rounded),
                  ),
                  onSelected: (value) {
                    if (value == 'files') {
                      _showFiles();
                    } else if (value == 'trash') {
                      _showTrash();
                    }
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem<String>(
                      value: 'files',
                      child: Row(
                        children: [
                          const Icon(Icons.folder_outlined, size: 20),
                          const SizedBox(width: 12),
                          Expanded(child: Text(l.t('personalChat.viewFiles'))),
                          if (_unseenFiles > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.danger,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '$_unseenFiles',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    PopupMenuItem<String>(
                      value: 'trash',
                      child: Row(
                        children: [
                          const Icon(Icons.delete_outline_rounded, size: 20),
                          const SizedBox(width: 12),
                          Expanded(child: Text(l.t('personalChat.trashTitle'))),
                          if (_deletedCount > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.amber,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '$_deletedCount',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.black,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 4),
              ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_pinnedMessages.isNotEmpty) _pinnedBanner(l),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _dismissKeyboard,
                child: Stack(
                  children: [
                    const Positioned.fill(child: ChatDoodleBackground()),
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 900),
                        child: _loading
                            ? const Center(child: CircularProgressIndicator())
                            : ListView(
                                controller: _scrollController,
                                reverse: _messages.isNotEmpty,
                                scrollCacheExtent: _searchOpen
                                    ? const ScrollCacheExtent.pixels(4000)
                                    : null,
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                physics: const AlwaysScrollableScrollPhysics(),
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
                                      subtitle: l.t(
                                        'personalChat.chatSubtitle',
                                      ),
                                    ),
                                  ] else ...[
                                    ..._chatEntries(
                                      l,
                                      _messages,
                                      activeMatchId,
                                    ).reversed,
                                    SectionHeader(
                                      title: l.t('personalChat.chatTitle'),
                                      subtitle: l.t(
                                        'personalChat.chatSubtitle',
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            _composer(l),
          ],
        ),
      ),
    );
  }

  List<Widget> _chatEntries(
    L10n l,
    List<PersonalChatMessage> messages,
    String? activeMatchId,
  ) {
    final entries = <Widget>[];
    int? lastDay;
    for (final message in messages) {
      final date = DateTime.fromMillisecondsSinceEpoch(
        message.createdAt,
      ).toLocal();
      final day = DateTime(date.year, date.month, date.day);
      final dayKey = day.millisecondsSinceEpoch;
      if (dayKey != lastDay) {
        entries.add(_dateSeparator(day, l));
        lastDay = dayKey;
      }
      entries.add(
        _messageBubble(message, isActiveMatch: message.id == activeMatchId),
      );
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

  Widget _messageBubble(
    PersonalChatMessage message, {
    bool isActiveMatch = false,
  }) {
    final theme = Theme.of(context);
    final attachmentFile = message.attachmentName == null
        ? null
        : _findFile(message.attachmentName!);
    final time = TimeOfDay.fromDateTime(
      DateTime.fromMillisecondsSinceEpoch(message.createdAt),
    ).format(context);
    return Align(
      key: _keyForMessage(message.id),
      alignment: Alignment.centerRight,
      child: GestureDetector(
        onLongPress: () => _showMessageActions(message),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 600),
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(14, 10, 12, 7),
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              AppColors.primary.withValues(
                alpha: isActiveMatch
                    ? 0.26
                    : message.pinned
                    ? 0.22
                    : 0.18,
              ),
              AppColors.surfaceContainer,
            ),
            border: Border.all(
              color: isActiveMatch
                  ? AppColors.primary
                  : message.pinned
                  ? AppColors.primary.withValues(alpha: 0.55)
                  : AppColors.primary.withValues(alpha: 0.22),
              width: isActiveMatch ? 1.8 : 1.0,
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
                _highlightedText(
                  message.text,
                  _searchQuery,
                  theme.textTheme.bodyLarge?.copyWith(
                    color: AppColors.onSurface,
                  ),
                ),
              ],
              const SizedBox(height: 3),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (message.pinned) ...[
                    const Icon(
                      Icons.push_pin_rounded,
                      size: 12,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 4),
                  ],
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
    _dismissKeyboard();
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
                      _highlightedText(
                        name,
                        _searchQuery,
                        theme.textTheme.bodyMedium?.copyWith(
                          color: AppColors.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 2,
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
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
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
    _searchController.dispose();
    _scrollController.dispose();
    _messageFocus.dispose();
    _searchFocus.dispose();
    super.dispose();
  }
}

class PersonalChatFilesScreen extends StatefulWidget {
  const PersonalChatFilesScreen({super.key});

  @override
  State<PersonalChatFilesScreen> createState() =>
      _PersonalChatFilesScreenState();
}

class _PersonalChatFilesScreenState extends State<PersonalChatFilesScreen> {
  List<File> _files = const [];
  bool _loading = true;
  final TextEditingController _searchController = TextEditingController();

  List<File> get _visibleFiles {
    final q = _searchController.text.trim().toLowerCase();
    if (q.isEmpty) return _files;
    return _files
        .where((f) => f.uri.pathSegments.last.toLowerCase().contains(q))
        .toList();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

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
    final query = _searchController.text.trim();
    final visible = _visibleFiles;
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
                      TextField(
                        controller: _searchController,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          hintText: l.t('personalChat.searchFilesHint'),
                          prefixIcon: const Icon(Icons.search_rounded),
                          suffixIcon: query.isEmpty
                              ? null
                              : IconButton(
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() {});
                                  },
                                  icon: const Icon(Icons.close_rounded),
                                ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (visible.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 28),
                          child: Text(
                            l.t('personalChat.searchFilesEmpty'),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: AppColors.onSurfaceVariant),
                          ),
                        )
                      else
                        ...visible.map((file) {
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
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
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
                                title: _highlightedText(
                                  name,
                                  query,
                                  Theme.of(context).textTheme.bodyLarge,
                                  maxLines: 1,
                                ),
                                subtitle: Text(_size(file.lengthSync())),
                                onTap: () => _open(file),
                                trailing: IconButton(
                                  tooltip: l.t('personalChat.delete'),
                                  onPressed: () => _delete(file),
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                  ),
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
                                          ?.copyWith(
                                            color: AppColors.onSurface,
                                          ),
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

Widget _highlightedText(
  String text,
  String query,
  TextStyle? style, {
  int? maxLines,
}) {
  if (query.isEmpty) {
    return Text(
      text,
      style: style,
      maxLines: maxLines,
      overflow: maxLines != null ? TextOverflow.ellipsis : null,
    );
  }
  final lowerText = text.toLowerCase();
  final lowerQuery = query.toLowerCase();
  final spans = <TextSpan>[];
  var start = 0;
  while (true) {
    final idx = lowerText.indexOf(lowerQuery, start);
    if (idx < 0) {
      if (start < text.length) {
        spans.add(TextSpan(text: text.substring(start)));
      }
      break;
    }
    if (idx > start) {
      spans.add(TextSpan(text: text.substring(start, idx)));
    }
    spans.add(
      TextSpan(
        text: text.substring(idx, idx + query.length),
        style: TextStyle(
          backgroundColor: AppColors.amber.withValues(alpha: 0.35),
          color: AppColors.onSurface,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    start = idx + query.length;
  }
  return Text.rich(
    TextSpan(style: style, children: spans),
    maxLines: maxLines,
    overflow: maxLines != null ? TextOverflow.ellipsis : null,
  );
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
