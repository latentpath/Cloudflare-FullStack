import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_template/features/todos/attachment_repository.dart';

void main() {
  test(
    'fake attachments support upload, download, limit and deletion',
    () async {
      final repository = FakeAttachmentRepository();
      final bytes = Uint8List.fromList([1, 2, 3]);
      final first = await repository.upload(
        'todo',
        'a.pdf',
        'application/pdf',
        bytes,
      );
      await repository.upload('todo', 'b.pdf', 'application/pdf', bytes);
      await repository.upload('todo', 'c.pdf', 'application/pdf', bytes);
      expect(await repository.list('todo'), hasLength(3));
      expect(await repository.download('todo', first.id), bytes);
      await expectLater(
        repository.upload('todo', 'd.pdf', 'application/pdf', bytes),
        throwsA(isA<AttachmentLimitException>()),
      );
      await repository.delete('todo', first.id);
      expect(await repository.list('todo'), hasLength(2));
      expect(await repository.list('other'), isEmpty);
    },
  );
}
