// 全局实例入口（唯一）：把 `AppStorageV2.connect` / `PersistenceV2.globalConnect` 的
// 「用哪个类当 key + 怎么创建默认实例」契约收在一处。
//
// 为什么要有这一层：全仓原来有 13 处 `PersistenceV2.globalConnect`、26 处 `AppStorageV2.connect`，
// 每处都把同一份「类 + defaultCreator」契约重写一遍；`EntryAbility` 里甚至专门补了两行
// globalConnect 兜底——正是「契约分散在 N 处、谁都不知道谁会先连」的症状。
// 收敛后页面/组件只表达「要哪个单例」，不再关心存储类型与默认构造。
//
// 约定：
// - 本文件只提供**模型单例的读取入口**（导航栈见 `utils/NavState.ets`，UIContext 与宿主 Context
//   见 `utils/Context.ets`），不放业务逻辑；
// - 模型不得反向 import 本文件（本文件 import 模型），否则会形成环。
import { AppStorageV2, PersistenceV2 } from '@kit.ArkUI';
import { Authorization } from '../models/Auth';
import { FormIntent } from '../models/form/FormIntent';
import { ItemsRuntime } from '../models/totp/ItemsRuntime';
import { User } from '../models/User';

export class Store {
  // ── 持久化单例（PersistenceV2：JSON 落盘，冷启动恢复）──

  // 登录态（access_token / refresh_token / 过期时间）
  static authorization(): Authorization {
    return PersistenceV2.globalConnect({ type: Authorization, defaultCreator: () => new Authorization() })!;
  }

  // 用户资料（昵称 / 头像 / slogan）
  static user(): User {
    return PersistenceV2.globalConnect({ type: User, defaultCreator: () => new User() })!;
  }

  // ── 进程内单例（AppStorageV2：进程结束即释放）──

  // TOTP 条目运行时（全应用唯一算码驱动的持有者）
  static itemsRuntime(): ItemsRuntime {
    return AppStorageV2.connect(ItemsRuntime, () => new ItemsRuntime())!;
  }

  // 服务卡片意图（EntryAbility 写入，首页 @Monitor 消费）
  static formIntent(): FormIntent {
    return AppStorageV2.connect(FormIntent, () => new FormIntent())!;
  }

}
