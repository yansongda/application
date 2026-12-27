import type { TabbarTap } from "types/tdesign";

Component({
  data: {
    value: "pages/home/index",
    list: [
      { value: "pages/home/index", label: "首页", icon: "home" },
      { value: "pages/post/list/index", label: "文章", icon: "view-list" },
      { value: "pages/project/list/index", label: "项目", icon: "app" },
      { value: "pages/about/index", label: "我的", icon: "user-circle" },
    ],
  },
  lifetimes: {
    ready() {
      const pages = getCurrentPages();
      const curPage = pages[pages.length - 1];

      this.setData({ value: curPage.route });
    },
  },
  methods: {
    onChange(e: TabbarTap<unknown, unknown>) {
      const path = e.detail.value;

      wx.switchTab({ url: `/${path}` });
    },
  },
});
