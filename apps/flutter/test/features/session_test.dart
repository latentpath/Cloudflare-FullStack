import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_template/features/auth/session.dart';
import 'package:flutter_template/features/auth/session_interceptor.dart';
import 'package:dio/dio.dart';
import 'package:flutter_template/features/auth/session_transport.dart';

class MemorySessionStore implements SessionStore {
  String? state;
  String? refresh;
  @override
  Future<String?> readState() async => state;
  @override
  Future<String?> readRefresh() async => refresh;
  @override
  Future<void> writeState(String value) async {
    state = value;
  }

  @override
  Future<void> writeRefresh(String value) async {
    refresh = value;
  }

  @override
  Future<void> clearState() async {
    state = null;
  }
}

class FakeSessionApi implements SessionApi {
  int registrations = 0;
  int refreshes = 0;
  @override
  Future<SessionTokens> register() async {
    registrations++;
    return const SessionTokens('access1', 'refresh1');
  }

  @override
  Future<SessionTokens> rotate(String token) async {
    refreshes++;
    await Future<void>.delayed(Duration.zero);
    return const SessionTokens('access2', 'refresh2');
  }
}

class LostResponseApi extends FakeSessionApi {
  @override
  Future<SessionTokens> rotate(String token) async {
    refreshes++;
    throw StateError('response lost');
  }
}

class RateLimitedApi extends FakeSessionApi {
  @override
  Future<SessionTokens> register() async {
    registrations++;
    throw const SessionRateLimited();
  }
}

class RejectedRefreshApi extends FakeSessionApi {
  @override
  Future<SessionTokens> rotate(String token) async {
    refreshes++;
    throw const SessionUnavailable();
  }
}

class ServerErrorRefreshApi extends FakeSessionApi {
  @override
  Future<SessionTokens> rotate(String token) async {
    refreshes++;
    throw DioException(
      requestOptions: RequestOptions(path: '/api/v1/auth/refresh'),
      type: DioExceptionType.badResponse,
      response: Response<void>(
        requestOptions: RequestOptions(path: '/api/v1/auth/refresh'),
        statusCode: 503,
      ),
    );
  }
}

class RateLimitedRefreshApi extends FakeSessionApi {
  @override
  Future<SessionTokens> rotate(String token) async {
    refreshes++;
    throw const SessionRateLimited();
  }
}

class FailingReadStore extends MemorySessionStore {
  FailingReadStore(this.failOnRefresh);
  final bool failOnRefresh;
  @override
  Future<String?> readState() async {
    if (!failOnRefresh) throw StateError('state read failed');
    return super.readState();
  }

  @override
  Future<String?> readRefresh() async {
    if (failOnRefresh) throw StateError('refresh read failed');
    return super.readRefresh();
  }
}

class FailingWriteStore extends MemorySessionStore {
  @override
  Future<void> writeRefresh(String value) async =>
      throw StateError('unavailable');
}

void main() {
  test('storage read failures never register or rotate an account', () async {
    for (final failOnRefresh in [false, true]) {
      final store = FailingReadStore(failOnRefresh)
        ..state = 'ready'
        ..refresh = 'old';
      final api = FakeSessionApi();
      await expectLater(
        SessionCoordinator(store, api).initialize(),
        throwsA(isA<SessionStorageFailure>()),
      );
      expect(api.registrations, 0);
      expect(api.refreshes, 0);
    }
  });

  test('inconsistent initialization marker and refresh credential never create accounts', () async {
    for (final store in [
      MemorySessionStore()..refresh = 'orphaned',
      MemorySessionStore()..state = 'ready',
    ]) {
      final api = FakeSessionApi();
      await expectLater(
        SessionCoordinator(store, api).initialize(),
        throwsA(isA<SessionUnavailable>()),
      );
      expect(api.registrations, 0);
      expect(api.refreshes, 0);
    }
  });

  test(
    'a refresh server error is outcome unknown and old token is not retried',
    () async {
      final store = MemorySessionStore()
        ..state = 'ready'
        ..refresh = 'old';
      final api = ServerErrorRefreshApi();
      await expectLater(
        SessionCoordinator(store, api).initialize(),
        throwsA(isA<SessionOutcomeUnknown>()),
      );
      expect(store.state, 'pending');
      await expectLater(
        SessionCoordinator(store, api).initialize(),
        throwsA(isA<SessionOutcomeUnknown>()),
      );
      expect(api.refreshes, 1);
    },
  );

  test(
    'a rate-limited refresh preserves credentials for a later retry',
    () async {
      final store = MemorySessionStore()
        ..state = 'ready'
        ..refresh = 'old';
      final limited = RateLimitedRefreshApi();
      await expectLater(
        SessionCoordinator(store, limited).initialize(),
        throwsA(isA<SessionRateLimited>()),
      );
      expect(store.state, 'ready');
      expect(store.refresh, 'old');
      final retry = FakeSessionApi();
      expect(await SessionCoordinator(store, retry).initialize(), 'access2');
      expect(retry.refreshes, 1);
    },
  );

  test(
    'a definitively rejected refresh stays unavailable after restart',
    () async {
      final store = MemorySessionStore()
        ..state = 'ready'
        ..refresh = 'revoked';
      final api = RejectedRefreshApi();
      await expectLater(
        SessionCoordinator(store, api).initialize(),
        throwsA(isA<SessionUnavailable>()),
      );
      expect(store.state, 'unavailable');
      await expectLater(
        SessionCoordinator(store, api).initialize(),
        throwsA(isA<SessionUnavailable>()),
      );
      expect(api.registrations, 0);
      expect(api.refreshes, 1);
    },
  );

  test(
    'connection timeout before sending permits a later refresh retry',
    () async {
      final store = MemorySessionStore()
        ..state = 'ready'
        ..refresh = 'old';
      final dio = Dio(BaseOptions(baseUrl: 'http://localhost/'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.reject(
              DioException.connectionTimeout(
                requestOptions: options,
                timeout: const Duration(seconds: 1),
              ),
            );
          },
        ),
      );
      final session = SessionCoordinator(store, DioSessionApi(dio));
      await expectLater(session.initialize(), throwsA(isA<DioException>()));
      expect(store.state, 'ready');
      expect(store.refresh, 'old');
    },
  );

  test('connection refused preserves the credential for retry', () async {
    final store = MemorySessionStore()
      ..state = 'ready'
      ..refresh = 'old';
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.reject(
            DioException.connectionError(
              requestOptions: options,
              reason: 'refused',
              error: const SocketException(
                'refused',
                osError: OSError('refused', 111),
              ),
            ),
          );
        },
      ),
    );
    await expectLater(
      SessionCoordinator(store, DioSessionApi(dio)).initialize(),
      throwsA(isA<DioException>()),
    );
    expect(store.state, 'ready');
    expect(store.refresh, 'old');
  });

  test('DNS lookup failure permits retry after restart', () async {
    final store = MemorySessionStore()
      ..state = 'ready'
      ..refresh = 'old';
    final dio = Dio(BaseOptions(baseUrl: 'https://unreachable.invalid/'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.reject(
            DioException.connectionError(
              requestOptions: options,
              reason: 'lookup',
              error: const SocketException(
                'Failed host lookup: unreachable.invalid',
                osError: OSError('Name or service not known', -2),
              ),
            ),
          );
        },
      ),
    );
    await expectLater(
      SessionCoordinator(store, DioSessionApi(dio)).initialize(),
      throwsA(isA<DioException>()),
    );
    expect(store.state, 'ready');
    expect(
      await SessionCoordinator(store, FakeSessionApi()).initialize(),
      'access2',
    );
  });

  test('connection closed after sending remains outcome unknown', () async {
    final store = MemorySessionStore()
      ..state = 'ready'
      ..refresh = 'old';
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.reject(
            DioException.connectionError(
              requestOptions: options,
              reason: 'closed',
              error: const HttpException('connection closed'),
            ),
          );
        },
      ),
    );
    await expectLater(
      SessionCoordinator(store, DioSessionApi(dio)).initialize(),
      throwsA(isA<SessionOutcomeUnknown>()),
    );
    expect(store.state, 'pending');
  });

  test(
    'business requests report a pre-send timeout as a network timeout',
    () async {
      final store = MemorySessionStore()
        ..state = 'ready'
        ..refresh = 'old';
      final auth = Dio(BaseOptions(baseUrl: 'http://localhost/'));
      auth.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.reject(
              DioException.connectionTimeout(
                requestOptions: options,
                timeout: const Duration(seconds: 1),
              ),
            );
          },
        ),
      );
      final business = Dio(BaseOptions(baseUrl: 'http://localhost/'));
      business.interceptors.add(
        SessionInterceptor(
          SessionCoordinator(store, DioSessionApi(auth)),
          business,
        ),
      );
      await expectLater(
        business.get<void>('api/v1/todos'),
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.connectionTimeout,
          ),
        ),
      );
    },
  );
  test(
    'missing credential after initialization never registers a new account',
    () async {
      final store = MemorySessionStore()..state = 'ready';
      final api = FakeSessionApi();
      final session = SessionCoordinator(store, api);
      await expectLater(
        session.initialize(),
        throwsA(isA<SessionUnavailable>()),
      );
      expect(api.registrations, 0);
    },
  );

  test(
    'concurrent refreshes share one operation and save before publishing',
    () async {
      final store = MemorySessionStore()
        ..state = 'ready'
        ..refresh = 'old';
      final api = FakeSessionApi();
      final session = SessionCoordinator(store, api);
      final results = await Future.wait([
        session.initialize(),
        session.initialize(),
      ]);
      expect(results, ['access2', 'access2']);
      expect(store.refresh, 'refresh2');
      expect(store.state, 'ready');
      expect(api.refreshes, 1);
    },
  );

  test('an uncertain rotation is not retried on restart', () async {
    final store = MemorySessionStore()
      ..state = 'ready'
      ..refresh = 'old';
    final api = LostResponseApi();
    await expectLater(
      SessionCoordinator(store, api).initialize(),
      throwsA(isA<SessionOutcomeUnknown>()),
    );
    expect(store.state, 'pending');
    await expectLater(
      SessionCoordinator(store, api).initialize(),
      throwsA(isA<SessionOutcomeUnknown>()),
    );
    expect(api.refreshes, 1);
  });

  test(
    'a definitive rate limit permits retry without losing first-install state',
    () async {
      final store = MemorySessionStore();
      final api = RateLimitedApi();
      final session = SessionCoordinator(store, api);
      await expectLater(
        session.initialize(),
        throwsA(isA<SessionRateLimited>()),
      );
      expect(store.state, isNull);
      await expectLater(
        session.initialize(),
        throwsA(isA<SessionRateLimited>()),
      );
      expect(api.registrations, 2);
    },
  );

  test('a failed secure write never publishes the new access token', () async {
    final store = FailingWriteStore()
      ..state = 'ready'
      ..refresh = 'old';
    final api = FakeSessionApi();
    final session = SessionCoordinator(store, api);
    await expectLater(
      session.initialize(),
      throwsA(isA<SessionStorageFailure>()),
    );
    expect(store.state, 'pending');
    await expectLater(
      session.initialize(),
      throwsA(isA<SessionOutcomeUnknown>()),
    );
    expect(api.refreshes, 1);
  });

  test('a late 401 uses the new token without rotating twice', () async {
    final store = MemorySessionStore();
    final api = FakeSessionApi();
    final session = SessionCoordinator(store, api);
    expect(await session.initialize(), 'access1');
    expect(await session.refreshAfter('access1'), 'access2');
    expect(await session.refreshAfter('access1'), 'access2');
    expect(api.refreshes, 1);
  });

  test('a 401 is retried at most once with the rotated credential', () async {
    final store = MemorySessionStore();
    final api = FakeSessionApi();
    final session = SessionCoordinator(store, api);
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/'));
    var calls = 0;
    dio.interceptors.add(SessionInterceptor(session, dio));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          calls++;
          handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.badResponse,
              response: Response<void>(
                requestOptions: options,
                statusCode: 401,
              ),
            ),
            true,
          );
        },
      ),
    );
    await expectLater(
      dio.get<void>('api/v1/todos'),
      throwsA(isA<DioException>()),
    );
    expect(calls, 2);
    expect(api.refreshes, 1);
  });
  test('a multipart 401 refreshes without replay and next upload uses the new token', () async {
    final api = FakeSessionApi();
    final session = SessionCoordinator(MemorySessionStore(), api);
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/'));
    final tokens = <String>[];
    dio.interceptors.add(SessionInterceptor(session, dio));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          tokens.add(options.headers['Authorization'] as String);
          if (tokens.length == 1) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response<void>(
                  requestOptions: options,
                  statusCode: 401,
                ),
              ),
              true,
            );
          } else {
            handler.resolve(
              Response<void>(requestOptions: options, statusCode: 201),
            );
          }
        },
      ),
    );
    FormData body() => FormData.fromMap({
      'file': MultipartFile.fromBytes([1], filename: 'a.pdf'),
    });
    await expectLater(
      dio.post<void>('api/v1/todos/1/attachments', data: body()),
      throwsA(isA<DioException>()),
    );
    expect(tokens, ['Bearer access1']);
    expect(api.refreshes, 1);
    await dio.post<void>('api/v1/todos/1/attachments', data: body());
    expect(tokens, ['Bearer access1', 'Bearer access2']);
  });
}
