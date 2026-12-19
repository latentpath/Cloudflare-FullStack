# Cloudflare FullStack

学习并实践使用 Flutter 构建 iOS/Android 待办 App，通过 Cloudflare Worker 提供 API，并按阶段接入 D1 和 R2。

## 当前状态

- 阶段二已实现 Flutter 待办列表、创建、编辑、完成切换和删除，以及 Worker + 本地 D1 的 CRUD；保留健康检查。
- 阶段四匿名认证和凭证轮换正在开发验证，尚未完成移动端端到端验收，不应公开部署或使用真实用户数据；旧固定用户数据不会自动归属新账户。
- Android 模拟器已连接本地 Worker/D1 验证待办操作和断网重试；iOS 构建和联调尚未验证。阶段二验收尚未全部完成，未创建 `phase-2` 标签。
- 已有公开 staging 是阶段一健康检查部署，不代表阶段二待办接口已部署。

阶段范围和验收以[总计划](01-待办App开发与学习总计划.md)及对应阶段计划为准；当前认证工作的范围与验证记录见[阶段四计划](05-阶段四开发计划.md)和[阶段四学习记录](阶段四学习记录.md)。

## 运行 Flutter 客户端

准备 [`.fvmrc`](apps/flutter/.fvmrc) 指定的 Flutter stable 3.47.9、Python 3，以及目标平台工具：Android SDK、JDK 和设备或模拟器；iOS 需 macOS 与 Xcode。Flutter 随附 Dart。使用 FVM 时，可在以下 `flutter` 和 `dart` 命令前加 `fvm`。

```sh
cd apps/flutter
flutter pub get --enforce-lockfile
flutter gen-l10n
flutter devices
flutter run -d <device-id>
```

默认使用 Fake 数据。连接本地 Worker 的 Android 模拟器示例：

```sh
flutter run -d <device-id> --debug \
  --dart-define=APP_ENV=development \
  --dart-define=DATA_SOURCE_MODE=api \
  --dart-define=API_BASE_URI=http://10.0.2.2:8787 \
  --dart-define=LOCAL_HTTP_DEBUG=true
```

本地明文 HTTP 仅允许 Debug + development 且显式设置 `LOCAL_HTTP_DEBUG=true`；staging、production 和 release 使用 HTTPS。该构建变量不是秘密。详细说明见 [Flutter README](apps/flutter/README.md) 和[使用指南](apps/flutter/docs/USER_GUIDE.md)。

## 运行 Worker

准备 Node.js 与 npm。在 `worker/` 执行：

```sh
npm ci
npm run db:migrate:local
npm run dev
```

本地 Worker 默认监听 `http://localhost:8787`。健康检查地址为 `http://localhost:8787/api/v1/health`。Android 模拟器通过 `http://10.0.2.2:8787` 访问宿主机；iOS 模拟器可使用 `http://127.0.0.1:8787`。部署前核对 Cloudflare 账户、Worker 名称和目标环境。

本地 D1 数据默认保存在 `worker/.wrangler/state/`；迁移和 seed 只作用于本地库，测试使用隔离数据库。完整命令与限制见 [Worker README](worker/README.md)。公开构建参数不能存放秘密。

阶段三列表支持搜索、完成状态筛选和游标分页；本地运行、查询契约、隔离测试与索引实验见 [Worker README](worker/README.md)。当前待办接口使用阶段四匿名会话认证；该实现尚未完成验收，不得将未认证或未验收的业务接口公开部署。

## 定向验证入口

- 仓库级自动验收：准备 Node.js 26、Flutter 3.47.9 和 Python 3，先分别在 `worker/` 执行 `npm ci`、在 `apps/flutter/` 执行 `flutter pub get --enforce-lockfile`，然后从仓库根目录运行 `bash scripts/verify.sh`。可用 `bash scripts/verify.sh worker` 或 `bash scripts/verify.sh flutter` 仅检查一端；任一步失败都会返回非零状态。
- PR 和推送到 `main` 时，GitHub Actions 安装锁定依赖并执行同一入口。它不会部署服务，也不验证真实设备、远程 Cloudflare 环境或 Flutter 与 Worker 的端到端连通。
- 待办列表与操作：Flutter 使用 `flutter test test/features/todo_page_test.dart test/features/todo_repository_test.dart`；Worker 使用 `npm test -- --run test/todos.spec.ts test/pagination.spec.ts`。
- 匿名会话：Flutter 使用 `flutter test test/features/session_test.dart`；Worker 使用 `npm test -- --run test/auth.spec.ts`。
- Flutter 命令在 `apps/flutter/`、Worker 命令在 `worker/` 执行。完整检查及环境准备分别见 [Flutter README](apps/flutter/README.md) 和 [Worker README](worker/README.md)。这些自动化测试不能替代设备联调；目前没有设备集成冒烟测试，iOS 验收仍待具备环境后执行。

### 阶段五学习版进度

已有待办的编辑页提供附件入口，支持 JPEG、PNG 和 PDF，每个不超过 5 MiB、每条待办最多 3 个；先保存新待办，再打开编辑页添加附件。上传、下载和删除由已认证的 Worker 处理，Fake 模式保留内存附件。该功能仍需 Android/iOS 端到端和远程环境验证，尚不能标记阶段验收通过；清理的简化边界见 [Worker 指南](worker/README.md)。
