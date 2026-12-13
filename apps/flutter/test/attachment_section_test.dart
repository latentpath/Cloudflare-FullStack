import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_template/features/todos/attachment_repository.dart';
import 'package:flutter_template/features/todos/attachment_section.dart';
import 'package:flutter_template/l10n/generated/app_localizations.dart';

class TestFile extends XFile {
  TestFile() : super('a.pdf');
  @override
  String get name => 'a.pdf';
  @override
  Future<int> length() async => 2;
  @override
  Stream<Uint8List> openRead([int? start, int? end]) =>
      Stream.value(Uint8List.fromList([1, 2]));
}

class LostResponseRepository implements AttachmentRepository {
  final inner = FakeAttachmentRepository();
  bool failList = false;
  @override
  Future<List<Attachment>> list(String id) async {
    if (failList) throw StateError('offline');
    return inner.list(id);
  }

  @override
  Future<Attachment> upload(
    String id,
    String name,
    String type,
    Uint8List bytes, {
    void Function(int, int)? onProgress,
  }) async {
    await inner.upload(id, name, type, bytes);
    throw StateError('response lost');
  }

  @override
  Future<void> delete(String id, String attachmentId) async {
    await inner.delete(id, attachmentId);
    throw StateError('response lost');
  }

  @override
  Future<Uint8List> download(String id, String attachmentId) =>
      inner.download(id, attachmentId);
}

void main() {
  testWidgets('cancelling selection keeps the list unchanged', (tester) async {
    final repo = FakeAttachmentRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          attachmentRepositoryProvider.overrideWithValue(repo),
          attachmentPickerProvider.overrideWithValue(() async => null),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: AttachmentSection(todoId: 'one')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add attachment'));
    await tester.pumpAndSettle();
    expect(find.text('No attachments'), findsOneWidget);
    expect(await repo.list('one'), isEmpty);
  });
  testWidgets(
    'lost upload and delete responses refresh the list and keep the error',
    (tester) async {
      final repo = LostResponseRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            attachmentRepositoryProvider.overrideWithValue(repo),
            attachmentPickerProvider.overrideWithValue(() async => TestFile()),
          ],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(
                child: AttachmentSection(todoId: 'one'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add attachment'));
      await tester.pumpAndSettle();
      expect(find.text('a.pdf'), findsOneWidget);
      expect(
        find.text('Attachment operation failed. Please retry.'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(find.text('a.pdf'), findsNothing);
      expect(
        find.text('Attachment operation failed. Please retry.'),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'failed list refresh disables upload until explicit refresh succeeds',
    (tester) async {
      final repo = LostResponseRepository()..failList = true;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [attachmentRepositoryProvider.overrideWithValue(repo)],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: AttachmentSection(todoId: 'one')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'Add attachment'),
            )
            .onPressed,
        isNull,
      );
      repo.failList = false;
      await tester.tap(find.text('Refresh attachments'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'Add attachment'),
            )
            .onPressed,
        isNotNull,
      );
    },
  );
}
