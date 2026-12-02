// TOTP 条目集合运行时：id 顺序（@Trace，供列表 Repeat 使用）+ 条目运行时映射 + **全应用唯一**的算码驱动。
//
// 分层（与本目录其它模型一致）：
// - 时间：`models/totp/ClockPort.ets`（端口，真实实现是 `Clock.ets` 的全局秒级时钟）；
// - 算码：本类每 tick 遍历条目，让到期的条目端内重算（`ItemRuntime#refreshIfNeeded`）；
// - 兜底：本端算不了（无 secret / 算码异常）的条目在**同一 tick 内汇总**，只发一次兜底请求，
//   避免历史实现「每条目各发一次 /totp/detail」的 N 倍请求与 N 条失败提示；
// - 提示：本类不 import 任何 UI 模块，失败经 `onError` 回调交给页面（由 `pages/index/Index.ets` 接线）。
//
// **本类不 import ArkUI / 导航 / api 层**：算码门禁（`gate`）与服务端数据源（`fetchItems`）均为注入，
// 由 `EntryAbility.wireClock()` 一次性接线。历史实现直接 `import loginInStack` + `Totp.all()`，
// 使「批量兜底 / 失败节流」这类最易出错的行为完全无法在本地单测里跑。
//
// 注意：本类**不再**提供 start/stop/resume —— 起停只有一个入口（`Clock.attach/detach`，
// 由 EntryAbility 的前后台回调驱动）。页面切换不参与计时，因此不会出现「详情页压住列表时表停了」。
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LogDomain } from '../../App';
import { IItem } from '../../types/Item';
import { AuthExpiredError, toError } from '../../utils/Errors';
import { ItemView } from '../../utils/ItemFilter';
import { SingleFlight } from '../../utils/SingleFlight';
import { clockPort } from './ClockPort';
import { ItemRuntime, RefreshOutcome } from './ItemRuntime';

const TAG: string = 'models/items_runtime';
// 兜底失败提示的最小间隔：断网时每 30s 一次的验证码周期不该变成每 30s 一次的气泡
const FAILURE_NOTIFY_INTERVAL_MS: number = 60000;

@ObservedV2
export class ItemsRuntime {
  private _runtimes: Map<string, ItemRuntime> = new Map();
  // 服务端兜底单飞：同一波需要的条目共享一次请求
  private _fallback: SingleFlight<IItem[]> = new SingleFlight<IItem[]>();
  // 当前在飞兜底请求的发起时刻：迟到返回时据此判断「是否还是同一时间窗」
  private _fallbackIssuedAt: number = 0;
  private _lastErrorAt: number = 0;

  constructor(items: undefined | Array<IItem> | Iterable<IItem> = undefined) {
    if ('undefined' === typeof items) {
      return;
    }

    for (const item of Array.from(items)) {
      this.add(item);
    }
  }

  // 失败提示的出口：由页面接线（模型不 import Toast / 资源，文案属于页面）。
  // 同一波失败只提示一次（由 `reportFailure` 的节流保证）。
  onError: () => void = (): void => {
  };

  // 算码门禁：返回 false 时本 tick 不算码、也不发兜底请求（登录页在栈中时不后台空转）。
  // 由 `EntryAbility.wireClock()` 接线成 `() => !loginInStack()`；默认放行（算码是纯本地行为）
  gate: () => boolean = (): boolean => true;

  // 服务端兜底数据源（默认由接线方注入 `Totp.all`）。
  // 做成注入而不是直接 import：① 模型不依赖 api 层；② 「同一 tick 内 N 个条目失败只发 1 次请求」
  // 这条关键行为可以在单测里用假数据源验证。未接线时显式失败（而不是默默什么都不做）
  fetchItems: () => Promise<IItem[]> =
    (): Promise<IItem[]> => Promise.reject(new Error('ItemsRuntime.fetchItems 未接线'));

  @Trace
  private _ids: string[] = [];

  get ids(): string[] {
    return this._ids;
  }

  // 每秒驱动一次（由 EntryAbility 把 Clock 与本方法接线）：
  // 只有「时间窗变了」的条目才会真正重算，因此这里每秒的成本是一次整数除法比较。
  onTick(nowMs: number): void {
    // 门禁（默认放行）：登录页在栈中说明正在重新认证，不要算码、也不要发兜底请求
    if (!this.gate() || this._ids.length <= 0) {
      return;
    }

    const needServer: ItemRuntime[] = [];

    for (const id of this._ids) {
      const runtime: ItemRuntime | undefined = this._runtimes.get(id);

      if ('undefined' === typeof runtime) {
        continue;
      }

      const outcome: RefreshOutcome = runtime.refreshIfNeeded(nowMs);

      if (RefreshOutcome.NEED_SERVER === outcome) {
        needServer.push(runtime);
      }
    }

    // 这里**不能**因「有条目算码成功」就重置失败提示节流：端内算码成功只说明本地有 secret，
    // 不代表网络恢复。所有条目共用同一周期，每次窗口翻转都会返回 LOCAL，
    // 一重置就把「断网时 60s 最多一条提示」退化成「每 30s 一条」。
    // 节流的复位点只有一个：兜底请求成功（见 fallbackFromServer）。
    if (needServer.length > 0) {
      this.fallbackFromServer(needServer, nowMs);
    }
  }

  delete(id: string): void {
    this._runtimes.delete(id);
    this._ids = this._ids.filter((current: string): boolean => current !== id);
  }

  // 「无数据」占位实例（id 为空）：列表项 / 详情页据此渲染空态，不必到处判空
  get(id: string): ItemRuntime {
    return this._runtimes.get(id) ?? ItemRuntime.empty();
  }

  add(item: IItem): ItemRuntime {
    const runtime = new ItemRuntime(item);

    this._runtimes.set(item.id, runtime);
    this._ids = this._ids.filter((current: string): boolean => current !== item.id).concat(item.id);

    // 新增即算码：不能只等下一次 tick，否则新条目最多白 1 秒；
    // 创建响应里已带回验证码，只有连它都没有时才发兜底请求。
    // 用真实现在而不是 tick 值：后者最多少 1 秒，窗口边界上会把码算成上一格
    const nowMs: number = clockPort().now();

    if (this.refresh(runtime, item, nowMs, nowMs)) {
      this.fallbackFromServer([runtime], nowMs);
    }

    return runtime;
  }

  move(fromIndex: number, toIndex: number): void {
    if (fromIndex === toIndex || fromIndex < 0 || toIndex < 0 || fromIndex >= this._ids.length ||
      toIndex >= this._ids.length) {
      return;
    }

    const ids: string[] = [...this._ids];
    const moved: string[] = ids.splice(fromIndex, 1);

    if (moved.length <= 0) {
      return;
    }

    ids.splice(toIndex, 0, moved[0]);
    this._ids = ids;
  }

  restore(ids: string[]): void {
    this._ids = [...ids];
  }

  // 供搜索/筛选/分组纯函数使用：按当前 id 顺序导出轻量视图，不复制定时器与配置
  snapshot(): ItemView[] {
    const items: ItemView[] = [];

    for (const id of this._ids) {
      const runtime: ItemRuntime | undefined = this._runtimes.get(id);

      if ('undefined' === typeof runtime) {
        continue;
      }

      items.push({
        id: runtime.id,
        issuer: runtime.issuer,
        username: runtime.username,
        tags: runtime.tags,
        pinned: runtime.pinned,
      });
    }

    return items;
  }

  // 以服务端数据原地刷新：顺序以服务端返回为准，更新已有条目（保留本窗口的验证码）、增删差异条目。
  //
  // 不用「逐条 delete / add」：那会对 `@Trace _ids` 写 N+1 次，每次都通知列表重建。
  // 这里一次性重建映射与 id 顺序，只写一次 `_ids`（配合 setter 的等值短路，数据没变时零通知）。
  reload(items: Iterable<IItem>, issuedAtMs: number = clockPort().now()): void {
    const nextItems: IItem[] = Array.from(items);
    // 两时刻必须分开：`nowMs` 是响应到达时刻（算算当前该显示哪一格的码），
    // `issuedAtMs` 是请求发起时刻（服务端返回的码属于哪一格）
    const nowMs: number = clockPort().now();
    const nextIds: string[] = [];
    const nextRuntimes: Map<string, ItemRuntime> = new Map();
    const needServer: ItemRuntime[] = [];

    for (const item of nextItems) {
      nextIds.push(item.id);

      const existing: ItemRuntime | undefined = this._runtimes.get(item.id);

      // 新条目：与 add() 同口径（构造 + 立即算码），但不逐条写 `_ids`
      if ('undefined' === typeof existing) {
        const runtime = new ItemRuntime(item);

        nextRuntimes.set(item.id, runtime);

        if (this.refresh(runtime, item, nowMs, issuedAtMs)) {
          needServer.push(runtime);
        }

        continue;
      }

      existing.issuer = item.issuer;
      existing.username = item.username;
      existing.tags = item.tags ?? [];
      existing.pinned = item.pinned === true;
      // config 的 setter 只在周期 / 密钥真变了时作废验证码，普通刷新不会打断倒计时
      existing.config = item.config;

      nextRuntimes.set(item.id, existing);

      if (this.refresh(existing, item, nowMs, issuedAtMs)) {
        needServer.push(existing);
      }
    }

    // 服务端已删除的条目直接随映射一起丢弃（不再逐条 delete）
    this._runtimes = nextRuntimes;
    this._ids = nextIds;

    if (needServer.length > 0) {
      this.fallbackFromServer(needServer, nowMs);
    }
  }

  // 单条目的「端内算码 + 服务端码补位」（add 与 reload 共用）。
  // 返回是否还需要发一次服务端兜底请求。
  private refresh(runtime: ItemRuntime, item: IItem, nowMs: number, issuedAtMs: number): boolean {
    const outcome: RefreshOutcome = runtime.refreshIfNeeded(nowMs);

    // 本次响应里已带回本窗口的验证码：直接补位，不必再发兜底请求
    if (runtime.applyServerCode(item.code, issuedAtMs)) {
      return false;
    }

    return RefreshOutcome.NEED_SERVER === outcome;
  }

  // 注销账号 / 清空本地数据：运行时持有**明文 secret**，必须显式清空，
  // 否则旧账号的密钥会一直驻留到进程退出（换账号登录后还会被继续算码）。
  clearAll(): void {
    hilog.info(LogDomain.MODELS, TAG, 'clear_all: count=%{public}d', this._runtimes.size);

    this._runtimes.clear();
    this._ids = [];
    this._lastErrorAt = 0;
    // 在飞的兜底请求属于旧账号：换掉单飞实例。否则新账号登录后首个 tick 会「共享」那次旧请求，
    // 返回的 id 全部对不上 → 本窗口内所有条目无码（要等下一窗口才恢复）
    this._fallback = new SingleFlight<IItem[]>();
    this._fallbackIssuedAt = 0;
  }

  // 兜底：同一 tick 内需要的条目共用一次 `/totp/all`（单飞），失败只提示一次
  private fallbackFromServer(targets: ItemRuntime[], issuedAtMs: number): void {
    this._fallback.run((): Promise<IItem[]> => {
      // 记录本次请求的发起时刻（单飞期间的后来者不会改写它）：
      // 迟到返回时据此判断「是否还是同一时间窗」，避免把上一格的验证码当本格用
      this._fallbackIssuedAt = issuedAtMs;
      hilog.info(LogDomain.MODELS, TAG, 'fallback: count=%{public}d', targets.length);

      return this.fetchItems();
    }).then((items: IItem[]): void => {
      // 请求成功 = 网络恢复：这里是失败提示节流的**唯一**复位点（端内算码成功不算数）
      this._lastErrorAt = 0;

      const codes: Map<string, string> = new Map();

      for (const item of items) {
        codes.set(item.id, item.code);
      }

      for (const target of targets) {
        const code: string | undefined = codes.get(target.id);

        if ('undefined' !== typeof code) {
          // 内部会校验「请求发出时那一格仍是当前格」，过期结果直接丢弃
          target.applyServerCode(code, this._fallbackIssuedAt);
        }
      }
    }).catch((caught: Error): void => {
      const error: Error = toError(caught);

      // 认证失效已由 SessionGuard 跳登录页：再弹提示只会叠在登录页上方
      if (error instanceof AuthExpiredError) {
        return;
      }

      hilog.warn(LogDomain.MODELS, TAG, 'fallback_failed: %{public}s', JSON.stringify(error));
      this.reportFailure(issuedAtMs);
    });
  }

  // 失败提示节流：断网时验证码周期 30s，不该每 30s 弹一次气泡
  private reportFailure(nowMs: number): void {
    if (nowMs - this._lastErrorAt < FAILURE_NOTIFY_INTERVAL_MS) {
      return;
    }

    this._lastErrorAt = nowMs;

    if (!this.gate()) {
      return;
    }

    this.onError();
  }
}
