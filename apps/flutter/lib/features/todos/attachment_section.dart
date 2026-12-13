import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../../l10n/generated/app_localizations.dart';
import 'attachment_repository.dart';

final attachmentRepositoryProvider = Provider<AttachmentRepository>(
  (ref) => throw StateError('Attachment repository not configured'),
);
final attachmentPickerProvider = Provider<Future<XFile?> Function()>(
  (ref) =>
      () => openFile(
        acceptedTypeGroups: [
          const XTypeGroup(
            label: 'JPEG, PNG, PDF',
            extensions: ['jpg', 'jpeg', 'png', 'pdf'],
          ),
        ],
      ),
);

class AttachmentSection extends ConsumerStatefulWidget {
  const AttachmentSection({super.key, required this.todoId});
  final String todoId;
  @override
  ConsumerState<AttachmentSection> createState() => _AttachmentSectionState();
}

class _AttachmentSectionState extends ConsumerState<AttachmentSection> {
  List<Attachment> _items = [];
  bool _busy = false;
  double? _progress;
  String? _error;
  bool _stale = true;
  int _generation = 0;
  @override
  void initState() {
    super.initState();
    Future.microtask(_reload);
  }

  @override
  void didUpdateWidget(covariant AttachmentSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.todoId != widget.todoId) {
      _generation++;
      _items = [];
      _stale = true;
      Future.microtask(_reload);
    }
  }

  Future<void> _reload() async {
    if (!mounted) return;
    final generation = ++_generation;
    try {
      final items = await ref
          .read(attachmentRepositoryProvider)
          .list(widget.todoId);
      if (mounted && generation == _generation) {
        setState(() {
          _items = items;
          _stale = false;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _stale = true;
          _error = AppLocalizations.of(context).attachmentFailed;
        });
      }
    }
  }

  Future<void> _add() async {
    if (_busy || _items.length >= 3) return;
    final l = AppLocalizations.of(context);
    final todoId = widget.todoId;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final file = await ref.read(attachmentPickerProvider)();
      if (file == null) return;
      final name = file.name;
      final extension = name.split('.').last.toLowerCase();
      final type = switch (extension) {
        'jpg' || 'jpeg' => 'image/jpeg',
        'png' => 'image/png',
        'pdf' => 'application/pdf',
        _ => '',
      };
      if (type.isEmpty || await file.length() > 5 * 1024 * 1024) {
        if (mounted) setState(() => _error = l.attachmentTooLarge);
        return;
      }
      final builder = BytesBuilder(copy: false);
      var total = 0;
      await for (final chunk in file.openRead()) {
        total += chunk.length;
        if (total > 5 * 1024 * 1024) {
          if (mounted) setState(() => _error = l.attachmentTooLarge);
          return;
        }
        builder.add(chunk);
      }
      if (total == 0) {
        if (mounted) setState(() => _error = l.attachmentTooLarge);
        return;
      }
      if (!mounted || widget.todoId != todoId) return;
      await ref
          .read(attachmentRepositoryProvider)
          .upload(
            todoId,
            name,
            type,
            builder.takeBytes(),
            onProgress: (sent, size) {
              if (mounted && size > 0) setState(() => _progress = sent / size);
            },
          );
      await _reload();
    } on AttachmentLimitException {
      await _reload();
      if (mounted) setState(() => _error = l.attachmentLimit);
    } catch (_) {
      await _reload();
      if (mounted) setState(() => _error = l.attachmentFailed);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _open(Attachment item) async {
    final l = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await ref
          .read(attachmentRepositoryProvider)
          .download(widget.todoId, item.id);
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
    } catch (_) {
      if (mounted) setState(() => _error = l.attachmentFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(Attachment item) async {
    final l = AppLocalizations.of(context);
    final todoId = widget.todoId;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.attachmentDelete),
        content: Text(item.filename),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.attachmentCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.attachmentRemove),
          ),
        ],
      ),
    );
    if (yes != true || !mounted || widget.todoId != todoId) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(attachmentRepositoryProvider).delete(todoId, item.id);
      await _reload();
    } catch (_) {
      await _reload();
      if (mounted) setState(() => _error = l.attachmentFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 24),
        Text(l.attachmentTitle, style: Theme.of(context).textTheme.titleMedium),
        if (_items.isEmpty) Text(l.attachmentEmpty),
        for (final item in _items)
          ListTile(
            title: Text(item.filename),
            subtitle: Text('${item.size} B'),
            onTap: _busy || _stale ? null : () => _open(item),
            trailing: IconButton(
              tooltip: l.attachmentRemove,
              onPressed: _busy || _stale ? null : () => _delete(item),
              icon: const Icon(Icons.delete_outline),
            ),
          ),
        if (_busy) LinearProgressIndicator(value: _progress),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        TextButton.icon(
          onPressed: _busy || _stale || _items.length >= 3 ? null : _add,
          icon: const Icon(Icons.attach_file),
          label: Text(l.attachmentAdd),
        ),
        Text(l.attachmentLimit),
        TextButton(
          onPressed: _busy ? null : _reload,
          child: Text(l.attachmentRefresh),
        ),
      ],
    );
  }
}
