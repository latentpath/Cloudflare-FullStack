import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'config/app_config.dart';
import '../core/logging/app_logger.dart';
import '../features/todos/todo_api_service.dart';
import '../features/todos/todo_repository.dart';
import '../features/todos/attachment_repository.dart';
import '../features/auth/session.dart';
import '../features/auth/session_interceptor.dart';
import '../features/auth/session_transport.dart';
import '../features/health/health_repository.dart';

/// Lazily owns app repositories and, in API mode, their single Dio client.
/// Fake mode never creates a network client, while resource disposal closes
/// the client at the application boundary rather than from a page or provider.
final class AppClientOwner {
  AppClientOwner(
    this.config, {
    this.createDio = Dio.new,
    AppLogger? logger,
    this.connectTimeout = const Duration(seconds: 10),
    this.receiveTimeout = const Duration(seconds: 30),
    this.sendTimeout = const Duration(seconds: 30),
  }) : logger = logger ?? AppLogger();
  final AppConfig config;
  final AppLogger logger;
  final Dio Function(BaseOptions) createDio;
  final Duration connectTimeout;
  final Duration receiveTimeout;
  final Duration sendTimeout;
  Dio? _client;
  Dio? _authClient;
  HealthRepository? _repository;
  TodoRepository? _todoRepository;
  AttachmentRepository? _attachmentRepository;
  bool _disposed = false;

  HealthRepository get healthRepository {
    if (_disposed) throw StateError('Client owner disposed');
    return _repository ??= _createRepository();
  }

  TodoRepository get todoRepository {
    if (_disposed) throw StateError('Client owner disposed');
    return _todoRepository ??= config.dataSourceMode == DataSourceMode.fake
        ? FakeTodoRepository()
        : TodoApiRepository(_apiClient(), logger: logger);
  }

  AttachmentRepository get attachmentRepository {
    if (_disposed) throw StateError('Client owner disposed');
    return _attachmentRepository ??=
        config.dataSourceMode == DataSourceMode.fake
        ? FakeAttachmentRepository()
        : ApiAttachmentRepository(_apiClient());
  }

  HealthRepository _createRepository() {
    if (config.dataSourceMode == DataSourceMode.fake) {
      return FakeHealthRepository();
    }
    return ApiHealthRepository(_apiClient(), logger: logger);
  }

  Dio _apiClient() {
    if (_client != null) return _client!;
    final base = config.apiBaseUri!;
    final normalized = base.replace(
      path: base.path.endsWith('/') ? base.path : '${base.path}/',
    );
    final options = BaseOptions(
      baseUrl: normalized.toString(),
      connectTimeout: connectTimeout,
      receiveTimeout: receiveTimeout,
      sendTimeout: sendTimeout,
      followRedirects: false,
    );
    final client = createDio(options);
    final authClient = Dio(
      BaseOptions(
        baseUrl: options.baseUrl,
        connectTimeout: connectTimeout,
        receiveTimeout: receiveTimeout,
        sendTimeout: sendTimeout,
        followRedirects: false,
      ),
    );
    _authClient = authClient;
    final session = SessionCoordinator(
      SecureSessionStore(const FlutterSecureStorage()),
      DioSessionApi(authClient),
    );
    client.interceptors.add(SessionInterceptor(session, client));
    return _client = client;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _client?.close(force: true);
    _authClient?.close(force: true);
  }
}
