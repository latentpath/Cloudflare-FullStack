# Flutter 客户端

待办项目的 Android/iOS Flutter 客户端。当前提供健康检查及待办列表、创建、编辑、完成切换和删除；项目状态见[仓库 README](../../README.md)及[阶段二计划](../../03-阶段二开发计划.md)。

## 开发与本地联调

直接使用此目录中的工程。保留 `.fvmrc` 与 `pubspec.lock`；不要提交构建产物、本机路径或签名材料。

```sh
flutter pub get --enforce-lockfile
flutter gen-l10n
flutter devices
flutter run -d <device-id>
```

默认使用本地运行模式，待办和附件数据保存在应用进程内，不需要 Worker；结束进程后数据会丢失。连接本地 Worker 时，先按 [Worker README](../../worker/README.md) 应用本地迁移并运行 Worker，Android 模拟器使用：

```sh
flutter run -d <device-id> --debug \
  --dart-define=APP_ENV=development \
  --dart-define=DATA_SOURCE_MODE=api \
  --dart-define=API_BASE_URI=http://10.0.2.2:8787 \
  --dart-define=LOCAL_HTTP_DEBUG=true
```

Debug development 构建仅在显式开启 `LOCAL_HTTP_DEBUG` 时允许本地 HTTP。Staging 和 production 必须使用 HTTPS；release 构建不允许通过该变量启用 HTTP。

真机可在同一局域网使用宿主机 RFC1918 IPv4 地址，并让本地 Worker 监听可供设备访问的地址；iOS 仍需在 macOS/Xcode 环境验证。`--dart-define` 是公开配置，不能放密钥。现有公开 staging 仅用于阶段一健康检查，不提供已验收的阶段二待办服务。

## 检查

```sh
flutter gen-l10n
python3 tool/check_translations.py
dart format --output=none --set-exit-if-changed lib test
flutter test
flutter analyze
```

待办自动化测试使用可控替身，不依赖本地 Worker。

## 匿名账户限制

API 模式使用单设备匿名账户，Refresh Token 保存在平台安全存储中，Access Token 仅保存在内存。重装、更换设备或安全存储丢失可能导致数据无法恢复，旧固定用户数据不会自动迁移。刷新结果不确定或保存失败时不会自动重复使用旧凭证，也不会静默创建新账户；此时数据可能无法恢复。Android 自动备份已关闭。阶段四仍在验证，尚未完成 Android/iOS 端到端验收，也未部署。

API 模式进入待办列表时会先显示设备及数据丢失提示，确认后才加载待办。目前凭证尚未按 API 地址隔离：不要在同一安装中切换到独立后端，否则旧凭证可能被新后端拒绝并使原账户不可用。

## 使用文档

- [使用指南](docs/USER_GUIDE.md)：环境准备、代码阅读、应用标识、扩展功能与日常检查。
- [发布与签名](docs/RELEASING.md)：Android/iOS 签名与发布准备；当前 Android release 使用 debug 签名。
- [维护与升级](docs/UPGRADING.md)：依赖升级及选择性采用模板修复。
