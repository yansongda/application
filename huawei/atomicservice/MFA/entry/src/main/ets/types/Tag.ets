// 标签页路由参数（叶子类型）：id + 当前标签 + 账号内已有标签（作为常用标签建议）。
//
// 为什么单独成文件：`pages/index/Detail.ets` 要构造它并 push，参数类型留在页面文件里
// 会形成「页面 → 页面」的 import（与 `types/Backup.ets#BackupPageParams` 等既有约定不一致）。
export class TagParams {
  readonly id: string;
  readonly tags: string[];
  readonly suggestions: string[];

  constructor(id: string, tags: string[], suggestions: string[]) {
    this.id = id;
    this.tags = [...tags];
    this.suggestions = [...suggestions];
  }
}
