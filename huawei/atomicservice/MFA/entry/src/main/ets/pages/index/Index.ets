import { ItemsRuntime } from '../../models/totp/ItemsRuntime';
import { Clock } from '../../models/totp/Clock';
import {
  AdvancedDialogV2Button,
  AlertDialogV2,
  AppStorageV2,
  LoadingDialogV2,
  PersistenceV2
} from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Dialog, Toast } from '../../utils/PromptAction';
import { AppPagesName, LogDomain } from '../../App';
import { SortRequestItem, Totp } from '../../api/Totp';
import { scanBarcode } from '@kit.ScanKit';
import { User } from '../../models/User';
import { displayOr } from '../../utils/Display';
import { EmptyState } from '../../components/index/EmptyState';
import { AddFab } from '../../components/index/AddFab';
import { ListView } from '../../components/index/ListView';
import { Toolbar } from '../../components/index/Toolbar';
import { PageTitle } from '../../components/index/PageTitle';
import { FormBridge } from '../../models/form/FormBridge';
import { FormIntent } from '../../models/form/FormIntent';
import { FormRoute } from '../../models/form/FormRoute';
import { Authorization } from '../../models/Auth';
import { State } from '../../types/Session';
import { AppLock } from '../../models/security/AppLock';
import { ListViewState } from '../../models/totp/ListViewState';
import { ListViewStatePrefs } from '../../models/totp/ListViewStatePrefs';
import { OTPAuthURI } from '@yansongda/otp';
import { ItemFilterKind } from '../../utils/ItemFilter';
import { AuthExpiredError, errorMessage } from '../../utils/Errors';
import { SingleFlight } from '../../utils/SingleFlight';
import { RefreshPlan, RefreshPlanner } from '../../models/index/RefreshPlanner';
import { LoadingLease } from '../../utils/dialog/WindowCoordinator';
import { SessionGuard } from '../../utils/SessionGuard';

@Builder
export function builder() {
  Index()
}

@ComponentV2
export struct Index {
  @Local
  private isRefreshing: boolean = false;
  @Local
  private isSortMode: boolean = false;
  // 搜索 / 筛选 / 分组：只影响本地渲染，不落盘、不发请求
  @Local
  private listState: ListViewState = new ListViewState();
  private pinningId: string | undefined = undefined;
  private snapshotIds: string[] = [];
  // 请求单飞：onActive 静默刷新与下拉刷新共享同一次请求（保留在飞 Promise，不是布尔锁，
  // 后来者会真正等待本次刷新结束）；「在飞的是静默还是交互式、这次该不该补一次」由
  // `RefreshPlanner` 决定（纯逻辑 + 单测，见 models/index/RefreshPlanner.ets）
  private refreshFlight: SingleFlight<void> = new SingleFlight<void>();
  private refreshPlanner: RefreshPlanner = new RefreshPlanner();
  // 静默续期单飞：onActive 可能被连续触发（切前后台 / 弹窗收起），重复续期会连打两次 refresh
  private renewFlight: SingleFlight<void> = new SingleFlight<void>();
  @Local
  private itemsRuntime: ItemsRuntime = AppStorageV2.connect(ItemsRuntime, () => new ItemsRuntime())!;
  @Local
  private user: User =
    PersistenceV2.globalConnect({ type: User, defaultCreator: () => new User() })!;
  private swipeActionId?: string;
  private pages: NavPathStack = AppStorageV2.connect(NavPathStack, () => new NavPathStack())!;
  // 卡片意图（点卡快捷入口）：EntryAbility 写入，@Monitor 感知；必须带 @Local 才能被 @Monitor 监听到变化
  @Local private formIntent: FormIntent = AppStorageV2.connect(FormIntent, () => new FormIntent())!;
  // 意图消费门禁：未登录 / 应用锁锁定 / 页面未激活时保留 pending，条件满足后重试
  private authorization: Authorization =
    PersistenceV2.globalConnect({ type: Authorization, defaultCreator: () => new Authorization() })!;
  @Local private appLock: AppLock = AppLock.instance();
  // NavDestination 激活态：隐藏时不消费，避免从底层页拉起系统扫码
  private isActive: boolean = false;

  // 冷启动恢复筛选/分组：拿不到 context 时用默认视图（不阻塞页面）
  aboutToAppear(): void {
    // 算码 / 服务端兜底的失败只由 ItemsRuntime 汇总上报一次（不再是每条目各弹一次）；
    // 模型层不 import Toast / 资源，提示文案与形式由页面决定（模型侧只声明「失败了」）。
    // Index 是常驻页面（详情/帮助/备份都在它上方），所以这里的接线在本进程内一直有效。
    this.itemsRuntime.onError = (): void => {
      Toast.show({ message: $r('app.string.models_runtime_refresh_code_failed'), duration: 3000 });
    };

    const context = this.getUIContext().getHostContext();

    if ('undefined' === typeof context) {
      return;
    }

    this.listState = ListViewStatePrefs.restore(context);
  }

  aboutToDisappear(): void {
    // `ItemsRuntime` 是 app 级单例，比页面活得久：页面销毁时必须把 Toast 闭包换成 no-op，
    // 否则会一直持有已销毁页面（的 UIContext）引用
    this.itemsRuntime.onError = (): void => {
    };
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Refresh({ refreshing: this.isRefreshing!! }) {
          if (this.itemsRuntime.ids.length <= 0) {
            EmptyState({
              onScan: (): void => {
                this.addByScan();
              },
              onInput: (): void => {
                this.openCreate();
              },
              onHelp: (): void => {
                this.openHelp();
              }
            })
          } else {
            Column() {
              Toolbar({
                itemsRuntime: this.itemsRuntime,
                isSortMode: this.isSortMode,
                state: this.listState,
                onQueryChange: (query: string): void => {
                  this.listState.query = query;
                },
                onFilterChange: (kind: ItemFilterKind, tag: string): void => {
                  this.listState.applyFilter(kind, tag);
                  this.saveListState();
                },
                onGroupedChange: (grouped: boolean): void => {
                  this.listState.applyGrouped(grouped);
                  this.saveListState();
                },
                onToggleSort: (): void => {
                  this.toggleSort();
                }
              })

              ListView({
                itemsRuntime: this.itemsRuntime,
                isSortMode: this.isSortMode,
                state: this.listState,
                onTogglePin: (id: string): void => {
                  this.togglePin(id).catch(() => {
                    // 失败已由 Toast 提示，仅避免 unhandled rejection
                  });
                },
                onDetail: (id: string): void => {
                  this.openDetail(id);
                },
                onDelete: (id: string): void => {
                  this.requestDelete(id);
                },
                onClearFilter: (): void => {
                  this.listState.clearFilter();
                  this.saveListState();
                }
              })
              .layoutWeight(1)
            }
            .width('100%')
            .height('100%')
          }
        }
        .onRefreshing(() => {
          if (this.isSortMode) {
            this.isRefreshing = false;

            return;
          }

          this.refresh().catch(() => {
            // 失败已由重试对话框提示，仅避免 unhandled rejection
          }).finally(() => {
            this.isRefreshing = false;
          });
        })
        .refreshOffset(64)
        .pullToRefresh(true)

        // 空态已有两个等价主入口（扫码/输入），隐藏 FAB 避免重复；排序态同样隐藏
        if (!this.isSortMode && this.itemsRuntime.ids.length > 0) {
          AddFab({
            onScan: (): void => {
              this.addByScan();
            },
            onInput: (): void => {
              this.openCreate();
            }
          })
        }
      }
    }
    .title(this.title())
    .hideBackButton(true)
    .backgroundColor($r('sys.color.background_secondary'))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .onActive(() => {
      this.isActive = true;

      hilog.info(LogDomain.PAGES, AppPagesName.INDEX, '页面显示');

      if (this.isSortMode) {
        // 排序态不刷新：拖拽中的本地顺序与服务端不一致，刷新会把用户刚拖好的顺序冲掉。
        // （卡片意图的门禁不在这里，在 `consumeFormIntent` 内部：`@Monitor` 那条路径不经过本回调）
        return;
      }

      // 先消费卡片意图（冷启动时 want 已到达，「添加账号」需立即跳转），再常规刷新
      this.consumeFormIntent();

      // 登录页在栈中 / 本地已判定需要重新认证：认证一律交给登录页。
      // 此时刷新只会让两个页面各自开 loading，叠加成「正在关联华为账号 + 加载中」来回闪
      if (SessionGuard.isLoginVisible()) {
        return;
      }

      const state: State = this.authorization.state();

      if (State.NORMAL !== state) {
        // NEED_REFRESH（access_token 只剩 5 分钟内有效期）且本地还有 refresh_token：静默续期后再刷新，
        // 避开「回到首页既不刷新也不续期」→ 要等第一个请求拿到 1000 才闪一下登录页。
        // 必须先判 refresh_token：没有它时 ensure() 会走**完整登录**，等于从首页拉起华为账号授权。
        if (State.NEED_REFRESH === state && 'undefined' !== typeof this.authorization.refreshToken) {
          this.renewThenRefresh();
        }

        return;
      }

      // 已有条目时静默刷新：不弹 loading，避免从登录页/详情页返回时与其它弹窗抢窗口
      this.refresh(true).catch(() => {
        // 失败已在 refresh 内部处理，仅避免 unhandled rejection
      });
    })
    .onHidden(() => {
      this.isActive = false;

      hilog.info(LogDomain.PAGES, AppPagesName.INDEX, '页面隐藏');

      // 不停表：时间来自全局 Clock，起停只由前后台驱动（见 ability/EntryAbility.ets）。
      // 页面隐藏期间验证码仍在刷新，返回时无需 rely 重新算码的时机。
    })
  }

  @Builder
  title() {
    PageTitle({
      avatar: displayOr(this.user.config.avatar, $r('app.media.default_avatar')),
      protectedCount: this.itemsRuntime.ids.length,
      onAvatarClick: (): void => {
        this.pages.pushPathByName(AppPagesName.USER_DETAIL, null);
      }
    })
  }

  // 排序态切换：进入排序 / 保存排序（失败由 Toast 提示并回滚）
  private toggleSort(): void {
    if (this.isSortMode) {
      this.saveSort().catch(() => {
        // 失败已由 Toast 提示，仅避免 unhandled rejection
      });

      return;
    }

    this.enterSortMode();
  }

  // 打开验证码详情：传条目 id，详情页从 ItemsRuntime 取**同一个**运行时实例（不复制）
  private openDetail(id: string): void {
    this.pages.pushPathByName(AppPagesName.INDEX_DETAIL, id);
  }

  // 请求删除：记录待删 id 并弹确认框（真正删除在 deleteDialog 内）
  // 兜底校验：swipeAction 的滑出面板不会随数据项删除而收起，其按钮回调可能仍持有已删除的 id，
  // 命中即说明列表与服务端不一致，直接刷新，避免把失效 id 发给后端（会得到 2008 TOTP 信息未找到）
  private requestDelete(id: string): void {
    if (!this.itemsRuntime.ids.includes(id)) {
      hilog.warn(LogDomain.PAGES, AppPagesName.INDEX, '忽略已失效的删除请求: %{public}s，改为刷新列表', id);

      this.refresh(true).catch(() => {
        // 失败已在 refresh 内部处理，仅避免 unhandled rejection
      });

      return;
    }

    this.swipeActionId = id;

    Dialog.openAlert(() => this.deleteDialog());
  }

  // 手动输入添加
  private openCreate(): void {
    this.pages.pushPathByName(AppPagesName.INDEX_CREATE, null);
  }

  // 使用帮助
  private openHelp(): void {
    this.pages.pushPathByName(AppPagesName.HELP, null);
  }

  @Builder
  loadingDialog(content?: Resource) {
    LoadingDialogV2({
      content: content ?? $r('app.string.handling'),
    })
  }

  @Builder
  addFailedDialog(content: string) {
    AlertDialogV2({
      primaryTitle: $r('app.string.index_index_page_add_failed_title'),
      content,
      primaryButton: new AdvancedDialogV2Button({
        content: $r('app.string.ok'),
        role: ButtonRole.ERROR,
      }),
    })
  }

  @Builder
  deleteDialog() {
    AlertDialogV2({
      primaryTitle: $r('app.string.index_index_page_delete_title'),
      content: $r('app.string.index_index_page_delete_content'),
      primaryButton: new AdvancedDialogV2Button({
        content: $r('app.string.index_index_page_cancel_name'),
      }),
      secondaryButton: new AdvancedDialogV2Button({
        content: $r('app.string.index_index_page_delete_name'),
        role: ButtonRole.ERROR,
        action: async () => {
          // 先拷成局部常量并立即清空页面级字段：Dialog.openAlert 之后还有 await，
          // 并发/重入的 action 如果读字段会拿到被改写的 id
          const id: string | undefined = this.swipeActionId;

          if ('undefined' === typeof id) {
            return;
          }

          this.swipeActionId = undefined;

          try {
            // Dialog.execute 保证成功与失败都关闭 loading；手写 open/close 时失败分支会留下
            // 一个 autoCancel: false 的「处理中...」对话框永久遮挡页面
            await Dialog.execute(() => this.loadingDialog(), () => Totp.delete(id));

            this.itemsRuntime.delete(id);
            this.syncCards();
          } catch (e) {
            // 认证失效已由 SessionGuard 跳转登录页：再弹失败框只会压在登录页上方
            // （Dialog.execute 内部只跳过 retryBuilder，页面自己的 catch 必须再判一次）
            if (!(e instanceof AuthExpiredError)) {
              await Dialog.openAlert(() => this.deleteFailedDialog(errorMessage(e)));
            }
          }
        }
      }),
    })
  }

  @Builder
  deleteFailedDialog(content: string) {
    AlertDialogV2({
      primaryTitle: $r('app.string.index_index_page_delete_failed_title'),
      content,
      primaryButton: new AdvancedDialogV2Button({
        content: $r('app.string.ok'),
        role: ButtonRole.ERROR,
      }),
    })
  }

  @Builder
  fetchFailedDialog(action: () => void) {
    AlertDialogV2({
      primaryTitle: $r('app.string.index_index_page_fetch_failed_title'),
      content: $r('app.string.index_index_page_delete_failed_content'),
      primaryButton: new AdvancedDialogV2Button({
        content: $r('app.string.cancel'),
      }),
      secondaryButton: new AdvancedDialogV2Button({
        content: $r('app.string.retry'),
        role: ButtonRole.ERROR,
        action,
      }),
    })
  }

  private async addByScan(): Promise<void> {
    const context = this.getUIContext().getHostContext();

    if ('undefined' === typeof context) {
      return;
    }

    let uri: string;

    try {
      const result = await scanBarcode.startScanForResult(context);

      uri = result.originalValue;
    } catch (e) {
      hilog.warn(LogDomain.PAGES, AppPagesName.INDEX, '扫码取消或失败: %{public}s', JSON.stringify(e));

      return;
    }

    hilog.info(LogDomain.PAGES, AppPagesName.INDEX, '扫码结果: %{public}s', uri);

    // strict 解析：非规范 Base32（尾长非法 / 填充位非 0）会抛 INVALID_BASE32_PADDING，
    // 避免后端把 secret 静默截断后入库；build 同时给出规范化 URI（secret 大写、无填充），
    // 顺带把非法 otpauth 链接挡在本地
    try {
      uri = OTPAuthURI.build(OTPAuthURI.parse(uri, { strict: true }));
    } catch (e) {
      hilog.warn(LogDomain.PAGES, AppPagesName.INDEX, '扫码结果不是合法或规范的 otpauth 链接: %{public}s',
        JSON.stringify(e));

      Toast.show({ message: $r('app.string.index_index_page_qr_invalid'), duration: 3000 });

      return;
    }

    try {
      const data =
        await Dialog.execute(() => this.loadingDialog($r('app.string.handling')),
          () => Totp.create(uri));

      this.itemsRuntime.add(data);
      this.syncCards();
    } catch (e) {
      // 认证失效已由 SessionGuard 跳转登录页：再弹失败框只会压在登录页上方
      if (!(e instanceof AuthExpiredError)) {
        await Dialog.openAlert(() => this.addFailedDialog(errorMessage(e)));
      }
    }
  }

  private enterSortMode(): void {
    // 排序作用于完整列表：先清空搜索/筛选/分组，并忽略置顶权重（见 ListView.visibleIds）
    this.listState.clearFilter();
    // 分组视图下没有拖拽排序（Repeat.onMove 仅平铺分支），进入排序必须回到平铺
    this.listState.isGrouped = false;
    // 屏幕上已是全量列表，落盘也要同步成「全部 + 平铺」，避免重启后又回到旧筛选
    this.saveListState();
    this.isSortMode = true;
    this.snapshotIds = [...this.itemsRuntime.ids];
  }

  // 视图状态落盘（搜索词不参与）：拿不到 context 时静默跳过，不把 UI 事件变成异常
  private saveListState(): void {
    const context = this.getUIContext().getHostContext();

    if ('undefined' === typeof context) {
      return;
    }

    ListViewStatePrefs.save(context, this.listState);
  }

  // 置顶切换：先请求服务端，成功才改内存；列表按 pinned 重新计算置顶优先顺序
  private async togglePin(id: string): Promise<void> {
    if ('undefined' !== typeof this.pinningId) {
      return;
    }

    this.pinningId = id;

    const runtime = this.itemsRuntime.get(id);
    const next = !runtime.pinned;

    try {
      await Toast.execute(
        () => Totp.editPinned(id, next),
        () => this.loadingDialog(),
        next ? $r('app.string.index_index_page_pinned_success') : $r('app.string.index_index_page_unpinned_success')
      );

      runtime.pinned = next;
    } catch (e) {
      // Toast.execute 已提示失败，内存保持不变
    } finally {
      this.pinningId = undefined;
    }
  }

  private async saveSort(): Promise<void> {
    const reqItems: SortRequestItem[] = [];
    const len = this.itemsRuntime.ids.length;

    this.itemsRuntime.ids.forEach((id: string, idx: number): void => {
      reqItems.push({ id: id, sort: len - 1 - idx });
    });

    try {
      await Dialog.execute(() => this.loadingDialog(), () => Totp.sort(reqItems));

      this.isSortMode = false;
      this.syncCards();

      // 排序态挂起的卡片意图在这里补消费：onActive 与 @Monitor 两条路径在排序态都早退，
      // 不补的话要等到下一次前后台切换（或 5 分钟 TTL 后静默丢弃），表现为「点了卡片没反应」
      this.consumeFormIntent();
    } catch (e) {
      hilog.warn(LogDomain.PAGES, AppPagesName.INDEX, '排序失败: %{public}s', JSON.stringify(e));

      // 服务端未变更，回滚到进入排序模式时的顺序
      this.itemsRuntime.restore(this.snapshotIds);

      Toast.show({ message: $r('app.string.index_index_page_sort_failed'), duration: 3000 });
    } finally {
      this.snapshotIds = [];
    }
  }

  // silent：自动刷新（onActive 返回首页等）时已有数据就不弹 loading；
  // 首屏（本地无条目）与下拉刷新仍走 loading，避免空态/失败时没有任何反馈。
  private refresh(silent: boolean = false): Promise<void> {
    const pending: Promise<void> | undefined = this.refreshFlight.pending;
    // 单飞：在飞时返回同一个 Promise，调用方会真正等待本次刷新结束。
    // 要不要弹 loading 由**首个**调用者决定（静默刷新失败是无声的）。
    const plan: RefreshPlan = this.refreshPlanner.plan('undefined' !== typeof pending, silent);

    // 交互式调用撞上在飞的静默刷新：等它结束后补一次带 loading 的刷新
    // （`enqueue` 会同步占位，不会留下「旧任务结束到新任务登记」之间的并发缝隙）
    if (RefreshPlan.ENQUEUE === plan) {
      return this.refreshFlight.enqueue((): Promise<void> => this.doRefresh(false));
    }

    if (RefreshPlan.SHARE === plan && 'undefined' !== typeof pending) {
      return pending;
    }

    return this.refreshFlight.run((): Promise<void> => this.doRefresh(silent));
  }

  private async doRefresh(silent: boolean): Promise<void> {
    // interactive：要不要给用户反馈（loading + 失败提示）。
    // 不能只用 silent 一个布尔表达两件事：静默刷新在「本地没有条目」时也必须弹 loading，
    // 此时若失败仍静默返回，用户看到的是「空列表 + 一次 loading + 什么都没有」。
    const interactive: boolean = !silent || this.itemsRuntime.ids.length <= 0;

    let lease: LoadingLease | undefined = undefined;

    try {
      if (interactive) {
        lease = await Dialog.openLoading(() => this.loadingDialog($r('app.string.loading')));
      }

      try {
        // 请求发起时刻：服务端带回的验证码属于这一格，跨窗口边界的迟到结果要被丢弃
        const issuedAtMs: number = Clock.instance().now();
        const items = await Totp.all();

        this.itemsRuntime.reload(items.values(), issuedAtMs);

        // 数据变了，已失效的筛选（标签被删、置顶被取消）要一并回写，否则下次启动会再加载一遍；
        // 分组不再失效：没有标签时所有条目归入「未分类」
        if (this.listState.syncView(this.itemsRuntime.snapshot())) {
          this.saveListState();
        }

        this.syncCards();
      } finally {
        // 必须等 loading 退场后再走失败分支：否则重试框会与 loading 同屏
        if ('undefined' !== typeof lease) {
          await lease.release();
        }
      }
    } catch (e) {
      // 认证失效：SessionGuard 已跳转登录页；这里再弹重试框只会挂在登录页上方
      if (e instanceof AuthExpiredError) {
        hilog.warn(LogDomain.PAGES, AppPagesName.INDEX, '加载列表认证失效，交由登录页处理');

        return;
      }

      if (!interactive) {
        hilog.warn(LogDomain.PAGES, AppPagesName.INDEX, '静默刷新失败: %{public}s', JSON.stringify(e));

        return;
      }

      await Dialog.openAlert(() => this.fetchFailedDialog(() => {
        // 重试按钮 action 是同步回调：Dialog.openLoading 会先等重试框真正退场再开 loading
        this.refresh().catch(() => {
          // 失败已在 refresh 内部处理，仅避免 unhandled rejection
        });
      }));
    }
  }

  // 静默续期（NEED_REFRESH）：只刷 token，**不走完整登录**；成功后补一次静默刷新。
  // 必须用 `refreshOnly()` 而不是 `ensure(State.NEED_REFRESH)`：后者在 refresh_token 失效时会降级
  // `login()`，等于**从首页拉起华为账号授权**，而与此同时 SessionGuard 也正把用户送去登录页，
  // 会形成「首页登录 + 登录页登录」两条并发链路（两次 loginWithHuaweiID / 两次 access-token/login，
  // 服务端 upsert 互相覆盖 → 本地与服务端 token 可能不一致 → 再触发一次失效跳转）。
  // 失败分两类：AuthExpiredError（refresh_token 也失效，SessionGuard 已跳登录页，这里只记日志，
  // **不得**再弹任何框）、其它（网络 / 服务端）保持现状等下一次 onActive 自然重试。
  private renewThenRefresh(): void {
    // 单飞用 `SingleFlight` 而不是手写布尔位：连续 onActive 时后到者共享同一次续期，
    // 且不会出现「漏复位 = 之后再也不续期」的永久卡死（见 utils/SingleFlight.ets 文件头）
    this.renewFlight.run((): Promise<void> => this.renewSilently()).catch((e: Error): void => {
      hilog.warn(LogDomain.PAGES, AppPagesName.INDEX, '静默续期失败: %{public}s', JSON.stringify(e));
    });
  }

  private async renewSilently(): Promise<void> {
    try {
      await this.authorization.refreshOnly();
    } catch (e) {
      // AuthExpiredError：refresh_token 也失效，SessionGuard 已跳登录页，这里只记日志、**不得**弹框；
      // 其它（网络 / 服务端）：保持现状等下一次 onActive 自然重试
      hilog.warn(LogDomain.PAGES, AppPagesName.INDEX, '静默续期失败: %{public}s', JSON.stringify(e));

      return;
    }

    this.refresh(true).catch(() => {
      // 失败已在 refresh 内部处理，仅避免 unhandled rejection
    });
  }

  // 卡片快照同步（单入口）：账号列表变化后写 preferences 并主动推送最新数据到已添加的卡片
  private syncCards(): void {
    const context = this.getUIContext().getHostContext();

    if ('undefined' === typeof context) {
      return;
    }

    FormBridge.sync(context, this.itemsRuntime.ids);
  }

  // 卡片意图到达（EntryAbility 写入 version++ 触发）
  @Monitor('formIntent.version')
  onFormIntentChange(): void {
    this.consumeFormIntent();
  }

  // 解锁后重试：AppLock 在认证结果回调里先 unlock() 再复位 _verifying，
  // 让出一帧，避免在系统认证控件退场过程中拉起扫码
  @Monitor('appLock.unlockVersion')
  onAppUnlocked(): void {
    setTimeout((): void => {
      this.consumeFormIntent();
    }, 0);
  }

  // 消费卡片意图：FormRoute.SCAN 直达扫码添加、FormRoute.INPUT 直达手动输入添加；消费一次即清空，避免重复触发
  private consumeFormIntent(): void {
    const route: FormRoute | undefined = this.formIntent.pendingRoute();

    if ('undefined' === typeof route) {
      return;
    }

    // 排序态不消费：拖拽中的列表与服务端顺序暂不一致，此时拉起扫码 / 新建会在返回后留下
    // 一份和界面不符的 `snapshotIds`。门禁收在这里而不是 `onActive`，
    // 是因为 `@Monitor('formIntent.version')` 那条路径不经过 `onActive`。
    if (this.isSortMode) {
      hilog.info(LogDomain.PAGES, AppPagesName.INDEX, '卡片意图暂缓: 排序态 route=%{public}s', route);

      return;
    }

    // 门禁未满足时保留 route，等解锁（unlockVersion）或登录后回到页面再重试
    if (!FormIntent.canConsume(this.isActive, this.appLock.locked, this.authorization.state())) {
      hilog.info(LogDomain.PAGES, AppPagesName.INDEX,
        '卡片意图暂缓: route=%{public}s, active=%{public}s, locked=%{public}s, auth=%{public}d',
        route, this.isActive.toString(), this.appLock.locked.toString(), this.authorization.state());

      return;
    }

    this.formIntent.clear();

    if (FormRoute.SCAN === route) {
      this.addByScan().catch(() => {
        // 取消/失败已在 addByScan 内部处理，仅避免 unhandled rejection
      });

      return;
    }

    if (FormRoute.INPUT === route) {
      this.pages.pushPathByName(AppPagesName.INDEX_CREATE, null);
    }
  }
}
