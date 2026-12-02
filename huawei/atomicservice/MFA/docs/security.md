# 安全设置：防截屏 / 应用锁 / 端云同步

> 本文是 `AGENTS.md` 的细则。硬约束与命令见 `AGENTS.md`；
> 状态不变式的机器校验见 `scripts/check-invariants.sh`。

## 防截屏（窗口隐私模式）

- **窗口隐私模式（防截屏）只允许经 `models/security/PrivacyWindow.ets`**：该文件既是「要不要」的模型（`enabled` / `load` / `setEnabled` / `applyRemote`），也是「怎么落到窗口」的实现（模块私有的 stage 缓存、目标值排空、1s 超时兜底）。功能层只用 `apply(cause)` / `occlude(on, cause)`；**禁止**在页面/组件里直接调用 `window.setWindowPrivacyMode`（同一主窗口实例上混用全局与页面级开关会互相破坏，官方 FAQ 有记载）。历史实现把窗口写入拆在 `utils/PrivacyWindow.ets`（两个同名 class 靠 import 别名区分），因为只有本模型一个消费者，已合并。
- 安全设置（防截屏 / 应用锁）持久化：单库 `mfa` 下的**逐字段 key** `security.privacyWindow` / `security.appLock`（boolean），**每项设置只在自己的模型里读写**（`models/security/PrivacyWindow.ets` / `AppLock.ets` 的 `load` / `setEnabled`，均经 `infra/Prefs.ets`），不设中间 Store 层；写失败返回 `false` 且**不改内存**（先落盘、成功才改内存）；运行态（`AppLock.locked`、`PrivacyWindow` 的临时遮挡）**绝不落盘**。逐字段写入不需要 schema 版本号：缺省即默认值，**新增设置项 = 在 `infra/Prefs.ets` 登记一个 key + 在对应模型的 `load`/`setEnabled` 里各加一处读写 + 加一个默认值常量**，写入统一走 `Prefs.putSecurityFlag(context, key, on)`（**写值 + 置 `security.dirty` 一步完成**，两个模型不再各写一份「先落盘再置脏」）。**一次只写一个 key**（逐 key 写无跨字段原子性）。
- 安全设置**端云同步**（`models/security/Sync.ets`，本地优先 + 脏标记）：`setEnabled` 落盘成功后只写 `security.dirty = true`（写失败只记日志，不改返回值），**模型不发网络请求**；`SecuritySync.flush(context)`（页面切换开关后 / `EntryAbility.onForeground`）在 dirty **且有 `accessToken`** 时把当前生效值整体上行到 `POST /api/v1/users/edit/config/mfa`（后端存 `config.mfa.security`，按叶子 merge），成功清 dirty；未登录不发请求（无意义且 401 会经 http 拦截器把用户踢回登录页）。**单飞期间的本地变更不能丢**：`_inFlight` 为 true 时 `flush` 直接返回，因此成功回调必须比对「已上行值 vs 当前生效值」，不一致就保留 dirty 并补发一次（否则那最后一次变更永不上行）。`SecuritySync.reconcile(context, server)` 只在登录成功后调一次（`pages/Login.ets` 的 `fetchUser`）：dirty → 先上行（本地为准）；否则服务端有值 → 经 `applyRemote` 恢复到本地；服务端无值 → 不动。`applyRemote` 只改 `enabled`，**绝不**碰 `AppLock.locked`，也不置 dirty。注销账号时调 `SecuritySync.clearDirty`（`pages/user/Delete.ets`）：服务端副本已随账号删除，残留 dirty 会让下一个登录的账号被本次的本地值覆盖。运行态永不参与同步。
- `models/security/` 下的模型统一契约：`instance()` 单例 + `load(context)` + `get enabled` + `setEnabled(context, on): boolean`；页面只读 `enabled` / `locked`，写入一律走 `setEnabled`（**先落盘、成功才改内存**）。
- **应用锁验证状态机**（`models/security/AppLock.ets`，安全关键）：`_verifying` 只在发起处置 `true`（**1 处**，`verify()` 内），所有收尾统一走私有 `settleVerify(finished, invalidate, instance?)`——它是 `_verifying` / `_instance` 的**唯一写入点**（历史实现是四个出口各写一份，靠 `grep -c` 数字兜底；现在结构上只剩一处可写）：
  - `finished`：结果回调与同步异常为 `true`（计入 3 秒防抖窗口）；`reset()` 与 `onBackground()` 为 `false`（都不是一次「验证结束」），`reset()` 另外把 `_lastFinishedAt` 清成 `undefined`。
  - `invalidate`：`reset()` / `onBackground()` / 同步异常为 `true`（作废在飞回调，自增世代号）；结果回调为 `false`（它自己就是那次结果）。
  - `instance`：结果回调传入自己的实例，仅当 `_instance === instance` 才清空（退后台重入后 `_instance` 可能已指向新实例）；其余出口不传，无条件清空。
  - 不变式：**任何**返回 / 回调分支的收尾都必须经过 `settleVerify`。漏一处 = 「遮罩在、点解锁永远 `SKIPPED`」= 用户被锁死，属阻断级缺陷。
  - 机器校验：`scripts/check-invariants.sh`（`_verifying = false` / `_instance = undefined` 必须各只有 1 处，即 `settleVerify` 内；`settleVerify(` 应为 5 处 = 1 处定义 + 4 个出口）。
