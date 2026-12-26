export interface Profile {
  name: string;
  headline: string;
  typing: string[];
  location: string;
  since: string;
  title: string;
  tags: string;
  bio: string[];
  avatar: string;
  donate: string;
  rss: string;
}

export interface Stat {
  value: string;
  label: string;
}

export interface Site {
  profile: Profile;
  stats: Stat[];
}

export interface PostSummary {
  id: string;
  title: string;
  description: string;
  date: string;
  categories: string[];
  link: string;
}

export interface PostDetail extends PostSummary {
  html: string;
}

export interface Project {
  name: string;
  description: string;
  url: string;
}

export interface OpenSource {
  name: string;
  description: string;
  url: string;
  stars: number;
  language: string;
}

export interface Skill {
  name: string;
  note: string;
}

export interface SkillGroup {
  category: string;
  emoji: string;
  note: string;
  skills: Skill[];
  wide?: boolean;
}

export interface Experience {
  dates: string;
  role: string;
  company: string;
  description: string;
}

export interface Contact {
  label: string;
  value: string;
  url: string;
}

export interface TocItem {
  id: string;
  title: string;
  depth: number;
}

export interface PostSection {
  id: string;
  title: string;
  depth: number;
  html: string;
}

export interface PostContent {
  sections: PostSection[];
  toc: TocItem[];
}
