// TOTP 条目运行时：**只持有数据与算码结果**，不持定时器、不弹提示、不发请求。
//
// 与历史实现的差别（PR 重构要点）：
// - 不再有 `setInterval`/`setTimeout`/`start`/`stop`/`resume`：时间来自全局 `Clock`，
//   倒计时（`remaining`）是 `nowMs` 的**纯派生值**，没有「每秒本地递减的计数」可漂移；
// - 配置进模型时一次性归一化（`utils/Totp.ets#normalizeConfig`），下游不再兜底默认值；
// - 端内算码失败**不在这里提示、不在这里请求服务端**：返回 `RefreshOutcome.NEED_SERVER`，
//   由 `ItemsRuntime` 汇总成一次批量回退（N 条失败 = 1 个请求、1 条提示），
//   模型层因此不依赖 `Toast` / `api/*`，可以直接单测。
import { hilog } from '@kit.PerformanceAnalysisKit';
import { TOTP } from '@yansongda/otp';
import { LogDomain } from '../../App';
import { IItem, IItemConfig, NormConfig } from '../../types/Item';
import { DEFAULT_PERIOD, normalizeConfig, remainingOf, stepOf } from '../../utils/Totp';
import { Clock } from './Clock';

const TAG: string = 'models/runtime';

// `refreshIfNeeded` 的结论
export enum RefreshOutcome {
  // 仍在同一时间窗内，无需动作（含「已尝试过但失败」，避免每秒重试）
  UNCHANGED,
  // 端内算码成功
  LOCAL,
  // 端内不可算（无 secret / 算码异常）：需服务端兜底
  NEED_SERVER,
}

@ObservedV2
export class ItemRuntime {
  // 只从服务端条目构造：`code` 有意**不**在这里复制——验证码只由 `computeLocal`（端内，权威）
  // 与 `applyServerCode`（服务端，仅补空位）写入，避开了「把上一窗口的服务端码当本窗口展示」。
  constructor(item: IItem) {
    this._id = item.id;
    this._issuer = item.issuer;
    this._username = item.username;
    this._tags = item.tags ? [...item.tags] : [];
    this._pinned = item.pinned === true;
    this._config = normalizeConfig(item.config);
  }

  // 「无数据」占位实例（id 为空）：供 `@Param` 默认值与 `ItemsRuntime#get` 未命中时使用，
  // 让 UI 不必到处写 `runtime?.xxx`。调用方可用 `id.length === 0` 识别占位实例。
  static empty(): ItemRuntime {
    return new ItemRuntime({
      id: '',
      issuer: '',
      username: '',
      tags: [],
      pinned: false,
      code: '',
      config: { period: DEFAULT_PERIOD }
    });
  }

  private _id: string;

  public get id(): string {
    return this._id;
  }

  @Trace
  private _code: string | undefined;

  public get code(): string | undefined {
    return this._code;
  }

  // 下面四个 setter 都做**等值短路**：`ItemsRuntime#reload` 每次刷新都会把服务端值写回，
  // 而 `@Trace` 写入会通知依赖方（列表的 `visibleIds` 读过这些字段）→ 不短路就是「数据没变也整表重建」。
  @Trace
  private _issuer: string;

  public get issuer(): string {
    return this._issuer;
  }

  public set issuer(value: string) {
    if (this._issuer !== value) {
      this._issuer = value;
    }
  }

  @Trace
  private _username: string;

  public get username(): string {
    return this._username;
  }

  public set username(value: string) {
    if (this._username !== value) {
      this._username = value;
    }
  }

  // 标签/置顶：当前 UI 只支持单标签，数组结构为后续多标签预留
  @Trace
  private _tags: string[] = [];

  public get tags(): string[] {
    return this._tags;
  }

  public set tags(value: string[]) {
    // 数组不能比引用：`[...value]` 每次都是新对象，不逐元素比对的话刷新必通知
    if (!ItemRuntime.sameTags(this._tags, value)) {
      this._tags = [...value];
    }
  }

  // 卡片右上角展示用：当前取第一个标签
  public get tag(): string {
    return this._tags.length > 0 ? this._tags[0] : '';
  }

  @Trace
  private _pinned: boolean = false;

  public get pinned(): boolean {
    return this._pinned;
  }

  public set pinned(value: boolean) {
    if (this._pinned !== value) {
      this._pinned = value;
    }
  }

  private static sameTags(left: string[], right: string[]): boolean {
    if (left.length !== right.length) {
      return false;
    }

    for (let index = 0; index < left.length; index++) {
      if (left[index] !== right[index]) {
        return false;
      }
    }

    return true;
  }

  private _config: NormConfig = normalizeConfig(undefined);

  // 时钟实例只取一次：`remaining` 每帧都要读，`Clock.instance()` 内部是一次 AppStorageV2 查找
  private readonly _clock: Clock = Clock.instance();

  // 归一化配置：period / digits / algorithm 全部确定值，UI 直接读，不需要兜底
  public get config(): NormConfig {
    return this._config;
  }

  public set config(value: IItemConfig) {
    const next: NormConfig = normalizeConfig(value);
    const periodChanged: boolean = next.period !== this._config.period;
    const secretChanged: boolean = next.secret !== this._config.secret;

    this._config = next;

    // 周期或密钥变了 → 旧码属于旧的时间窗 / 旧密钥，连同两个窗口序号一起作废，下一次 tick 立即重算。
    // 数据没变时**不得**改动其它状态：`ItemsRuntime#reload` 每次下拉刷新都会写 config，
    // 历史实现无条件 `progress = period` 会让进度条每次回到满格。
    if (periodChanged || secretChanged) {
      this._attemptedStep = -1;
      this._requestedStep = -1;
      this.setCode(undefined);
    }
  }

  // 当前窗口剩余整秒 ∈ [1, period]：**纯派生**自全局时钟，每秒随 nowMs 自动刷新。
  // 不变量：这里只能读状态，不能写状态、不能算码（否则与「派生」语义冲突）。
  public get remaining(): number {
    return remainingOf(this._clock.nowMs, this._config.period);
  }

  // 最近一次「尝试过端内算码」的窗口序号：同一窗口内不重复尝试（失败也不每秒重试 / 每秒打一条日志）
  private _attemptedStep: number = -1;

  // 最近一次「已发起服务端兜底」的窗口序号：同一窗口最多请求一次（否则每秒一个请求）
  private _requestedStep: number = -1;

  // 时间窗推进到新的一格时端内重算；调用方（ItemsRuntime#onTick）负责汇总 NEED_SERVER
  refreshIfNeeded(nowMs: number): RefreshOutcome {
    const step: number = stepOf(nowMs, this._config.period);

    if (step !== this._attemptedStep) {
      this._attemptedStep = step;
      // 换窗口 = 旧码作废：不允许把上一格的码当本格展示（旧码必然被服务端拒绝）
      this.setCode(undefined);

      if (this.computeLocal(nowMs)) {
        return RefreshOutcome.LOCAL;
      }
    }

    // 本窗口仍无可用验证码（无 secret / 算码抛错 / 首次加载）：每个窗口最多兜底一次。
    // 「有没有本窗口的码」由 `_code` 是否为 undefined 表达，不再单列一个窗口序号。
    if ('undefined' === typeof this._code && this._requestedStep !== step) {
      this._requestedStep = step;

      return RefreshOutcome.NEED_SERVER;
    }

    return RefreshOutcome.UNCHANGED;
  }

  // 服务端验证码落地（两条路径共用：兜底请求返回 / 列表刷新带来的码）。
  // 只在**当前窗口还没有码**时采用：端内算码是权威来源，且迟到返回的旧窗口码必须丢弃。
  // issuedAtMs = 该码所属时刻，必须由**发起请求的一方**给出（`Totp.all()` / `Totp.create()` 调用前的时刻）；
  // 不能用响应到达时刻：请求跨过窗口边界时会把上一格的码当成当前格。
  // 返回是否真正落地（调用方据此决定要不要再发兜底请求）。
  applyServerCode(code: string | undefined, issuedAtMs: number): boolean {
    if ('undefined' === typeof code || code.length <= 0 || 'undefined' !== typeof this._code) {
      return false;
    }

    // 用真实现在（`Clock#now()`）而不是 tick 值：tick 值最多少 1 秒，边界处会把本格有效的码判成过期
    if (stepOf(issuedAtMs, this._config.period) !== stepOf(this._clock.now(), this._config.period)) {
      return false;
    }

    this.setCode(code);

    return true;
  }

  // 端内算码（唯一调用点：refreshIfNeeded）。成功返回 true 并已写入 `_code`
  private computeLocal(nowMs: number): boolean {
    const secret: string | undefined = this._config.secret;

    if ('undefined' === typeof secret || secret.length <= 0) {
      return false;
    }

    try {
      // 显式传 nowMs：保证「算哪一格」与本 tick 的 remaining 完全一致，
      // 不依赖 generate 内部再取一次 Date.now()（周期边界处会算出上一格）
      this.setCode(new TOTP({
        secret: secret,
        period: this._config.period,
        digits: this._config.digits,
        algorithm: this._config.algorithm,
      }).generate(nowMs));

      return true;
    } catch (e) {
      hilog.warn(LogDomain.MODELS, TAG, '端内算码失败，转服务端兜底: id=%{public}s', this._id);

      return false;
    }
  }

  // 写验证码：值没变不写，避免无意义的 @Trace 变更 / UI 刷新
  private setCode(code: string | undefined): void {
    if (this._code !== code) {
      this._code = code;
    }
  }
}
