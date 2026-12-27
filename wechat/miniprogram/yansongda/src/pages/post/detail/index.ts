import api from "@api/site";
import copy from "@utils/clipboard";
import { buildContent } from "@utils/site-html";
import type { PostDetail, PostSection, TocItem } from "types/site";

interface TocTapEvent {
  currentTarget: {
    dataset: {
      id: string;
    };
  };
}

Page({
  data: {
    loading: true,
    error: "",
    articleId: "",
    detail: null as PostDetail | null,
    sections: [] as PostSection[],
    toc: [] as TocItem[],
    tocVisible: false,
  },
  onLoad(options: Record<string, string | undefined>) {
    const id = options.id ?? "";

    if (id === "") {
      this.setData({ loading: false, error: "缺少文章参数" });

      return;
    }

    this.setData({ articleId: id });
    this.load(id);
  },
  load(id: string, force = false) {
    this.setData({ loading: true, error: "" });

    return api
      .postDetail(id, force)
      .then((detail) => {
        const content = buildContent(detail.html);

        wx.setNavigationBarTitle({ title: detail.title });

        this.setData({
          loading: false,
          detail,
          sections: content.sections,
          toc: content.toc,
          tocVisible: false,
        });
      })
      .catch((e: Error) => {
        this.setData({ loading: false, error: e.message || "加载失败" });
      });
  },
  onRetry() {
    if (this.data.articleId === "") {
      return;
    }

    this.load(this.data.articleId, true);
  },
  onToggleToc() {
    this.setData({ tocVisible: !this.data.tocVisible });
  },
  onTocTap(e: TocTapEvent) {
    this.setData({ tocVisible: false });
    wx.pageScrollTo({
      selector: `#${e.currentTarget.dataset.id}`,
      duration: 300,
    });
  },
  onCopyLink() {
    if (this.data.detail) {
      copy(this.data.detail.link);
    }
  },
});
