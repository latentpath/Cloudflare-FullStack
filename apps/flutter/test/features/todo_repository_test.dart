import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_template/core/errors/app_failure.dart';
import 'package:flutter_template/features/todos/todo_api_service.dart';
import 'package:flutter_template/features/todos/todo_repository.dart';

void main() {
  test('fake search folds ASCII but not non-ASCII case', () async {
    final now = DateTime.utc(2026);
    final repository = FakeTodoRepository(
      initialTodos: [
        Todo(
          id: '1',
          title: 'ÄBC',
          description: '',
          completed: false,
          createdAt: now,
          updatedAt: now,
        ),
      ],
    );
    expect((await repository.fetchPage(q: 'ä')).items, isEmpty);
    expect((await repository.fetchPage(q: 'Äbc')).items, hasLength(1));
  });
  const todoId = 'a2c9759e-dc7a-411b-bfb1-97aedbe3e4b2';
  final row = {
    'id': todoId,
    'title': 'Buy milk',
    'description': 'Oat milk',
    'completed': false,
    'created_at': '2026-12-01T00:00:00.000Z',
    'updated_at': '2026-12-01T00:00:00.000Z',
  };

  Dio createDio(Response<dynamic> Function(RequestOptions options) respond) {
    final dio = Dio(BaseOptions(baseUrl: 'https://api.example/'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) => handler.resolve(respond(options)),
      ),
    );
    return dio;
  }

  Response<dynamic> response(
    RequestOptions options,
    Object? data, [
    int status = 200,
  ]) => Response<dynamic>(
    requestOptions: options,
    data: data,
    statusCode: status,
  );

  test('sends list conditions and reads the next cursor', () async {
    late RequestOptions request;
    final repository = TodoApiRepository(
      createDio((options) {
        request = options;
        return response(options, {
          'data': [row],
          'next_cursor': 'opaque',
        });
      }),
    );
    final page = await repository.fetchPage(
      q: 'milk',
      completed: false,
      cursor: 'previous',
    );
    expect(request.queryParameters, {
      'q': 'milk',
      'completed': 'false',
      'cursor': 'previous',
    });
    expect(page.items.single.id, todoId);
    expect(page.nextCursor, 'opaque');
  });

  test('reads snake-case rows and converts the API boolean', () async {
    late RequestOptions request;
    final repository = TodoApiRepository(
      createDio((options) {
        request = options;
        return response(options, {
          'data': [row],
        });
      }),
    );

    final todos = await repository.fetch();

    expect(request.method, 'GET');
    expect(request.uri.path, '/api/v1/todos');
    expect(todos.single.title, 'Buy milk');
    expect(todos.single.description, 'Oat milk');
    expect(todos.single.completed, isFalse);
    expect(todos.single.createdAt.isUtc, isTrue);
  });

  test('creates with a POST body and parses the returned todo', () async {
    late RequestOptions request;
    final repository = TodoApiRepository(
      createDio((options) {
        request = options;
        return response(options, {'data': row}, 201);
      }),
    );

    final todo = await repository.create(
      title: 'Buy milk',
      description: 'Oat milk',
    );

    expect(request.method, 'POST');
    expect(request.uri.path, '/api/v1/todos');
    expect(request.data, {'title': 'Buy milk', 'description': 'Oat milk'});
    expect(todo.id, row['id']);
  });

  test('sends a partial PATCH without inventing missing fields', () async {
    late RequestOptions request;
    final repository = TodoApiRepository(
      createDio((options) {
        request = options;
        return response(options, {
          'data': {...row, 'completed': true},
        });
      }),
    );

    final todo = await repository.update(todoId, completed: true);

    expect(request.method, 'PATCH');
    expect(request.uri.path, '/api/v1/todos/$todoId');
    expect(request.data, {'completed': true});
    expect(todo.completed, isTrue);
  });

  test('deletes a todo through the contracted endpoint', () async {
    late RequestOptions request;
    final repository = TodoApiRepository(
      createDio((options) {
        request = options;
        return response(options, null, 204);
      }),
    );

    await repository.delete(todoId);

    expect(request.method, 'DELETE');
    expect(request.uri.path, '/api/v1/todos/$todoId');
  });

  for (final method in ['GET', 'POST', 'PATCH', 'DELETE']) {
    test('rejects unexpected successful status for $method', () async {
      final repository = TodoApiRepository(
        createDio(
          (options) => response(options, {
            'data': method == 'GET' ? [row] : row,
          }, 202),
        ),
      );
      final Future<Object?> result = switch (method) {
        'GET' => repository.fetch(),
        'POST' => repository.create(title: 'Buy milk'),
        'PATCH' => repository.update(todoId, completed: true),
        _ => repository.delete(todoId),
      };
      await expectLater(
        result,
        throwsA(
          isA<AppException>().having(
            (error) => error.failure.kind,
            'kind',
            AppFailureKind.invalidResponse,
          ),
        ),
      );
    });
  }

  test('rejects an invalid API response with a safe failure', () async {
    final repository = TodoApiRepository(
      createDio(
        (options) => response(options, {
          'data': [
            {'title': 'missing id'},
          ],
        }),
      ),
    );

    await expectLater(
      repository.fetch(),
      throwsA(
        isA<AppException>().having(
          (error) => error.failure.kind,
          'kind',
          AppFailureKind.invalidResponse,
        ),
      ),
    );
  });

  test(
    'maps a server validation response to a stable client failure',
    () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://api.example/'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) => handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.badResponse,
              response: Response<dynamic>(
                requestOptions: options,
                statusCode: 400,
                data: {
                  'error': {'code': 'VALIDATION_ERROR'},
                },
              ),
            ),
          ),
        ),
      );
      final repository = TodoApiRepository(dio);

      await expectLater(
        repository.fetch(),
        throwsA(
          isA<AppException>().having(
            (error) => error.failure.kind,
            'kind',
            AppFailureKind.invalidValue,
          ),
        ),
      );
    },
  );

  test(
    'fake repository supports create, partial edit, completion, and delete',
    () async {
      final repository = FakeTodoRepository();
      final created = await repository.create(title: 'Draft');
      final edited = await repository.update(created.id, description: 'Note');
      final completed = await repository.update(created.id, completed: true);

      expect(edited.title, 'Draft');
      expect(edited.description, 'Note');
      expect(completed.completed, isTrue);
      await repository.delete(created.id);
      expect(await repository.fetch(), isEmpty);
    },
  );
}
