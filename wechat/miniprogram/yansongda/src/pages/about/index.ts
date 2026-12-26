import api from "@api/site";
import { LINK, PROFILE_DEFAULT } from "@constant/site";
import copy from "@utils/clipboard";
import type { Contact, Experience, OpenSource, SkillGroup } from "types/site";

interface CopyTapEvent {
  currentTarget: {
    dataset: {
      value: string;
    };
  };
}

Page({
  data: {
    loading: true,
    error: "",
    profile: PROFILE_DEFAULT,
    skills: [] as SkillGroup[],
    experiences: [] as Experience[],
    openSource: [] as OpenSource[],
    contacts: [] as Contact[],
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
    return Promise.all([
      api.site(force),
      api.skills(force),
      api.experiences(force),
      api.openSource(force),
      api.contacts(force),
    ])
      .then(([site, skills, experiences, openSource, contacts]) => {
        this.setData({
          loading: false,
          error: "",
          profile: site.profile,
          skills,
          experiences,
          openSource,
          contacts,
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
  onDonate() {
    if (this.data.profile.donate === "") {
      return;
    }

    wx.previewImage({ urls: [this.data.profile.donate] });
  },
  onCopy(e: CopyTapEvent) {
    copy(e.currentTarget.dataset.value);
  },
});
