import 'dart:async';

import 'package:dio/dio.dart';

import '../../core/errors/app_failure.dart';
import '../../core/logging/app_logger.dart';
import '../../core/network/dio_failure_mapper.dart';

final class HealthItem {
  const HealthItem(this.title, {this.simulated = false});
  final String title;
  final bool simulated;
}

abstract interface class HealthRepository {
  Future<List<HealthItem>> fetch(HealthCancellation cancellation);
}

final class HealthCancellation {
  final _callbacks = <void Function()>[];
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void onCancel(void Function() callback) {
    if (_cancelled) {
      callback();
    } else {
      _callbacks.add(callback);
    }
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final callback in _callbacks) {
      callback();
    }
    _callbacks.clear();
  }
}

final class FakeHealthRepository implements HealthRepository {
  @override
  Future<List<HealthItem>> fetch(HealthCancellation cancellation) async {
    if (cancellation.isCancelled) {
      throw const AppException(AppFailure(AppFailureKind.cancelled));
    }
    return const [HealthItem('fake', simulated: true)];
  }
}

abstract interface class HealthService {
  Future<List<HealthItem>> fetch(HealthCancellation cancellation);
}

/// The service owns protocol parsing and the external failure boundary.
final class HealthApiService implements HealthService {
  HealthApiService(this._dio, {AppLogger? logger})
    : _logger = logger ?? AppLogger();
  final Dio _dio;
  final AppLogger _logger;

  @override
  Future<List<HealthItem>> fetch(HealthCancellation cancellation) async {
    final token = CancelToken();
    // Tie provider disposal to Dio cancellation so navigation away does not
    // leave an unnecessary request running in the background.
    cancellation.onCancel(token.cancel);
    try {
      final response = await _dio.get<Object>(
        'api/v1/health',
        cancelToken: token,
      );
      if (response.statusCode != 200) throw const FormatException();
      // Validate the wire shape before exposing it to the rest of the app.
      // This keeps malformed or unexpected payloads on the same typed failure
      // path as other API errors instead of leaking casts into UI code.
      final data = response.data;
      if (data is! Map ||
          data['status'] != 'ok' ||
          data['environment'] is! String) {
        throw const FormatException();
      }
      return [HealthItem(data['environment'] as String)];
    } on AppException {
      rethrow;
    } on DioException catch (error, stack) {
      final kind = mapDioException(error);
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
}

/// The repository preserves the service's stable application failures.
final class ApiHealthRepository implements HealthRepository {
  ApiHealthRepository(Dio dio, {AppLogger? logger})
    : this.withService(HealthApiService(dio, logger: logger));
  ApiHealthRepository.withService(this._service);
  final HealthService _service;
  @override
  Future<List<HealthItem>> fetch(HealthCancellation cancellation) =>
      _service.fetch(cancellation);
}
