# AGENTS.md

## 项目概述

该目录是「TOTP安全码」微信小程序前端，使用 TypeScript 与微信小程序原生目录结构。**包管理器固定为 Bun**（非 pnpm/npm/yarn/deno）。

小程序工程根目录为 `wechat/miniprogram/totp/`，其中真正的小程序源码位于 `src/`（由 `project.config.json` 中 `miniprogramRoot: "src/"` 指定）。

## 目录结构

```
wechat/miniprogram/totp/
  src/                         # 小程序业务代码（miniprogramRoot）
  package.json                 # 脚本定义与依赖声明
  bun.lock                     # Bun 锁文件（必须提交）
  bunfig.toml                  # bun fmt / bun lint 配置
  tsconfig.json                # TypeScript 配置
  project.config.json          # 微信开发者工具配置
  project.private.config.json  # 个人本地配置（不提交）
  typings/                     # 自定义类型声明
  .gitignore
```

`src/` 常见子目录：

- `src/pages/`：页面
- `src/components/`：组件
- `src/custom-tab-bar/`：自定义 tabBar 组件（`app.json` `tabBar.custom = true`）
- `src/utils/`：工具函数
- `src/miniprogram_npm/`：微信开发者工具构建的 npm 产物（不提交）

## 包管理与依赖

- **包管理器**：Bun（不是 pnpm）
- **锁文件**：`bun.lock`（必须提交）
- **安装依赖**：`bun install`
- **依赖解析**：Bun 通过 `package.json` 的 `dependencies` / `devDependencies` 自动创建 `node_modules/` 并保持 `bun.lock` 同步

## 构建 / 检查命令

所有命令在 `wechat/miniprogram/totp/` 目录下执行，使用 `bun run`：

```bash
bun install                     # 安装依赖（首次或依赖变更后）
bun run fmt:check               # 格式化检查（src / scripts）
bun run fmt                     # 自动格式化（src / scripts，含 import 排序）
bun run lint:check              # lint 检查（src / tests / scripts）
bun run lint                    # lint 自动修复（src / tests / scripts）
bun run typecheck               # TypeScript 类型检查（tsc --noEmit）
bun run test                    # 全部 Bun 测试（tests/）
bun run check:otp-dependency    # OTP 依赖守卫（版本基线 / dist 指纹 / RFC 向量冒烟）
```

## 代码风格规范

- 使用 Bun 内置 `bun fmt`（格式化）与 `bun lint`（lint），无第三方依赖；配置文件为 `wechat/miniprogram/totp/bunfig.toml`（仅 `[fmt] sortImports = true`，其余取 Bun 默认：2 空格缩进、双引号、分号、printWidth 80、trailingComma all）
- 格式化范围固定为 `src` 与 `scripts`（`src/miniprogram_npm/` 由 `.gitignore` 自动排除）；lint 范围为 `src`、`tests`、`scripts`
- `bun fmt` / `bun lint` 是 Bun ≥ 1.5.0 的内置命令；`package.json` 存在同名脚本时 `bun fmt` / `bun lint` 会优先执行脚本，因此脚本内一律带 `--no-script`
- 规则抑制注释使用 ESLint 语法（`// eslint-disable-next-line <rule> -- 原因`），不再使用 `biome-ignore`
- 提交前运行 `bun run fmt:check` 与 `bun run lint:check`，需要自动修复时运行 `bun run fmt` / `bun run lint`

## 开发约束

- 新增页面、组件、工具函数时，优先沿用 `src/` 下现有目录组织
- 类型声明优先放在 `typings/`
- 与后端 API 对接时，字段命名和含义应与后端保持一致，避免前端自行发明新语义
- 修改公共常量、接口模型或页面交互时，尽量保持微信小程序现有用法一致，避免无关重构

## 错误处理约定

- 自建错误统一继承 `src/models/error.ts` 的 `AppError`（`extends Error` + `new.target.prototype` + `readonly code` + 字面量 `name`）；子类不得重声明 `code`（class field 会重置基类赋值，TS 亦会报 TS2612 / TS2564）。
- 码域分离：业务 / HTTP 用 `EE` / `HttpError`（数字码，`src/constant/error.ts`）；备份预检用 `BackupParseError`（字符串码，对齐 `@yansongda/miniprogram-otp` 的 `OtpError`）。
- 面向用户的文案统一走 `utils/error.ts#getErrorMessage`（仅信任 `AppError.message`）；领域码表留在所属模块（后端码表 `src/api/backup.ts`、`OtpError` 码表 `src/utils/totp-uri.ts`），其余一律回落“操作失败，请重试”。
- `describeOtpError` 的码表必须对 `OtpErrorCode` 穷尽：库新增码时编译期报错，运行期未知码回落通用文案。
- 本轮仅在 totp 落地：`yansongda` 的 `models/error.ts`、`utils/error.ts` 暂未同步，两端允许暂时漂移（后续单独任务同步）。

## 加密备份模块（后端 API）

- 加解密全部由服务端完成（`POST /api/v1/backup/export|import`，`kind=totp`），契约见 `application-rs/docs/backup-format.md`；前端**不得**重新引入端内 PBKDF2 / AES-GCM 实现。
- 分层：
  - `src/constant/backup.ts` —— 全部契约常量（信封标识 / 版本 / 条数上限 / `data` 上限 / 请求体文本上限 / 剪贴板上限），与后端 `service/backup.rs`、`lib.rs` 一一对应。
  - `src/types/backup.d.ts` —— 信封与 `BackupApi` 类型；`format` / `kind` / `version` 由常量推导，常量漂移会在编译期报错。
  - `src/api/backup.ts` —— 两个接口封装与后端错误码（2023~2028 / 9903 / 9908）文案映射，实现按 `BackupApi` 约束；备份请求超时 15s。
  - `src/models/backup.ts` —— 单文件模型（与 `models/error.ts` 同形态），按分区注释组织：`BackupParseError`（无口令结构预检错误）、`validateEnvelope` / `parseEnvelope`（无口令结构预检）、口令策略（导出强度 / 导入可用性，**不 trim、不做 NFC**）、`buildExport`（导出编排，api 由调用方注入，便于单测）。
  - 导入无编排层：页面直接调用 `backupApi.importBackup(envelope, password)`，服务端一次请求完成解密与批量写入。
  - 跨目录 import 写 `@models/backup`（文件路径，微信运行时支持；目录 index 不解析）。模型内部分区不强拆文件，除非新增导入编排 / 多 `kind` / 改密等真需求。
  - 预检错误 `BackupParseError` 与 `@yansongda/miniprogram-otp` 的 `OtpError` 同构（`as const` 字符串码），并共用 `models/error.ts` 的 `AppError` 基类；**禁止**改用 `EE` / 数值码。
- 不变量：
  - 口令/密文不得进 logger / storage；口令只存在于页面内存与请求体，`onHide/onUnload` 清空。
  - 导出前应用锁门禁：仅 `SUCCESS` / `NO_CREDENTIAL` 放行，`SKIPPED` 必须拒绝。
  - 服务端上限 50 条；信封文本总长 ≤ 512 KiB（后端 `max_size` 限整个请求体，不只是 `data` 字段）；导入**不去重**、非事务（失败可能已写入部分条目，以 `syncFromRemote` 结果为准）。
  - 文件通道只落 `src/utils/backup-file.ts`（`writeBackupFile` / `shareBackupFile` / `readBackupFileFromChat`），文件名后缀沿用 `.mfa`。
  - 备份模块单测直接在 `tests/mfa/` 从 `../../src/models/backup` 导入，不依赖目录 index 解析。

## CI 与提交流程

- 前端 CI 检查为：`bun install && bun run fmt:check && bun run lint:check && bun run typecheck && bun run test && bun run check:otp-dependency`（CI 使用 Bun latest）
- 禁止提交：`node_modules/`、`src/miniprogram_npm/`、`project.private.config.json`、`.idea/`、`.vscode/`
- 必须提交：`bun.lock`

## 联动开发说明

- 涉及后端接口联动时，同时参考 `application-rs/AGENTS.md`
- 仅修改微信前端时，不需要遵循 Rust 后端的代码风格和构建命令

## NOTES

- 底部导航为**自定义 tabBar**（`app.json` `tabBar.custom = true`，组件必须在 `src/custom-tab-bar/index.*`，用 `t-icon` 渲染，因此不需要 `iconPath` 图片）：选中态**不会**随 `switchTab` 自动切换，每个 tab 页的 `onShow` 首行必须调用 `utils/tab-bar.ts#syncTabBarSelected(this, TAB_BAR_INDEX.x)`，否则高亮停在切换前的 tab。tabBar 高度固定 `50px + env(safe-area-inset-bottom)` 且不压缩页面视口，tab 页需自行预留底部空间（`pages/totp/index.scss` 的 `.items` / `.page-sort`、`pages/user/index.scss` 的 `.page`），`t-fab` 也需按该常量上抬。新增或调整 tab 时同步三处顺序：`app.json` `tabBar.list`、`custom-tab-bar/index.ts` 的 `LIST`、`utils/tab-bar.ts` 的 `TAB_BAR_INDEX`。
- 与 `yansongda` 主小程序共享 `utils/error.ts`、`utils/logger.ts`、`utils/string.ts`、`models/error.ts`、`types/http.d.ts` 等代码，但当前无正式共享包，分别独立维护。
- 当前 CI 已接入 `bun run fmt:check`、`bun run lint:check`、`bun run typecheck`、`bun run test`（`tests/`）与 `bun run check:otp-dependency`（OTP 依赖守卫：caret 版本基线、dist 指纹、RFC 向量与错误码冒烟）。
- OTP 算法实现来自 npm 包 `@yansongda/miniprogram-otp`（源码在上游 otp monorepo 的 `packages/core`，与鸿蒙 `@yansongda/otp` 同源）；**本仓库不再保留 OTP 源码与算法测试**，`utils/totp.ts` 是唯一算码调用点，`utils/totp-uri.ts` 是唯一 URI / 错误文案编排点。
- `@yansongda/miniprogram-otp` 自 v2 起 `otpauth://` 的 label 必须有**非空且不含冒号**的 `account`（`OTPAuthURI.build` / `parse` 同口径，违者抛 `INVALID_OTPAUTH_URI`）；该码文案面向扫码（「二维码不是有效的 otpauth 链接」），因此创建页在调用 `buildTotpUri` 前必须本地校验用户名，不得把 `INVALID_OTPAUTH_URI` 直接抛给手动创建的用户。
- 微信运行时只消费该包的 `dist/index.js`（CJS 单文件，包声明了 `miniprogram: dist`）：本地开发 / 真机调试前必须在微信开发者工具执行 **工具 → 构建 npm**；`src/miniprogram_npm/` 是本地产物，不入库。
- 业务 OTP 解析 / 生成只经 `utils/totp-uri.ts` / `utils/totp.ts`，页面与组件不得直接 import `@yansongda/miniprogram-otp`。
- 新增纯逻辑测试放 `tests/mfa/`。
- 首页列表派生（筛选 → 置顶优先 → 分组 → 菜单统计 → 工具栏文案）全部在 `src/utils/totp-view.ts#buildListView`（纯函数，用例见 `tests/mfa/totp-view.test.ts`）；`pages/totp/index` 的 `recompute(items?)` 只负责「选数据源 + 回写失效视图状态 + setData」，**禁止**把派生逻辑写回页面。搜索按完整 issuer/username 匹配，截断（`substr`）只作用于展示。
- 秒级倒计时统一走 `src/utils/ticker.ts#onSecond`（全应用单定时器、对齐整秒，用例见 `tests/mfa/ticker.test.ts`）：卡片在 `attached` / `pageLifetimes.show` 订阅，`detached` / `hide`；详情页在 `onShow` 订阅、`onHide` / `onUnload` 退订。**禁止**再在组件内自建 `setInterval`（原实现 N 张卡片 = 2N 个定时器，且本地递减会漂移）。ticker 粒度 1s 的前提是 TOTP 周期为**正整数秒**，`utils/totp.ts#normalizePeriod` 负责把脏缓存（0 / 小数 / 非数字）回落 30s（库对非法 period 直接抛 `INVALID_PERIOD`）。
- 单字段编辑页（`pages/totp/edit/issuer`、`edit/username`）的提交流程统一走 `src/utils/edit-field.ts#submitEditField`（非空校验 → 「更新中」loading → 接口 → 写缓存 → 成功 Toast → 延时返回，失败只弹一次顶部横幅）；页面只保留 data / 表单绑定 / 文案，新增同类页面直接复用，不要复制 submit 流程。
- 拖拽排序几何在 `src/utils/sort-order.ts`（`dropIndex` / `moveItem` / `ROW_HEIGHT`，用例见 `tests/mfa/sort-order.test.ts`）。`ROW_HEIGHT = 100` 必须与 `pages/totp/index.scss` 的 `.sort-row { height }`、`components/totp/item.scss` 的 `.item { height }` 三处同步修改；拖动位移只走 `setData("dragItems[i].translateY")` 路径，不得整份 `dragItems` 回写（含全部密钥字段）。
- 应用锁状态机 `src/utils/app-lock.ts`（安全关键）：`onHide` 仅在 `verifying === false` 时 `generation++`；验证中（Android 微信 SOTER 认证 Activity 会触发 `onHide`）不得作废请求，否则「验证成功」会被判 `SKIPPED`，开关页提示「操作过于频繁」。`verifying` 复位必须恰为 3 处（`unlock` / 悬挂保险 / `verify` finally），`verifyStartedAt` 同步复位；悬挂保险阈值 `VERIFY_STUCK_MS`（30s）覆盖 SOTER 未回调导致的锁死。
- 应用锁判定不得依赖 App 生命周期先置位：`coldStart` 初始 `true`（模块加载即冷启动）；`syncOnPageShow` 以 `pendingCheck || lastHideAt !== undefined` 传入 `shouldLock`，未达阈值时清 `lastHideAt`（否则退后台 <60s 回前台后停留再切页会误锁）；`setEnabled(true)` 必须清 `lastHideAt`（SOTER 界面会触发 `onHide`）。回归用例见 `tests/mfa/app-lock.test.ts`。
- 新装/重装（本地 `security_settings` 不存在）：必须先恢复安全设置再渲染验证码。`pages/totp/index` 在 `ensureAuthenticated` 后用 `hasSettings()` 判断，`await refreshUser()` 触发端云调和 → `syncOnPageShow()` 复核，锁定则 `setData({locked:true})` 并 `return`（**不调用** `loadItems`）；`pages/user/index` 在 `await refreshUser()` 后同样复核。禁止把该路径的 `refreshUser` 改成始终非阻塞，否则首屏漏锁（删小程序重装后扫码可复现）。
- 不要重新引入 `otpauth` 或任何第三方运行时密码学依赖：HOTP / TOTP 只来自 `@yansongda/miniprogram-otp`（零运行时依赖，纯 JS SHA-1/256/512，SHA-512 用 hi/lo 半字、禁止 BigInt 的实现已在上游固化）。升级版本时必须同步更新 `scripts/check-otp-dependency.mjs` 的版本基线、`EXPECTED_DIST_SHA512`，并补做真机冒烟。
- OTP 关键不变量（全库零日志、`Secret.toJSON()` 脱敏、`verify` 扫满窗口、取模只在 `digits.format`、`internal/*` 不进 barrel）由上游仓库及其 CI 保证；本仓库由 `check:otp-dependency` 守住依赖版本、产物指纹与关键行为。
