import { hilog } from '@kit.PerformanceAnalysisKit';
import { Authorization } from '../models/Auth';
import { AppLock } from '../models/security/AppLock';
import { AppPagesName, LogDomain } from '../App';
import { LockScreen } from '../components/LockScreen';
import { SessionGuard } from '../infra/SessionGuard';
import { State } from '../types/Session';
import { Store } from '../infra/Store';
import { navPages } from '../infra/NavState';

@Entry
@ComponentV2
struct HomePage {
  @Local
  private authorization: Authorization = Store.authorization();
  @Local
  private appLock: AppLock = AppLock.instance();
  private pages: NavPathStack = navPages();

  onPageShow(): void {
    hilog.info(LogDomain.PAGES, AppPagesName.HOME, '页面显示');

    if (State.NORMAL !== this.authorization.state()) {
      SessionGuard.redirect();
    }
  }

  onBackPress(): boolean {
    return this.appLock.locked;
  }

  build() {
    Stack() {
      Column() {
        Navigation(this.pages, { name: 'index' })
          .titleMode(NavigationTitleMode.Mini)
          .mode(NavigationMode.Stack)
      }
      .backgroundColor($r('sys.color.background_secondary'))
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

      if (this.appLock.locked) {
        LockScreen()
      }
    }
    .width('100%')
    .height('100%')
  }
}