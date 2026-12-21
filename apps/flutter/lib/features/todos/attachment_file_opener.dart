import 'dart:io';
import 'dart:typed_data';

import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import 'attachment_repository.dart';

Future<void> openAttachmentFile(Attachment item, Uint8List data) async {
  final base = await getTemporaryDirectory();
  final dir = await Directory('${base.path}/todo_attachments')
      .create(recursive: true);
  await for (final entity in dir.list()) {
    try {
      if (entity is File &&
          DateTime.now().difference((await entity.stat()).modified) >
              const Duration(days: 1)) {
        await entity.delete();
      }
    } catch (_) {
      /* best effort */
    }
  }
  final extension = switch (item.contentType) {
    'image/jpeg' => 'jpg',
    'image/png' => 'png',
    'application/pdf' => 'pdf',
    _ => throw const FormatException(),
  };
  final file = File(
    '${dir.path}/${DateTime.now().microsecondsSinceEpoch}.$extension',
  );
  await file.writeAsBytes(data, flush: true);
  final result = await OpenFilex.open(file.path, type: item.contentType);
  if (result.type != ResultType.done) throw StateError('Open failed');
}
