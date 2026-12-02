// 服务端条目 → 本地运行时的**唯一**同步入口。
//
// 为什么要有这一层：首页刷新（`pages/index/Index.ets#doRefresh`）与备份导入后刷新
// （`pages/user/Backup.ets#reloadItems`）是同一段编排——取「请求发起时刻」→ `Totp.all()`
// → `ItemsRuntime#reload`——此前在两处各写一遍，连注释都是同一句。
//
// 这条链路有一个只靠注释维系的约定：`issuedAtMs` 必须是**请求发起时刻**，不能是响应到达时刻，
// 否则跨过时间窗边界返回的验证码会被当成当前格展示（用户拿到的是必然被服务端拒绝的旧码）。
// 两份实现意味着任何一份漏传都会静默出错，故收敛到这里（详见 `ItemRuntime#applyServerCode`）。
import { Totp } from '../../api/Totp';
import { IItem } from '../../types/Item';
import { clockPort } from './ClockPort';
import { ItemsRuntime } from './ItemsRuntime';

export class ItemsRepo {
  // 拉取服务端全部条目并回填运行时（顺序以服务端为准）。
  // 失败原样抛出：认证失效由 `SessionGuard` 接管，其余由调用方决定提示方式。
  static async reload(runtime: ItemsRuntime): Promise<void> {
    // 请求发起时刻：服务端带回的验证码属于这一格
    const issuedAtMs: number = clockPort().now();
    const items: IItem[] = await Totp.all();

    runtime.reload(items.values(), issuedAtMs);
  }
}
