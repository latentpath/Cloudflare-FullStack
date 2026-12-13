import 'package:dio/dio.dart';

import '../../core/errors/app_failure.dart';
import '../../core/logging/app_logger.dart';
import '../../core/network/dio_failure_mapper.dart';
import '../auth/session.dart';
import 'todo_repository.dart';

final class TodoApiService {
  TodoApiService(this._dio, {AppLogger? logger})
    : _logger = logger ?? AppLogger();

  final Dio _dio;
  final AppLogger _logger;

  Future<List<Todo>> fetch() =>
      _request(200, () => _dio.get<Object?>('api/v1/todos'), (data) {
        final object = _object(data);
        final rows = object['data'];
        if (rows is! List) throw const FormatException();
        return rows.map(_todo).toList(growable: false);
      });

  Future<TodoPage> fetchPage({
    String q = '',
    bool? completed,
    String? cursor,
  }) => _request(
    200,
    () => _dio.get<Object?>(
      'api/v1/todos',
      queryParameters: {
        if (q.isNotEmpty) 'q': q,
        if (completed != null) 'completed': completed.toString(),
        'cursor': ?cursor,
      },
    ),
    (data) {
      final object = _object(data);
      final rows = object['data'];
      final next = object['next_cursor'];
      if (rows is! List ||
          !object.containsKey('next_cursor') ||
          (next != null && (next is! String || next.isEmpty))) {
        throw const FormatException();
      }
      return TodoPage(rows.map(_todo).toList(growable: false), next as String?);
    },
  );

  Future<Todo> create({required String title, String description = ''}) =>
      _request(
        201,
        () => _dio.post<Object?>(
          'api/v1/todos',
          data: {'title': title, 'description': description},
        ),
        (data) => _todo(_object(data)['data']),
      );

  Future<Todo> update(
    String id, {
    String? title,
    String? description,
    bool? completed,
  }) {
    final body = <String, Object>{};
    if (title != null) body['title'] = title;
    if (description != null) body['description'] = description;
    if (completed != null) body['completed'] = completed;
    return _request(
      200,
      () => _dio.patch<Object?>(
        'api/v1/todos/${Uri.encodeComponent(id)}',
        data: body,
      ),
      (data) => _todo(_object(data)['data']),
    );
  }

  Future<void> delete(String id) => _request(
    204,
    () => _dio.delete<Object?>('api/v1/todos/${Uri.encodeComponent(id)}'),
    (_) {},
  );

  Future<T> _request<T>(
    int expectedStatus,
    Future<Response<Object?>> Function() request,
    T Function(Object?) parse,
  ) async {
    try {
      final response = await request();
      if (response.statusCode != expectedStatus) throw const FormatException();
      return parse(response.data);
    } on AppException {
      rethrow;
    } on DioException catch (error, stack) {
      final kind = switch (error.error) {
        SessionUnavailable() => AppFailureKind.sessionUnavailable,
        SessionOutcomeUnknown() => AppFailureKind.sessionOutcomeUnknown,
        SessionStorageFailure() => AppFailureKind.sessionStorageFailure,
        SessionRateLimited() => AppFailureKind.rateLimited,
        _ => mapDioException(error),
      };
      if (kind != AppFailureKind.cancelled) {
        _logger.record(DiagnosticEvent.networkFailure, stack: stack);
      }
      throw AppException(AppFailure(kind), cause: error, stackTrace: stack);
    } on FormatException catch (error, stack) {
      _logger.record(DiagnosticEvent.networkFailure, stack: stack);
      throw AppException(
        const AppFailure(AppFailureKind.invalidResponse),
        cause: error,
        stackTrace: stack,
      );
    } catch (error, stack) {
      _logger.record(DiagnosticEvent.networkFailure, stack: stack);
      throw AppException(
        const AppFailure(AppFailureKind.unknown),
        cause: error,
        stackTrace: stack,
      );
    }
  }

  Map<String, Object?> _object(Object? value) {
    if (value is! Map) throw const FormatException();
    return Map<String, Object?>.from(value);
  }

  Todo _todo(Object? value) {
    final object = _object(value);
    final id = object['id'];
    final title = object['title'];
    final description = object['description'];
    final completed = object['completed'];
    final createdAt = _utcDate(object['created_at']);
    final updatedAt = _utcDate(object['updated_at']);
    if (id is! String ||
        title is! String ||
        description is! String ||
        completed is! bool) {
      throw const FormatException();
    }
    return Todo(
      id: id,
      title: title,
      description: description,
      completed: completed,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  DateTime _utcDate(Object? value) {
    if (value is! String || !value.endsWith('Z')) {
      throw const FormatException();
    }
    final date = DateTime.tryParse(value);
    if (date == null || !date.isUtc) throw const FormatException();
    return date;
  }
}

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
