import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors/app_failure.dart';
import '../../l10n/generated/app_localizations.dart';
import 'todo_repository.dart';

final todoRepositoryProvider = Provider<TodoRepository>(
  (ref) => throw StateError('Todo repository not configured'),
);

final todosProvider = FutureProvider.autoDispose<List<Todo>>(
  (ref) => ref.watch(todoRepositoryProvider).fetch(),
);

String todoFailureMessage(
  AppLocalizations l,
  Object error, {
  required bool saving,
}) {
  final kind = error is AppException
      ? error.failure.kind
      : AppFailureKind.unknown;
  return switch (kind) {
    AppFailureKind.cancelled => '',
    AppFailureKind.timeout => l.errorTimeout,
    AppFailureKind.connection => l.errorConnection,
    AppFailureKind.unauthorized || AppFailureKind.forbidden => l.errorAccess,
    AppFailureKind.notFound => l.errorNotFound,
    AppFailureKind.rateLimited => l.errorRateLimited,
    AppFailureKind.server => l.errorServer,
    AppFailureKind.sessionUnavailable => l.sessionUnavailable,
    AppFailureKind.sessionOutcomeUnknown => l.sessionOutcomeUnknown,
    AppFailureKind.sessionStorageFailure => l.sessionStorageFailure,
    AppFailureKind.invalidResponse => l.errorInvalidResponse,
    AppFailureKind.invalidValue => l.todoInvalidRequest,
    AppFailureKind.storageRead ||
    AppFailureKind.storageWrite => saving ? l.todoSaveFailed : l.todoLoadFailed,
    AppFailureKind.unknown => saving ? l.todoSaveFailed : l.todoLoadFailed,
  };
}
