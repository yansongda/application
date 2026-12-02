import { authentication } from '@kit.AccountKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { App, LogDomain } from '../App';
import { AccessToken } from '../api/AccessToken';
import { Context } from '@kit.AbilityKit';
import { AuthExpiredError } from '../utils/Errors';
import { AuthSnapshot, computeAuthState } from '../utils/AuthStatePolicy';
import { State } from '../types/Session';

// 登录态（持久化 + 网络动作）。
//
// 注意 `@ObservedV2` / `@Trace`：这是 **PersistenceV2 的持久化要求**（类要 @ObservedV2、持久化字段要 @Trace），
// 不是给 UI 订阅用的——当前没有任何 `build()` 读这里的数据。删掉它们会让 token 不再落盘（每次冷启动都要重新登录）。
// 两条华为账号链路（凭证授权 / 登录）的动作名：同时用作日志前缀与用户文案，
// 合并到一处避免「授权失败」与「登录失败」互相串用。
const ACTION_AUTHORIZE: string = '华为账号授权';
const ACTION_LOGIN: string = '华为账号登录';

@ObservedV2
export class Authorization {
  @Trace
  private _accessToken: string | undefined;

  public get accessToken(): string | undefined {
    return this._accessToken;
  }

  @Trace
  private _refreshToken: string | undefined;

  public get refreshToken(): string | undefined {
    return this._refreshToken;
  }

  @Trace
  private _expiredAt: Date | undefined;

  // 华为账号请求的公共执行出口：取消 / 指纹校验失败 / 网络异常等原因都只留一条日志、
  // 一句可展示文案。两个入口（授权 / 登录）的差异只在「怎么建请求」，异常与校验必须完全一致，
  // 否则会出现「登录链路能拦下 state 不一致、授权链路漏掉」这类不对称缺陷。
  private static async request<R>(action: string, task: () => Promise<R>): Promise<R> {
    try {
      return await task();
    } catch (error) {
      // 元服务虽要求已登录，但仍可能因 App 指纹校验失败、网络异常、用户取消等原因抛错
      hilog.error(LogDomain.MODELS, 'models/auth', '%{public}s失败: %{public}s', action, JSON.stringify(error));

      throw new Error(`${action}失败，请重试`);
    }
  }

  // 凭证的公共校验：state 回环比对（防串会话）+ data 判空（否则后续会拿着 undefined 继续走）。
  // 返回同一个 data 并收窄为非空，调用方不必再判一次（"code === 0 不等于 data 可用"）。
  private static checked<D>(action: string, expectedState: string, actualState: string | undefined,
    data: D | undefined | null): D {
    if (actualState && expectedState !== actualState) {
      hilog.error(LogDomain.MODELS, 'models/auth', '%{public}s失败(state 不一致): %{public}s != %{public}s', action,
        actualState, expectedState);

      throw new Error(`${action}失败，请重试`);
    }

    if ('undefined' === typeof data || null === data) {
      hilog.error(LogDomain.MODELS, 'models/auth', '%{public}s未返回凭证信息', action);

      throw new Error(`${action}失败，请重试`);
    }

    return data;
  }

  static async authenticateWithHuaweiID(scopes?: string[],
    context?: Context): Promise<authentication.AuthorizationWithHuaweiIDCredential> {
    const request =
      new authentication.HuaweiIDProvider().createAuthorizationWithHuaweiIDRequest();

    request.scopes = scopes;
    request.forceAuthorization = true;
    request.supportAtomicService = true;

    const state: string = util.generateRandomUUID();

    request.state = state;

    const response: authentication.AuthorizationWithHuaweiIDResponse =
      await Authorization.request<authentication.AuthorizationWithHuaweiIDResponse>(ACTION_AUTHORIZE,
        (): Promise<authentication.AuthorizationWithHuaweiIDResponse> =>
          new authentication.AuthenticationController(context).executeRequest(request));

    return Authorization.checked<authentication.AuthorizationWithHuaweiIDCredential>(ACTION_AUTHORIZE, state,
      response.state, response.data);
  }

  static async loginWithHuaweiID(): Promise<authentication.LoginWithHuaweiIDCredential> {
    const request = new authentication.HuaweiIDProvider().createLoginWithHuaweiIDRequest();

    request.forceLogin = false;

    const state: string = util.generateRandomUUID();

    request.state = state;

    const response: authentication.LoginWithHuaweiIDResponse =
      await Authorization.request<authentication.LoginWithHuaweiIDResponse>(ACTION_LOGIN,
        (): Promise<authentication.LoginWithHuaweiIDResponse> =>
          new authentication.AuthenticationController().executeRequest(request));

    return Authorization.checked<authentication.LoginWithHuaweiIDCredential>(ACTION_LOGIN, state, response.state,
      response.data);
  }

  state(): State {
    return computeAuthState(this.snapshot(), Date.now());
  }

  // 统一认证入口：调用方只声明「目标状态」，不再自己写 refresh → login 的降级分支。
  // - NORMAL：空操作
  // - NEED_REFRESH 且本地有 refresh_token：先刷新；只有 refresh_token 本身失效（AuthExpiredError）才降级完整登录，
  //   网络 / 服务端错误直接抛给页面重试（不强制拉起华为账号授权）
  // - 其余（EMPTY_AUTHORIZATION / REFRESH_TOKEN_EXPIRED / NEED_REFRESH 但本地无 refresh_token）：完整登录
  //   最后一个分支不能漏：强制 NEED_REFRESH（拦截器按响应码给的）遇到本地刚 clear 过 token 时，
  //   refresh 必然失败，若还 rethrow 给页面，用户点重试会永远停在登录页、走不到 login()。
  //   `REFRESH_TOKEN_EXPIRED` 只由拦截器（1005/1006）给出，即 refresh_token 已确定失效，直接完整登录，
  //   不再拿它去试 refresh（那一轮请求注定失败）。
  //
  // **只应由登录页调用**：这个方法会走 `login()`，也就是会拉起华为账号授权。
  // 非登录页（首页静默续期等）请用 `refreshOnly()`，否则「token 失效」会在两个页面各触发一次完整登录。
  async ensure(target?: State): Promise<void> {
    const state: State = 'undefined' === typeof target ? this.state() : target;

    if (State.NORMAL === state) {
      return;
    }

    if (State.NEED_REFRESH === state && 'undefined' !== typeof this.refreshToken) {
      try {
        await this.refresh(this.refreshToken);

        return;
      } catch (e) {
        const error: Error = e as Error;

        if (!(error instanceof AuthExpiredError)) {
          throw error;
        }

        // refresh_token 失效：降级为完整登录
      }
    }

    await this.login();
  }

  // 只续期，不做交互式登录：供**非登录页**使用（首页 `onActive` 静默续期）。
  // - refresh_token 缺失 / 失效：抛 AuthExpiredError，由 SessionGuard 负责跳登录页；
  // - 网络 / 服务端错误：原样抛给调用方，由调用方决定是否重试（绝不在这里拉起华为账号授权）。
  async refreshOnly(): Promise<void> {
    await this.refresh(this.refreshToken);
  }

  async login(): Promise<Authorization> {
    const credential = await Authorization.loginWithHuaweiID();

    hilog.info(LogDomain.MODELS, 'models/auth', '认证信息, credential: %{private}s',
      JSON.stringify(credential));

    if ('undefined' === typeof credential) {
      hilog.error(LogDomain.MODELS, 'models/auth', '获取到的认证信息为空');

      return Promise.reject(new Error('华为账号授权失败，请重试'));
    }

    const code: string | undefined = credential?.authorizationCode;

    if ('undefined' === typeof code || 0 === code.length) {
      hilog.error(LogDomain.MODELS, 'models/auth', '华为账号授权未返回 authorizationCode');

      return Promise.reject(new Error('华为账号授权失败，请重试'));
    }

    const response = await AccessToken.login(App.clientId, code);

    this.apply(response.access_token, response.refresh_token, response.expired_in);

    return this;
  }

  async refresh(refreshToken?: string): Promise<Authorization> {
    if ('undefined' === typeof refreshToken) {
      hilog.error(LogDomain.MODELS, 'models/auth', '传递的 refresh_token 参数错误');

      // 本地已无 refresh_token，属「认证失效」而非业务错误：用 AuthExpiredError，
      // `ensure()` 据此降级为完整登录（用它当普通 HttpError 会让调用方停在失败重试上）。
      return Promise.reject(new AuthExpiredError('登录状态已失效，请重新登录'));
    }

    const response = await AccessToken.loginRefresh(App.clientId, refreshToken);

    this.apply(response.access_token, response.refresh_token, response.expired_in);

    return this;
  }

  clear(): void {
    this._accessToken = undefined;
    this._refreshToken = undefined;
    this._expiredAt = undefined;
  }

  // 判定用的快照：只读，纯数据，供 `AuthStatePolicy` 使用
  private snapshot(): AuthSnapshot {
    // PersistenceV2 的持久化是 JSON 往返：`Date` 字段冷启动后可能已经是字符串，
    // 直接调 `getTime()` 会在冷启动时抛异常（登录态判定整体挂掉）。统一走字符串 → Date 归一。
    const expiredAtMs: number | undefined = 'undefined' === typeof this._expiredAt
      ? undefined
      : new Date(this._expiredAt.toString()).getTime();

    return { accessToken: this._accessToken, refreshToken: this._refreshToken, expiredAtMs: expiredAtMs };
  }

  // 落库的唯一入口：login / refresh 两条路径必须写同一组字段，
  // 否则会出现「有 access_token 没有 expiredAt」这种让 `state()` 退化成 EMPTY 的半登录态
  private apply(accessToken: string, refreshToken: string, expiredIn: number): void {
    this._accessToken = accessToken;
    this._refreshToken = refreshToken;
    this._expiredAt = new Date(Date.now() + expiredIn * 1000);
  }
}
