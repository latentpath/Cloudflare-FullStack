import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_routes.dart';
import '../../app/config/app_config.dart';
import '../../app/settings/settings.dart';
import '../../core/widgets/async_status.dart';
import '../../l10n/generated/app_localizations.dart';
import 'todo_repository.dart';
import 'todo_providers.dart';
import 'todo_list_item.dart';

export 'todo_form_page.dart';
export 'todo_providers.dart';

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
    final message = todoFailureMessage(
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
                      message: todoFailureMessage(l, _error!, saving: false),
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
                                  todoFailureMessage(l, _error!, saving: false),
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
                        return TodoListItem(
                          todo: todo,
                          busy: _busyIds.contains(todo.id),
                          onToggle: (value) => _toggle(todo, value),
                          onEdit: () => _openForm(todo),
                          onDelete: () => _delete(todo),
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
