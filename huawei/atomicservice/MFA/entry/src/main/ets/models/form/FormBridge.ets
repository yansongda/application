// 卡片数据桥接（单一入口）：装配绑定数据 / 主动推送 / 账号数快照，主应用与 FormExtensionAbility 共用。
// 卡内只注入字符串（跨进程数据只能以字符串传递），且不得出现密钥 / 验证码。
//
// 注入契约：卡片用状态管理 V2，注入字段按「变量名」匹配 pages/form/Form2x2.ets 的 @Local 变量，
// 故下面常量必须与那侧变量名逐字一致；写错不会编译报错，只会静默不刷新。
// 空态不单独注入标记字段，卡片侧以 count == '0' 推导。
import { Context } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { formBindingData, formProvider } from '@kit.FormKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LogDomain } from '../../App';
import { KEY_FORM_ID_PREFIX, KEY_FORM_SNAPSHOT, Prefs, PrefsInstance, PrefsPolicy } from '../../infra/Prefs';

// formProvider.updateForm 错误码：要操作的卡片 ID 不存在（本地残留了已失效的 formId）
const ERR_FORM_ID_NOT_EXIST: number = 16501001;

// 注入字段名（= 卡片侧 @Local 变量名）
export const FORM_FIELD_COUNT: string = 'count';

export class FormBridge {
  // 装配卡片绑定数据：onAddForm / onUpdateForm / 主应用主动推送共用同一份口径
  static bindingData(snap: SnapshotData): formBindingData.FormBindingData {
    const data: Record<string, string> = {};

    data[FORM_FIELD_COUNT] = String(snap.count);

    hilog.info(LogDomain.MODELS, 'models/form/FormBridge', '装配卡片数据: count=%{public}s',
      data[FORM_FIELD_COUNT]);

    return formBindingData.createFormBindingData(data);
  }

  // 账号列表变化后：写快照并推送全部已添加卡片。
  // 账号数未变时直接跳过：卡片只渲染 `count`，重复写盘 + 跨进程推送拿不到任何新信息，
  // 而这条链会被「下拉刷新 / 每次 onActive 静默刷新」反复触发。
  static sync(context: Context, ids: string[]): void {
    hilog.info(LogDomain.MODELS, 'models/form/FormBridge', '卡片同步: 账号数=%{public}d', ids.length);

    if (!Snapshot.writeIfChanged(context, ids.length)) {
      hilog.info(LogDomain.MODELS, 'models/form/FormBridge', '卡片同步跳过: 账号数未变 count=%{public}d', ids.length);

      return;
    }

    FormBridge.push(context);
  }

  // 主动推送最新快照；formIds 缺省时推送所有已添加卡片；失败仅记日志，不打断主流程。
  // 系统侧已不存在该卡片（16501001）时清理本地 formId，避免每次启动/刷新重复失败。
  static push(context: Context, formIds?: string[]): void {
    const formTargets: string[] = formIds ?? Snapshot.listFormIds(context);

    // 便于排查「卡片不刷新」：目标为空说明 formId 没读到（跨进程缓存 / 卡片未添加）
    hilog.info(LogDomain.MODELS, 'models/form/FormBridge', '卡片推送: 目标数=%{public}d, targets=%{public}s',
      formTargets.length, JSON.stringify(formTargets));

    if (formTargets.length <= 0) {
      return;
    }

    const data: formBindingData.FormBindingData = FormBridge.bindingData(Snapshot.read(context));

    formTargets.forEach((formId: string): void => {
      formProvider.updateForm(formId, data).then(() => {
        hilog.info(LogDomain.MODELS, 'models/form/FormBridge', '卡片推送成功: formId=%{public}s', formId);
      }).catch((e: BusinessError) => {
        // 16501001 = 要操作的卡片 ID 不存在：常见于卡片被移除但 onRemoveForm 未回调、
        // 调试替换安装或卡片名变更后旧 formId 失效；属陈旧数据，清理后不再重试
        if (e.code === ERR_FORM_ID_NOT_EXIST) {
          Snapshot.removeFormId(context, formId);
          hilog.warn(LogDomain.MODELS, 'models/form/FormBridge',
            '卡片已不存在，已清理 formId: formId=%{public}s', formId);

          return;
        }

        hilog.error(LogDomain.MODELS, 'models/form/FormBridge', '卡片推送失败: formId=%{public}s, err=%{public}s',
          formId, JSON.stringify(e));
      });
    });
  }
}

// ── 账号数快照（单库 preferences `mfa` 的 `form.snapshot` / `form.id.<formId>`）──
// 主应用只写账号数，卡片提供方（FormExtensionAbility）同步读取并注入卡片；
// 快照只存 count，**不落任何账号明细**（issuer / username 等一律不入盘）。

// 卡片相关读写全程跨进程（主应用 ↔ 卡片提供方）
const CROSS_PROCESS: PrefsPolicy = { crossProcess: true };
// formId key 的存在性标记：value 不承载信息，只表示"该卡片仍存在"
const FORM_ID_MARK: string = '1';
const SNAPSHOT_TAG: string = 'models/form/snapshot';

export interface SnapshotData {
  count: number;
}

export class Snapshot {
  // 写快照：**内容未变则不写**（返回是否真的写入）。
  // 卡片只渲染账号数，而 `FormBridge.sync` 每次列表刷新都会调到这里（`Index.onActive` 很频繁），
  // 无条件写盘 + 推卡片等于每次刷新都做一次 preferences 写与一次跨进程 IPC。
  static writeIfChanged(context: Context, count: number): boolean {
    const prefs: PrefsInstance | undefined = Prefs.open(context, CROSS_PROCESS);

    if ('undefined' === typeof prefs) {
      return false;
    }

    // 快照缺失时即使 count 为 0 也要落一次：卡片进程首次装配依赖它的存在性
    const current: object | undefined = Prefs.getObject(prefs, KEY_FORM_SNAPSHOT);

    if ('undefined' !== typeof current && count === (current as SnapshotData).count) {
      return false;
    }

    const snapshot: SnapshotData = { count: count };

    if (!Prefs.putObject(prefs, KEY_FORM_SNAPSHOT, snapshot)) {
      hilog.error(LogDomain.MODELS, SNAPSHOT_TAG, '快照写入失败: count=%{public}d', count);

      return false;
    }

    hilog.info(LogDomain.MODELS, SNAPSHOT_TAG, '快照写入: count=%{public}d', count);

    return true;
  }

  static read(context: Context): SnapshotData {
    const empty: SnapshotData = { count: 0 };
    const prefs: PrefsInstance | undefined = Prefs.open(context, CROSS_PROCESS);

    if ('undefined' === typeof prefs) {
      return empty;
    }

    const raw: object | undefined = Prefs.getObject(prefs, KEY_FORM_SNAPSHOT);

    // 读不到快照（跨进程未同步 / 从未写入）时按空态处理
    if ('undefined' === typeof raw) {
      hilog.info(LogDomain.MODELS, SNAPSHOT_TAG, '快照缺失，按空态处理');

      return empty;
    }

    const snapshot: SnapshotData = raw as SnapshotData;

    if ('number' !== typeof snapshot.count) {
      return empty;
    }

    return { count: snapshot.count };
  }

  static addFormId(context: Context, formId: string): void {
    const prefs: PrefsInstance | undefined = Prefs.open(context, CROSS_PROCESS);

    if ('undefined' === typeof prefs) {
      return;
    }

    // 同 key 覆盖写，天然幂等（重复 onAddForm 不会产生重复项）
    if (!Prefs.putString(prefs, KEY_FORM_ID_PREFIX + formId, FORM_ID_MARK)) {
      hilog.error(LogDomain.MODELS, SNAPSHOT_TAG, 'formId 写入失败: formId=%{public}s', formId);
    }
  }

  static removeFormId(context: Context, formId: string): void {
    const prefs: PrefsInstance | undefined = Prefs.open(context, CROSS_PROCESS);

    if ('undefined' === typeof prefs) {
      return;
    }

    if (!Prefs.deleteKey(prefs, KEY_FORM_ID_PREFIX + formId)) {
      hilog.error(LogDomain.MODELS, SNAPSHOT_TAG, 'formId 删除失败: formId=%{public}s', formId);
    }
  }

  static listFormIds(context: Context): string[] {
    const prefs: PrefsInstance | undefined = Prefs.open(context, CROSS_PROCESS);

    if ('undefined' === typeof prefs) {
      return [];
    }

    const ids: string[] = [];

    Prefs.keysWithPrefix(prefs, KEY_FORM_ID_PREFIX).forEach((key: string) => {
      ids.push(key.substring(KEY_FORM_ID_PREFIX.length));
    });

    return ids;
  }
}
