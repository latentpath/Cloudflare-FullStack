# 开发指引

本目录是待办项目的 Android/iOS Flutter 客户端。直接在现有工程中开发，按项目总计划和当前阶段计划逐步实现功能；模板示例、应用标识和品牌按计划处理。工程结构和常见操作见 `docs/USER_GUIDE.md`。

## 开发约定

- 修改前先阅读相关代码，并按需查阅 `docs/USER_GUIDE.md`。沿用现有依赖方向：界面通过 Provider/Notifier 使用 Repository，由数据层访问 API 或存储；仅在功能需要时增加相应层或抽象。
- 新功能放在对应的 `lib/features/`；只有稳定且跨功能复用的能力放入 `lib/core/`。避免为了形式预建空目录或抽象层。
- 用户可见文案维护在 `lib/l10n/app_en.arb` 和 `lib/l10n/app_zh.arb`，并保持两种语言同步。运行 `flutter gen-l10n` 生成本地化代码；不要手动编辑 `lib/l10n/generated/`。
- 常规开发和测试优先使用 Fake 或可控替身，避免依赖真实账号或生产服务。
- 保持改动聚焦；除非任务需要，不要升级依赖、改动平台标识或变更原生构建配置。

## 验证

在 `apps/flutter/` 中运行命令。根据改动运行适用的检查；例如，修改 Dart 代码时运行格式检查、测试和静态分析，修改本地化文案时先生成本地化代码再检查翻译：

```sh
flutter gen-l10n
python3 tool/check_translations.py
dart format --output=none --set-exit-if-changed lib test
flutter test
flutter analyze
```

翻译检查依赖 `flutter gen-l10n` 生成的报告。如果改动涉及平台能力、启动或导航，也在目标平台验证相关行为。说明实际运行的检查，以及未覆盖的平台或行为。
