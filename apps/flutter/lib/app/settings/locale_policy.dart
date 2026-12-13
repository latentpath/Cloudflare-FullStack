import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';

/// Validates and serializes locales supported by the generated localizations.
final class LocalePolicy {
  LocalePolicy(Iterable<Locale> supportedLocales)
    : supportedLocales = List<Locale>.unmodifiable(supportedLocales);

  final List<Locale> supportedLocales;

  Locale? normalize(Locale? locale) {
    if (locale == null) return null;
    for (final supported in supportedLocales) {
      if (_sameLocale(locale, supported)) return supported;
    }
    for (final supported in supportedLocales) {
      if (supported.scriptCode == null &&
          supported.countryCode == null &&
          supported.languageCode == locale.languageCode) {
        return supported;
      }
    }
    return null;
  }

  Locale? decode(Object? storedValue) {
    if (storedValue == 'system') return null;
    if (storedValue is! String) return null;
    for (final locale in supportedLocales) {
      if (locale.toLanguageTag() == storedValue) return locale;
    }
    return null;
  }

  bool isValidStoredValue(Object? storedValue) =>
      storedValue == null ||
      storedValue == 'system' ||
      decode(storedValue) != null;

  String encode(Locale? locale) {
    if (locale == null) return 'system';
    final normalized = normalize(locale);
    if (normalized == null) {
      throw ArgumentError.value(locale, 'locale', 'Locale is not supported');
    }
    return normalized.toLanguageTag();
  }

  bool _sameLocale(Locale left, Locale right) =>
      left.languageCode == right.languageCode &&
      left.scriptCode == right.scriptCode &&
      left.countryCode == right.countryCode;
}

final appLocalePolicy = LocalePolicy(AppLocalizations.supportedLocales);
