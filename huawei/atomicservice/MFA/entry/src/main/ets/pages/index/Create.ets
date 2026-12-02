import { LoadingDialogV2 } from '@kit.ArkUI';
import { InputCard, InputCardItem } from '../../components/InputCard';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppPagesName, LogDomain } from '../../App';
import { Toast } from '../../infra/PromptAction';
import { Totp } from '../../api/Totp';
import { OtpAuthParams, OTPAuthURI, OtpType, Secret } from '@yansongda/otp';
import { ALGORITHM_NAMES, MAX_DIGITS, MIN_DIGITS, normalizeAlgorithm } from '../../utils/TotpParams';
import { Header } from '../../components/Header';
import { navPages } from '../../infra/NavState';

// 摘要算法下拉选项：合法域的唯一来源是 utils/TotpParams.ets（与 normalizeAlgorithm 同一份清单）
const ALGORITHM_OPTIONS: SelectOption[] = ALGORITHM_NAMES.map((name: string): SelectOption => {
  const option: SelectOption = { value: name };

  return option;
});

@Builder
export function builder() {
  CreatePage()
}

@ComponentV2
struct CreatePage {
  @Local
  private period: string = '30';
  @Local
  private digits: string = '6';
  @Local
  private algorithm: string = 'SHA1';
  @Local
  private issuer?: string = undefined;
  @Local
  private username?: string = undefined;
  @Local
  private secret?: string = undefined;
  @Local
  private secretError?: ResourceStr = '';
  private pages: NavPathStack = navPages();

  build() {
    NavDestination() {
      Column({ space: $r('app.integer.column_space') }) {
        InputCard({
          title: $r('app.string.index_page_basic_information'),
          items: [
            new InputCardItem({
              title: $r('app.string.index_page_issuer'),
              value: this.issuer,
              placeholder: $r('app.string.index_page_edit_issuer_placeholder'),
              options: { maxLength: 120 },
              callback: {
                onChange: (value) => {
                  this.issuer = value;
                }
              }
            }),
            new InputCardItem({
              title: $r('app.string.index_page_username'),
              value: this.username,
              placeholder: $r('app.string.index_page_edit_username_placeholder'),
              options: { maxLength: 120 },
              callback: {
                onChange: (value) => {
                  this.username = value;
                }
              }
            }),
          ]
        })

        InputCard({
          title: $r('app.string.index_page_config_information'),
          items: [
            new InputCardItem({
              title: $r('app.string.index_page_config_period'),
              value: this.period,
              placeholder: $r('app.string.please_input'),
              options: { type: InputType.Number },
              callback: {
                onChange: (value) => {
                  this.period = value;
                }
              }
            }),
            new InputCardItem({
              title: $r('app.string.index_page_config_digits'),
              value: this.digits,
              placeholder: $r('app.string.please_input'),
              options: { type: InputType.Number, maxLength: 1 },
              callback: {
                onChange: (value) => {
                  this.digits = value;
                }
              }
            }),
            new InputCardItem({
              title: $r('app.string.index_page_config_algorithm'),
              value: this.algorithm,
              selectOptions: ALGORITHM_OPTIONS,
              callback: {
                onChange: (value) => {
                  this.algorithm = value;
                }
              }
            }),
          ]
        })

        Column({ space: $r('app.integer.column_space') }) {
          Column({ space: $r('app.integer.column_space_smaller') }) {
            Header({ title: $r('app.string.index_create_page_secret'), textMargin: { left: 30 } })

            TextArea({
              placeholder: $r('app.string.index_page_edit_secret_placeholder'),
              text: this.secret,
            })
              .backgroundColor($r('sys.color.background_primary'))
              .minLines(3)
              .enableAutoFill(false)
              .onChange((value) => {
                this.secretError = undefined;
                this.secret = value.toUpperCase();
              })
              .inputFilter('^[A-Za-z2-7]{1,}$', () => {
                this.secretError = $r('app.string.index_create_page_secret_error');
              })

            if (this.secretError) {
              Text(this.secretError)
                .fontColor($r('sys.color.warning'))
                .textAlign(TextAlign.Start)
                .alignSelf(ItemAlign.Start)
            }
          }

          Button($r('app.string.index_create_page_create_button'))
            .width('100%')
            .margin({ bottom: 30 })
            .onClick(async () => {
              if (!this.issuer || this.issuer.trim().length === 0 || !this.username ||
                this.username.trim().length === 0 || !this.secret || this.secret.trim().length === 0) {
                Toast.show({ message: $r('app.string.index_create_page_info_error') });

                return;
              }

              // @yansongda/otp 2.0.0 起 otpauth label 的 account 必须非空且不含冒号：
              // 用户名含冒号会被 encodeURIComponent 编码成 %3A，而库把 label 里的 %3A 当作分隔符，
              // 产出的二维码无法再被导入（与微信端同一约束），故提交前拦截
              if (this.username.includes(':')) {
                Toast.show({ message: $r('app.string.index_username_colon_error') });

                return;
              }

              const period = Number(this.period);

              if (!Number.isInteger(period) || period <= 0) {
                Toast.show({ message: $r('app.string.index_create_page_period_error') });

                return;
              }

              const digits = Number(this.digits);

              if (!Number.isInteger(digits) || digits < MIN_DIGITS || digits > MAX_DIGITS) {
                Toast.show({ message: $r('app.string.index_create_page_digits_error') });

                return;
              }

              const algorithm = this.algorithm;
              // strict 模式要求规范化后仍是规范 Base32（尾长 ∈ {0,2,4,5,7} 且填充位为 0），
              // 否则抛 INVALID_BASE32_PADDING —— 后端会把非规范密钥解码后重新编码入库
              // （GGG 会被静默截断成 GE），这里必须提前拦住
              let secret: string;

              try {
                secret = Secret.fromBase32(this.secret, { strict: true }).toBase32();
              } catch (e) {
                hilog.warn(LogDomain.PAGES, AppPagesName.INDEX_CREATE, '密钥格式不合法: %{public}s',
                  JSON.stringify(e));

                Toast.show({ message: $r('app.string.index_create_page_secret_format_error') });

                return;
              }

              // URI 只由库的 build 生成（与扫码路径的 OTPAuthURI.parse/build 同一份实现）。
              // 手拼字符串不受「label 分隔符 / 百分号编码 / 参数顺序」的规范化保证，
              // 产出的二维码可能无法再被导入（#219 修的正是这类问题）。
              let uri: string;

              try {
                const params: OtpAuthParams = {
                  type: OtpType.TOTP,
                  secret: secret,
                  algorithm: normalizeAlgorithm(algorithm),
                  digits: digits,
                  period: period,
                  issuer: this.issuer,
                  account: this.username,
                };

                uri = OTPAuthURI.build(params);
              } catch (e) {
                hilog.warn(LogDomain.PAGES, AppPagesName.INDEX_CREATE, '生成 otpauth 链接失败: %{public}s',
                  JSON.stringify(e));

                Toast.show({ message: $r('app.string.index_create_page_info_error') });

                return;
              }

              hilog.info(LogDomain.PAGES, AppPagesName.INDEX_CREATE, '新建: %{private}s', uri);

              try {
                await Toast.execute(
                  () => Totp.create(uri),
                  () => this.loadingDialog(),
                  $r('app.string.operation_success'),
                );

                this.pages.pop();
              } catch (e) {
                hilog.warn(LogDomain.PAGES, AppPagesName.INDEX_CREATE, '新建 TOTP 失败: %{public}s',
                  JSON.stringify(e));
              }
            })
        }
        .padding({ left: $r('app.integer.page_padding'), right: $r('app.integer.page_padding') })
      }
    }
    .backgroundColor($r('sys.color.background_secondary'))
    .title($r('app.string.index_create_page_title'))
  }

  @Builder
  loadingDialog(content?: Resource) {
    LoadingDialogV2({
      content: content ?? $r('app.string.handling'),
    })
  }
}