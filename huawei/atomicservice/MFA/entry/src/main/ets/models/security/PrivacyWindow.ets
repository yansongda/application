// 防截屏（窗口隐私模式）的**唯一入口**，一个文件回答三个问题：
// ① 用户设置要不要防截屏（`_enabled`，持久化）② 此刻要不要遮挡（`enabled || occluded`）
// ③ 怎么落到窗口（本文件下半部分的窗口写入实现）。
//
// 为什么窗口写入细节也在本文件（历史实现拆在 `utils/PrivacyWindow.ets`，两个同名 class 靠 import 别名区分）：
// 那个文件**只有本模型一个消费者**，而同名歧义的成本每次改动都要付（先确认改的是哪个 `PrivacyWindow`）。
//
// **隐私模式只允许经本文件的 `apply()` 修改**：页面/组件里直接调 `window.setWindowPrivacyMode`
// 会与全局设置互相破坏（官方 FAQ：`getLastWindow` 异步延迟竞态导致隐私模式偶发失效/互相覆盖）。
//
// 窗口写入的两条不变量：
// ① 每次 `apply` 至少写入一次（生命周期节点需要**重断言**，不能被「值没变」吞掉）；
// ② 写入在途期间再 `apply` 只更新目标值，当前写入结束后补写一次 —— 快速连续切换最多 2 次系统调用，
//    且最终值一定落地（不会排队堆积）。
// 单次写入另有 1s 超时兜底：避免某个 Promise 永不 settle 时把后续切换永久堵死
//（防截屏会静默失效，且监控看不到失败）。
//
// 名称与系统 API `Window.setWindowPrivacyMode`（隐私窗口）对齐，避免被误读为「隐私政策/隐私数据」。
import { Context } from '@kit.AbilityKit';
import { AppStorageV2, window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LogDomain } from '../../App';
import { KEY_SECURITY_PRIVACY_WINDOW, Prefs } from '../../infra/Prefs';

// 用户设置默认开 = fail-closed（用户在不知情时被截屏的风险 > 自己被挡的风险）
const DEFAULT_PRIVACY_WINDOW: boolean = true;
// 单次 setWindowPrivacyMode 的超时兜底（毫秒）：超时视为未生效，结束本轮排空，下一次 apply 会重试
const WRITE_TIMEOUT_MS: number = 1000;
// 日志 tag：窗口写入与设置读写在排查时能分开看
const WRITE_TAG: string = 'models/privacy_window';
const SETTING_TAG: string = 'models/security';

@ObservedV2
export class PrivacyWindow {
  // 用户设置（持久化：单库 `mfa` 的 key `security.privacyWindow`，经 utils/Prefs.ets 读写）
  @Trace
  private _enabled: boolean = DEFAULT_PRIVACY_WINDOW;

  // 退后台的临时遮挡（**不持久化**）：由应用锁驱动，遮住多任务卡片快照里的验证码明文
  private _occluded: boolean = false;

  public get enabled(): boolean {
    return this._enabled;
  }

  static instance(): PrivacyWindow {
    return AppStorageV2.connect(PrivacyWindow, () => new PrivacyWindow())!;
  }

  // 缓存 windowStage；由 EntryAbility.onWindowStageCreate 调用一次
  //（规避 getLastWindow 的异步延迟，窗口写入只经这里缓存的 stage）
  static attach(stage: window.WindowStage): void {
    writeState.stage = stage;
    hilog.info(LogDomain.UTILS, WRITE_TAG, 'attach');
  }

  // 冷启动读设置（由 EntryAbility.onCreate 调用一次）
  load(context: Context): void {
    this._enabled = Prefs.getBoolean(Prefs.open(context), KEY_SECURITY_PRIVACY_WINDOW, DEFAULT_PRIVACY_WINDOW);
    hilog.info(LogDomain.MODELS, SETTING_TAG, 'screen_protect_load: enabled=%{public}s', this._enabled.toString());
  }

  // 设置该项：**先落盘、成功才改内存**——失败直接 false 且内存不变（调用方提示用户），
  // 因此不需要「先乐观改内存再回滚」那套闭包。成功后立即落地到窗口，页面无需再手工 apply。
  setEnabled(context: Context, on: boolean): boolean {
    // 落盘 + 置脏标记由 `Prefs.putSecurityFlag` 一步完成（与 AppLock 同一入口），
    // 真正上行由 SecuritySync.flush 统一负责（模型不发请求）
    if (!Prefs.putSecurityFlag(context, KEY_SECURITY_PRIVACY_WINDOW, on)) {
      hilog.error(LogDomain.MODELS, SETTING_TAG, 'screen_protect_save_failed: enabled=%{public}s', on.toString());

      return false;
    }

    this._enabled = on;
    this.apply('setting');
    hilog.info(LogDomain.MODELS, SETTING_TAG, 'screen_protect_set: enabled=%{public}s', on.toString());

    return true;
  }

  // 从服务端恢复用户设置（登录后一次）：与本地相同则不动（避免无谓写盘）；
  // 不置 dirty——远端值再上行没有意义
  applyRemote(context: Context, on: boolean): void {
    if (this._enabled === on) {
      return;
    }

    if (!Prefs.putBoolean(Prefs.open(context), KEY_SECURITY_PRIVACY_WINDOW, on)) {
      hilog.error(LogDomain.MODELS, SETTING_TAG, 'screen_protect_restore_failed: enabled=%{public}s', on.toString());

      return;
    }

    this._enabled = on;
    this.apply('remote');
    hilog.info(LogDomain.MODELS, SETTING_TAG, 'screen_protect_restore: enabled=%{public}s', on.toString());
  }

  // 把「当前该不该遮挡」写进窗口：用户设置与临时遮挡取或，是窗口状态的**唯一真相源**
  apply(cause: string): void {
    requestPrivacyMode(this._enabled || this._occluded, cause);
  }

  // 临时遮挡开关（退后台 true / 回前台 false）；不落盘，进程结束即归零。
  // 跨功能策略（「应用锁开启时才需要遮挡快照」）留在 EntryAbility，两个模型互不依赖
  occlude(on: boolean, cause: string): void {
    this._occluded = on;
    this.apply(cause);
  }
}

// ── 以下是窗口写入实现（模块私有，只有 PrivacyWindow 能触发）──

// 排空状态：集中声明，避免多个字段散落在类里
interface PrivacyWriteState {
  stage?: window.WindowStage;
  target?: boolean; // 最后一次请求的目标值（连续切换只保证最终值落地）
  cause: string;
  dirty: boolean;   // apply 置位，drain 取走；写入期间又 apply 会在本轮结束后补写一次
  writing: boolean;
}

const writeState: PrivacyWriteState = { cause: '', dirty: false, writing: false };

// 唯一写入口：只记录目标值；写入在途时不排队（drain 结束后会自行补写最后一次目标值）
function requestPrivacyMode(on: boolean, cause: string): void {
  writeState.target = on;
  writeState.cause = cause;
  writeState.dirty = true;

  if (writeState.writing) {
    return;
  }

  drainPrivacyMode();
}

async function drainPrivacyMode(): Promise<void> {
  writeState.writing = true;

  try {
    while (writeState.dirty) {
      const on: boolean | undefined = writeState.target;
      const cause: string = writeState.cause;

      writeState.dirty = false;

      if ('undefined' === typeof on) {
        break;
      }

      // 失败/超时不重试：避免对同一目标值无限重试，交给下一次 apply（生命周期节点一定会来）
      if (!await writePrivacyMode(on, cause)) {
        break;
      }
    }
  } finally {
    writeState.writing = false;
  }
}

async function writePrivacyMode(on: boolean, cause: string): Promise<boolean> {
  const stage: window.WindowStage | undefined = writeState.stage;

  if ('undefined' === typeof stage) {
    // 视为已处理：stage 未挂载时不该让 drain 反复重试同一目标值
    hilog.warn(LogDomain.UTILS, WRITE_TAG, 'set_skipped: stage_not_attached');

    return true;
  }

  let timeoutId: number = -1;

  try {
    const written: Promise<boolean> = stage.getMainWindowSync().setWindowPrivacyMode(on)
      .then((): boolean => {
        hilog.info(LogDomain.UTILS, WRITE_TAG, 'set: privacyMode=%{public}s, cause=%{public}s', on.toString(), cause);

        return true;
      })
      .catch((e: Object): boolean => {
        hilog.error(LogDomain.UTILS, WRITE_TAG, 'set_failed: %{public}s', JSON.stringify(e));

        return false;
      });
    const timeout: Promise<boolean> = new Promise<boolean>((resolve: (value: boolean) => void): void => {
      timeoutId = setTimeout((): void => {
        hilog.error(LogDomain.UTILS, WRITE_TAG, 'set_timeout: privacyMode=%{public}s, cause=%{public}s',
          on.toString(), cause);

        resolve(false);
      }, WRITE_TIMEOUT_MS);
    });

    return await Promise.race<boolean>([written, timeout]);
  } catch (e) {
    // getMainWindowSync() / setWindowPrivacyMode() 可能**同步**抛（201 无权限 / 1300002 窗口状态异常）：
    // 必须在这里兜住——同步异常不会进入上面的 .catch，否则会穿透 drain 成为未处理的 Promise 拒绝
    hilog.error(LogDomain.UTILS, WRITE_TAG, 'set_failed: sync=true, err=%{public}s', JSON.stringify(e));

    return false;
  } finally {
    if (-1 !== timeoutId) {
      clearTimeout(timeoutId);
    }
  }
}
