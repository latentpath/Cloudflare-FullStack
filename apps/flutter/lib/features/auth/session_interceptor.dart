import 'package:dio/dio.dart';

import 'session.dart';

final class SessionInterceptor extends Interceptor {
  SessionInterceptor(this.session, this.client);
  final SessionCoordinator session;
  final Dio client;

  bool _isTodo(RequestOptions options) =>
      options.path.startsWith('api/v1/todos');

  @override
  void onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (!_isTodo(options)) return handler.next(options);
    try {
      final token = await session.initialize();
      options.headers['Authorization'] = 'Bearer $token';
      handler.next(options);
    } on DioException catch (error) {
      handler.reject(error.copyWith(requestOptions: options));
    } catch (error, stack) {
      handler.reject(
        DioException(requestOptions: options, error: error, stackTrace: stack),
      );
    }
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    final options = err.requestOptions;
    final header = options.headers['Authorization'];
    if (!_isTodo(options) ||
        err.response?.statusCode != 401 ||
        options.extra['sessionRetried'] == true ||
        header is! String ||
        !header.startsWith('Bearer ')) {
      return handler.next(err);
    }
    try {
      final token = await session.refreshAfter(header.substring(7));
      if (options.data != null &&
          options.data is! Map &&
          options.data is! String) {
        return handler.next(err);
      }
      final retry = options.copyWith(
        headers: {...options.headers, 'Authorization': 'Bearer $token'},
        extra: {...options.extra, 'sessionRetried': true},
      );
      handler.resolve(await client.fetch<Object?>(retry));
    } on DioException catch (retryError) {
      handler.next(retryError);
    } catch (cause, stack) {
      handler.next(
        DioException(requestOptions: options, error: cause, stackTrace: stack),
      );
    }
  }
}
