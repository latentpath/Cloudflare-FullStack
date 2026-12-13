# Flutter + Cloudflare 待办 App 开发与学习计划

建议把项目定为“带附件的个人待办 App”，按照六个阶段开发。客户端范围限定为 Flutter iOS/Android，通过 HTTPS 直接调用 Cloudflare Worker API；不建设 Web 客户端。

资料以官方文档为主。时间按具备基础编程经验、边学边做估算，可按实际进度调整。

## 一、最终要做出什么

完成一个可以在线使用的个人待办应用：

- 首次使用时自动创建单设备匿名账户，无需注册或登录。
- 可以新增、编辑、完成、删除待办。
- 可以搜索、按完成状态筛选、分页加载。
- 可以给待办上传图片或 PDF，查看和删除附件。
- 每位用户只能访问自己的待办和附件。
- Flutter iOS/Android 客户端直接调用部署在 Cloudflare 的后端 API。
- 项目具备测试、日志、环境分离和自动部署流程。

技术分工：

| 技术 | 在项目中的用途 |
|---|---|
| Flutter | 页面、交互、客户端状态 |
| TypeScript + Hono | API 路由、参数验证、业务逻辑 |
| Cloudflare Workers | 运行后端 |
| Cloudflare D1 | 保存用户、待办、会话与凭证摘要、附件元数据 |
| Cloudflare R2 | 保存附件文件 |
| Wrangler | 本地开发、资源绑定、数据库迁移、部署 |
| Workers Logs | 查看请求与错误 |
| Cron Triggers | 清理过期凭证记录、未完成上传 |

第一轮暂不加入多人协作、离线同步、支付和推送提醒。

## 二、时间与里程碑

建议安排 **8～10 周，每周投入 6～10 小时**。这是学习时间估算，不是固定工期；如果 Dart 或 TypeScript 也需要从头学习，可以适当延长。

| 阶段 | 建议时间 | 完成后得到什么 |
|---|---:|---|
| 1. 前后端连通 | 第 1 周 | Flutter 能调用本地和线上 Worker |
| 2. 待办 CRUD | 第 2～3 周 | 待办数据能持久保存 |
| 3. 搜索与分页 | 第 4 周 | 能处理更多数据，并解释查询方式 |
| 4. 匿名认证与隔离 | 第 5～6 周 | 多个匿名账户独立使用 |
| 5. 附件管理 | 第 7～8 周 | D1 与 R2 协同工作 |
| 6. 发布与维护 | 第 9～10 周 | 可在线使用、自动部署、排查问题 |

每个阶段完成后，创建一个 Git 里程碑标签，例如 `phase-1`，并写一份简短学习记录。

## 三、阶段 1：让 Flutter 与 Worker 通信

目标：理解一个请求怎样从客户端进入 Cloudflare，再返回客户端。

| 步骤 | 要做的事情 | 涉及的 Cloudflare 技术 |
|---|---|---|
| 1.1 | 安装 Flutter、当前受支持的 Node.js，创建 Cloudflare 账户 | Developer Platform、Wrangler |
| 1.2 | 确认并复用现有 `apps/flutter/` 工程，创建 `worker/` 后端目录 | Flutter 工程检查、C3 项目创建工具 |
| 1.3 | 创建 TypeScript Worker，阅读生成的配置和入口文件 | Workers、`wrangler.jsonc`、compatibility date |
| 1.4 | 实现 `GET /api/v1/health`，返回状态与环境名称 | Fetch Handler、Request、Response |
| 1.5 | 用 Wrangler 启动后端，Flutter 展示接口结果 | 本地 Workers 运行环境 |
| 1.6 | 引入 Hono，整理 API 路由与统一错误响应 | Workers 上的路由与中间件 |
| 1.7 | 将健康检查接口部署到测试 Worker，再让 Flutter 调用 | `workers.dev`、Worker 部署 |

前端只需要一个页面：显示“连接成功”、加载状态和错误信息。

先理解原生 Worker 的请求处理，再引入 Hono，便于分清平台与框架分别负责什么。Workers 创建、运行和部署可按[官方 CLI 入门](https://developers.cloudflare.com/workers/get-started/guide/)操作。

学习资料，按顺序阅读：

1. [Cloudflare Workers CLI 入门](https://developers.cloudflare.com/workers/get-started/guide/)：创建、本地运行、部署。
2. [Hono：Cloudflare Workers](https://hono.dev/docs/getting-started/cloudflare-workers)：在 Worker 上组织 API。
3. [Flutter 网络请求教程](https://docs.flutter.dev/cookbook/networking)：请求、响应与错误处理。

**验收标准**

- Flutter 能分别连接本地和测试环境。
- 修改 API 地址不需要改业务代码。
- 后端停止后，页面能显示可理解的错误。
- 你能解释 Wrangler、Worker、Hono 三者的区别。

## 四、阶段 2：实现待办 CRUD 与 D1 持久化

目标：从“接口能返回数据”走到“应用能保存真实数据”。

待办的初始字段：

| 字段 | 用途 |
|---|---|
| `id` | UUID |
| `user_id` | 所属用户 |
| `title` | 标题 |
| `description` | 备注 |
| `completed` | 是否完成 |
| `created_at` | 创建时间 |
| `updated_at` | 最后修改时间 |

这一阶段使用本地固定测试用户，为后续匿名认证预留 `user_id`。业务接口先在本地开发，公开使用放到阶段 4 完成以后。

| 步骤 | 要做的事情 | 涉及的 Cloudflare 技术 |
|---|---|---|
| 2.1 | 创建 D1 数据库，将 `DB` 绑定到 Worker | D1、Bindings |
| 2.2 | 编写初始 Migration，建立用户与待办表 | D1 Migrations、SQLite |
| 2.3 | 将 Migration 应用到本地数据库，插入测试用户 | Wrangler、本地 D1 |
| 2.4 | 实现列表、详情、新增、修改、删除接口 | D1 Prepared Statements |
| 2.5 | 使用 Zod 验证参数，统一成功与错误格式 | Workers 请求处理 |
| 2.6 | Flutter 完成列表、编辑和完成状态切换 | Worker API 与客户端集成 |
| 2.7 | 增加关键接口测试 | Workers Vitest integration、测试 D1 |

建议接口：

| 方法 | 地址 | 功能 |
|---|---|---|
| GET | `/api/v1/todos` | 查询列表 |
| GET | `/api/v1/todos/:id` | 查询详情 |
| POST | `/api/v1/todos` | 新建 |
| PATCH | `/api/v1/todos/:id` | 修改内容或完成状态 |
| DELETE | `/api/v1/todos/:id` | 删除 |

SQL 参数使用 `.bind()`；查询和修改都带上 `user_id` 条件。阶段 4 接入认证时，再从有效会话获取用户身份。

D1 通过 binding 提供给 Worker，Schema 变更使用编号 SQL 文件管理。参考[D1 入门](https://developers.cloudflare.com/d1/get-started/)和[Migration 文档](https://developers.cloudflare.com/d1/reference/migrations/)。

学习资料：

1. [D1 入门](https://developers.cloudflare.com/d1/get-started/)：创建数据库并从 Worker 查询。
2. [Workers Bindings](https://developers.cloudflare.com/workers/runtime-apis/bindings/)：理解 `env.DB` 为什么可用。
3. [D1 Migrations](https://developers.cloudflare.com/d1/reference/migrations/)：管理数据库结构。
4. [Workers Vitest 集成](https://developers.cloudflare.com/workers/testing/vitest-integration/)：在 Workers 环境验证后端行为。

**验收标准**

- 刷新页面、重启后端后，待办仍然存在。
- 空标题、过长标题和非法参数被拒绝。
- 不存在的待办返回正确状态码。
- 能从空数据库通过 Migration 重建结构。
- 测试覆盖正常 CRUD、非法输入和不存在的资源。

## 五、阶段 3：搜索、筛选、分页与查询优化

目标：理解 D1 的查询行为，以及怎样避免数据增长后变慢。

| 步骤 | 要做的事情 | 涉及的 Cloudflare 技术 |
|---|---|---|
| 3.1 | 按全部、未完成、已完成筛选待办 | D1 条件查询 |
| 3.2 | 增加标题搜索，先实现简单 `LIKE` 查询 | D1、SQLite |
| 3.3 | 按 `created_at DESC, id DESC` 排序，实现游标分页 | D1 范围查询 |
| 3.4 | 根据查询建立组合索引 | D1 Indexes |
| 3.5 | 使用 `EXPLAIN QUERY PLAN` 比较索引前后行为 | D1 SQL 执行与查询计划 |
| 3.6 | Flutter 增加搜索防抖、加载更多和空状态 | API 请求控制 |

分页游标必须同时包含 `created_at` 和 `id`。只使用时间会在多条记录具有相同时间时漏数据。

例如，下一页查询按以下逻辑继续：

```sql
WHERE user_id = ?
  AND (
    created_at < ?
    OR (created_at = ? AND id < ?)
  )
ORDER BY created_at DESC, id DESC
LIMIT ?
```

游标还应绑定当前筛选条件；切换搜索词或完成状态时，从第一页重新加载。

索引要与实际查询匹配。简单的 `%关键词%` 搜索可能仍然扫描记录，普通索引不会自动解决所有搜索问题。D1 官方说明了索引、查询计划及其对读取量的影响，参见[Use indexes](https://developers.cloudflare.com/d1/best-practices/use-indexes/)。

学习资料：

1. [D1 索引指南](https://developers.cloudflare.com/d1/best-practices/use-indexes/)：理解索引如何影响查询。
2. [D1 Wrangler 命令](https://developers.cloudflare.com/d1/wrangler-commands/)：执行 SQL、检查测试数据。
3. [D1 计费说明](https://developers.cloudflare.com/d1/platform/pricing/)：理解 rows read / written。

**验收标准**

- 用几千条测试数据验证分页。
- 多条待办具有相同创建时间时，翻页不漏数据、不重复。
- 切换筛选条件后分页正确重置。
- 你能解释某个查询使用了哪个索引，以及搜索为什么可能扫描更多数据。

## 六、阶段 4：匿名账户、Token 与用户数据隔离

目标：让应用从本地练习变成可以供不同用户使用的产品。

首版采用 **单设备匿名账户 + 短期 Access Token + 长期 Refresh Token**。首次启动时，App 检查安全存储；没有凭证时向 Worker 请求创建匿名账户。Worker 生成用户标识和独立的高强度随机 Token；用户无需注册或登录。用户标识不是凭证，业务请求携带 Access Token，Worker 从有效会话确定 `user_id`，不信任客户端提交的用户标识。

两种 Token 均为不透明随机值，服务端只保存安全摘要。Access Token 建议有效 15 分钟并优先仅保存在内存；Refresh Token 保存在 iOS Keychain / Android Keystore 支持的平台安全存储中，长期有效直至轮换或撤销。首版不实现邮箱、密码、跨设备登录或账户恢复，也不提供退出入口。

| 步骤 | 要做的事情 | 涉及的 Cloudflare 技术 |
|---|---|---|
| 4.1 | 建立匿名用户、会话及凭证所需表和索引；实现自动创建账户并签发 Token | D1 Migrations、Workers Web Crypto |
| 4.2 | 实现短期 Access Token 验证中间件，从有效会话获取 `user_id` | D1、Hono Middleware |
| 4.3 | 实现 Refresh Token 严格一次性轮换，原子消费旧凭证并签发新凭证 | D1 原子操作、Workers Web Crypto |
| 4.4 | 客户端安全保存 Refresh Token、在内存使用 Access Token，并合并并发刷新 | Flutter、安全存储、Bearer Token |
| 4.5 | 将所有待办接口切换到认证身份；实现会话撤销和凭证失效提示 | D1 用户条件查询、会话生命周期 |
| 4.6 | 限制匿名注册请求频率并监控滥用；处理创建和安全存储失败 | Worker、反滥用、错误处理 |
| 4.7 | 测试认证、轮换、并发、失败和用户 A/B 数据隔离 | Workers 集成测试、Flutter 测试 |

每次成功刷新都原子地使旧 Refresh Token 失效并签发新的一对 Token；同一旧 Token 最多成功使用一次，不提供重试宽限期。App 将新 Refresh Token 写入安全存储后再继续业务请求；并发请求共用一次刷新。服务端撤销会话后，刷新被拒绝，业务请求也检查会话状态，使撤销立即生效。Access Token 过期时通过 Refresh Token 获取新凭证。

**已知取舍**：若刷新响应丢失，或新 Refresh Token 写入安全存储失败，旧凭证已被消费，账户可能无法恢复。凭证失效时明确提示用户，不能静默创建新账户；网络错误也不能直接视为凭证失效。首次注册响应丢失或保存失败可能产生孤儿账户，首版接受少量此类记录。重装、换机或丢失安全存储中的凭证也可能导致旧数据无法访问；不得依赖重装后凭证一定保留。应向用户说明这些限制。

数据导入、导出留作主线后的扩展：只处理待办及附件数据，不包含 Token；导入到新设备创建的匿名账户，备份仅反映导出时的数据，不是云端账户恢复机制。

学习资料：

1. [Workers Web Crypto](https://developers.cloudflare.com/workers/runtime-apis/web-crypto/)：生成随机数、计算摘要。
2. [D1 数据库 API](https://developers.cloudflare.com/d1/worker-api/d1-database/)：了解批量操作和事务行为。

**验收标准**

- 首次使用自动创建匿名账户；无效或缺失 Access Token 的业务请求返回 401。
- 用户 A 无法查询、修改或删除用户 B 的待办。
- 客户端伪造 `user_id` 不会改变资源归属。
- 过期 Access Token 无法使用；有效 Refresh Token 可换取新凭证，旧 Refresh Token 不能再次使用，并发刷新最多成功一次。
- 会话撤销后，原 Access Token 和 Refresh Token 立即无法使用。
- 刷新响应丢失、新凭证保存失败和凭证失效均有明确处理；不会静默切换账户。
- 日志不记录原始 Token 或不必要的个人信息。

## 七、阶段 5：附件上传、下载与清理

目标：学会同时管理数据库记录和对象文件。

附件元数据保存在 D1：

```text
id、todo_id、user_id、object_key
filename、content_type、size
status、created_at
```

实际图片或 PDF 保存在私有 R2 Bucket。

| 步骤 | 要做的事情 | 涉及的 Cloudflare 技术 |
|---|---|---|
| 5.1 | 创建私有 Bucket，绑定 `FILES` | R2、Workers Bindings |
| 5.2 | 实现小文件通过 Worker 上传 | R2 Workers API |
| 5.3 | 保存附件元数据，实现授权下载 | D1 + R2 |
| 5.4 | 验证上传内容和大小，成功后更新附件状态 | Worker、R2、D1 |
| 5.5 | 实现删除、失败重试和过期清理 | R2 Delete、D1、Cron Triggers |

建议先限制为图片和 PDF、每个附件最多 5 MB、每个待办最多 3 个附件。这些是本项目的练习规则。

本阶段只使用一条上传路径：

```text
Flutter → Worker → R2
```

Workers 的 R2 binding 可直接访问 Bucket。R2 预签名 URL 直传留作主线后的扩展练习，不是阶段五的实现或验收条件。

特别要练习三个问题：

- **权限**：上传前确认待办属于当前用户；下载和删除也要检查归属。
- **校验**：不能只信任文件名或客户端声明；限制实际接收的字节数，并验证允许的文件类型。
- **一致性**：D1 与 R2 没有共同事务。通过 `pending`、`ready`、`deleting` 等状态与可重试清理处理部分失败。

只有上传及校验成功的附件才能下载；失败或超额对象应被清理。

学习资料：

1. [从 Workers 使用 R2](https://developers.cloudflare.com/r2/api/workers/workers-api-usage/)：上传、读取、删除。
2. [Cron Triggers](https://developers.cloudflare.com/workers/configuration/cron-triggers/)：定期清理未完成上传和过期凭证记录。

**验收标准**

- 可以上传、下载、删除合法附件。
- 用户不能访问其他人的附件。
- 超额或非法附件被拒绝。
- 上传中断后，不会永久占用配额。
- 模拟“文件上传成功、数据库写入失败”，能恢复或清理。
- 删除待办时，其附件也会进入可完成、可重试的删除流程。

## 八、阶段 6：发布移动端与后端，建立维护流程

目标：发布 Worker API、构建 iOS/Android 客户端，并在出现问题时找到原因。

| 步骤 | 要做的事情 | 涉及的 Cloudflare 技术 |
|---|---|---|
| 6.1 | 配置 local、staging、production 后端环境 | Wrangler Environments |
| 6.2 | 分别配置 D1、R2 与所需 Secrets | 资源绑定与环境隔离 |
| 6.3 | 部署测试 Worker，使用 iOS/Android 客户端完成全流程验收 | Wrangler Deploy、Flutter |
| 6.4 | 为 Worker API 配置自定义域名并发布生产环境，再构建移动端发布包 | Workers Custom Domains、Flutter |
| 6.5 | 将不同环境的 API 地址注入 iOS/Android 构建 | Flutter flavors、`--dart-define` |
| 6.6 | 增加请求 ID、错误日志，查看请求指标 | Workers Logs、Metrics |
| 6.7 | 建立后端检查、Flutter 检查、Migration 与部署流水线 | GitHub Actions、Wrangler |
| 6.8 | 演练代码回退、D1 恢复，检查资源用量 | Worker 部署管理、D1 Time Travel |

移动端通过 HTTPS 直接请求 Worker API：

```text
Flutter iOS/Android
        → https://api.example.com/api/v1/*
        → Cloudflare Worker
        → D1 / R2
```

Flutter iOS/Android 原生网络请求不受浏览器 CORS 机制约束；Worker 仍须验证身份、授权和输入。若未来新增 Web 客户端，再单独设计浏览器 CORS 与静态资源托管。

环境配置有一个容易遗漏的细节：bindings 和 vars 等配置不会自动继承到每个命名环境，需要分别声明。参考[Wrangler Environments](https://developers.cloudflare.com/workers/wrangler/environments/)。

自动化发布按以下顺序组织：

```text
后端检查与测试
→ Flutter 检查与测试
→ 应用向后兼容的 D1 Migration
→ 部署 Worker API
→ iOS/Android 客户端连接 staging 并做线上健康检查
```

数据库变更尽量先增加兼容字段，再更新代码，最后才清理旧结构。代码回退不会自动撤销数据库 Migration。

学习资料：

1. [Wrangler Environments](https://developers.cloudflare.com/workers/wrangler/environments/)：隔离不同环境。
2. [Custom Domains](https://developers.cloudflare.com/workers/configuration/routing/custom-domains/)：绑定 API 域名。
3. [Workers Logs](https://developers.cloudflare.com/workers/observability/logs/)：定位错误。
4. [GitHub Actions 部署](https://developers.cloudflare.com/workers/ci-cd/external-cicd/github-actions/)：自动发布。
5. [D1 Time Travel](https://developers.cloudflare.com/d1/reference/time-travel/)：学习数据库恢复。

**验收标准**

- 新用户能自动创建匿名账户，完成创建待办、上传附件和凭证刷新的全过程。
- iOS 与 Android 客户端均可连接 staging 和 production API。
- 客户端切换环境只需更换构建配置，不修改业务代码。
- staging 与 production 的数据、文件和密钥独立。
- 自动部署成功后有健康检查。
- 能通过请求 ID 找到一次失败请求的日志。
- 在测试环境完成一次恢复演练。
- iOS 与 Android 均完成匿名认证、凭证刷新、待办和附件的端到端验收；匿名认证未接入时，阶段六不能标记完成。

## 九、整个项目持续执行的习惯

每个功能遵循同一个节奏：

1. 先写接口输入、输出和错误情况。
2. 阅读当前功能涉及的官方文档。
3. 实现一个最小可运行版本。
4. 在本地验证正常流程与关键失败情况。
5. 在独立测试环境验证。
6. 提交代码，记录结论与未解决的问题。

每个阶段的学习记录只需要回答四个问题：

- 我新增了什么功能？
- 我使用了哪项 Cloudflare 能力？
- 哪个失败情况最值得记住？
- 换一个项目，我能否独立完成这一步？

成本也作为学习的一部分：阶段 2 关注 D1 读取和写入量，阶段 5 关注 R2 存储和操作次数，阶段 6 关注 Worker 请求与 CPU 使用量。额度和价格随平台更新，以[Workers 定价](https://developers.cloudflare.com/workers/platform/pricing/)、[D1 定价](https://developers.cloudflare.com/d1/platform/pricing/)和[R2 定价](https://developers.cloudflare.com/r2/pricing/)为准。

## 十、完成主线后的扩展练习

每次挑一个真实需求，增加一项能力：

| 扩展功能 | 学习技术 | 要解决的问题 |
|---|---|---|
| 异步发送邮件提醒 | Queues | 重试、重复消费、失败处理 |
| 定期处理到期待办 | Cron Triggers | 时区、任务重复执行 |
| 多人共享清单 | Durable Objects | 实时通信、状态协调 |
| 缓存公共配置 | KV | 缓存更新与一致性 |
| R2 附件直传 | R2 S3 API、Presigned URL | 短期授权、可重放 URL、上传确认与清理，比较经 Worker 上传 |
| 数据导入与导出 | 本地文件、数据格式 | 备份待办和附件并导入新匿名账户，不包含 Token |
| 登录或匿名入口防机器人 | Turnstile | 前端挑战与后端验证 |

Turnstile 接入后需要在服务端验证 Token，不能只依赖前端显示成功。参考[服务端验证文档](https://developers.cloudflare.com/turnstile/get-started/server-side-validation/)。

整个项目完成的判断标准是：你能独立创建 Worker、配置资源绑定、编写 Migration、管理私有文件、部署应用，并根据日志定位问题。
