// 宿主 Context 的唯一获取入口。
//
// `getUIContext().getHostContext()` 原本在 13 处被调用，每处都要写一遍「取值 + 判空 + 记日志」
// 三行样板，日志文案还各不相同。统一到这里后，调用方只关心「拿到了就继续，拿不到就跳过」。
//
// 拿不到 Context 属于极早期（页面 UIContext 还没挂上宿主）或预览器场景，
// 能力调用跳过即可，不应中断业务分支（弹窗 / preferences / 文件通道都会各自降级）。
import { common } from '@kit.AbilityKit';
import { AppStorageV2, UIContext } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LogDomain } from '../App';

// 主窗口 UIContext：由 EntryAbility.onWindowStageCreate 注册一次；
// 早于注册的调用方（弹窗门面）读到 undefined 时按「跳过本次弹窗」处理
export function bindUIContext(ui: UIContext): void {
  AppStorageV2.connect(UIContext, () => ui);
}

export function uiContext(): UIContext | undefined {
  return AppStorageV2.connect(UIContext);
}

// tag 只用于日志定位：传当前调用点的语义名（如 'toggle_screen_protect'），便于排查
export function hostContext(ui: UIContext, tag: string): common.Context | undefined {
  const context: common.Context | undefined = ui.getHostContext();

  if ('undefined' === typeof context) {
    hilog.warn(LogDomain.UTILS, 'utils/context', 'context_undefined: %{public}s', tag);

    return undefined;
  }

  return context;
}
