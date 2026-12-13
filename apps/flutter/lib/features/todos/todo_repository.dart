import '../../core/errors/app_failure.dart';

final class Todo {
  const Todo({
    required this.id,
    required this.title,
    required this.description,
    required this.completed,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final String description;
  final bool completed;
  final DateTime createdAt;
  final DateTime updatedAt;

  Todo copyWith({
    String? title,
    String? description,
    bool? completed,
    DateTime? updatedAt,
  }) => Todo(
    id: id,
    title: title ?? this.title,
    description: description ?? this.description,
    completed: completed ?? this.completed,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

final class TodoPage {
  const TodoPage(this.items, this.nextCursor);
  final List<Todo> items;
  final String? nextCursor;
}

abstract interface class TodoRepository {
  Future<TodoPage> fetchPage({String q = '', bool? completed, String? cursor});
  Future<List<Todo>> fetch();
  Future<Todo> create({required String title, String description = ''});
  Future<Todo> update(
    String id, {
    String? title,
    String? description,
    bool? completed,
  });
  Future<void> delete(String id);
}

final class FakeTodoRepository implements TodoRepository {
  FakeTodoRepository({List<Todo> initialTodos = const []})
    : _todos = [...initialTodos];

  final List<Todo> _todos;
  var _nextId = 1;

  @override
  Future<List<Todo>> fetch() async => _sorted([..._todos]);

  @override
  Future<TodoPage> fetchPage({
    String q = '',
    bool? completed,
    String? cursor,
  }) async {
    final all = _sorted(
      _todos
          .where(
            (todo) =>
                (completed == null || todo.completed == completed) &&
                _asciiFold(todo.title).contains(_asciiFold(q.trim())),
          )
          .toList(),
    );
    final start = cursor == null ? 0 : int.parse(cursor);
    final end = (start + 20).clamp(0, all.length);
    return TodoPage(all.sublist(start, end), end < all.length ? '$end' : null);
  }

  String _asciiFold(String value) => String.fromCharCodes(
    value.runes.map((c) => c >= 65 && c <= 90 ? c + 32 : c),
  );

  @override
  Future<Todo> create({required String title, String description = ''}) async {
    final now = DateTime.now().toUtc();
    final todo = Todo(
      id: 'fake-${_nextId++}',
      title: title.trim(),
      description: description,
      completed: false,
      createdAt: now,
      updatedAt: now,
    );
    _todos.add(todo);
    return todo;
  }

  @override
  Future<Todo> update(
    String id, {
    String? title,
    String? description,
    bool? completed,
  }) async {
    final index = _todos.indexWhere((todo) => todo.id == id);
    if (index < 0) throw _notFound();
    final updated = _todos[index].copyWith(
      title: title?.trim(),
      description: description,
      completed: completed,
      updatedAt: DateTime.now().toUtc(),
    );
    _todos[index] = updated;
    return updated;
  }

  @override
  Future<void> delete(String id) async {
    final index = _todos.indexWhere((todo) => todo.id == id);
    if (index < 0) throw _notFound();
    _todos.removeAt(index);
  }

  AppException _notFound() =>
      const AppException(AppFailure(AppFailureKind.notFound));

  List<Todo> _sorted(List<Todo> todos) => todos
    ..sort((a, b) {
      final byCreated = b.createdAt.compareTo(a.createdAt);
      return byCreated != 0 ? byCreated : b.id.compareTo(a.id);
    });
}
