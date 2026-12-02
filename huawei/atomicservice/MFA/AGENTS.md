# AGENTS.md

## 项目概述

该目录是华为元服务前端工程，当前工程名为 `MFA`，主要使用 ArkTS/ETS。

## 细则文档（`docs/`）

`AGENTS.md` 只保留硬约束与命令；下列细节文档改动前必读：

| 文档 | 内容 |
|---|---|
| `docs/dialog.md` | 弹窗分层、loading 租约、`onDidDisappear` 等真实退场、`SessionGuard` 跳转节流 |
| `docs/totp.md` | 单时钟 + 派生倒计时、`ClockPort` 时间端口、算码驱动与兜底汇总、`ItemsRepo` 取数回填 |
| `docs/security.md` | 防截屏 / 应用锁（`settleVerify` 状态机）/ 安全设置端云同步 |
| `docs/form-card.md` | 服务卡片（状态管理 V2、注入契约、preferences 单库与 key 布局、快照上架） |
| `docs/backup.md` | 加密备份（服务端加解密、口令策略与文件通道） |

校验脚本（改动后自跑，无需 DevEco 界面）：

```bash
./scripts/check-invariants.sh   # 安全关键不变式（应用锁状态机），纯 grep
./scripts/check-arkts.sh        # ArkTS 编译（debug/release）+ 测试用例编译
```


## 目录结构

```
MFA/
  AppScope/
  EntryCard/           # 卡片快照（服务卡片上架必需，见 docs/form-card.md）
  entry/
    src/main/ets/      # 主要业务代码
    src/test/          # 本地测试
    src/ohosTest/      # Ohos 测试
  oh-package.json5     # 依赖定义
  oh-package-lock.json5
  build-profile.json5
  hvigorfile.ts
  code-linter.json5    # lint 规则
  docs/                # 细则文档（见上「细则文档」）
  scripts/             # 校验脚本（check-arkts.sh / check-invariants.sh）
```

`entry/src/main/ets/` 下常见结构：

- `ability/`：Ability 入口（`EntryAbility.ets` 为 UIAbility；`EntryFormAbility.ets` 为服务卡片 FormExtensionAbility，由 `module.json5` 的 `extensionAbilities.srcEntry` 声明）
- `pages/`：页面；`pages/form/` 为服务卡片页面（由 `resources/base/profile/form_config.json` 的 `src` 声明，**不注册**到 `routes.json`）
- `components/`：公共组件；页面级组件按 feature 分子目录（如 `components/index/`）
- `api/`：接口调用
- `models/`：模型；按 feature 分子目录（`models/form/` 服务卡片相关、`models/totp/` TOTP 运行时（`Clock` 全局秒级时钟 / `ClockPort` 时间端口 / `ItemsRepo` 取数回填）、`models/security/` 安全设置与应用锁、`models/index/` 首页编排的纯逻辑）
- `infra/`：**系统适配层 + 全局入口**（都 import `@kit.*` / `@ohos.*`，有副作用）。几个「唯一入口」不要绕过：
  - `infra/Store.ets`：**模型单例唯一入口**（`PersistenceV2.globalConnect` / `AppStorageV2.connect` 的「类 + defaultCreator」契约只在这里维护，页面只写 `Store.itemsRuntime()` 这类读取）
  - `infra/Context.ets`：**UIContext / 宿主 Context 唯一入口**（`bindUIContext` / `uiContext` / `hostContext(ui, tag)`）
  - `infra/Prefs.ets`：**preferences 唯一入口**（见 `docs/form-card.md`）
  - `infra/Resource.ets`：**资源→字符串唯一入口**（`getStringSync` 会抛，不要各处重复 try/catch）
  - `infra/NavState.ets`：**导航栈读取唯一入口**（`navPages` / `loginInStack` / `topPageName`）
  - `infra/PromptAction.ets`：弹窗唯一门面；`infra/Http.ets`：网络基础设施；`infra/SessionGuard.ets`：认证失效 → 跳登录页的策略；`infra/Clipboard.ets` / `infra/BackupFile.ets`：系统通道
- `utils/`：**纯逻辑**（不 import 任何 `@kit.*` / `@ohos.*`、不依赖 `infra/`，因此可以直接在 `entry/src/test` 单测）
  - 策略/算法：`AppLockPolicy` / `AuthStatePolicy` / `SessionThrottle` / `SingleFlight` / `ItemFilter` / `Ticker` / `TotpParams`（TOTP 参数与时间窗）/ `dialog/WindowCoordinator`（弹窗并发决策）
  - 展示与错误：`Display`（UI 兜底展示）/ `Errors`（`HttpError` / `AuthExpiredError`，叶子模块）
  - **新增文件先想清放哪**：依赖系统 API → `infra/`；纯函数/纯策略 → `utils/`。放错会让用例跑不起来（`scripts/check-invariants.sh` 会拦：`utils/` 里出现 Kit 导入即失败）
- `themes/`：主题定义
- `types/`：后端契约与叶子类型（**不 import 业务模块**，用来打断 `api ↔ models` 的反向依赖，如 `types/User.ets` / `types/Session.ets` / `types/Login.ets`）；路由参数类型也放这里（`types/Login.ets` / `types/Backup.ets` / `types/EditText.ets` / `types/Tag.ets`）——**参数类型不要定义在页面文件里**，否则会形成「页面 → 页面」依赖

## 依赖与配置

- 依赖文件：`oh-package.json5`
- 锁文件：`oh-package-lock.json5`
- 工程配置：`build-profile.json5`、`hvigorfile.ts`
- lint 配置：`code-linter.json5`

已确认的依赖包括：

- `@ohos/axios`
- `@yansongda/otp`（ArkTS 端内 TOTP/HOTP 算码库，字节码 HAR）

依赖声明层级约定：**新增依赖声明在「使用它的模块」的 `oh-package.json5`**（`@yansongda/otp` 声明在 `entry/oh-package.json5`，ohpm 会生成模块级 `entry/oh-package-lock.json5`）。工程级 `oh-package.json5` 的既有依赖（`@ohos/axios`）保持不变，不迁移。官方依据见「字节码 HAR」节。新增/删除依赖后必须跑一次 `ohpm install --all` 让 `oh-package-lock.json5` 同步（锁文件要一起提交）。

## 环境与构建模式（ENV / BuildProfile）

- **环境地址不再由 `module.json5` 的 metadata 控制**：`entry/src/main/module.json5` 中的 `env` metadata 已移除，禁止再加回运行时手工切换的开关。
- 环境由**构建模式**在编译期注入，配置位置为工程级 `build-profile.json5` 的 `buildModeSet[].buildOption.arkOptions.buildProfileFields.ENV`：

  | 构建模式 | ENV | 说明 |
  |---|---|---|
  | `debug` | `test` | 本地 Run/调试；`<Default>` 下构建 HAP 也走这条 |
  | `release` | `prod` | 上架包；`<Default>` 下构建 APP 走这条 |
  | `test` | `test` | `ohosTest` 测试套自动使用该模式，缺条目会导致 ENV 未定义、编译失败 |

- 代码读取方式：`import BuildProfile from 'entry/BuildProfile'`（生成物位于 `entry/build/<product>/generated/profile/<target>/BuildProfile.ets`，**不入库**，由 `.gitignore` 的 `**/build` 覆盖）。
- **比较前必须转宽**：`BuildProfile.ENV` 是编译期字面量类型，先 `const env: string = BuildProfile.ENV;` 再比较；直接写 `BuildProfile.ENV === AppEnv.TEST` 在 release 构建会报 `This comparison appears to be unintentional because the types '"prod"' and 'AppEnv.TEST' have no overlap`。
- **新增自定义 buildMode 必须同时配置 `ENV`**，否则生成的 BuildProfile 里没有 ENV，引用处编译失败（fail-fast，优于静默连错环境）。
- 归属优先级：模块 target > 模块 buildOptionSet > 模块 buildOption > product > buildModeSet。**不要在 `products` 里写 `ENV`**，否则会压死构建模式差异。
- `products` 约定：`default`（release 证书）与 `debug`（debug 证书）**只允许 `signingConfig` 不同**。`signingConfig` 只能挂在 product 上，官方无「按构建模式自动切签名」能力，故两套 product 是必要的；debug 证书 Profile 的 `bundle-name` 与正式相同，因此两者 bundleName 必须一致，不能靠改 bundleName 做共存。
- 命令行构建/验证（`DEVECO` 按本机安装位置调整；与 DevEco Studio 界面构建等价）：

  ```bash
  export DEVECO=/Applications/DevEco-Studio.app
  export DEVECO_SDK_HOME="$DEVECO/Contents/sdk"

  # 本地调试包（debug 证书 + 测试环境）
  "$DEVECO/Contents/tools/hvigor/bin/hvigorw" \
    --mode module -p product=debug -p module=entry@default -p buildMode=debug assembleHap --no-daemon

  # 上架包（release 证书 + 正式环境）
  "$DEVECO/Contents/tools/hvigor/bin/hvigorw" \
    --mode module -p product=default -p module=entry@default -p buildMode=release assembleHap --no-daemon

  # 期望输出 0：包内不应再有 env metadata
  unzip -p entry/build/debug/outputs/default/entry-default-signed.hap module.json | grep -c '"env"'
  ```

- `entry/build-profile.json5` 当前不配置 `buildOptionSet`：原 `release` 条目仅重复默认值 `obfuscation.enable=false`，属空配置，已清理。若后续要启用 release 混淆，需重新加入 `buildOptionSet` 并做真机回归（工程大量使用 `PersistenceV2` 与 JSON 序列化，混淆需配套 keep 规则）。

## 字节码 HAR 与 useNormalizedOHMUrl（硬约束）

- 工程级 `build-profile.json5` 的 `strictMode.useNormalizedOHMUrl` **必须为 `true`**：一旦改回 `false`，依赖字节码 HAR（`@yansongda/otp`）会立刻构建失败，报 `00306046 Specification Limit Violation / Bytecode HAR [@yansongda/otp] not supported when useNormalizedOHMUrl is not true.`
- 官方依据：构建 HAR 文档「依赖字节码HAR包时，该工程的build-profile.json5中的 useNormalizedOHMUrl 必须设置为true」（[构建 HAR](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/ide-hvigor-build-har)）；工程级 build-profile.json5 文档「若工程引用了HAR/HSP，需确保工程的useNormalizedOHMUrl配置和HAR/HSP的useNormalizedOHMUrl配置保持一致，同时配置为true或false」（[工程级 build-profile.json5](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/ide-hvigor-build-profile-app)）
- 开启后须遵守：文件路径不含 `&`；不用相对路径跨模块或绝对路径导入；`oh-package.json5` 依赖别名须与依赖包 `name` 一致
- 该开关自 DevEco Studio 5.0.3.800 起为新工程默认值（本工程原先为 `false` 属遗留默认）

## lint 约束

- lint 主要覆盖 `**/*.ets`
- 忽略目录包括：`src/ohosTest/`、`src/test/`、`src/mock/`、`node_modules/`、`oh_modules/`、`build/`、`.preview/`
- 当前规则集包含性能与 TypeScript 相关推荐规则
- 安全相关规则对不安全加密算法有限制，修改安全或加密相关逻辑时要特别谨慎
- `@security/no-unsafe-mac`（warn）此前命中自研实现 `utils/TotpParams.ets` 的 HMAC-SHA1（该文件已在 #173 删除，算码改由 `@yansongda/otp` 承担；**与当前同名的新文件无关**——后者只是纯函数形式的参数与时间窗工具）；改用 `@yansongda/otp` 后该告警不再出现在工程源码（`oh_modules/`、`src/test/**`、`src/ohosTest/**` 在 `code-linter.json5` 中被 ignore）。**规则与豁免策略不变**（不放宽规则、不加 disable 注释）

## 开发约束

- 新增或修改页面、组件、接口、模型时，优先沿用 `entry/src/main/ets/` 下现有目录组织
- 主题、公共组件、网络请求封装优先复用现有实现，避免重复创建近似能力
- 与后端 API 联动时，接口字段、鉴权语义、错误处理需与后端保持一致
- 弹窗/对话框统一用组件内的成员 `@Builder` 方法：**不要在 `Dialog.open/execute`、`Toast.execute` 等自定义函数的闭包里调用全局 `@Builder` 函数**（编译器不会给全局 builder 注入组件上下文，运行时报 `Cannot read property observeComponentCreation2 of undefined`）；因此加载/失败/重试弹窗各页保留自己的成员实现，不做跨页抽取
- 未确认工程已有命令前，不凭空引入新的构建或测试流程，优先遵循工程内现有配置文件
- **全局单例只经 `infra/Store.ets` 取**：页面/组件里禁止再写 `AppStorageV2.connect(...)` / `PersistenceV2.globalConnect(...)`（历史上有 13 + 26 处各自重写「类 + defaultCreator」契约）。反过来，`models` / `utils` 里的模型**不得**反向 import `Store`（会成环）；需要单例的模型自己提供 `instance()`（如 `AppLock.instance()` / `Clock.instance()`）。
- **「拉取服务端条目 → 回填运行时」只经 `models/totp/ItemsRepo.ets`**：它内部固定「先取请求发起时刻 → 取数 → `ItemsRuntime#reload`」，页面不要自己拼这段（`issuedAtMs` 用错会静默展示过期验证码，见 `docs/totp.md`）。
- **宿主 Context 只经 `infra/Context.ets#hostContext(ui, tag)` 取**：不要再到处 `getUIContext().getHostContext()` + 判空 + 各写一句日志。
- **文案分层**：UI 层（页面 / 组件 / 成员 `@Builder`）的文案一律走 `string.json` + `$r`；**非 UI 层**（`api/` / `models/` / `utils/`）的错误与校验文案是中文内联字符串，**不参与 i18n**——页面只负责把 `error.message` 展示出来。因此新增文案时先想清它在哪一层：UI 层加 key，下层保证「一句话能说清」。
- **命名**：页面 struct 一律 `<X>Page`（`pages/index/Create.ets` 里不要再出现叫 `Index` 的 struct）；`utils/dialog/` 的定时器端口叫 `TimerPort`（与 `models/totp/Clock` 的秒级时钟区分）；`utils/TotpParams.ets`（TOTP 参数与时间窗的纯函数）与 `api/Totp.ets`（接口类）是两回事，前者曾与后者同名，已改名消除歧义。
- ArkUI `ForEach` 的 keyGenerator **必须覆盖所有会影响该项渲染的数据**：key 不变时框架**不会**重新执行 itemGenerator，也不重建子项。分组/列表这类「同一 key 下成员会变」的场景必须把成员带进 key（如 `${kind}:${tag}:${ids.join(',')}`）；否则结构停留在旧值而内容已按 `@Trace` 刷新——典型表现：取消置顶后该项仍残留在「置顶」组、组头计数不更新。`components/SettingCard.ets` 的 `revision` 属于同类兜底手段。`Repeat` 不受此约束（按 key 精确 diff），新代码优先用 `Repeat`。
- 安全设置（防截屏 / 应用锁 / 端云同步）的读写分工、`AppLock` 验证状态机与端云同步策略：见 `docs/security.md`（**安全关键**，改动前必读）

## 测试

- 本地测试目录：`entry/src/test/`（`List.test.ets` 是唯一入口，新增文件必须注册进去）
- Ohos 测试目录：`entry/src/ohosTest/`
- 修改公共组件、页面跳转、接口调用或运行时模型时，应同步检查相关测试是否需要更新
- **纯逻辑必须可单测**：`AppLockPolicy` / `AuthStatePolicy` / `SessionThrottle` / `SingleFlight` / `ItemFilter` / `ListViewState` / `RefreshPlanner` / `WindowCoordinator` 都不 import ArkUI，改动这些逻辑要补/改用例。窗口层与认证判定的历史 bug（孤儿弹窗、误关新窗口、登录态退化）都是靠「把决策抽成纯函数」才变得可验证的，不要再把并发/状态判定直接写进页面或 ArkUI 回调里。
- 校验脚本（替代原先手抄的命令）：
  - `./scripts/check-invariants.sh`：安全关键不变式（应用锁状态机），纯 grep，无依赖；
  - `./scripts/check-arkts.sh`：debug/release 两种构建模式的 ArkTS 编译 + `ohosTest` + **本地单测的编译校验**
    （ArkTS 不单独编译 `src/test`，脚本会临时把它们复制进 `ohosTest` 编译一遍再还原）。
    `DEVECO=/path/to/DevEco-Studio.app` 可覆盖安装位置；签名材料缺失的机器上 `SignHap` 必然失败，
    脚本以「CompileArkTS 是否完成」为判据。
  - 本地单测（Local Test）**只能在 DevEco 界面里执行**，脚本只保证它们能编译。
- 端内算码的真 crypto 路径**只在设备侧可验证**：官方「本地测试（Local Test）」明载不支持测试系统 API；库 barrel 顶层值导入 `internal/CryptoSource`（库内唯一 import kit 的文件）→ 真 crypto 用例放 `entry/src/ohosTest/ets/test/`（如 `TotpDevice.test.ets`，运行需真机/模拟器）

## 提交约束

- 禁止提交：`build/`、`oh_modules/`、`.hvigor/`、`.idea/`、`.preview/`
- 必须提交：`oh-package-lock.json5`、`entry/oh-package-lock.json5`、`EntryCard/` 下的卡片快照（上架必需，见 `docs/form-card.md`）

## 联动开发说明

- 涉及后端接口联动时，同时参考根目录 `AGENTS.md` 与 `application-rs/AGENTS.md`
- 仅修改华为前端时，不需要遵循 Rust 或微信小程序目录下的专属规范

## NOTES

- `entry/src/main/ets/ability/` 目录包含 `EntryAbility.ets`（UIAbility 入口），上表已补充。
- `code-linter.json5` 包含 `@security/no-unsafe-*` 系列规则，修改加密/安全相关逻辑前请先确认不会触发 lint 错误。
- `build-profile.json5` 中的签名配置使用本机绝对路径引用证书/Profile/密钥库，签名口令为 DevEco 加密后的**密文**（非明文，换机通常不可直接复用）；证书与密钥库本体不入库，仅用于本地开发，禁止用于生产。
- 仓库 CI 目前**没有**华为前端的必跑门禁：`.github/workflows/huawei-atomicservice.yml` 是手动触发的脚手架（需要一台自带 DevEco 的 self-hosted runner，标签 `harmonyos`），接入常规 PR 门禁前请先按上面的「命令行自检」在本机跑一遍。
