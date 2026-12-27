import { API, CACHE } from "@constant/site";
import request from "@utils/site-request";
import type {
  Contact,
  Experience,
  OpenSource,
  PostDetail,
  PostSummary,
  Project,
  Site,
  SkillGroup,
} from "types/site";

const site = (force = false): Promise<Site> =>
  request.get<Site>(API.SITE, CACHE.STATIC_TTL, force);

const contacts = (force = false): Promise<Contact[]> =>
  request.get<Contact[]>(API.CONTACTS, CACHE.STATIC_TTL, force);

const projects = (force = false): Promise<Project[]> =>
  request.get<Project[]>(API.PROJECTS, CACHE.STATIC_TTL, force);

const openSource = (force = false): Promise<OpenSource[]> =>
  request.get<OpenSource[]>(API.OPEN_SOURCE, CACHE.STATIC_TTL, force);

const skills = (force = false): Promise<SkillGroup[]> =>
  request.get<SkillGroup[]>(API.SKILLS, CACHE.STATIC_TTL, force);

const experiences = (force = false): Promise<Experience[]> =>
  request.get<Experience[]>(API.EXPERIENCES, CACHE.STATIC_TTL, force);

const posts = (force = false): Promise<PostSummary[]> =>
  request.get<PostSummary[]>(API.POSTS, CACHE.STATIC_TTL, force);

const postDetail = (id: string, force = false): Promise<PostDetail> =>
  request.get<PostDetail>(
    `${API.POST_DETAIL}/${id}.json`,
    CACHE.DETAIL_TTL,
    force,
  );

export default {
  site,
  contacts,
  projects,
  openSource,
  skills,
  experiences,
  posts,
  postDetail,
};
