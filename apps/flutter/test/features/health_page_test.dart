import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_template/core/errors/app_failure.dart';
import 'package:flutter_template/features/health/health_page.dart';
import 'package:flutter_template/features/health/health_repository.dart';
import 'package:flutter_template/l10n/generated/app_localizations.dart';

final class ControlledRepository implements HealthRepository {
  int calls = 0;
  final requests = <Completer<List<HealthItem>>>[];
  final cancellations = <HealthCancellation>[];
  @override
  Future<List<HealthItem>> fetch(HealthCancellation cancellation) {
    calls++;
    cancellations.add(cancellation);
    final request = Completer<List<HealthItem>>();
    requests.add(request);
    return request.future;
  }
}

void main() {
  testWidgets('loading, failure and explicit retry; disposal cancels', (
    tester,
  ) async {
    final repository = ControlledRepository();
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [healthRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: HealthPage(),
        ),
      ),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    repository.requests.first.completeError(
      const AppException(AppFailure(AppFailureKind.connection)),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Could not connect. Check your connection.'),
      findsOneWidget,
    );
    expect(repository.calls, 1);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(repository.calls, 2);
    repository.requests.last.complete([const HealthItem('visible')]);
    await tester.pumpAndSettle();
    expect(find.text('Connected successfully'), findsOneWidget);
    expect(find.text('Environment: visible'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(repository.cancellations.last.isCancelled, isTrue);
  });
  testWidgets('empty response is shown', (tester) async {
    final repository = ControlledRepository();
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [healthRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: HealthPage(),
        ),
      ),
    );
    repository.requests.single.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('No health status available.'), findsOneWidget);
  });

  testWidgets('fake health result is clearly marked as simulated', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          healthRepositoryProvider.overrideWithValue(FakeHealthRepository()),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: HealthPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      find.text('Local run mode; Worker connection was not checked.'),
      findsOneWidget,
    );
    expect(find.text('Connected successfully'), findsNothing);
  });
  testWidgets('late older query cannot replace the newer result', (
    tester,
  ) async {
    final repository = ControlledRepository();
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [healthRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: HealthPage(),
        ),
      ),
    );
    container.invalidate(healthItemsProvider);
    await tester.pump();
    expect(repository.calls, 2);
    expect(repository.cancellations.first.isCancelled, isTrue);
    repository.requests.last.complete([const HealthItem('new')]);
    await tester.pumpAndSettle();
    repository.requests.first.complete([const HealthItem('old')]);
    await tester.pumpAndSettle();
    expect(find.text('Connected successfully'), findsOneWidget);
  });

  testWidgets('cancellation is silent', (tester) async {
    final repository = ControlledRepository();
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [healthRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: HealthPage(),
        ),
      ),
    );
    repository.requests.single.completeError(
      const AppException(AppFailure(AppFailureKind.cancelled)),
    );
    await tester.pumpAndSettle();
    expect(find.text('无法加载数据。'), findsNothing);
    expect(find.text('重试'), findsNothing);
  });
  testWidgets(
    'Chinese failure text and retry are localized without raw details',
    (tester) async {
      final repository = ControlledRepository();
      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [healthRepositoryProvider.overrideWithValue(repository)],
          child: const MaterialApp(
            locale: Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: HealthPage(),
          ),
        ),
      );
      repository.requests.single.completeError(
        AppException(
          const AppFailure(AppFailureKind.timeout),
          cause: StateError('secret-token'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('请求超时。'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.textContaining('secret-token'), findsNothing);
      expect(repository.calls, 1);
    },
  );
}
