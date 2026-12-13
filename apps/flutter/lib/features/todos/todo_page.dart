import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_routes.dart';
import '../../app/config/app_config.dart';
import '../../app/settings/settings.dart';
import '../../core/errors/app_failure.dart';
import '../../core/widgets/async_status.dart';
import '../../l10n/generated/app_localizations.dart';
import 'todo_repository.dart';
import 'attachment_section.dart';

final todoRepositoryProvider = Provider<TodoRepository>(
  (ref) => throw StateError('Todo repository not configured'),
);

final todosProvider = FutureProvider.autoDispose<List<Todo>>(
  (ref) => ref.watch(todoRepositoryProvider).fetch(),
);

String _failureMessage(
  AppLocalizations l,
  Object error, {
  required bool saving,
}) {
  final kind = error is AppException
      ? error.failure.kind
      : AppFailureKind.unknown;
  return switch (kind) {
    AppFailureKind.cancelled => '',
    AppFailureKind.timeout => l.errorTimeout,
    AppFailureKind.connection => l.errorConnection,
    AppFailureKind.unauthorized || AppFailureKind.forbidden => l.errorAccess,
    AppFailureKind.notFound => l.errorNotFound,
    AppFailureKind.rateLimited => l.errorRateLimited,
    AppFailureKind.server => l.errorServer,
    AppFailureKind.sessionUnavailable => l.sessionUnavailable,
    AppFailureKind.sessionOutcomeUnknown => l.sessionOutcomeUnknown,
    AppFailureKind.sessionStorageFailure => l.sessionStorageFailure,
    AppFailureKind.invalidResponse => l.errorInvalidResponse,
    AppFailureKind.invalidValue => l.todoInvalidRequest,
    AppFailureKind.storageRead ||
    AppFailureKind.storageWrite => saving ? l.todoSaveFailed : l.todoLoadFailed,
    AppFailureKind.unknown => saving ? l.todoSaveFailed : l.todoLoadFailed,
  };
}

enum _TodoAction { edit, delete }

class TodoListPage extends ConsumerStatefulWidget {
  const TodoListPage({super.key});

  @override
  ConsumerState<TodoListPage> createState() => _TodoListPageState();
}

class _TodoListPageState extends ConsumerState<TodoListPage> {
  final _busyIds = <String>{};
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  bool? _completed;
  List<Todo> _items = [];
  String? _cursor;
  Object? _error;
  bool _loading = true;
  bool _loadingMore = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    if (ref.read(appConfigProvider).dataSourceMode == DataSourceMode.api) {
      _loading = false;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final l = AppLocalizations.of(context);
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => PopScope(
            canPop: false,
            child: AlertDialog(
              title: Text(l.information),
              content: Text(l.sessionDeviceNotice),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: Text(l.sessionContinue),
                ),
              ],
            ),
          ),
        );
        if (mounted) _refresh();
      });
    } else {
      _refresh();
    }
  }

  @override
  void dispose() {
    _generation++;
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _error = null;
      _cursor = null;
      _items = [];
    });
    try {
      final page = await ref
          .read(todoRepositoryProvider)
          .fetchPage(q: _query, completed: _completed);
      if (!mounted || generation != _generation) return;
      setState(() {
        _items = page.items;
        _cursor = page.nextCursor;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _more() async {
    if (_loadingMore || _cursor == null) return;
    final generation = _generation;
    final cursor = _cursor;
    setState(() {
      _loadingMore = true;
      _error = null;
    });
    try {
      final page = await ref
          .read(todoRepositoryProvider)
          .fetchPage(q: _query, completed: _completed, cursor: cursor);
      if (!mounted || generation != _generation) return;
      setState(() {
        _items = [..._items, ...page.items];
        _cursor = page.nextCursor;
        _loadingMore = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error;
        _loadingMore = false;
      });
    }
  }

  void _searchChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      final query = text.trim();
      if (query != _query) {
        _query = query;
        _refresh();
      }
    });
  }

  Future<void> _toggle(Todo todo, bool completed) async {
    if (!_busyIds.add(todo.id)) return;
    setState(() {});
    try {
      await ref
          .read(todoRepositoryProvider)
          .update(todo.id, completed: completed);
      if (mounted) await _refresh();
    } catch (error) {
      if (mounted) _showFailure(error, saving: true);
    } finally {
      if (mounted) {
        setState(() => _busyIds.remove(todo.id));
      }
    }
  }

  Future<void> _delete(Todo todo) async {
    final l = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.todoDeleteTitle),
        content: Text(l.todoDeleteMessage),
        actions: [
          TextButton(
            onPressed: () => context.pop(false),
            child: Text(l.todoCancel),
          ),
          FilledButton(
            onPressed: () => context.pop(true),
            child: Text(l.todoDelete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await ref.read(todoRepositoryProvider).delete(todo.id);
      if (mounted) await _refresh();
    } catch (error) {
      if (mounted) _showFailure(error, saving: true);
    }
  }

  void _showFailure(Object error, {required bool saving}) {
    final message = _failureMessage(
      AppLocalizations.of(context),
      error,
      saving: saving,
    );
    if (message.isEmpty) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openForm([Todo? todo]) async {
    final saved = await context.push<bool>(AppRoutes.todoForm, extra: todo);
    if (saved == true && mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l.todoTitle),
        actions: [
          IconButton(
            tooltip: l.information,
            onPressed: () => showDialog<void>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                title: Text(l.information),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l.homeMessage),
                      if (ref.read(appConfigProvider).dataSourceMode ==
                          DataSourceMode.api) ...[
                        const SizedBox(height: 16),
                        Text(l.sessionDeviceNotice),
                      ],
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: Text(
                      MaterialLocalizations.of(dialogContext).closeButtonLabel,
                    ),
                  ),
                ],
              ),
            ),
            icon: const Icon(Icons.info_outline),
          ),
          IconButton(
            tooltip: l.healthTitle,
            onPressed: () => context.push(AppRoutes.health),
            icon: const Icon(Icons.cloud_outlined),
          ),
          IconButton(
            tooltip: l.openSettings,
            onPressed: () => context.push(AppRoutes.settings),
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: TextField(
                      key: const ValueKey('todo-search'),
                      controller: _search,
                      decoration: InputDecoration(
                        labelText: l.todoSearch,
                        prefixIcon: const Icon(Icons.search),
                      ),
                      onChanged: _searchChanged,
                    ),
                  ),
                  SegmentedButton<int>(
                    segments: [
                      ButtonSegment(value: 0, label: Text(l.todoFilterAll)),
                      ButtonSegment(value: 1, label: Text(l.todoFilterActive)),
                      ButtonSegment(value: 2, label: Text(l.todoFilterDone)),
                    ],
                    selected: {_completed == null ? 0 : (_completed! ? 2 : 1)},
                    onSelectionChanged: (values) {
                      final value = values.single;
                      final next = value == 0 ? null : value == 2;
                      if (next != _completed) {
                        _completed = next;
                        _refresh();
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? Center(child: LoadingStatus(label: l.loading))
                : _items.isEmpty && _error != null
                ? Center(
                    child: ErrorStatus(
                      message: _failureMessage(l, _error!, saving: false),
                      retryLabel: l.retry,
                      onRetry: _refresh,
                    ),
                  )
                : _items.isEmpty
                ? Center(
                    child: EmptyStatus(
                      message: _query.isEmpty && _completed == null
                          ? l.todoEmpty
                          : l.todoNoMatches,
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _refresh,
                    child: ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
                      itemCount: _items.length + 1,
                      itemBuilder: (context, index) {
                        if (index == _items.length) {
                          if (_loadingMore) {
                            return Center(
                              child: LoadingStatus(label: l.loading),
                            );
                          }
                          if (_error != null) {
                            return Column(
                              children: [
                                Text(
                                  _failureMessage(l, _error!, saving: false),
                                ),
                                TextButton(
                                  onPressed: _more,
                                  child: Text(l.retry),
                                ),
                              ],
                            );
                          }
                          if (_cursor != null) {
                            return TextButton(
                              onPressed: _more,
                              child: Text(l.todoLoadMore),
                            );
                          }
                          return Center(child: Text(l.todoEnd));
                        }
                        final todo = _items[index];
                        return Card(
                          child: CheckboxListTile(
                            key: ValueKey('todo-completed-${todo.id}'),
                            value: todo.completed,
                            onChanged: _busyIds.contains(todo.id)
                                ? null
                                : (value) => _toggle(todo, value ?? false),
                            controlAffinity: ListTileControlAffinity.leading,
                            title: InkWell(
                              onTap: () => _openForm(todo),
                              child: Text(
                                todo.title,
                                style: todo.completed
                                    ? const TextStyle(
                                        decoration: TextDecoration.lineThrough,
                                      )
                                    : null,
                              ),
                            ),
                            subtitle: todo.description.isEmpty
                                ? null
                                : Text(todo.description),
                            secondary: PopupMenuButton<_TodoAction>(
                              key: ValueKey('todo-actions-${todo.id}'),
                              tooltip: l.todoActions,
                              onSelected: (action) {
                                switch (action) {
                                  case _TodoAction.edit:
                                    _openForm(todo);
                                  case _TodoAction.delete:
                                    _delete(todo);
                                }
                              },
                              itemBuilder: (context) => [
                                PopupMenuItem(
                                  value: _TodoAction.edit,
                                  child: Text(l.todoEdit),
                                ),
                                PopupMenuItem(
                                  value: _TodoAction.delete,
                                  child: Text(l.todoDelete),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('todo-add'),
        onPressed: () => _openForm(),
        icon: const Icon(Icons.add),
        label: Text(l.todoAdd),
      ),
    );
  }
}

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
        setState(() => _failure = _failureMessage(l, error, saving: true));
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
