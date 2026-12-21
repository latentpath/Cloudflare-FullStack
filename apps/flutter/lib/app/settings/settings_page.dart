import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/errors/app_failure.dart';
import '../../core/platform/platform_services.dart';
import '../../l10n/generated/app_localizations.dart';
import '../app_routes.dart';
import 'locale_policy.dart';
import 'settings.dart';

final appInfoReaderProvider = Provider<AppInfoReader>(
  (ref) => PackageAppInfoReader(),
);
final appInfoProvider = FutureProvider<AppInfo?>(
  (ref) => ref.watch(appInfoReaderProvider).read(),
);
final externalLinkOpenerProvider = Provider<ExternalLinkOpener>(
  (ref) => ExternalLinkOpener(),
);

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});
  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  bool _saving = false;
  Future<void> _save(Future<SettingsWriteResult> Function() action) async {
    setState(() => _saving = true);
    final SettingsWriteResult result;
    try {
      result = await action();
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      if (mounted) setState(() => _saving = false);
      return;
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (result is SettingsWriteFailure &&
        result.failure.kind != AppFailureKind.cancelled) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context).saveFailed)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ref = this.ref;
    final l = AppLocalizations.of(context);
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    return Scaffold(
      appBar: AppBar(
        title: Text(l.settingsTitle),
        leading: BackButton(
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go(AppRoutes.home);
            }
          },
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(l.themeLabel, style: Theme.of(context).textTheme.titleMedium),
          if (_saving) const LinearProgressIndicator(),
          RadioGroup<ThemeMode>(
            groupValue: settings.themeMode,
            onChanged: (value) {
              if (!_saving && value != null) {
                _save(() => notifier.setThemeMode(value));
              }
            },
            child: Column(
              children: [
                for (final entry in [
                  (ThemeMode.system, l.systemOption),
                  (ThemeMode.light, l.lightOption),
                  (ThemeMode.dark, l.darkOption),
                ])
                  RadioListTile<ThemeMode>(
                    value: entry.$1,
                    title: Text(entry.$2),
                  ),
              ],
            ),
          ),
          const Divider(),
          Text(l.languageLabel, style: Theme.of(context).textTheme.titleMedium),
          RadioGroup<Locale?>(
            groupValue: settings.locale,
            onChanged: (value) {
              if (!_saving) {
                _save(() => notifier.setLocale(value));
              }
            },
            child: Column(
              children: [
                for (final entry in <(Locale?, String)>[
                  (null, l.systemOption),
                  ...appLocalePolicy.supportedLocales.map(
                    (locale) => (
                      locale,
                      switch (locale.languageCode) {
                        'zh' => l.chineseOption,
                        'en' => l.englishOption,
                        _ => locale.toLanguageTag(),
                      },
                    ),
                  ),
                ])
                  RadioListTile<Locale?>(
                    value: entry.$1,
                    title: Text(entry.$2),
                  ),
              ],
            ),
          ),
          const Divider(),
          ref
              .watch(appInfoProvider)
              .when(
                data: (info) => Text(
                  info == null
                      ? l.appInfoUnavailable
                      : '${info.name} ${info.version} (${info.buildNumber})',
                ),
                loading: () => Text(l.loading),
                error: (_, _) => Text(l.appInfoUnavailable),
              ),
          TextButton(
            onPressed: () async {
              final result = await ref
                  .read(externalLinkOpenerProvider)
                  .open(Uri.parse('https://flutter.dev'));
              if (context.mounted && result != ExternalLinkResult.opened) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(l.linkFailed)));
              }
            },
            child: Text(l.openWebsite),
          ),
        ],
      ),
    );
  }
}
