import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../l10n/generated/app_localizations.dart';
import '../features/health/health_page.dart';
import '../features/todos/todo_page.dart';
import '../features/todos/todo_repository.dart';
import '../features/todos/attachment_section.dart';
import 'settings/settings.dart';
import 'settings/settings_page.dart';

export 'settings/settings_page.dart';
import 'app_routes.dart';
import 'startup/bootstrap_resources.dart';

class TodoApp extends StatefulWidget {
  const TodoApp({
    super.key,
    required this.resources,
    this.initialLocation = AppRoutes.home,
  });
  final BootstrapResources resources;
  final String initialLocation;
  @override
  State<TodoApp> createState() => _TodoAppState();
}

class _TodoAppState extends State<TodoApp> {
  bool _recovering = false;
  bool _recoveryFailed = false;
  int _scopeGeneration = 0;

  @override
  void initState() {
    super.initState();
    widget.resources.settingsQueue.onUnexpectedDispose = () {
      if (mounted) scheduleMicrotask(_recover);
    };
  }

  Future<void> _recover() async {
    if (!mounted || _recovering) return;
    setState(() {
      _recovering = true;
      _recoveryFailed = false;
    });
    try {
      // Recovery first drains writes and reloads the repository snapshot. Keep
      // the app behind a neutral screen until both steps complete, so controls
      // cannot enqueue changes against the invalidated provider scope.
      await widget.resources.recoverSettings();
      if (mounted) {
        // The notifier's state is scoped to Riverpod. Bumping this key disposes
        // the old scope and builds a new one from the recovered snapshot and
        // queue generation, rather than trying to mutate stale notifier state.
        setState(() {
          _scopeGeneration++;
          _recovering = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _recovering = false;
          _recoveryFailed = true;
        });
      }
    }
  }

  late final GoRouter _router = GoRouter(
    initialLocation: widget.initialLocation,
    routes: [
      GoRoute(
        path: AppRoutes.home,
        builder: (context, state) => const TodoListPage(),
      ),
      GoRoute(
        path: AppRoutes.health,
        builder: (context, state) => const HealthPage(),
      ),
      GoRoute(
        path: AppRoutes.todos,
        redirect: (context, state) => AppRoutes.home,
      ),
      GoRoute(
        path: AppRoutes.todoForm,
        builder: (context, state) => TodoFormPage(todo: state.extra as Todo?),
      ),
      GoRoute(
        path: AppRoutes.settings,
        builder: (context, state) => const SettingsPage(),
      ),
    ],
    errorBuilder: (context, state) => const NotFoundPage(),
  );
  @override
  void dispose() {
    widget.resources.settingsQueue.onUnexpectedDispose = null;
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_recovering || _recoveryFailed) {
      return MaterialApp(
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Center(
            child: _recovering
                ? const CircularProgressIndicator()
                : Builder(
                    builder: (context) => Text(
                      AppLocalizations.of(context).settingsRecoveryFailure,
                    ),
                  ),
          ),
        ),
      );
    }
    return ProviderScope(
      key: ValueKey(_scopeGeneration),
      retry: (retryCount, error) => null,
      overrides: [
        healthLoggerProvider.overrideWithValue(widget.resources.logger),
        healthRepositoryProvider.overrideWith(
          (ref) => widget.resources.apiClient.healthRepository,
        ),
        todoRepositoryProvider.overrideWith(
          (ref) => widget.resources.apiClient.todoRepository,
        ),
        attachmentRepositoryProvider.overrideWith(
          (ref) => widget.resources.apiClient.attachmentRepository,
        ),
        settingsQueueProvider.overrideWithValue(widget.resources.settingsQueue),
        settingsRepositoryProvider.overrideWithValue(
          widget.resources.repository,
        ),
        appConfigProvider.overrideWithValue(widget.resources.config),
        settingsInitialStateProvider.overrideWithValue(
          widget.resources.initialSettings,
        ),
      ],
      child: _AppRouter(router: _router),
    );
  }
}

class _AppRouter extends ConsumerWidget {
  const _AppRouter({required this.router});
  final GoRouter router;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final light = ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
      useMaterial3: true,
    );
    final dark = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: Colors.indigo,
        brightness: Brightness.dark,
      ),
      useMaterial3: true,
    );
    return MaterialApp.router(
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      theme: light,
      darkTheme: dark,
      themeMode: settings.themeMode,
      locale: settings.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      routerConfig: router,
    );
  }
}

class NotFoundPage extends StatelessWidget {
  const NotFoundPage({super.key});
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l.notFoundTitle)),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l.notFoundMessage),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => context.go(AppRoutes.home),
              child: Text(l.backHome),
            ),
          ],
        ),
      ),
    );
  }
}
