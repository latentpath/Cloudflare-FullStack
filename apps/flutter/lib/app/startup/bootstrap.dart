import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/logging/app_logger.dart';
import '../config/app_config.dart';
import '../settings/locale_policy.dart';
import '../settings/settings.dart';
import 'bootstrap_resources.dart';

abstract interface class Bootstrap {
  Future<BootstrapResources> load();
}

final class DefaultBootstrap implements Bootstrap {
  DefaultBootstrap({
    required this.configLoader,
    required this.repositoryFactory,
    this.preferenceBudget = const Duration(seconds: 2),
    AppLogger? logger,
  }) : logger = logger ?? AppLogger();
  final AppConfig Function() configLoader;
  final SettingsRepository Function() repositoryFactory;
  final Duration preferenceBudget;
  final AppLogger logger;

  @override
  Future<BootstrapResources> load() async {
    final config = configLoader();
    final repository = repositoryFactory();
    SettingsState snapshot = const SettingsState();
    var readExpired = false;
    try {
      final read = repository.read();
      // Future.timeout only limits how long startup waits; it cannot cancel a
      // platform preference read already in progress. Keep a handler attached
      // to the original future so a later error is still observed instead of
      // becoming an unhandled asynchronous error. A late success is harmless:
      // the snapshot used below has already fallen back to system defaults.
      read.then<void>(
        (_) {},
        onError: (Object _, StackTrace stack) {
          if (readExpired) {
            logger.record(DiagnosticEvent.startupFailure, stack: stack);
          }
        },
      );
      snapshot = await read.timeout(
        preferenceBudget,
        onTimeout: () {
          readExpired = true;
          throw TimeoutException('Preference read timed out');
        },
      );
      if (snapshot.locale != null) {
        final locale = appLocalePolicy.normalize(snapshot.locale);
        snapshot = snapshot.copyWith(
          locale: locale,
          clearLocale: locale == null,
        );
      }
      if (!{
        ThemeMode.system,
        ThemeMode.light,
        ThemeMode.dark,
      }.contains(snapshot.themeMode)) {
        snapshot = const SettingsState();
      }
    } catch (_, stack) {
      // Unavailable preferences fall back to system defaults without overwriting storage.
      logger.record(DiagnosticEvent.startupFailure, stack: stack);
    }
    return BootstrapResources(
      config: config,
      repository: repository,
      initialSettings: snapshot,
      logger: logger,
    );
  }
}
