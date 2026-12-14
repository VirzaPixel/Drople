import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../widgets/note_canvas.dart';

enum NoteExportOutcome { saved, cancelled, empty }

class NoteExportResult {
  const NoteExportResult(this.outcome, {this.fileName, this.uri});

  final NoteExportOutcome outcome;
  final String? fileName;
  final Uri? uri;
}

String sanitizeNoteFileName(
  String title, {
  String fallback = 'catatan',
  int maxLength = 80,
}) {
  var name = title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ');
  name = name.replaceAll(RegExp(r'\s+'), ' ').trim();
  name = name.replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '');
  if (name.length > maxLength) {
    name = name.substring(0, maxLength).trim();
  }
  if (name.isEmpty) name = fallback;
  return '$name.txt';
}

String buildNoteTxt(String title, String rawContent) {
  final body = splitNoteContent(rawContent).text.trimRight();
  final header = title.trim();
  if (header.isEmpty) return '$body\n';
  return '$header\n\n$body\n';
}

Future<NoteExportResult> exportNoteAsTxt({
  required String title,
  required String rawContent,
  String fallbackName = 'catatan',
  String? dialogTitle,
}) async {
  final body = splitNoteContent(rawContent).text.trim();
  if (body.isEmpty) {
    return const NoteExportResult(NoteExportOutcome.empty);
  }
  final fileName = sanitizeNoteFileName(title, fallback: fallbackName);
  final bytes = Uint8List.fromList(
    utf8.encode(buildNoteTxt(title, rawContent)),
  );
  final uri = await FilePicker.saveFile(
    fileName: fileName,
    bytes: bytes,
    mimeType: 'text/plain',
    dialogTitle: dialogTitle,
  );
  if (uri == null) {
    return const NoteExportResult(NoteExportOutcome.cancelled);
  }
  return NoteExportResult(
    NoteExportOutcome.saved,
    fileName: fileName,
    uri: uri,
  );
}
