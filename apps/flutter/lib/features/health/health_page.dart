import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors/app_failure.dart';
import '../../core/widgets/async_status.dart';
import '../../core/logging/app_logger.dart';
import '../../l10n/generated/app_localizations.dart';
import 'health_repository.dart';

final healthRepositoryProvider = Provider<HealthRepository>(
  (ref) => throw StateError('Health repository not configured'),
);

final healthLoggerProvider = Provider<AppLogger>((ref) => AppLogger());

final healthItemsProvider = FutureProvider.autoDispose<List<HealthItem>>((ref) {
  final cancellation = HealthCancellation();
  ref.onDispose(cancellation.cancel);
  return ref.watch(healthRepositoryProvider).fetch(cancellation);
});

class HealthPage extends ConsumerWidget {
  const HealthPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final result = ref.watch(healthItemsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l.healthTitle)),
      body: Center(
        child: result.when(
          loading: () => LoadingStatus(label: l.loading),
          error: (error, _) {
            final kind = error is AppException
                ? error.failure.kind
                : AppFailureKind.unknown;
            if (kind == AppFailureKind.cancelled) {
              return const SizedBox.shrink();
            }
            ref.read(healthLoggerProvider).record(DiagnosticEvent.errorView);
            final message = switch (kind) {
              AppFailureKind.timeout => l.errorTimeout,
              AppFailureKind.connection => l.errorConnection,
              AppFailureKind.unauthorized ||
              AppFailureKind.forbidden => l.errorAccess,
              AppFailureKind.notFound => l.errorNotFound,
              AppFailureKind.rateLimited => l.errorRateLimited,
              AppFailureKind.server => l.errorServer,
              AppFailureKind.invalidResponse => l.errorInvalidResponse,
              _ => l.healthError,
            };
            return ErrorStatus(
              message: message,
              retryLabel: l.retry,
              onRetry: () => ref.invalidate(healthItemsProvider),
            );
          },
          data: (items) => items.isEmpty
              ? EmptyStatus(message: l.healthEmpty)
              : Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.cloud_done, size: 48),
                      const SizedBox(height: 12),
                      Text(
                        items.first.simulated
                            ? l.healthSimulated
                            : l.connectionSuccess,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${l.environmentLabel}: ${items.map((item) => item.title).join(', ')}',
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
