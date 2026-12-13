import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_template/app/settings/locale_policy.dart';

void main() {
  const locales = [
    Locale('en'),
    Locale('zh'),
    Locale('fr'),
    Locale.fromSubtags(
      languageCode: 'zh',
      scriptCode: 'Hant',
      countryCode: 'TW',
    ),
  ];
  final policy = LocalePolicy(locales);

  test('normalizes supported languages and safe language-only fallback', () {
    expect(policy.normalize(const Locale('fr')), const Locale('fr'));
    expect(policy.normalize(const Locale('zh', 'CN')), const Locale('zh'));
    expect(
      policy.normalize(
        const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hant',
          countryCode: 'TW',
        ),
      ),
      locales.last,
    );
    expect(policy.normalize(const Locale('de')), isNull);
  });

  test('encodes and decodes supported locale tags and system selection', () {
    expect(policy.encode(const Locale('zh')), 'zh');
    expect(policy.encode(locales.last), 'zh-Hant-TW');
    expect(policy.encode(null), 'system');
    expect(policy.decode('zh-Hant-TW'), locales.last);
    expect(policy.decode('en'), const Locale('en'));
    expect(policy.decode('system'), isNull);
    expect(policy.decode('unknown'), isNull);
    expect(policy.decode(42), isNull);
    expect(policy.isValidStoredValue(null), isTrue);
    expect(policy.isValidStoredValue('system'), isTrue);
    expect(policy.isValidStoredValue('unknown'), isFalse);
    expect(policy.isValidStoredValue(42), isFalse);
    expect(() => policy.encode(const Locale('de')), throwsArgumentError);
  });

  test('does not infer variants when only a variant is supported', () {
    final variantOnly = LocalePolicy([locales.last]);
    expect(variantOnly.normalize(const Locale('zh')), isNull);
    expect(variantOnly.normalize(const Locale('zh', 'CN')), isNull);
    expect(variantOnly.normalize(locales.last), locales.last);
  });
}
