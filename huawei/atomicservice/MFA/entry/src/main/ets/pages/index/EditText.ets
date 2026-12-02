import { KeyboardAvoidMode, LoadingDialogV2 } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Totp } from '../../api/Totp';
import { AppPagesName, LogDomain } from '../../App';
import { IInfoCardJumpResult } from '../../components/InfoCard';
import { ItemRuntime } from '../../models/totp/ItemRuntime';
import { EditTextParams } from '../../types/EditText';
import { Toast } from '../../utils/PromptAction';
import { stringOf } from '../../utils/Resource';
import { Store } from '../../utils/Store';
import { navPages } from '../../utils/NavState';

@Builder
export function builder() {
  EditTextPage()
}

// 发行方 / 用户名编辑共用页：由 isIssuer 切换标题、占位符与提交字段。
// 调用方按各自路由名 pushPathByName，参数为 EditTextParams（条目 id + 编辑模式，见 types/EditText.ets）。
@ComponentV2
struct EditTextPage {
  // 聚焦态：聚焦时标题收进导航栏（小标题），未聚焦时在页面内显示大标题。
  // 原实现用 `title` 字段同时承担「文案」与「是否聚焦」两个语义（focus 置值、blur 置 undefined，
  // 再由 `if (!this.title)` 决定是否显示大标题），读起来像 bug
  @Local
  private isFocused: boolean = false;
  @Local
  private draft: string = '';
  private isIssuer: boolean = true;
  private pages: NavPathStack = navPages();
  private runtime: ItemRuntime | undefined = undefined;

  aboutToAppear(): void {
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
  }

  build() {
    NavDestination() {
      Flex({ direction: FlexDirection.Column }) {
        Column({ space: $r('app.integer.column_space_biggest') }) {
          if (!this.isFocused) {
            Text(this.pageTitle())
              .fontWeight(FontWeight.Bold)
              .fontSize($r('app.float.title_font_size'))
              .align(Alignment.Center)
          }

          TextInput({
            placeholder: this.placeholder(),
            text: this.draft
          })
            .defaultFocus(true)
            .onChange((value: string): void => {
              this.draft = value;
            })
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
            .margin({ bottom: $r('app.integer.page_margin_smaller') })
            .onClick(async () => {
              await this.submit();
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
    .onReady((context: NavDestinationContext) => {
      const params = context.pathInfo.param as EditTextParams | undefined;

      if ('undefined' === typeof params) {
        return;
      }

      // 路由参数只带 id：从 ItemsRuntime 取**同一个**运行时实例（不复制，理由见 types/EditText.ets）
      this.runtime = Store.itemsRuntime().get(params.id);
      this.isIssuer = params.isIssuer;
      this.draft = this.currentValue();
    })
    .onWillHide(() => {
      this.runtime = undefined;
    });
  }

  @Builder
  loadingDialog() {
    LoadingDialogV2({
      content: $r('app.string.handling'),
    })
  }

  @Builder
  titleBuilder() {
    Row() {
      Text(this.isFocused ? this.pageTitle() : '')
        .fontWeight(FontWeight.Bold)
        .fontSize($r('app.float.subtitle_font_size'))
        .margin({ left: 10 })
    }
    .width('100%')
    .height('100%')
    .alignItems(VerticalAlign.Center)
  }

  private pageTitle(): Resource {
    return this.isIssuer ? $r('app.string.index_edit_issuer_page_title') :
      $r('app.string.index_edit_username_page_title');
  }

  private placeholder(): Resource {
    return this.isIssuer ? $r('app.string.index_page_edit_issuer_placeholder') :
      $r('app.string.index_page_edit_username_placeholder');
  }

  // 编辑初值来自路由参数中的运行时对象
  private currentValue(): string {
    return (this.isIssuer ? this.runtime?.issuer : this.runtime?.username) ?? '';
  }

  private logPage(): AppPagesName {
    return this.isIssuer ? AppPagesName.INDEX_EDIT_ISSUER : AppPagesName.INDEX_EDIT_USERNAME;
  }

  // 空输入时回退到默认文案（走 string 资源，避免在代码里硬编码中文）
  private fallbackValue(): string {
    return stringOf(this.isIssuer ? $r('app.string.index_edit_issuer_unknown') :
      $r('app.string.index_edit_username_unknown'));
  }

  private async submit(): Promise<void> {
    const id = this.runtime?.id ?? 'unknown';
    // 输入为空时回退到默认文案，避免把空值提交给服务端
    const value = this.draft.length > 0 ? this.draft : this.fallbackValue();

    // 用户名是 otpauth label 的 account 来源：含冒号会产出无法再导入的二维码
    // （@yansongda/otp 2.0.0 把 label 里的 %3A 当作分隔符），与手动创建页保持同一约束；
    // 发行方只进 query 参数，不受此限
    if (!this.isIssuer && value.includes(':')) {
      Toast.show({ message: $r('app.string.index_username_colon_error') });

      return;
    }

    hilog.info(LogDomain.PAGES, this.logPage(), '修改后的值: %{public}s', value);

    try {
      await Toast.execute(
        () => this.isIssuer ? Totp.editIssuer(id, value) : Totp.editUsername(id, value),
        () => this.loadingDialog(),
        $r('app.string.operation_success'),
      );

      this.pages.pop({ value: value } as IInfoCardJumpResult);
    } catch (e) {
      hilog.warn(LogDomain.PAGES, this.logPage(), '修改失败: %{public}s', JSON.stringify(e));
    }
  }
}
