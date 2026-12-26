import logger from "@utils/logger";
import upgrade from "@utils/upgrade";
import type { AppOnUnhandledRejection } from "types/wechat";

App({
  onLaunch() {
    wx.loadFontFace({
      family: "t",
      source: 'url("https://tdesign.gtimg.com/icon/0.4.2/fonts/t.ttf")',
    });
  },
  onShow() {
    upgrade();
  },
  onError(e: string) {
    logger.error("小程序异常", e);

    wx.showToast({ title: "小程序异常", icon: "error" });
  },
  onUnhandledRejection(e: AppOnUnhandledRejection) {
    logger.error("未处理的 Promise 异常", e);

    wx.showToast({ title: "出现未知错误", icon: "error" });
  },
});
