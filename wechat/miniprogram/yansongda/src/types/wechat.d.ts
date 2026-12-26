export interface AppOnUnhandledRejection {
  /** 被拒绝的 Promise 对象 */
  // biome-ignore lint: 微信的提示，不改变
  promise: Promise<any>;
  /** 拒绝原因，一般是一个 Error 对象 */
  reason: Error | string;
}

export interface Tap<T, D> {
  type: string;
  currentTarget: {
    id: string;
    dataset: T;
  };
  target: {
    id: string;
    dataset: D;
  };
}

export interface WxGetUpdateManagerOnCheckForUpdateResult {
  hasUpdate: boolean;
}
