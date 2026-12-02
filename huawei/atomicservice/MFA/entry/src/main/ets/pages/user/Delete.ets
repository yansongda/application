import { User as UserApi } from '../../api/User';
import { Config, User } from '../../models/User';
import { Authorization } from '../../models/Auth';
import { Toast } from '../../utils/PromptAction';
import { SessionGuard } from '../../utils/SessionGuard';
import { AppStorageV2, LoadingDialogV2, PersistenceV2 } from '@kit.ArkUI';
import { ListViewStatePrefs } from '../../models/totp/ListViewStatePrefs';
import { ItemsRuntime } from '../../models/totp/ItemsRuntime';
import { SecuritySync } from '../../models/security/Sync';
import { FormBridge } from '../../models/form/FormBridge';

@Builder
export function builder() {
  Delete()
}

@ComponentV2
struct Delete {
  @Local
  private isChecked: boolean = false;
  private pages: NavPathStack = AppStorageV2.connect(NavPathStack, () => new NavPathStack())!;
  private user: User =
    PersistenceV2.globalConnect({ type: User, defaultCreator: () => new User() })!;
  // 注销账号后必须清空：运行时里持有全部条目的**明文 secret**，且列表刷新回调仍能触发算码
  private itemsRuntime: ItemsRuntime = AppStorageV2.connect(ItemsRuntime, () => new ItemsRuntime())!;
  private authorization: Authorization =
    PersistenceV2.globalConnect({ type: Authorization, defaultCreator: () => new Authorization() })!;

  build() {
    NavDestination() {
      Flex({ direction: FlexDirection.Column }) {
        Column({ space: $r('app.integer.column_space') }) {
          Text($r('app.string.user_delete_page_notice'))

          Column({ space: 5 }) {
            Text($r('app.string.user_delete_page_operation'))

            Text($r('app.string.user_delete_page_operation_delete_profile'))
              .fontWeight(FontWeight.Medium)
            Text($r('app.string.user_delete_page_operation_delete_totp'))
              .fontWeight(FontWeight.Medium)
          }
          .alignItems(HorizontalAlign.Start)
        }
        .alignItems(HorizontalAlign.Start)

        Flex({ direction: FlexDirection.ColumnReverse }) {
          Button($r('app.string.user_delete_page_delete_button'), { type: ButtonType.ROUNDED_RECTANGLE })
            .enabled(this.isChecked)
            .width('100%')
            .backgroundColor($r('sys.color.warning'))
            .onClick(async () => {
              if (!this.isChecked) {
                return;
              }

              try {
                await Toast.execute(
                  () => UserApi.delete(),
                  () => this.loadingDialog(),
                  $r('app.string.operation_success'),
                );
              } catch (e) {
                // 失败已通过 Toast 提示，保留当前状态
                return;
              }

              // 注销成功后清理本地登录态与用户数据，并回登录页
              this.authorization.clear();
              this.user.config = new Config();
              this.user.phone = undefined;

              // 首页的筛选/分组是针对已删账号的标签产生的，一并清掉，避免下一个账号继承；
              // 安全设置的「待上行」标记也要清：服务端副本已随账号删除，残留脏标记会让下一个登录的
              // 账号在 reconcile 时被本次的本地值覆盖（settings 本身是设备级偏好，保留）
              const context = this.getUIContext().getHostContext();

              if ('undefined' !== typeof context) {
                ListViewStatePrefs.clear(context);
                SecuritySync.clearDirty(context);
              }

              // 清空 TOTP 运行时：明文 secret 与算码定时器一并释放（否则旧账号的密钥一直驻留到进程退出）
              this.itemsRuntime.clearAll();

              // 卡片快照也是本地缓存：账号已注销，卡片必须立即归零。
              // 漏这一步的表现是「服务卡片在服务卡上长期显示上一个账号的账号数」——卡片进程只读快照，
              // 且此后不再有登录态的刷新会走到 `FormBridge.sync`，重启也不会自愈。
              if ('undefined' !== typeof context) {
                FormBridge.sync(context, this.itemsRuntime.ids);
              }

              // 清空栈后交给统一入口跳登录页。
              // throttle: false —— 这是**显式**跳转（用户刚注销），不能被「自动跳转节流」挡掉；
              // 跳转前置的 `Dialog.closeAllAsync()` 也由 SessionGuard 统一处理，页面不要再自己 push。
              this.pages.clear();
              SessionGuard.redirect(undefined, { throttle: false });
            })

          Row() {
            Checkbox({ name: 'checkbox1', group: 'checkboxGroup' })
              .select(this.isChecked)
              .shape(CheckBoxShape.CIRCLE)

            Text($r('app.string.user_delete_page_delete_confirm'))
          }
          .onClick(() => {
            this.isChecked = !this.isChecked;
          })
          .margin({ bottom: 10 })
        }
      }
      .padding({ left: $r('app.integer.page_padding'), right: $r('app.integer.page_padding') })
    }
    .backgroundColor($r('sys.color.background_secondary'))
    .title($r('app.string.user_detail_page_delete_account'))
  }

  @Builder
  loadingDialog(content?: Resource) {
    LoadingDialogV2({
      content: content ?? $r('app.string.handling'),
    })
  }
}