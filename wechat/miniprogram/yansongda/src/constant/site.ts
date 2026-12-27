const API = {
  BASE: "https://yansongda.cn",
  SITE: "/api/site.json",
  CONTACTS: "/api/contacts.json",
  PROJECTS: "/api/projects.json",
  OPEN_SOURCE: "/api/open-source.json",
  SKILLS: "/api/skills.json",
  EXPERIENCES: "/api/experiences.json",
  POSTS: "/api/posts/list.json",
  POST_DETAIL: "/api/posts/detail",
};

const CACHE = {
  PREFIX: "site_cache:",
  // 站点数据在构建期生成，更新频率低，本地缓存 30 分钟
  STATIC_TTL: 30 * 60 * 1000,
  // 文章正文体积较大，缓存 24 小时
  DETAIL_TTL: 24 * 60 * 60 * 1000,
};

const LINK = {
  GITHUB: "https://github.com/yansongda",
  RSS: "https://yansongda.cn/rss.xml",
};

const PROFILE_DEFAULT = {
  name: "",
  headline: "",
  typing: [] as string[],
  location: "",
  since: "",
  title: "",
  tags: "",
  bio: [] as string[],
  avatar: "",
  donate: "",
  rss: LINK.RSS,
};

const PAGE_SIZE = 10;

export { API, CACHE, LINK, PAGE_SIZE, PROFILE_DEFAULT };
