# 服务卡片（`pages/form/`）

> 本文是 `AGENTS.md` 的细则。硬约束与命令见 `AGENTS.md`。

- 卡片使用**状态管理 V2**（`@Entry @ComponentV2`）：`updateForm` 注入的数据按**变量名**匹配卡片内的 `@Local` 变量，入口组件用裸 `@Entry`、**不传** LocalStorage 实例；`@LocalStorageProp` 等 V1 组件内装饰器在 `@ComponentV2` 中**编译报错**，两套不可混用。
- **注入契约**：卡片侧 `@Local` 变量名必须与 `models/form/FormBridge.ets` 的 `FORM_FIELD_*` 常量逐字一致（同文件还承载账号数快照 `Snapshot`：`form.snapshot` / `form.id.<formId>` 的读写适配，原先在 `utils/Form.ets`）。写错/改名**不会编译报错，只会静默不刷新**，改一侧必须同步改另一侧。
- 卡片状态管理 V2 自 **API 23（HarmonyOS 6.1.0）**起支持，因此 `build-profile.json5` 的 `compatibleSdkVersion` 不得低于 `6.1.0(23)`。
- 卡片内「能用哪些组件/属性」**编译期不校验**（SDK `ets-loader/form_components/*.json` 白名单不强制，如 `SymbolGlyph` 不在白名单也能编过），新增组件或属性一律以**真机验证**为准；优先复用已在卡片中跑通的能力（`Text` / `Row` / `Column` / `Blank` / `Divider` / `Image` / `Progress` / 通用属性）。
- **本地存储唯一入口是 `infra/Prefs.ets`（单库 + GSKV）**：全应用只有一个 preferences 库 `mfa`，`storageType` 首选 **GSKV**——主应用与卡片提供方（`FormExtensionAbility`）是两个进程，官方文档明确 XML 模式「不支持在多进程场景下使用」（文件损坏 + 数据丢失），GSKV「支持多进程并发读写」且逐 key 实时落盘。GSKV 不可用时（预览器 / 跨平台构建）`Prefs` 回落 XML（单进程），此时 `crossProcess: true` 会先 `removePreferencesFromCacheSync` 再读，保留旧的跨进程可见性语义。**任何新增 preferences 读写都必须经 `Prefs`**，禁止新增第二个库名，禁止在卡片内直接读 `preferences`。库名的存储类型创建后**不可切换**（XML 文件与 `.db` 互斥），故不要给已存在的库改名复用、也不要手工指定与既有文件不同的 `storageType`。
- **库 `mfa` 的 key 布局（唯一真相源 `infra/Prefs.ets`）**：`security.privacyWindow` / `security.appLock`（安全设置，主应用独写）、`security.dirty`（安全设置待上行标记）、`index.filter` / `index.grouped`（首页筛选与分组视图，`models/totp/ListViewStatePrefs.ets` 读写本地 KV（**不上云**），纯逻辑在 `ListViewState.ets`）、`form.snapshot`（卡片快照 object，主应用独写 / 卡片进程只读；**账号数未变时不写盘、不推卡**，见 `Snapshot.writeIfChanged`，否则每次 `onActive` 静默刷新都会写一次 preferences 并给每张卡发一次 IPC）、`form.id.<formId>`（**逐 formId 一个 key**，加卡删卡都是单 key 写删，避免两进程读改写同一数组丢更新）。新增数据一律先在此登记 key 常量，避免跨域撞名。
- 卡片渲染在系统进程、与提供方隔离，**不得**在卡内直接读 `preferences`、算码或放密钥；跨进程数据只能以字符串经 `formBindingData` 传递。
- 卡内交互**只用 `postCardAction` 的 `router` 事件**（不用 `message` / `call`）；入口用 `Text` + 通用属性（背景色 / 圆角 / `onClick`）充当按钮，组件与属性支持一律以真机为准。整卡 `onClick` 与子元素 `onClick` 并存时依赖「子组件优先消费」，真机需确认无冒泡重复触发。
- **卡片意图消费门禁**：卡片意图（`FormIntent`）统一由 `Index.consumeFormIntent()` 消费；未登录、应用锁锁定、页面未激活时必须保留 pending，不得执行扫码/跳转。`AppLock.unlockVersion` 仅用于解锁后重试（`locked` 是 getter，`@Monitor` 监听不到）；新增解锁入口必须让 `unlock()` 自增该版本。pending 意图超过 5 分钟 TTL 直接丢弃，避免取消解锁/登录后很久又突然触发。
- **卡片快照（上架必需，本地不报错）**：工程根必须有 `EntryCard/<模块名>/base/snapshot/<formName>-<尺寸>.png`，与卡片数量 **1:1** 对应（`<formName>` 取 `form_config.json` 的 `name`，尺寸取值 `1x2` / `1x1` / `2x2` / `2x4` / `4x4` / `6x4`，且**必须含 `2x2`**）。hvigor 的 `GeneratePackRes` 以 `existsSync(<工程根>/EntryCard)` 为开关，目录缺失时**静默跳过**：本地编译/签名/安装一切正常，但包内没有 `pack.res`，AGC 上传报**错误码 13「软件包中卡片与快照不符合要求」**。新增卡片或改尺寸时必须同步新增/替换快照。
- 快照是系统分发卡片时给用户的**预览图**（负一屏 / 应用市场 / 智慧搜索），必须是真实卡片截图：真机加卡（元服务运行中右上胶囊 `::` → Add widget）后截图裁剪，去掉桌面壁纸残色与边缘抗锯齿混色带，避免四角残留背景。
- 快照自检（不必完整构建即可验证结构；`DEVECO` 按安装位置调整）：
  ```bash
  # 1) 产出的包必须含 pack.res（体积约等于快照）
  unzip -l build/outputs/default/MFA-default-signed.app | grep pack.res

  # 2) 直接跑打包器 res 模式验证 EntryCard 树（依赖 build/outputs/default/pack.info）
  DEVECO=/Applications/DevEco-Studio.app
  "$DEVECO/Contents/jbr/Contents/Home/bin/java" \
    -jar "$DEVECO/Contents/sdk/default/openharmony/toolchains/lib/app_packing_tool.jar" \
    --mode res --entrycard-path "$PWD/EntryCard" \
    --pack-info-path "$PWD/build/outputs/default/pack.info" --out-path /tmp/pack.res --force true
  ```
  常见反例报错（便于搜索定位）：`The name is not same as formName`（文件名 ≠ form name）、`The level-4 directory of EntryCard must be named as snapshot`（四级目录名错）、`entry/<form>-2x2 has no related snapshot`（缺 2x2 快照）、`No image in PNG format is found`（非 PNG）。
