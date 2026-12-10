import { bundleManager } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import BuildProfile from 'entry/BuildProfile';

export enum LogDomain {
  ABILITY = 0,

  UTILS = 1,

  MODELS = 2,

  PAGES = 3,

  FORM = 4,
}

export enum HttpDomain {
  TEST = 'https://application.test.yanda.net.cn',

  PROD = 'https://application.yanda.net.cn',
}

export enum AppEnv {
  TEST = 'test',

  PROD = 'prod',
}

export enum AppPagesName {
  LOGIN = 'login',
  HOME = 'home',
  INDEX = 'index',
  INDEX_CREATE = 'index/create',
  INDEX_DETAIL = 'index/detail',
  INDEX_EDIT_ISSUER = 'index/edit/issuer',
  INDEX_EDIT_USERNAME = 'index/edit/username',
  INDEX_EDIT_TAG = 'index/edit/tag',
  USER_DETAIL = 'user/detail',
  USER_DELETE = 'user/delete',
  USER_EDIT_SLOGAN = 'user/edit/slogan',
  USER_BACKUP = 'user/backup',
  HELP = 'help',
}

export class App {
  private static _clientId: string | undefined;

  static get clientId(): string {
    if ('undefined' !== typeof App._clientId) {
      return App._clientId;
    }

    const clientId = App.getMetadata('client_id');

    // 缺失时 fail-fast：空 clientId 会把「应用配置错误」变成后端的一次参数异常
    //（third_id 为空），现象是「登录页反复失败」且日志里看不出根因。
    // 这条路径只在 metadata 配置丢失（打包 / 合并清单出错）时才会走到。
    if ('undefined' === typeof clientId || 0 === clientId.length) {
      hilog.error(LogDomain.UTILS, 'utils/app', 'metadata 中不存在 client_id');

      throw new Error('应用配置异常，请重新安装后重试');
    }

    App._clientId = clientId;

    return clientId;
  }

  // 版本号来自编译期生成的 BuildProfile（构建时取 app.json5 / product 配置），无需运行时同步绑定
  static get version(): string {
    return BuildProfile.VERSION_NAME;
  }

  // 环境地址由构建模式在编译期注入：debug/test -> test，release -> prod
  // 见工程级 build-profile.json5 的 buildModeSet[].buildOption.arkOptions.buildProfileFields.ENV
  static get env(): AppEnv {
    // BuildProfile.ENV 是编译期字面量类型（如 'prod'），必须先赋给 string 再比较；
    // 否则 release 构建会报：This comparison appears to be unintentional because the types '"prod"' and 'AppEnv.TEST' have no overlap
    const env: string = BuildProfile.ENV;

    return env === AppEnv.TEST ? AppEnv.TEST : AppEnv.PROD;
  }

  static getMetadata(name: string, module?: string): string | undefined {
    if (typeof module === 'undefined') {
      module = 'entry';
    }

    const bundleInfo: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(
      bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION |
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_METADATA
    );

    // 未申请 GET_BUNDLE_INFO_WITH_METADATA / 系统裁剪时该字段可能缺失（d.ts 声明为非可选，
    // 但运行时并不保证），缺失时直接对 undefined 调 `.find` 会在启动期抛 TypeError
    const metadataArray: Array<bundleManager.ModuleMetadata> | undefined = bundleInfo.appInfo.metadataArray;

    if ('undefined' === typeof metadataArray) {
      hilog.warn(LogDomain.UTILS, 'utils/app', 'bundleInfo 未返回 metadataArray');

      return undefined;
    }

    hilog.info(LogDomain.UTILS, 'utils/app', 'metadata 获取信息: %{public}s', JSON.stringify(metadataArray));

    return metadataArray
      .find((item: bundleManager.ModuleMetadata): boolean => item.moduleName === module)?.metadata
      .find((metadata: bundleManager.Metadata): boolean => metadata.name === name)?.value;
  }
}
