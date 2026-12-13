# Apps 开发指引

`apps/` 存放 Flutter 移动客户端，工程目录为 `apps/flutter/`。

## 开发约定

- Flutter 工程的代码组织、本地化和验证约定见 `flutter/AGENTS.md`；沿用现有 Riverpod、GoRouter、Dio 和错误处理结构。
- 本项目面向 iOS/Android 原生客户端，不建设或部署 Flutter Web。按项目总计划及当前阶段计划逐步实现功能；模板现有示例可按计划替换。
- API 地址和公开构建选项沿用现有 `APP_ENV`、`DATA_SOURCE_MODE`、`API_BASE_URI` 配置。环境及传输要求遵循当前阶段计划；`--dart-define` 是公开配置，不能放密钥、令牌或其他秘密。
- 保留 `pubspec.lock`、平台工程文件和可复用指南。不要提交构建产物、本机 SDK 路径、IDE 工作区状态或签名材料。
