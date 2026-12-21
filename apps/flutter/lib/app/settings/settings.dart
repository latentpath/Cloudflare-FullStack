import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors/app_failure.dart';
import '../config/app_config.dart';
import 'locale_policy.dart';
import 'settings_repository.dart';

export 'settings_repository.dart';

/// Owned by the application resources, never by a notifier or repository.
final class SettingsCommandQueue {
  Future<void> _tail = Future.value();
  int _generation = 0;
  bool _open = true;
  bool _discard = false;
  void Function()? onUnexpectedDispose;

  int get generation => _generation;
  bool get isOpen => _open;
  Future<void> get drained => _tail;

  Future<SettingsWriteResult> enqueue(
    int generation,
    Future<SettingsWriteResult> Function() task,
  ) {
    if (!_open || generation != _generation) {
      return Future.value(
        const SettingsWriteFailure(AppFailure(AppFailureKind.cancelled)),
      );
    }
    // Serialize writes so two quick user choices cannot finish out of order
    // and leave storage with the older choice. Each task also captures its
    // provider-scope generation; recovery invalidates queued work from the old
    // scope before a newly initialized notifier can submit commands.
    final result = _tail.then<SettingsWriteResult>((_) async {
      if (_discard || generation != _generation) {
        return const SettingsWriteFailure(AppFailure(AppFailureKind.cancelled));
      }
      return await task();
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace stack) {});
    return result;
  }

  void closeForDrain() {
    _open = false;
  }

  void abandon(int generation) {
    if (generation != _generation) return;
    // Normal recovery/shutdown closes the queue before disposing its notifier.
    // If a provider scope disappears while it is still open, its local state
    // may no longer match storage; discard pending commands and notify the
    // resource owner, which reloads storage before creating another scope.
    final unexpected = _open;
    _open = false;
    _discard = true;
    if (unexpected) onUnexpectedDispose?.call();
  }

  void reopen() {
    _generation++;
    _discard = false;
    _open = true;
  }
}

sealed class SettingsWriteResult {
  const SettingsWriteResult();
}

final class SettingsWriteSuccess extends SettingsWriteResult {
  const SettingsWriteSuccess(this.state);
  final SettingsState state;
}

final class SettingsWriteFailure extends SettingsWriteResult {
  const SettingsWriteFailure(this.failure);
  final AppFailure failure;
}

final settingsQueueProvider = Provider<SettingsCommandQueue>(
  (ref) => SettingsCommandQueue(),
);
final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => throw UnimplementedError(),
);
final appConfigProvider = Provider<AppConfig>(
  (ref) => throw UnimplementedError(),
);
final settingsInitialStateProvider = Provider<SettingsState>(
  (ref) => const SettingsState(),
);
final settingsProvider = NotifierProvider<SettingsNotifier, SettingsState>(
  SettingsNotifier.new,
);

final class SettingsNotifier extends Notifier<SettingsState> {
  late SettingsCommandQueue _queue;
  late int _generation;
  @override
  SettingsState build() {
    _queue = ref.read(settingsQueueProvider);
    _generation = _queue.generation;
    // Do not initialize against a snapshot while recovery is reading storage.
    // The owner creates a fresh ProviderScope after the queue is reopened.
    if (!_queue.isOpen) throw StateError('Settings recovery is in progress');
    ref.onDispose(() => _queue.abandon(_generation));
    return ref.watch(settingsInitialStateProvider);
  }

  Future<SettingsWriteResult> setThemeMode(ThemeMode mode) =>
      _enqueue(() async {
        final candidate = state.copyWith(themeMode: mode);
        try {
          await ref.read(settingsRepositoryProvider).writeThemeMode(mode);
        } on AppException {
          debugPrint('[settings] theme write failed');
          return const SettingsWriteFailure(
            AppFailure(AppFailureKind.storageWrite),
          );
        }
        if (ref.mounted) state = candidate;
        return SettingsWriteSuccess(candidate);
      });

  Future<SettingsWriteResult> setLocale(Locale? locale) {
    final normalized = appLocalePolicy.normalize(locale);
    if (locale != null && normalized == null) {
      return Future.value(
        const SettingsWriteFailure(AppFailure(AppFailureKind.invalidValue)),
      );
    }
    return _enqueue(() async {
      final candidate = state.copyWith(
        locale: normalized,
        clearLocale: normalized == null,
      );
      try {
        await ref.read(settingsRepositoryProvider).writeLocale(normalized);
      } on AppException {
        debugPrint('[settings] locale write failed');
        return const SettingsWriteFailure(
          AppFailure(AppFailureKind.storageWrite),
        );
      }
      // Persist first, then publish the new state. A failed write therefore
      // leaves the visible setting unchanged and can be retried by the user.
      if (ref.mounted) state = candidate;
      return SettingsWriteSuccess(candidate);
    });
  }

  Future<SettingsWriteResult> _enqueue(
    Future<SettingsWriteResult> Function() task,
  ) => _queue.enqueue(_generation, task);
}
