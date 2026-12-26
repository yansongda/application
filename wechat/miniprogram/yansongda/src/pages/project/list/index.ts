import api from "@api/site";
import { LINK } from "@constant/site";
import copy from "@utils/clipboard";
import type { Project } from "types/site";

interface UrlSelectEvent {
  detail: {
    url: string;
  };
}

Page({
  data: {
    loading: true,
    error: "",
    projects: [] as Project[],
  },
  onLoad() {
    this.load();
  },
  onPullDownRefresh() {
    this.load(true).then(() => {
      wx.stopPullDownRefresh();
    });
  },
  load(force = false) {
    return api
      .projects(force)
      .then((projects) => {
        this.setData({ loading: false, error: "", projects });
      })
      .catch((e: Error) => {
        this.setData({ loading: false, error: e.message || "加载失败" });
      });
  },
  onRetry() {
    this.setData({ loading: true });

    this.load(true);
  },
  onProject(e: UrlSelectEvent) {
    copy(e.detail.url);
  },
  onGithub() {
    copy(LINK.GITHUB);
  },
});
