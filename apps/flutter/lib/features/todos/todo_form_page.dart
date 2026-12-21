import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../l10n/generated/app_localizations.dart';
import 'attachment_section.dart';
import 'todo_providers.dart';
import 'todo_repository.dart';

class TodoFormPage extends ConsumerStatefulWidget {
  const TodoFormPage({super.key, this.todo});

  final Todo? todo;

  @override
  ConsumerState<TodoFormPage> createState() => _TodoFormPageState();
}

class _TodoFormPageState extends ConsumerState<TodoFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  late final TextEditingController _descriptionController;
  bool _saving = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.todo?.title ?? '');
    _descriptionController = TextEditingController(
      text: widget.todo?.description ?? '',
    );
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  int _codePoints(String value) => value.runes.length;

  String? _validateTitle(String? value, AppLocalizations l) {
    final title = (value ?? '').trim();
    if (title.isEmpty) return l.todoTitleRequired;
    if (_codePoints(title) > 200) return l.todoTitleTooLong;
    return null;
  }

  String? _validateDescription(String? value, AppLocalizations l) =>
      _codePoints(value ?? '') > 2000 ? l.todoDescriptionTooLong : null;

  Future<void> _save() async {
    if (_saving) return;
    final l = AppLocalizations.of(context);
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _failure = null;
    });
    try {
      final repository = ref.read(todoRepositoryProvider);
      final title = _titleController.text.trim();
      final description = _descriptionController.text;
      if (widget.todo == null) {
        await repository.create(title: title, description: description);
      } else {
        await repository.update(
          widget.todo!.id,
          title: title,
          description: description,
        );
      }
      if (!mounted) return;
      setState(() => _saving = false);
      ref.invalidate(todosProvider);
      context.pop(true);
    } catch (error) {
      if (mounted) {
        setState(() => _failure = todoFailureMessage(l, error, saving: true));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.todo == null ? l.todoAdd : l.todoEdit),
        ),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              TextFormField(
                key: const ValueKey('todo-title-input'),
                controller: _titleController,
                enabled: !_saving,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: l.todoTitleLabel,
                  helperText:
                      '${_codePoints(_titleController.text.trim())}/200',
                ),
                validator: (value) => _validateTitle(value, l),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: const ValueKey('todo-description-input'),
                controller: _descriptionController,
                enabled: !_saving,
                minLines: 3,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: l.todoDescriptionLabel,
                  alignLabelWithHint: true,
                  helperText:
                      '${_codePoints(_descriptionController.text)}/2000',
                ),
                validator: (value) => _validateDescription(value, l),
                onChanged: (_) => setState(() {}),
              ),
              if (_failure case final failure?) ...[
                const SizedBox(height: 16),
                Text(
                  failure,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              if (_saving) const LinearProgressIndicator(),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(l.todoSave),
              ),
              if (widget.todo != null)
                AttachmentSection(todoId: widget.todo!.id),
            ],
          ),
        ),
      ),
    );
  }
}
