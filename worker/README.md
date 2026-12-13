# Worker 后端

此目录包含 TypeScript Cloudflare Worker，使用 Hono 管理 API 路由。阶段四认证正在开发和验证中，尚不可部署为公开服务；项目进度见[仓库 README](../README.md)。

## Worker 概述

当前 Worker 是 Flutter 待办 App 的后端入口，负责：

- 待办的创建、查询、修改、删除以及搜索和分页
- 匿名用户注册、Access/Refresh Token 轮换和会话撤销
- 待办附件的上传、下载、删除和清理

整体数据流如下：

```text
Flutter App
  -> HTTP 请求
  -> Hono 路由和中间件
  -> Zod 请求校验
  -> 认证检查
  -> D1 SQL 或 R2 对象操作
  -> JSON / 二进制响应
```

### 核心框架与组件

- **Hono**：轻量级 HTTP 框架，负责路由、中间件、请求上下文和响应。可类比 Spring MVC 的轻量路由能力，但不是完整的 Spring Boot 应用框架。
- **Zod**：运行时数据校验库，校验 JSON 请求体、查询参数、路径参数等外部输入。
- **D1**：托管 SQLite 数据库，保存用户、会话、待办和附件元数据。Worker 使用 `c.env.DB` 访问。
- **R2**：对象存储，保存附件文件内容。Worker 使用 `c.env.FILES` 访问。
- **Wrangler**：Cloudflare 开发和部署工具，负责本地运行、D1 迁移、类型生成和部署。
- **Vitest**：配合 Cloudflare Vitest 插件，在本地 Workers 环境中测试接口和数据库行为。

### 请求入口

[src/index.ts](src/index.ts) 是默认入口，也是待办 API 和应用路由的主文件。它通过 `createApp()` 创建 Hono 应用，并挂载其他模块：

- `app.basePath("/api/v1")`：所有业务路由使用 `/api/v1` 前缀。
- `app.route("/auth", auth)`：挂载认证路由。
- `app.use("/todos", authenticate)`：要求待办接口携带有效 Bearer Access Token。
- `app.route("/todos/:todoId/attachments", attachments)`：挂载附件路由。
- `scheduled()`：处理定时附件清理。
- `app.notFound()` 和 `app.onError()`：统一处理未知路由和未捕获异常。

主要 API 路径：

```text
GET  /api/v1/health

POST /api/v1/auth/anonymous
POST /api/v1/auth/refresh
POST /api/v1/auth/revoke

GET    /api/v1/todos
POST   /api/v1/todos
GET    /api/v1/todos/:id
PATCH  /api/v1/todos/:id
DELETE /api/v1/todos/:id

POST   /api/v1/todos/:todoId/attachments
GET    /api/v1/todos/:todoId/attachments
GET    /api/v1/todos/:todoId/attachments/:attachmentId
DELETE /api/v1/todos/:todoId/attachments/:attachmentId
```

待办接口按会话中的 `userId` 隔离数据，客户端不能在查询或请求中指定任意身份。

### 模块职责

- [src/index.ts](src/index.ts)：Worker 主入口、健康检查、待办 CRUD、搜索过滤和分页。
- [src/auth.ts](src/auth.ts)：匿名认证、Token 哈希、令牌轮换、会话撤销和认证中间件。
- [src/attachments.ts](src/attachments.ts)：附件预约、上传、下载、删除和定时清理。
- [wrangler.jsonc](wrangler.jsonc)：入口、兼容性日期、D1、R2、限流和定时任务配置。
- [migrations/](migrations/)：按版本演进的 D1 数据库结构。
- [test/](test/)：认证、待办、分页、附件和迁移行为测试。
- [worker-configuration.d.ts](worker-configuration.d.ts)：由 Wrangler 生成的 binding 与运行时类型。

### Cloudflare Binding

[wrangler.jsonc](wrangler.jsonc) 为资源绑定名称：

```text
DB    -> c.env.DB    -> D1 数据库
FILES -> c.env.FILES -> R2 存储桶
REGISTRATION_LIMITER -> 匿名注册限流
```

典型 D1 操作用法：

```ts
await c.env.DB.prepare("SELECT * FROM todos WHERE id = ?")
  .bind(todoId)
  .first();
```

典型 R2 操作用法：

```ts
await c.env.FILES.put(objectKey, bytes);
const object = await c.env.FILES.get(objectKey);
await c.env.FILES.delete(objectKey);
```

修改 Wrangler binding 后执行 `npm run cf-typegen`，并同步检查生成的类型文件。

### 工作流概述

典型待办请求：

```text
Hono 接收 HTTP 请求
  -> authenticate 从 Bearer Token 查询有效会话
  -> 路由读取请求体或查询参数
  -> Zod 校验和转换数据
  -> D1 执行带 user_id 的 SQL
  -> Hono 返回统一 JSON 响应
```

典型附件请求：

```text
认证检查
  -> 确认待办归属当前用户
  -> 限制文件类型、大小和数量
  -> D1 为附件创建 pending 记录
  -> R2 保存对象
  -> D1 将记录更新为 ready
```

附件清理通过 [src/index.ts](src/index.ts) 中的定时 `scheduled()` 入口和 [src/attachments.ts](src/attachments.ts) 中的 `cleanupAttachments()` 实现。

### 数据库迁移

[migrations/](migrations/) 中的 SQL 按执行顺序演进数据库结构：

- `0001_initial.sql`：基础结构
- `0002_todos_user_completed_created_id.sql`：待办用户、完成状态和创建时间相关索引
- `0003_sessions.sql`：认证会话
- `0004_attachments.sql`：附件记录
- `0005_attachment_cleanup_window.sql`：附件清理时间窗口

本地迁移只作用于开发 D1：

```sh
npm run db:migrate:local
```

测试使用隔离的 Workers/D1 环境，不修改 `.wrangler/state/` 中的开发数据库。

### 学习建议

建议按以下顺序阅读：

1. [wrangler.jsonc](wrangler.jsonc)：理解入口和绑定。
2. [src/index.ts](src/index.ts)：理解 API 路由和待办业务。
3. [src/auth.ts](src/auth.ts)：理解认证中间件和会话。
4. [migrations/](migrations/)：理解 D1 表结构演进。
5. [test/index.spec.ts](test/index.spec.ts) 和 [test/todos.spec.ts](test/todos.spec.ts)：理解接口契约。
6. [src/attachments.ts](src/attachments.ts)：理解 D1 与 R2 的协作。
7. [test/pagination.spec.ts](test/pagination.spec.ts)：理解游标分页和 SQLite 查询边界。

## 本地运行

安装 Node.js 和 npm，在本目录执行：

```sh
npm ci
npm run db:migrate:local
npm run dev
```

Wrangler 默认在 `http://localhost:8787` 提供本地 Worker。验证接口：

```sh
curl -i http://localhost:8787/api/v1/health
curl -i http://localhost:8787/unknown
```

健康检查返回 JSON 状态与 `environment: local`；未知路径返回 JSON 404。待办接口为 `/api/v1/todos` 和 `/api/v1/todos/:id`，支持列表、详情、创建、部分更新和删除，契约见阶段二计划。

创建和更新待办的 JSON 请求体上限为 32 KiB（按传输字节计数）；超限返回 HTTP 413 和 `PAYLOAD_TOO_LARGE`，格式或字段无效仍返回 400。

`db:migrate:local` 应用 `migrations/` 中的版本化结构迁移。默认持久化数据位于本目录 `.wrangler/state/`，重启本地 Worker 不会自动清空。不要删除已有本地数据来测试空库；旧固定用户数据不会自动归属新账户。

待办接口需要 Bearer Access Token；健康检查公开。匿名注册、刷新、撤销分别为 `POST /api/v1/auth/anonymous`、`/refresh` 和 `/revoke`。注册和撤销接收空 JSON 对象，刷新接收 `refresh_token`；注册和刷新返回短期 Access Token 与一次性轮换 Refresh Token。切勿记录或分享凭证。轮换成功后旧的两种凭证失效，撤销成功后会话立即失效。

注册使用 `REGISTRATION_LIMITER`，本地配置为每个可信 Cloudflare 连接 IP 每 60 秒 10 次；没有 IP 或绑定时拒绝服务。该限制按 Cloudflare 地点近似生效而非严格全局限制，共享 IP 用户可能互相影响；上线前需要独立配置命名环境、监控 429 与服务错误并设置告警。不要将该未完成验收的实现公开部署。

## 测试与类型检查

```sh
npx tsc --noEmit
npx tsc -p test/tsconfig.json --noEmit
npm test -- --run
```

测试使用本地 Workers 环境，不依赖真实账户。修改绑定或 Wrangler 配置后运行 `npm run cf-typegen`。

## Staging

现有公开 staging 是阶段一健康检查部署，并非待办接口的验收环境。命名环境需要独立 D1 和限流绑定；本阶段不部署待办接口。

## 阶段三列表查询

`GET /api/v1/todos` 支持 `q`（标题子串，去除首尾空白，最多 200 个 Unicode 字符）、`completed=true|false`、`limit=1..100`（默认 20）和上页返回的 `cursor`。响应为 `{"data": [...], "next_cursor": null}`；有下一页时游标为字符串。游标只能用于相同搜索和筛选条件，分页期间修改数据不构成快照。未知或重复参数、非法值及无效游标返回 400。服务端从会话确定用户，客户端不可指定身份。

隔离数据和分页回归可用 `npm test -- --run test/pagination.spec.ts` 复现：测试使用真实迁移和独立测试 D1，生成 2,200 条同时间戳记录并逐页核对排序。它不修改 `.wrangler/state/` 的开发数据库。

### 查询计划与成本

独立 SQLite 数据库应用 `0001_initial.sql`，递归生成 5,000 条同时间戳、完成状态交替的记录，对首页及后续页执行 `EXPLAIN QUERY PLAN`。原有 `idx_todos_user_created_id` 用于全部、状态、标题及组合查询；后续页计划显示 `user_id=? AND created_at<?`，未出现临时排序。增加 `(user_id, completed, created_at DESC, id DESC)` 后，状态及组合查询使用新索引并限定 `user_id=? AND completed=?`，后续页同时限定 `created_at<?`。新索引改善状态过滤，但会增加写入和存储开销；实际收益取决于数据分布。

标题子串 `%关键词%` 不能靠普通 B-tree 定位匹配位置；索引可以帮助用户过滤和排序，但候选记录仍可能被扫描。长模式及包含 NUL 的搜索使用 SQLite 的 ASCII `lower` 和 `instr`，避免 D1 LIKE 模式长度限制和 NUL 截断；含 NUL 的标题也使用 `instr` 补充匹配。`EXPLAIN QUERY PLAN` 不是读取行数；D1 的实际 rows read 应通过 D1 查询元数据或指标单独测量，计费口径见 [D1 定价](https://developers.cloudflare.com/d1/platform/pricing/)。上述 SQLite 计划是本地实验，不是 D1 实际计费数据。

### 本次验证记录（2026-12-08）

- 本地 Wrangler 使用单独的 `--persist-to /tmp/phase3-wrangler-isolated`，从空库应用两个迁移，生成 25 条测试记录；`completed=true&limit=7` 分两页返回 7 和 6 条，13 个 ID 唯一。无公开部署。
- 迁移后的隔离 Workers 测试中，2,200 条相同时间戳记录的状态筛选遍历通过；具体测试数据与断言见 `test/pagination.spec.ts`。
- 用户在 Android 15（API 35）Pixel 7 模拟器连接本地 Worker 后确认：分页加载、搜索和状态筛选、创建/编辑/完成切换/删除及断网后重试均测试成功。此前 Worker 停止运行时加载更多失败，重新启动后恢复。
- 用户确认重启 Worker 与 App 后，新建的“持久性测试”记录仍然存在；用户当前没有 iOS 设备。
- 本地隔离 D1 先应用阶段二结构并插入一条记录，再应用新索引迁移：原记录保留且索引存在。另以约 5,000 条同时间戳记录和固定 SQL 字面值检查全部、状态、标题、组合四类查询的首页及后续页：加索引前均使用原用户排序索引；加索引后含状态条件的查询使用新索引，其余仍用原索引；均未显示临时排序。这是本地计划，不是实际读行数。
- iOS 实际联调仍待验证；阶段一 iOS 和阶段二尚未完成的验收不能因此视为通过，阶段三暂不打标签。
- 客户端自动化补充验证条件切换重置游标、忽略过期分页，以及当前搜索和筛选条件下 CRUD 后刷新第一页。尚未采集 D1 实际 rows read；iOS 平台联调仍需继续验证。

### 阶段五开发中：附件（未验收）

本地配置包含 `FILES` R2 binding 和每 15 分钟的清理触发器，仅用于本地开发；不要直接将此配置部署到远程环境或指向生产 bucket。附件 API 的基本操作已实现，但阶段五尚未完成：客户端已有基本入口，但竞态与故障注入覆盖和移动平台验证仍不完整。

当前学习版以 24 小时作为有限重试窗口，每小时重新清扫删除记录；成功清扫且超过窗口后移除记录。由于 HTTP Worker 与 R2 子请求没有固定时长上限，超过窗口才完成的写入可能遗留孤儿对象；这是简化取舍，不能视为严格清理保证。每次 Cron 最多清理 20 条，积压会延迟处理。请勿直接用于生产。
