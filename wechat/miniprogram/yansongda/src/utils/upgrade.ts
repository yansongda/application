import logger from "@utils/logger";
import type { WxGetUpdateManagerOnCheckForUpdateResult } from "types/wechat";

const upgrade = (): void => {
  const updateManager = wx.getUpdateManager();

  updateManager.onCheckForUpdate(
    (res: WxGetUpdateManagerOnCheckForUpdateResult) => {
      if (res.hasUpdate) {
        logger.info("小程序有最新版本，后续将自动更新");
      }
    },
  );

  updateManager.onUpdateReady(() => {
    wx.showModal({
      title: "更新提示",
      content: "新版本已经准备好，是否重启应用？",
      success(res) {
        if (res.confirm) {
          updateManager.applyUpdate();
        }
      },
    });
  });

  updateManager.onUpdateFailed(() => {
    logger.error("小程序更新下载异常");
  });
};

export default upgrade;
