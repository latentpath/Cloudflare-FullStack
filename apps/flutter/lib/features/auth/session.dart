abstract interface class SessionStore {
  Future<String?> readState();
  Future<String?> readRefresh();
  Future<void> writeState(String value);
  Future<void> writeRefresh(String value);
  Future<void> clearState();
}

abstract interface class SessionApi {
  Future<SessionTokens> register();
  Future<SessionTokens> rotate(String token);
}

final class SessionTokens {
  const SessionTokens(this.access, this.refresh);
  final String access;
  final String refresh;
}

final class SessionUnavailable implements Exception {
  const SessionUnavailable();
}

final class SessionOutcomeUnknown implements Exception {
  const SessionOutcomeUnknown();
}

final class SessionStorageFailure implements Exception {
  const SessionStorageFailure();
}

final class SessionRateLimited implements Exception {
  const SessionRateLimited();
}

final class SessionRequestNotSent implements Exception {
  const SessionRequestNotSent(this.cause);
  final Object cause;
}

final class SessionCoordinator {
  SessionCoordinator(this._store, this._api);
  final SessionStore _store;
  final SessionApi _api;
  String? _access;
  Future<String>? _inFlight;

  Future<String> initialize() =>
      _access == null ? _single(_initialize) : Future.value(_access!);

  Future<String> refreshAfter(String rejectedAccess) {
    final current = _access;
    if (current != null && current != rejectedAccess) {
      return Future.value(current);
    }
    return _single(() async {
      final String? refresh;
      final String? state;
      try {
        refresh = await _store.readRefresh();
        state = await _store.readState();
      } catch (_) {
        throw const SessionStorageFailure();
      }
      if (state == 'pending') throw const SessionOutcomeUnknown();
      if (state == 'unavailable') throw const SessionUnavailable();
      if (state != 'ready' || refresh == null) {
        throw const SessionUnavailable();
      }
      return _exchange(() => _api.rotate(refresh!), previousState: 'ready');
    });
  }

  Future<String> _single(Future<String> Function() action) {
    final existing = _inFlight;
    if (existing != null) return existing;
    final future = action();
    _inFlight = future;
    return future.whenComplete(() {
      _inFlight = null;
    });
  }

  Future<String> _initialize() async {
    final String? state;
    final String? refresh;
    try {
      state = await _store.readState();
      refresh = await _store.readRefresh();
    } catch (_) {
      throw const SessionStorageFailure();
    }
    if (state == 'pending') throw const SessionOutcomeUnknown();
    if (state == 'unavailable') throw const SessionUnavailable();
    if (state == null && refresh == null) return _exchange(_api.register);
    if (state != 'ready' || refresh == null) throw const SessionUnavailable();
    return _exchange(() => _api.rotate(refresh!), previousState: 'ready');
  }

  Future<String> _exchange(
    Future<SessionTokens> Function() request, {
    String? previousState,
  }) async {
    _access = null;
    try {
      await _store.writeState('pending');
    } catch (_) {
      throw const SessionStorageFailure();
    }
    final SessionTokens tokens;
    try {
      tokens = await request();
    } on SessionRequestNotSent catch (error) {
      try {
        if (previousState == null) {
          await _store.clearState();
        } else {
          await _store.writeState(previousState);
        }
      } catch (_) {
        throw const SessionStorageFailure();
      }
      throw error.cause;
    } on SessionRateLimited {
      try {
        if (previousState == null) {
          await _store.clearState();
        } else {
          await _store.writeState(previousState);
        }
      } catch (_) {
        throw const SessionStorageFailure();
      }
      rethrow;
    } on SessionUnavailable {
      try {
        await _store.writeState('unavailable');
      } catch (_) {
        throw const SessionStorageFailure();
      }
      rethrow;
    } catch (_) {
      throw const SessionOutcomeUnknown();
    }
    try {
      await _store.writeRefresh(tokens.refresh);
      await _store.writeState('ready');
    } catch (_) {
      throw const SessionStorageFailure();
    }
    _access = tokens.access;
    return tokens.access;
  }
}
