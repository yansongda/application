import api from "@api/site";
import { PAGE_SIZE } from "@constant/site";
import type { PostSummary } from "types/site";

let allPosts: PostSummary[] = [];

interface IdSelectEvent {
  detail: {
    id: string;
  };
}

interface PageTapEvent {
  currentTarget: {
    dataset: {
      page: number | string;
    };
  };
}

Page({
  data: {
    loading: true,
    error: "",
    page: 1,
    totalPages: 1,
    pageItems: [] as PostSummary[],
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
      .posts(force)
      .then((posts) => {
        allPosts = posts;

        this.setData({
          loading: false,
          error: "",
          totalPages: Math.max(1, Math.ceil(posts.length / PAGE_SIZE)),
        });

        this.slice(this.data.page);
      })
      .catch((e: Error) => {
        this.setData({ loading: false, error: e.message || "加载失败" });
      });
  },
  slice(page: number) {
    const totalPages = Math.max(1, Math.ceil(allPosts.length / PAGE_SIZE));
    const current = Math.min(Math.max(page, 1), totalPages);

    this.setData({
      page: current,
      pageItems: allPosts.slice((current - 1) * PAGE_SIZE, current * PAGE_SIZE),
    });
  },
  onPage(e: PageTapEvent) {
    const target = Number(e.currentTarget.dataset.page);

    if (Number.isNaN(target)) {
      return;
    }

    const current = Math.min(
      Math.max(target, 1),
      Math.max(1, this.data.totalPages),
    );

    if (current === this.data.page) {
      return;
    }

    this.slice(current);
    wx.pageScrollTo({ scrollTop: 0, duration: 200 });
  },
  onPost(e: IdSelectEvent) {
    wx.navigateTo({ url: `/pages/post/detail/index?id=${e.detail.id}` });
  },
  onRetry() {
    this.setData({ loading: true });

    this.load(true);
  },
});
