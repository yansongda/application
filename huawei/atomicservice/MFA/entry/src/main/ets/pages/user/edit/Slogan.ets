import { Toast } from '../../../utils/PromptAction';
import { KeyboardAvoidMode, LoadingDialogV2 } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppPagesName, LogDomain } from '../../../App';
import { User as UserApi } from '../../../api/User';
import { User } from '../../../models/User';
import { IInfoCardJumpResult } from '../../../components/InfoCard';
import { Store } from '../../../utils/Store';
import { navPages } from '../../../utils/NavState';

@Builder
export function builder() {
  SloganPage()
}

@ComponentV2
struct SloganPage {
  // 聚焦态（与发行方/用户名编辑页同一口径）：聚焦时标题收进导航栏，未聚焦时页面内显示大标题
  @Local
  private isFocused: boolean = false;
  @Local
  private slogan: string = '';
  private pages: NavPathStack = navPages();
  private user: User = Store.user();

  aboutToAppear(): void {
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);

    // 本地暂存输入值，避免双向绑定直接修改持久化模型
    this.slogan = this.user.config.slogan ?? '';
  }

  build() {
    NavDestination() {
      Flex({ direction: FlexDirection.Column }) {
        Column({ space: $r('app.integer.column_space_biggest') }) {
          if (!this.isFocused) {
            Text($r('app.string.user_detail_edit_slogan_page_title'))
              .fontWeight(FontWeight.Bold)
              .fontSize(30)
              .align(Alignment.Center)
          }

          TextInput({
            placeholder: $r('app.string.user_detail_edit_slogan_page_placeholder'),
            text: this.slogan,
          })
            .defaultFocus(true)
            .onFocus(() => {
              this.isFocused = true;
            })
            .onBlur(() => {
              this.isFocused = false;
            })
        }

        Flex({ direction: FlexDirection.ColumnReverse }) {
          Button($r('app.string.ok'))
            .width('100%')
            .margin({ bottom: 30 })
            .onClick(async () => {
              hilog.info(LogDomain.PAGES, AppPagesName.USER_EDIT_SLOGAN, '修改后的值: %{public}s',
                this.slogan);

              try {
                await Toast.execute(
                  () => UserApi.editSlogan(this.slogan),
                  () => this.loadingDialog(),
                  $r('app.string.operation_success'),
                );

                // 仅在保存成功后写入持久化模型
                this.user.config.slogan = this.slogan;

                this.pages.pop({ value: this.slogan } as IInfoCardJumpResult);
              } catch (e) {
                hilog.warn(LogDomain.PAGES, AppPagesName.USER_EDIT_SLOGAN, '修改 Slogan 失败: %{public}s',
                  JSON.stringify(e));
              }
            })
        }
      }
      .margin({ top: $r('app.integer.page_margin_smaller') })
      .padding({ left: $r('app.integer.page_padding'), right: $r('app.integer.page_padding') })
    }
    .mode(NavDestinationMode.DIALOG)
    .systemTransition(NavigationSystemTransitionType.SLIDE_RIGHT)
    .backgroundColor($r('sys.color.background_secondary'))
    .title(this.titleBuilder())
  }

  @Builder
  titleBuilder() {
    Row() {
      Text(this.isFocused ? $r('app.string.user_detail_edit_slogan_page_title') : '')
        .fontWeight(FontWeight.Bold)
        .fontSize(20)
        .margin({ left: 10 })
    }
    .width('100%')
    .height('100%')
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  loadingDialog(content?: Resource) {
    LoadingDialogV2({
      content: content ?? $r('app.string.handling'),
    })
  }
}