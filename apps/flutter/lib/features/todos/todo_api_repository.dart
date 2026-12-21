import 'package:dio/dio.dart';

import '../../core/logging/app_logger.dart';
import 'todo_api_service.dart';
import 'todo_repository.dart';

final class TodoApiRepository implements TodoRepository {
  TodoApiRepository(Dio dio, {AppLogger? logger})
    : _service = TodoApiService(dio, logger: logger);

  final TodoApiService _service;

  @override
  Future<List<Todo>> fetch() => _service.fetch();

  @override
  Future<TodoPage> fetchPage({
    String q = '',
    bool? completed,
    String? cursor,
  }) => _service.fetchPage(q: q, completed: completed, cursor: cursor);

  @override
  Future<Todo> create({required String title, String description = ''}) =>
      _service.create(title: title, description: description);

  @override
  Future<Todo> update(
    String id, {
    String? title,
    String? description,
    bool? completed,
  }) => _service.update(
    id,
    title: title,
    description: description,
    completed: completed,
  );

  @override
  Future<void> delete(String id) => _service.delete(id);
}
