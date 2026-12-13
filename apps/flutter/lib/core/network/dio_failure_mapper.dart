import 'package:dio/dio.dart';

import '../errors/app_failure.dart';

AppFailureKind mapDioException(DioException error) => switch (error.type) {
  DioExceptionType.cancel => AppFailureKind.cancelled,
  DioExceptionType.connectionTimeout ||
  DioExceptionType.sendTimeout ||
  DioExceptionType.receiveTimeout => AppFailureKind.timeout,
  DioExceptionType.connectionError => AppFailureKind.connection,
  DioExceptionType.badResponse => switch (error.response?.statusCode) {
    400 => AppFailureKind.invalidValue,
    401 => AppFailureKind.unauthorized,
    403 => AppFailureKind.forbidden,
    404 => AppFailureKind.notFound,
    429 => AppFailureKind.rateLimited,
    final int status when status >= 500 && status <= 599 =>
      AppFailureKind.server,
    _ => AppFailureKind.unknown,
  },
  DioExceptionType.unknown when error.error is FormatException =>
    AppFailureKind.invalidResponse,
  _ => AppFailureKind.unknown,
};
