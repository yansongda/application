# TOTP 计时与算码

> 本文是 `AGENTS.md` 的细则。硬约束与命令见 `AGENTS.md`。

- **全应用只有一个秒级定时器**：`models/totp/Clock.ets`（对齐整秒的调度逻辑抽在 `utils/Ticker.ets`，定时器注入，可单测）。起停**只由 EntryAbility 的前后台回调驱动**（`onForeground` / `onWindowStageCreate` → `attach()`，`onBackground` → `detach()`）；页面与组件**不得**起停时钟，`ListView` / `Detail` 不再有 `onAttach` / `onActive` 之类的计时钩子。
- **模型经 `ClockPort` 读时间，不直连 `Clock`**（`models/totp/ClockPort.ets`，叶子模块，不 import 任何 Kit）：只暴露 `nowMs`（tick 值）与 `now()`（真实现在）两个能力。真实实现在 `EntryAbility.wireClock()` 里绑定（`bindClockPort(Clock.instance())`），`Clock` 本身 `implements ClockPort`。
  - **不要**把端口缓存到模型字段里：模型可能在接线前就被构造，缓存会永久拿到兜底实现（倒计时不动）。每次用时经 `clockPort()` 取。
  - 端口的意义：`ItemRuntime` / `ItemsRuntime` 不再做 `AppStorageV2` 查找（历史实现每 new 一个条目就 lookup 一次），模型也不再硬依赖 ArkUI 全局存储。
- **倒计时是派生值**：`ItemRuntime#remaining` 由 `clockPort().nowMs` 与归一化 `period` 纯计算得到（`utils/TotpParams.ets`，与 `@yansongda/otp` 的 `remaining()` 逐点对齐，用例锁定）。**禁止**再引入「每秒本地递减的计数」（会漂移），也**禁止**为进度条新增第二份每秒变动的 `@Trace` 状态。`nowMs` 每秒只写一次，所有卡片在同一帧内刷新（历史实现是每条目 2 个定时器 = 2N 个、相位随运行时间发散 = 每秒最多 N 帧重排）。
- **模型写入做等值短路**：`ItemRuntime` 的 `issuer` / `username` / `tags` / `pinned` setter 值没变就不写（`tags` 逐元素比较），`ItemsRuntime#reload` 一次性重建映射与 `_ids` 而不是逐条 `delete`/`add`。否则每次刷新都会触发 N+1 次 `@Trace` 通知，列表（`visibleIds` 依赖这些字段）跟着整表重建。
- **算码驱动只有一个入口**：`ItemsRuntime#onTick(nowMs)`，由 `EntryAbility.wireClock()` 接线（进程内只接一次）。只有「时间窗变了」的条目才重算（`ItemRuntime#refreshIfNeeded`），本地算不了（无 secret / 算码异常）的条目在**同一 tick 内汇总**，只发一次兜底请求（历史实现是每条目各发一次 `/totp/detail`）。
- **`ItemsRuntime` 不 import ArkUI / 导航 / api 层**：三个依赖点都是注入项，全部在 `EntryAbility.wireClock()` 接线：
  - `gate: () => boolean`——算码门禁（接成 `() => !loginInStack()`），为 `false` 时不算码、不发兜底请求；
  - `fetchItems: () => Promise<IItem[]>`——服务端兜底数据源（接成 `Totp.all`）；
  - 时间：见上一条 `ClockPort`。
  默认值分别是「放行」与「显式失败」，因此**忘接线会在日志里直接暴露**，而不是静默不兜底。
- **取数 + 回填只有一个入口**：`models/totp/ItemsRepo.ets#reload(runtime)`（首页刷新 / 备份导入后刷新共用）。它内部固定「先取请求发起时刻、再 `Totp.all()`、再 `reload`」，因为 `issuedAtMs` 必须是**请求发起时刻**（见下文「取现在有两条路」），两份实现就意味着迟早有一份漏传。
- **配置归一化只做一次**：`utils/TotpParams.ets#normalizeConfig` 把 `period` / `digits` / `algorithm` 收敛成 `NormConfig`（全字段确定值）。模型之外**不得**再写 `?? 30` / `?? 6` / `typeof === 'number'` 之类兜底——历史实现里 `progress ?? 30`（列表）与 `progress ?? 0`（详情）并存，同一份脏数据在两端表现不一致。
- **TOTP 参数与时间窗的唯一真相源**：`utils/TotpParams.ets`（注意：与 #173 删除的自研算码实现同名但无关，本文件只有纯函数）。`normalize*` 负责保证「period 是正整数秒」，`stepOf`/`remainingOf` 负责消费它，二者必须同一处维护，不要再拆回两个文件。
- **模型不碰 UI / 网络**：`models/totp/ItemRuntime.ets` 不得 import `infra/PromptAction` 或 `api/*`；失败经 `ItemsRuntime#onError` 上报，且**同一波失败只提示一次**（60s 节流），避免断网时每个验证码周期弹一次气泡。`onError` 的签名是 `() => void`——**文案由页面给**（`pages/index/Index.ets` 接成 Toast），模型不持有 `$r('app.string.*')`。节流的复位点**只有**「兜底请求成功」一处：端内算码成功（`LOCAL`）只说明本地有 secret，不代表网络恢复，拿它复位会让「混合列表（有 secret + 无 secret）断网」退化成每 30s 弹一条。
- **取「现在」有两条路，不要混用**：tick 内（`remaining` 派生、端内算码）用 `clockPort().nowMs`；**非 tick 路径**（`ItemsRuntime#add` / `#reload` / `applyServerCode` 的窗口判定）用 `clockPort().now()`（系统真实时间）。`nowMs` 只在 tick 时更新，最多少 1 秒，窗口边界上会把码算成上一格、把本格有效的服务端码判成过期。`applyServerCode` 的 `issuedAtMs` 必须由**发起请求的一方**给出（`Totp.all()` 调用前的时刻，见 `ItemsRepo#reload`），不能用响应到达时刻。
- **详情页 / 编辑页与列表共用同一个 `ItemRuntime` 实例**：路由参数传条目 **id**（`types/EditText.ets#EditTextParams` 也只带 id），页面用 `ItemsRuntime#get(id)` 取；不要再 `new ItemRuntime(...)` 复制（副本会导致「详情页改了标签/置顶，列表要等一次网络刷新才同步」，且明文 secret 在内存里存两份）。
- **注销账号必须 `ItemsRuntime.clearAll()`**（`pages/user/Delete.ets` 的清理链）：运行时持有全部条目的**明文 secret**，不清就会残留到进程退出，换账号登录后还会被继续算码。`clearAll()` 同时换掉 `_fallback` 单飞实例：在飞的旧请求返回的 id 全部对不上新账号，不换会让新账号首个 tick 的兜底被「共享」掉。注销链还要把**卡片快照**归零（`FormBridge.sync(context, [])`），否则卡片会长期显示上一个账号的账号数。
- 认证门禁：门禁取的是注入的 `gate()`（接成 `loginInStack()` 取反），登录页在栈中时不算码、不发兜底请求。
