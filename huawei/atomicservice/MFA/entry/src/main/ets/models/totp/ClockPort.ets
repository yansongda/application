// 时间来源端口（`models/totp/` 的唯一时间入口）。
//
// 为什么要有这一层：`ItemRuntime` / `ItemsRuntime` 原来直接 `Clock.instance()`（AppStorageV2 查找），
// 等于让算码模型隐式依赖 ArkUI 的全局存储——每 new 一个条目运行时都要连一次全局存储，
// 模型也因此在 `entry/src/test` 里构造不起来。本文件不 import 任何 Kit，只声明两个读取能力：
// - `nowMs`：**tick 值**（全局时钟在整秒边界推进一次，倒计时是它的派生值，UI 靠它每秒刷新）；
// - `now()`：**真实现在**（非 tick 路径必须用它：tick 值最多少 1 秒，窗口边界上会算成上一格）。
//
// 真实实现由 `EntryAbility.wireClock()` 在启动期绑定（`bindClockPort(Clock.instance())`），
// 与「秒级时钟由前后台生命周期驱动」的既有约定一致；未绑定时退化为系统真实时间。
// 注意：模型**不要**把端口缓存到字段里（构造早于接线会永久拿到兜底实现，表现为倒计时不动），
// 每次用时经 `clockPort()` 取。
export interface ClockPort {
  // 当前 tick 时刻（毫秒）：可被观察的状态，倒计时由它派生
  readonly nowMs: number;

  // 系统真实时间（毫秒）
  now(): number;
}

// 未绑定时的兜底：只有真实时间，没有 tick 推进（因此没有每秒刷新）。
// 只可能出现在没接线的地方（单测 / 卡片进程），生产路径必然已由 EntryAbility 绑定全局 Clock。
class SystemClockPort implements ClockPort {
  get nowMs(): number {
    return Date.now();
  }

  now(): number {
    return Date.now();
  }
}

let _port: ClockPort = new SystemClockPort();

export function bindClockPort(port: ClockPort): void {
  _port = port;
}

export function clockPort(): ClockPort {
  return _port;
}
