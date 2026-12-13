import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_template/app/app_routes.dart';
import 'package:flutter_template/app/config/app_config.dart';
import 'package:flutter_template/app/settings/settings.dart';
import 'package:flutter_template/core/errors/app_failure.dart';
import 'package:flutter_template/features/todos/todo_page.dart';
import 'package:flutter_template/features/todos/todo_repository.dart';
import 'package:flutter_template/l10n/generated/app_localizations.dart';

Todo makeTodo({
  String id = 'todo-1',
  String title = 'Buy milk',
  String description = '',
  bool completed = false,
}) {
  final time = DateTime.utc(2026, 12, 1);
  return Todo(
    id: id,
    title: title,
    description: description,
    completed: completed,
    createdAt: time,
    updatedAt: time,
  );
}

Widget appFor(
  TodoRepository repository, {
  Locale locale = const Locale('en'),
  AppConfig? config,
}) {
  final router = GoRouter(
    initialLocation: AppRoutes.todos,
    routes: [
      GoRoute(path: AppRoutes.todos, builder: (_, _) => const TodoListPage()),
      GoRoute(
        path: AppRoutes.todoForm,
        builder: (_, state) => TodoFormPage(todo: state.extra as Todo?),
      ),
    ],
  );
  return ProviderScope(
    retry: (_, _) => null,
    overrides: [
      todoRepositoryProvider.overrideWithValue(repository),
      appConfigProvider.overrideWithValue(config ?? AppConfig.parse()),
    ],
    child: MaterialApp.router(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      routerConfig: router,
    ),
  );
}

void main() {
  testWidgets('API mode shows device warning before loading todos', (
    tester,
  ) async {
    final repository = _RecordingFake(initialTodos: []);
    final config = AppConfig.parse(
      dataSourceMode: 'api',
      apiBaseUri: 'https://api.cloudflare.com',
    );
    await tester.pumpWidget(appFor(repository, config: config));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('This anonymous account is tied to this device'),
      findsOneWidget,
    );
    expect(repository.calls, isEmpty);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(repository.calls, isNotEmpty);
  });
  testWidgets('information includes device notice only in API mode', (
    tester,
  ) async {
    final config = AppConfig.parse(
      dataSourceMode: 'api',
      apiBaseUri: 'https://api.cloudflare.com',
    );
    await tester.pumpWidget(appFor(FakeTodoRepository(), config: config));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Information'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('This anonymous account is tied to this device'),
      findsOneWidget,
    );
  });
  testWidgets('shows localized outcome-unknown session guidance', (
    tester,
  ) async {
    await tester.pumpWidget(
      appFor(_FailureRepository(AppFailureKind.sessionOutcomeUnknown)),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('The account request could not be confirmed'),
      findsOneWidget,
    );
  });

  testWidgets('shows localized revoked-session guidance in Chinese', (
    tester,
  ) async {
    await tester.pumpWidget(
      appFor(
        _FailureRepository(AppFailureKind.sessionUnavailable),
        locale: const Locale('zh'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('账户凭证不可用或已被撤销'), findsOneWidget);
  });

  testWidgets('CRUD refreshes membership under the current search and filter', (
    tester,
  ) async {
    final repository = _RecordingFake(
      initialTodos: [makeTodo(title: 'milk original')],
    );
    await tester.pumpWidget(appFor(repository));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('todo-search')), 'milk');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Incomplete'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('todo-add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('todo-title-input')),
      'milk new',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('milk new'), findsOneWidget);
    expect(repository.calls.last, ('milk', false, null));
    await tester.tap(find.text('milk new'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('todo-title-input')),
      'other',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('other'), findsNothing);
    expect(find.text('milk original'), findsOneWidget);
    expect(repository.calls.last, ('milk', false, null));
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('todo-completed-todo-1')),
        matching: find.byType(Checkbox),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('milk original'), findsNothing);
    expect(repository.calls.last, ('milk', false, null));
    await tester.tap(find.text('Completed'));
    await tester.pumpAndSettle();
    expect(find.text('milk original'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('todo-actions-todo-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(find.text('milk original'), findsNothing);
    expect(repository.calls.last, ('milk', true, null));
  });
  testWidgets('changing filters discards the cursor and ignores an old page', (
    tester,
  ) async {
    final repository = _ControlledPages();
    await tester.pumpWidget(appFor(repository));
    repository.pages[0].complete(
      TodoPage([makeTodo(title: 'First')], 'cursor-1'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load more'));
    await tester.pump();
    expect(repository.cursors[1], 'cursor-1');
    await tester.tap(find.text('Completed'));
    await tester.pump();
    expect(repository.cursors[2], isNull);
    expect(repository.filters[2], isTrue);
    repository.pages[2].complete(TodoPage([makeTodo(title: 'Current')], null));
    await tester.pump();
    repository.pages[1].complete(TodoPage([makeTodo(title: 'Stale')], null));
    await tester.pumpAndSettle();
    expect(find.text('Current'), findsOneWidget);
    expect(find.text('Stale'), findsNothing);
    expect(find.text('First'), findsNothing);
  });
  testWidgets('search and status filter combine and reset the page', (
    tester,
  ) async {
    final repository = FakeTodoRepository(
      initialTodos: [
        makeTodo(id: '1', title: 'milk active'),
        makeTodo(id: '2', title: 'milk done', completed: true),
        makeTodo(id: '3', title: 'other done', completed: true),
      ],
    );
    await tester.pumpWidget(appFor(repository));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('todo-search')), 'milk');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Completed'));
    await tester.pumpAndSettle();
    expect(find.text('milk done'), findsOneWidget);
    expect(find.text('milk active'), findsNothing);
    expect(find.text('other done'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('todo-search')),
      'missing',
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('No matching todos'), findsOneWidget);
  });
  testWidgets('debounces search and ignores older responses', (tester) async {
    final repository = _ControlledPages();
    await tester.pumpWidget(appFor(repository));
    await tester.enterText(find.byKey(const ValueKey('todo-search')), 'new');
    await tester.pump(const Duration(milliseconds: 299));
    expect(repository.queries, ['']);
    await tester.pump(const Duration(milliseconds: 1));
    expect(repository.queries, ['', 'new']);
    repository.pages[1].complete(
      TodoPage([makeTodo(title: 'New result')], null),
    );
    await tester.pump();
    repository.pages[0].complete(
      TodoPage([makeTodo(title: 'Old result')], null),
    );
    await tester.pumpAndSettle();
    expect(find.text('New result'), findsOneWidget);
    expect(find.text('Old result'), findsNothing);
  });

  testWidgets('retains the first page and retries a failed next page', (
    tester,
  ) async {
    final repository = _ControlledPages();
    await tester.pumpWidget(appFor(repository));
    repository.pages[0].complete(TodoPage([makeTodo(title: 'First')], 'next'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load more'));
    await tester.pump();
    repository.pages[1].completeError(Exception('offline'));
    await tester.pumpAndSettle();
    expect(find.text('First'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    repository.pages[2].complete(
      TodoPage([makeTodo(id: '2', title: 'Second')], null),
    );
    await tester.pumpAndSettle();
    expect(find.text('First'), findsOneWidget);
    expect(find.text('Second'), findsOneWidget);
    expect(find.text('Load more'), findsNothing);
  });

  testWidgets('loading a next page prevents duplicate requests', (
    tester,
  ) async {
    final repository = _ControlledPages();
    await tester.pumpWidget(appFor(repository));
    repository.pages[0].complete(TodoPage([makeTodo()], 'next'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load more'));
    await tester.pump();
    expect(repository.pages, hasLength(2));
    expect(find.text('Load more'), findsNothing);
    repository.pages[1].complete(const TodoPage([], null));
    await tester.pumpAndSettle();
    expect(find.text('No more todos'), findsOneWidget);
  });

  testWidgets('renders a loading state while the list request is pending', (
    tester,
  ) async {
    final repository = _PendingRepository();
    await tester.pumpWidget(appFor(repository));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    repository.result.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('No to-dos yet.'), findsOneWidget);
  });

  testWidgets('shows list, creates and edits a todo', (tester) async {
    final repository = FakeTodoRepository();
    await tester.pumpWidget(appFor(repository));
    await tester.pumpAndSettle();
    expect(find.text('No to-dos yet.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('todo-add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('todo-title-input')),
      'Call Sam',
    );
    await tester.enterText(
      find.byKey(const ValueKey('todo-description-input')),
      'At lunch',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Call Sam'), findsOneWidget);
    expect(find.text('At lunch'), findsOneWidget);

    await tester.tap(find.text('Call Sam'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('todo-title-input')),
      'Call Sam today',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Call Sam today'), findsOneWidget);
    expect(find.text('Call Sam'), findsNothing);
  });

  testWidgets(
    'prevents leaving while save is pending and refreshes on success',
    (tester) async {
      final repository = _DelayedCreateRepository();
      await tester.pumpWidget(appFor(repository));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('todo-add')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('todo-title-input')),
        'Slow save',
      );
      await tester.tap(find.text('Save'));
      await tester.pump();

      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('todo-title-input')), findsOneWidget);

      repository.createResult.complete(makeTodo(title: 'Slow save'));
      await tester.pumpAndSettle();
      expect(find.text('Slow save'), findsOneWidget);
      expect(find.byKey(const ValueKey('todo-title-input')), findsNothing);
    },
  );

  testWidgets('validates title and description lengths before saving', (
    tester,
  ) async {
    final repository = FakeTodoRepository();
    await tester.pumpWidget(appFor(repository));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('todo-add')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a title.'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('todo-title-input')),
      List.filled(201, 'x').join(),
    );
    await tester.enterText(
      find.byKey(const ValueKey('todo-description-input')),
      List.filled(2001, 'x').join(),
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Title must be 200 characters or fewer.'), findsOneWidget);
    expect(
      find.text('Description must be 2000 characters or fewer.'),
      findsOneWidget,
    );
    expect(await repository.fetch(), isEmpty);
  });

  testWidgets('toggles completion and asks before deleting', (tester) async {
    final todo = makeTodo();
    final repository = FakeTodoRepository(initialTodos: [todo]);
    await tester.pumpWidget(appFor(repository));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect((await repository.fetch()).single.completed, isTrue);

    await tester.tap(find.byKey(const ValueKey('todo-actions-todo-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this to-do?'), findsOneWidget);
    expect((await repository.fetch()), hasLength(1));
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(await repository.fetch(), isEmpty);
    expect(find.text('No to-dos yet.'), findsOneWidget);
  });

  testWidgets('shows a localized load error and retries', (tester) async {
    final repository = _RetryRepository();
    await tester.pumpWidget(appFor(repository, locale: const Locale('zh')));
    await tester.pumpAndSettle();
    expect(find.text('无法连接，请检查网络。'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('暂无待办事项。'), findsOneWidget);
    expect(repository.calls, 2);
  });

  testWidgets('keeps unsaved text visible after a network failure', (
    tester,
  ) async {
    final repository = _FailingCreateRepository();
    await tester.pumpWidget(appFor(repository));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('todo-add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('todo-title-input')),
      'Keep this draft',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(
      find.text('Could not connect. Check your connection.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextFormField>(find.byKey(const ValueKey('todo-title-input')))
          .controller!
          .text,
      'Keep this draft',
    );
    expect(find.text('Save'), findsOneWidget);
  });
}

final class _PendingRepository implements TodoRepository {
  @override
  Future<TodoPage> fetchPage({
    String q = '',
    bool? completed,
    String? cursor,
  }) async => TodoPage(await fetch(), null);

  final result = Completer<List<Todo>>();

  @override
  Future<List<Todo>> fetch() => result.future;

  @override
  Future<Todo> create({required String title, String description = ''}) =>
      throw UnimplementedError();

  @override
  Future<void> delete(String id) => throw UnimplementedError();

  @override
  Future<Todo> update(
    String id, {
    String? title,
    String? description,
    bool? completed,
  }) => throw UnimplementedError();
}

final class _FailingCreateRepository implements TodoRepository {
  @override
  Future<TodoPage> fetchPage({
    String q = '',
    bool? completed,
    String? cursor,
  }) async => TodoPage(await fetch(), null);

  @override
  Future<List<Todo>> fetch() async => [];

  @override
  Future<Todo> create({required String title, String description = ''}) =>
      Future.error(const AppException(AppFailure(AppFailureKind.connection)));

  @override
  Future<void> delete(String id) => throw UnimplementedError();

  @override
  Future<Todo> update(
    String id, {
    String? title,
    String? description,
    bool? completed,
  }) => throw UnimplementedError();
}

final class _RetryRepository implements TodoRepository {
  @override
  Future<TodoPage> fetchPage({
    String q = '',
    bool? completed,
    String? cursor,
  }) async => TodoPage(await fetch(), null);

  var calls = 0;

  @override
  Future<List<Todo>> fetch() async {
    calls++;
    if (calls == 1) {
      throw const AppException(AppFailure(AppFailureKind.connection));
    }
    return [];
  }

  @override
  Future<Todo> create({required String title, String description = ''}) =>
      throw UnimplementedError();

  @override
  Future<void> delete(String id) => throw UnimplementedError();

  @override
  Future<Todo> update(
    String id, {
    String? title,
    String? description,
    bool? completed,
  }) => throw UnimplementedError();
}

final class _DelayedCreateRepository implements TodoRepository {
  @override
  Future<TodoPage> fetchPage({
    String q = '',
    bool? completed,
    String? cursor,
  }) async => TodoPage(await fetch(), null);

  final createResult = Completer<Todo>();
  var savedTodo = <Todo>[];

  @override
  Future<List<Todo>> fetch() async => savedTodo;

  @override
  Future<Todo> create({required String title, String description = ''}) async {
    final todo = await createResult.future;
    savedTodo = [todo];
    return todo;
  }

  @override
  Future<void> delete(String id) async => throw UnimplementedError();

  @override
  Future<Todo> update(
    String id, {
    String? title,
    String? description,
    bool? completed,
  }) async => throw UnimplementedError();
}

class _RecordingFake implements TodoRepository {
  _RecordingFake({required List<Todo> initialTodos})
    : delegate = FakeTodoRepository(initialTodos: initialTodos);
  final FakeTodoRepository delegate;
  final calls = <(String, bool?, String?)>[];

  @override
  Future<TodoPage> fetchPage({String q = '', bool? completed, String? cursor}) {
    calls.add((q, completed, cursor));
    return delegate.fetchPage(q: q, completed: completed, cursor: cursor);
  }

  @override
  Future<List<Todo>> fetch() => delegate.fetch();
  @override
  Future<Todo> create({required String title, String description = ''}) =>
      delegate.create(title: title, description: description);
  @override
  Future<Todo> update(
    String id, {
    String? title,
    String? description,
    bool? completed,
  }) => delegate.update(
    id,
    title: title,
    description: description,
    completed: completed,
  );
  @override
  Future<void> delete(String id) => delegate.delete(id);
}

class _FailureRepository implements TodoRepository {
  _FailureRepository(this.kind);
  final AppFailureKind kind;
  @override
  Future<TodoPage> fetchPage({
    String q = '',
    bool? completed,
    String? cursor,
  }) => Future.error(AppException(AppFailure(kind)));
  @override
  Future<List<Todo>> fetch() => Future.error(AppException(AppFailure(kind)));
  @override
  Future<Todo> create({required String title, String description = ''}) =>
      throw UnimplementedError();
  @override
  Future<void> delete(String id) => throw UnimplementedError();
  @override
  Future<Todo> update(
    String id, {
    String? title,
    String? description,
    bool? completed,
  }) => throw UnimplementedError();
}

class _ControlledPages implements TodoRepository {
  final queries = <String>[];
  final cursors = <String?>[];
  final filters = <bool?>[];
  final pages = <Completer<TodoPage>>[];
  @override
  Future<TodoPage> fetchPage({String q = '', bool? completed, String? cursor}) {
    queries.add(q);
    cursors.add(cursor);
    filters.add(completed);
    final result = Completer<TodoPage>();
    pages.add(result);
    return result.future;
  }

  @override
  Future<List<Todo>> fetch() async => [];
  @override
  Future<Todo> create({required String title, String description = ''}) =>
      throw UnimplementedError();
  @override
  Future<Todo> update(
    String id, {
    String? title,
    String? description,
    bool? completed,
  }) => throw UnimplementedError();
  @override
  Future<void> delete(String id) => throw UnimplementedError();
}
