// HTTP 基础设施（纯网络层）：只负责 axios 配置、日志、错误归一。
//
// 本层**不 import** 模型 / 导航 / 提示等 UI 模块：
// - token 由启动期注入的 provider 提供（`configureHttp`）；
// - 认证失效只通过 `authExpired` 回调通知（由 `SessionGuard` 决定跳不跳登录页）。
// 这样网络层可以脱离 UI 复用 / 单测，也消除了 `Http ⇄ Nav/Models` 的循环依赖。
import axios, { AxiosError, AxiosResponse, InternalAxiosRequestConfig } from '@ohos/axios';
import { App, AppEnv, HttpDomain, LogDomain } from '../App';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AuthExpiredError, HttpError } from '../utils/Errors';
import { stringOf } from './Resource';
import { State } from '../types/Session';

export interface HttpAuthHooks {
  // 每次请求前取当前 access_token；无登录态返回 undefined
  token: () => string | undefined;
  // 认证失效（1000/1001/1002/1004/1005/1006）；由启动期注入，Http 不直接跳页面
  authExpired: (state: State) => void;
}

let _tokenProvider: (() => string | undefined) | undefined = undefined;
let _authExpiredHandler: ((state: State) => void) | undefined = undefined;

// 启动期（EntryAbility）注入一次；重复调用以最后一次为准
export const configureHttp = (hooks: HttpAuthHooks): void => {
  _tokenProvider = hooks.token;
  _authExpiredHandler = hooks.authExpired;
};

// 认证失效码：拦截器统一 reject 成 AuthExpiredError，业务层据此跳过「重试弹窗」
const CODE_REFRESH_EXPIRED: number[] = [1005, 1006];
const CODE_TOKEN_EXPIRED: number[] = [1000, 1001, 1002, 1004];

// 超时与其它网络错误分开提示：后端慢 / 网络差时用户能区分「超时」与「服务器错误」
const isTimeout = (e: AxiosError): boolean => {
  const code: string = e.code ?? '';
  const message: string = e.message ?? '';

  return 'ECONNABORTED' === code || 'ETIMEDOUT' === code || message.toLowerCase().includes('timeout');
};

// 从响应体里读出后端信封（`{ code, message, data? }`）；读不出就返回 undefined。
//
// 为什么不能直接写 `response.data.code`：网关 / 反向代理 / 路由错误页会返回 HTML 或空 body，
// 此时 `response.data` 是 string 或 null——对 null 取属性会抛 TypeError，用户看到的是
// 「Cannot read property code of null」而不是「服务器响应异常」，排查时也会被误导。
// 拦截器只负责「能不能读出一个业务码」，读不到就原样放行，形状判定统一交给
// `api/request.ets#ensureEnvelope`（那才是「响应体是否合规」的唯一入口）。
const envelopeOf = (response: AxiosResponse): Response<Object> | undefined => {
  const body: Response<Object> | null | undefined = response.data as Response<Object> | null | undefined;

  if ('undefined' === typeof body || null === body || 'number' !== typeof body.code) {
    return undefined;
  }

  return body;
};

const notifyAuthExpired = (state: State): void => {
  if ('undefined' === typeof _authExpiredHandler) {
    return;
  }

  try {
    _authExpiredHandler(state);
  } catch (e) {
    hilog.error(LogDomain.UTILS, 'utils/http', '认证失效回调执行失败: %{public}s', JSON.stringify(e));
  }
};

const url = (): string => {
  const env = App.env;

  if (AppEnv.TEST === env) {
    return HttpDomain.TEST;
  }

  return HttpDomain.PROD;
};

const http = axios.create();

http.defaults.baseURL = url();
http.defaults.timeout = 5000;
http.defaults.headers.common['Author'] = 'yansongda <me@yansongda.cn>';
http.defaults.headers.common['User-Agent'] = 'yansongda/atomicservice/MFA-v' + App.version + '-' + App.env;
http.defaults.headers.post['Content-Type'] = 'application/json';

http.interceptors.request.use((config: InternalAxiosRequestConfig) => {
  const token: string | undefined = 'undefined' === typeof _tokenProvider ? undefined : _tokenProvider();

  if ('undefined' !== typeof token && token.length > 0) {
    config.headers['Authorization'] = token;
  }

  // headers/请求体可能含 access token 等敏感信息，统一用 %{private}s 输出，避免落到日志
  hilog.info(LogDomain.UTILS, 'utils/http',
    '发送 http 请求，url: %{private}s, method: %{private}s, headers: %{private}s, request body: %{private}s', config.url,
    config.method,
    JSON.stringify(config.headers), JSON.stringify(config.data));

  return config;
}, (e: AxiosError) => {
  hilog.error(LogDomain.UTILS, 'utils/http',
    '发送 http 请求失败，message: %{private}s, url: %{private}s, method: %{private}s, headers: %{private}s, request body: %{private}s',
    e.message,
    e.config?.url, e.config?.method, JSON.stringify(e.config?.headers), JSON.stringify(e.config?.data));

  const message: string = stringOf(
    isTimeout(e) ? $r('app.string.error_http_timeout') : $r('app.string.error_http_request_failed'),
    '网络错误，请检查网络状态');

  return Promise.reject(new HttpError(message));
});

http.interceptors.response.use((response: AxiosResponse) => {
  hilog.info(LogDomain.UTILS, 'utils/http',
    '接收 http 请求响应，url: %{private}s, method: %{private}s, response body: %{private}s, time: %{private}s',
    response.config.url,
    response.config.method, JSON.stringify(response.data), JSON.stringify(response.performanceTiming));

  const body: Response<Object> | undefined = envelopeOf(response);

  // 形状不是后端信封：交给 `api/request.ets` 报「服务器响应异常」（这里不猜原因、不留假业务码）
  if ('undefined' === typeof body) {
    return response;
  }

  // refresh_token 过期
  if (CODE_REFRESH_EXPIRED.includes(body.code)) {
    notifyAuthExpired(State.REFRESH_TOKEN_EXPIRED);

    return Promise.reject(new AuthExpiredError(body.message ?? '登录状态已失效，请重新登录', body.code));
  }

  // token 过期
  if (CODE_TOKEN_EXPIRED.includes(body.code)) {
    notifyAuthExpired(State.NEED_REFRESH);

    return Promise.reject(new AuthExpiredError(body.message ?? '登录状态已失效，请重新登录', body.code));
  }

  return response;
}, (e: AxiosError) => {
  hilog.error(LogDomain.UTILS, 'utils/http',
    '接收 http 请求失败，code: %{private}s, message: %{private}s, url: %{private}s, method: %{private}s, request body: %{private}s, response body: %{private}s',
    e.code, e.message, e.config?.url, e.config?.method, JSON.stringify(e.config?.data), JSON.stringify(e.response?.data)
  );

  const message: string = stringOf(
    isTimeout(e) ? $r('app.string.error_http_timeout') : $r('app.string.error_http_response_failed'),
    '服务器响应错误，请重试或联系我们');

  return Promise.reject(new HttpError(message));
});

export interface Response<T> {
  code: number,
  message: string,
  data?: T,
}

export default http;
