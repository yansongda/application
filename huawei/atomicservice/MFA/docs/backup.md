# 加密备份（服务端加解密）

> 本文是 `AGENTS.md` 的细则。硬约束与命令见 `AGENTS.md`。

- 契约以 `application-rs/docs/backup-format.md` 为准（`POST /api/v1/backup/export|import`，`kind=totp`，信封 v1）；**加解密全部在服务端**，前端只做信封预检与口令策略，**禁止**引入端内 PBKDF2 / AES-GCM。
- 分层：`types/Backup.ets`（契约常量 / 信封类型 / `BackupPageParams`）→ `api/Backup.ets`（两个接口走 `api/request.ets` + 超时 15s + 后端业务码 → 文案）→ `models/Backup.ets`（`parseEnvelope` / 口令策略 / `buildExport` / 导出文件名 `buildBackupFileName`，纯函数随信封一起单测）→ `infra/BackupFile.ets`（文件通道）→ `pages/user/Backup.ets`（UI）。
- **备份接口超时固定 15s**（`BACKUP_TIMEOUT_MS`，服务端 PBKDF2 600k 迭代）；其余接口仍用默认 5s。
- **口令只存在于页面内存与请求体**：`onHidden` 调 `clearSecrets()`，不写 preferences、不进日志；导出文本与导入信封同样在 `onHidden` 清空。
- 通道：导出（复制到剪贴板 / `DocumentViewPicker.save` 存 `.mfa`）、导入（`PasteButton` 安全控件读剪贴板 / `DocumentViewPicker.select` 选文件 / 手动粘贴兜底，按内容识别不看后缀）。
- 读剪贴板**不要申请**受限权限 `ohos.permission.READ_PASTEBOARD`：只能用 `PasteButton` 授权成功后的临时权限（编译器会提示需要该权限，属预期告警）。
- 导入**不去重**；`9903` 表示部分写入，页面仍会刷新列表并提示核对。导入成功后经 `models/totp/ItemsRepo.ets#reload(runtime)`（取数 + 回填的唯一入口，含「请求发起时刻」约定）重载列表，再 `FormBridge.sync` 同步卡片。
- 弹窗遵守租约约定（见 `docs/dialog.md` 的「loading 用租约」）：`const lease = await Dialog.openLoading(...)` → `await lease.release()`；页面把「开窗 → 执行 → 关窗」收在 `withLoading()` 里，**先等 loading 真正退场再由调用方弹 toast**，避免提示叠在遮罩上。认证失效由 `SessionGuard` 接管，页面 `catch` 里只需跳过 `AuthExpiredError`，不要自己跳登录页。
