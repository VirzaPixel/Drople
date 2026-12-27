import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

class PersonalChat {
  PersonalChat._();

  static Future<Directory> _directory() async {
    final docs = await getApplicationDocumentsDirectory();
    final dropleRoot = '${docs.path}${Platform.pathSeparator}Drople';
    final directory = Directory(
      '$dropleRoot${Platform.pathSeparator}PersonalChat',
    );
    if (!await directory.exists()) {
      final legacy = Directory(
        '$dropleRoot${Platform.pathSeparator}MyFileGua',
      );
      if (await legacy.exists()) {
        await legacy.rename(directory.path);
      }
    }
    await directory.create(recursive: true);
    return directory;
  }

  static Future<File> _messagesFile() async {
    final directory = await _directory();
    return File('${directory.path}${Platform.pathSeparator}.messages.json');
  }

  static Future<File> _fileViewState() async {
    final directory = await _directory();
    return File('${directory.path}${Platform.pathSeparator}.file_view.json');
  }

  static Future<File> _trashViewState() async {
    final directory = await _directory();
    return File('${directory.path}${Platform.pathSeparator}.trash_view.json');
  }

  static Future<List<File>> listFiles() async {
    final directory = await _directory();
    final files = directory
        .listSync()
        .whereType<File>()
        .where((file) => !file.uri.pathSegments.last.startsWith('.'))
        .toList();
    files.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    return files;
  }

  static Future<int> unseenFileCount() async {
    final stateFile = await _fileViewState();
    var lastViewed = 0;
    if (await stateFile.exists()) {
      try {
        final state =
            jsonDecode(await stateFile.readAsString()) as Map<String, dynamic>;
        lastViewed = (state['last_viewed'] as num?)?.toInt() ?? 0;
      } catch (_) {}
    }
    final files = await listFiles();
    final fileNames = files.map((file) => file.uri.pathSegments.last).toSet();
    final messages = await listMessages();
    return messages
        .where(
          (message) =>
              message.attachmentName != null &&
              message.createdAt > lastViewed &&
              fileNames.contains(message.attachmentName),
        )
        .length;
  }

  static Future<void> markFilesViewed() async {
    final stateFile = await _fileViewState();
    await stateFile.writeAsString(
      jsonEncode({'last_viewed': DateTime.now().millisecondsSinceEpoch}),
      flush: true,
    );
  }

  static Future<List<File>> addFiles(List<PlatformFile> picked) async {
    final directory = await _directory();
    final added = <File>[];
    for (final item in picked) {
      final source = item.path;
      if (source == null) continue;
      var target = File(
        '${directory.path}${Platform.pathSeparator}${item.name}',
      );
      if (await target.exists()) {
        final dot = item.name.lastIndexOf('.');
        final stem = dot > 0 ? item.name.substring(0, dot) : item.name;
        final extension = dot > 0 ? item.name.substring(dot) : '';
        target = File(
          '${directory.path}${Platform.pathSeparator}${stem}_${DateTime.now().microsecondsSinceEpoch}$extension',
        );
      }
      added.add(await File(source).copy(target.path));
    }
    return added;
  }

  static Future<void> deleteFile(File file) async {
    if (await file.exists()) await file.delete();
  }

  static Future<List<PersonalChatMessage>> _readAllMessages() async {
    final file = await _messagesFile();
    if (!await file.exists()) return [];
    try {
      final values = jsonDecode(await file.readAsString()) as List<dynamic>;
      return values
          .map(
            (value) =>
                PersonalChatMessage.fromJson(value as Map<String, dynamic>),
          )
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _writeAllMessages(
    List<PersonalChatMessage> messages,
  ) async {
    final file = await _messagesFile();
    await file.writeAsString(
      jsonEncode(messages.map((message) => message.toJson()).toList()),
      flush: true,
    );
  }

  static Future<List<PersonalChatMessage>> listMessages() async {
    final messages = await _readAllMessages();
    return messages.where((message) => message.deletedAt == null).toList();
  }

  static Future<List<PersonalChatMessage>> listDeletedMessages() async {
    final messages = await _readAllMessages();
    final deleted = messages
        .where((message) => message.deletedAt != null)
        .toList();
    deleted.sort((a, b) => b.deletedAt!.compareTo(a.deletedAt!));
    return deleted;
  }

  static Future<int> unseenDeletedCount() async {
    final stateFile = await _trashViewState();
    var lastViewed = 0;
    if (await stateFile.exists()) {
      try {
        final state =
            jsonDecode(await stateFile.readAsString()) as Map<String, dynamic>;
        lastViewed = (state['last_viewed'] as num?)?.toInt() ?? 0;
      } catch (_) {}
    }
    final deleted = await listDeletedMessages();
    return deleted
        .where((message) => (message.deletedAt ?? 0) > lastViewed)
        .length;
  }

  static Future<void> markTrashViewed() async {
    final stateFile = await _trashViewState();
    await stateFile.writeAsString(
      jsonEncode({'last_viewed': DateTime.now().millisecondsSinceEpoch}),
      flush: true,
    );
  }

  static Future<void> deleteMessage(String id) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final messages = await _readAllMessages();
    final updated = messages
        .map((message) => message.id == id
            ? message.copyWith(deletedAt: now, pinned: false)
            : message)
        .toList();
    await _writeAllMessages(updated);
  }

  static Future<void> setMessagePinned(String id, bool pinned) async {
    final messages = await _readAllMessages();
    final updated = messages
        .map((message) =>
            message.id == id ? message.copyWith(pinned: pinned) : message)
        .toList();
    await _writeAllMessages(updated);
  }

  static Future<void> editMessage(String id, String text) async {
    final messages = await _readAllMessages();
    final updated = messages
        .map((message) => message.id == id
            ? message.copyWith(text: text.trim())
            : message)
        .toList();
    await _writeAllMessages(updated);
  }

  static Future<void> restoreMessage(String id) async {
    final messages = await _readAllMessages();
    final updated = messages
        .map((message) =>
            message.id == id ? message.copyWith(clearDeletedAt: true) : message)
        .toList();
    await _writeAllMessages(updated);
  }

  static Future<void> deleteMessagePermanently(String id) async {
    final messages = await _readAllMessages();
    messages.removeWhere((message) => message.id == id);
    await _writeAllMessages(messages);
  }

  static Future<void> emptyTrash() async {
    final messages = await _readAllMessages();
    messages.removeWhere((message) => message.deletedAt != null);
    await _writeAllMessages(messages);
  }

  static Future<void> addMessage(String text) async {
    await _appendMessage(
      PersonalChatMessage(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        text: text.trim(),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  static Future<void> addAttachmentMessage(String fileName) async {
    await _appendMessage(
      PersonalChatMessage(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        text: '',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        attachmentName: fileName,
      ),
    );
  }

  static Future<void> _appendMessage(PersonalChatMessage message) async {
    final messages = await _readAllMessages();
    messages.add(message);
    await _writeAllMessages(messages);
  }
}

class PersonalChatMessage {
  const PersonalChatMessage({
    required this.id,
    required this.text,
    required this.createdAt,
    this.attachmentName,
    this.deletedAt,
    this.pinned = false,
  });

  final String id;
  final String text;
  final int createdAt;
  final String? attachmentName;
  final int? deletedAt;
  final bool pinned;

  PersonalChatMessage copyWith({
    String? text,
    int? deletedAt,
    bool clearDeletedAt = false,
    bool? pinned,
  }) => PersonalChatMessage(
    id: id,
    text: text ?? this.text,
    createdAt: createdAt,
    attachmentName: attachmentName,
    deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    pinned: pinned ?? this.pinned,
  );

  factory PersonalChatMessage.fromJson(Map<String, dynamic> json) =>
      PersonalChatMessage(
        id: json['id'] as String,
        text: json['text'] as String,
        createdAt: (json['created_at'] as num).toInt(),
        attachmentName: json['attachment_name'] as String?,
        deletedAt: (json['deleted_at'] as num?)?.toInt(),
        pinned: json['pinned'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    'created_at': createdAt,
    if (attachmentName != null) 'attachment_name': attachmentName,
    if (deletedAt != null) 'deleted_at': deletedAt,
    if (pinned) 'pinned': true,
  };
}
