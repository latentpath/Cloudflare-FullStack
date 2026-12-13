import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'session.dart';

final class SecureSessionStore implements SessionStore {
  SecureSessionStore(this.storage, [SharedPreferencesAsync? preferences])
    : _providedPreferences = preferences;
  final FlutterSecureStorage storage;
  final SharedPreferencesAsync? _providedPreferences;
  late final SharedPreferencesAsync preferences =
      _providedPreferences ?? SharedPreferencesAsync();
  @override
  Future<String?> readState() => preferences.getString('session_state');
  @override
  Future<String?> readRefresh() => storage.read(key: 'session_refresh');
  @override
  Future<void> writeState(String value) =>
      preferences.setString('session_state', value);
  @override
  Future<void> writeRefresh(String value) =>
      storage.write(key: 'session_refresh', value: value);
  @override
  Future<void> clearState() => preferences.remove('session_state');
}

final class DioSessionApi implements SessionApi {
  DioSessionApi(this.dio);
  final Dio dio;

  @override
  Future<SessionTokens> register() => _request('anonymous', <String, Object>{});
  @override
  Future<SessionTokens> rotate(String token) =>
      _request('refresh', {'refresh_token': token});

  Future<SessionTokens> _request(String path, Map<String, Object> body) async {
    final Response<Object?> response;
    try {
      response = await dio.post<Object?>('api/v1/auth/$path', data: body);
    } on DioException catch (error) {
      final cause = error.error;
      if (error.type == DioExceptionType.connectionTimeout ||
          (error.type == DioExceptionType.connectionError &&
              cause is SocketException &&
              (cause.osError?.errorCode == 111 ||
                  cause.osError?.errorCode == 61 ||
                  cause.message.startsWith('Failed host lookup:')))) {
        throw SessionRequestNotSent(error);
      }
      if (error.response?.statusCode == 401) throw const SessionUnavailable();
      if (error.response?.statusCode == 429) throw const SessionRateLimited();
      rethrow;
    }
    final payload = response.data;
    if (payload is! Map || payload['data'] is! Map) {
      throw const FormatException();
    }
    final data = payload['data'] as Map;
    final access = data['access_token'];
    final refresh = data['refresh_token'];
    if (access is! String ||
        refresh is! String ||
        data['expires_in'] != 900 ||
        !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(access) ||
        !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(refresh)) {
      throw const FormatException();
    }
    return SessionTokens(access, refresh);
  }
}
