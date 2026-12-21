import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/errors/app_failure.dart';
import 'locale_policy.dart';

@immutable
final class SettingsState {
  const SettingsState({this.themeMode = ThemeMode.system, this.locale});

  final ThemeMode themeMode;
  final Locale? locale;

  SettingsState copyWith({
    ThemeMode? themeMode,
    Locale? locale,
    bool clearLocale = false,
  }) => SettingsState(
    themeMode: themeMode ?? this.themeMode,
    locale: clearLocale ? null : locale ?? this.locale,
  );

  @override
  bool operator ==(Object other) =>
      other is SettingsState &&
      other.themeMode == themeMode &&
      other.locale == locale;

  @override
  int get hashCode => Object.hash(themeMode, locale);
}

abstract interface class SettingsRepository {
  Future<SettingsState> read();
  Future<void> writeThemeMode(ThemeMode value);
  Future<void> writeLocale(Locale? value);
}

final class MemorySettingsRepository implements SettingsRepository {
  MemorySettingsRepository([this.value = const SettingsState()]);
  SettingsState value;
  @override
  Future<SettingsState> read() async => value;
  @override
  Future<void> writeThemeMode(ThemeMode value) async =>
      this.value = this.value.copyWith(themeMode: value);
  @override
  Future<void> writeLocale(Locale? value) async => this.value = this.value
      .copyWith(locale: value, clearLocale: value == null);
}

// This is the only layer coupled to SharedPreferences. Keeping plugin types
// behind the repository lets providers and tests use the same settings
// contract with an in-memory implementation.
final class PreferencesSettingsRepository implements SettingsRepository {
  PreferencesSettingsRepository([SharedPreferencesAsync? preferences])
    : _preferences = preferences ?? SharedPreferencesAsync();
  final SharedPreferencesAsync _preferences;
  static const themeKey = 'settings.theme_mode';
  static const localeKey = 'settings.locale';

  @override
  Future<SettingsState> read() async {
    final Map<String, Object?> values;
    try {
      values = await _preferences.getAll(allowList: {themeKey, localeKey});
    } on AppException {
      rethrow;
    } on Exception catch (error, stack) {
      throw AppException(
        const AppFailure(AppFailureKind.storageRead),
        cause: error,
        stackTrace: stack,
      );
    }
    // Treat persisted values as untrusted input: older app versions or manual
    // edits may leave values this version does not recognize. Map them to safe
    // defaults and never rewrite storage merely because a read found bad data.
    final theme = switch (values[themeKey]) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    final storedLocale = values[localeKey];
    final locale = appLocalePolicy.decode(storedLocale);
    if ((values[themeKey] != null &&
            !{'system', 'light', 'dark'}.contains(values[themeKey])) ||
        (values[localeKey] != null &&
            !appLocalePolicy.isValidStoredValue(storedLocale))) {
      debugPrint('[settings] invalid preference value; using default');
    }
    return SettingsState(themeMode: theme, locale: locale);
  }

  @override
  Future<void> writeThemeMode(ThemeMode value) => _write(themeKey, value.name);
  @override
  Future<void> writeLocale(Locale? value) =>
      _write(localeKey, appLocalePolicy.encode(value));
  Future<void> _write(String key, String value) async {
    try {
      await _preferences.setString(key, value);
    } on AppException {
      rethrow;
    } on Exception catch (error, stack) {
      throw AppException(
        const AppFailure(AppFailureKind.storageWrite),
        cause: error,
        stackTrace: stack,
      );
    }
  }
}
