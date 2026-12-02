// 发行方 / 用户名编辑页的路由参数（叶子类型）。
//
// 为什么单独成文件：`pages/index/Detail.ets` 要构造它并 push，而参数类型定义在页面文件里
// 会形成「页面 → 页面」的 import（与本工程 `types/Backup.ets#BackupPageParams`、
// `types/Login.ets#LoginPageParams` 的既有约定不一致）。
//
// 只带条目 **id**，不传运行时对象：编辑页从 `ItemsRuntime#get(id)` 取同一个实例，
// 与详情页同一口径（传副本会导致「编辑页改了字段、列表要等一次网络刷新才同步」，
// 且明文 secret 在内存里多存一份）。
export class EditTextParams {
  readonly id: string;
  // true = 编辑发行方（issuer），false = 编辑用户名（username）
  readonly isIssuer: boolean;

  constructor(id: string, isIssuer: boolean) {
    this.id = id;
    this.isIssuer = isIssuer;
  }
}
