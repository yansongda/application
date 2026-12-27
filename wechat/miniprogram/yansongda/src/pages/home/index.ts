import api from "@api/site";
import { LINK, PROFILE_DEFAULT } from "@constant/site";
import copy from "@utils/clipboard";
import type { PostSummary, Project, Stat } from "types/site";

const TYPE_SPEED = 100;
const DELETE_SPEED = 50;
const PAUSE_DURATION = 2000;

let typingTimer = 0;

const stopTyping = (): void => {
  if (typingTimer !== 0) {
    clearTimeout(typingTimer);
    typingTimer = 0;
  }
};

const startTyping = (
  phrases: string[],
  onText: (text: string) => void,
): void => {
  stopTyping();

  if (phrases.length === 0) {
    return;
  }

  let index = 0;
  let chars = 0;
  let deleting = false;

  const tick = (): void => {
    const phrase = phrases[index] ?? "";

    if (deleting) {
      chars -= 1;
      onText(phrase.slice(0, Math.max(chars, 0)));

      if (chars <= 0) {
        deleting = false;
        index = (index + 1) % phrases.length;
        typingTimer = setTimeout(tick, TYPE_SPEED);

        return;
      }

      typingTimer = setTimeout(tick, DELETE_SPEED);

      return;
    }

    chars += 1;
    onText(phrase.slice(0, chars));

    if (chars >= phrase.length) {
      deleting = true;
      typingTimer = setTimeout(tick, PAUSE_DURATION);

      return;
    }

    typingTimer = setTimeout(tick, TYPE_SPEED);
  };

  tick();
};

interface UrlSelectEvent {
  detail: {
    url: string;
  };
}

interface IdSelectEvent {
  detail: {
    id: string;
  };
}

Page({
  data: {
    loading: true,
    error: "",
    profile: PROFILE_DEFAULT,
    stats: [] as Stat[],
    projects: [] as Project[],
    posts: [] as PostSummary[],
    typed: "",
  },
  onLoad() {
    this.load();
  },
  onShow() {
    if (typingTimer === 0 && this.data.profile.typing.length > 0) {
      startTyping(this.data.profile.typing, (text) => {
        this.setData({ typed: text });
      });
    }
  },
  onHide() {
    stopTyping();
  },
  onUnload() {
    stopTyping();
  },
  load(force = false) {
    return Promise.all([api.site(force), api.projects(force), api.posts(force)])
      .then(([site, projects, posts]) => {
        this.setData({
          loading: false,
          error: "",
          profile: site.profile,
          stats: site.stats,
          projects: projects.slice(0, 3),
          posts: posts.slice(0, 3),
        });

        startTyping(site.profile.typing, (text) => {
          this.setData({ typed: text });
        });
      })
      .catch((e: Error) => {
        this.setData({ loading: false, error: e.message || "加载失败" });
      });
  },
  onRetry() {
    this.setData({ loading: true });

    this.load(true);
  },
  onGithub() {
    copy(LINK.GITHUB);
  },
  onAbout() {
    wx.switchTab({ url: "/pages/about/index" });
  },
  onProjects() {
    wx.switchTab({ url: "/pages/project/list/index" });
  },
  onPosts() {
    wx.switchTab({ url: "/pages/post/list/index" });
  },
  onPost(e: IdSelectEvent) {
    wx.navigateTo({ url: `/pages/post/detail/index?id=${e.detail.id}` });
  },
  onProject(e: UrlSelectEvent) {
    copy(e.detail.url);
  },
  onCopyRss() {
    copy(LINK.RSS);
  },
});
