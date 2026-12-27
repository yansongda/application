import { API, CACHE } from "@constant/site";
import logger from "@utils/logger";

interface CacheEntry<T> {
  at: number;
  data: T;
}

const keyOf = (path: string): string => `${CACHE.PREFIX}${path}`;

const readCache = <T>(path: string): CacheEntry<T> | null => {
  try {
    const entry = wx.getStorageSync(keyOf(path)) as CacheEntry<T> | "";

    if (!entry || typeof entry !== "object" || !("data" in entry)) {
      return null;
    }

    return entry;
  } catch (e) {
    logger.warning("读取站点数据缓存失败", path, e);

    return null;
  }
};

const writeCache = <T>(path: string, data: T): void => {
  try {
    wx.setStorageSync(keyOf(path), { at: Date.now(), data });
  } catch (e) {
    logger.warning("写入站点数据缓存失败", path, e);
  }
};

const fetchJson = <T>(path: string): Promise<T> =>
  new Promise<T>((resolve, reject) => {
    wx.request({
      url: `${API.BASE}${path}`,
      method: "GET",
      timeout: 8000,
      success: (res) => {
        if (res.statusCode !== 200) {
          reject(new Error(`站点接口返回异常状态码 ${res.statusCode}`));

          return;
        }

        resolve(res.data as unknown as T);
      },
      fail: (err) => {
        reject(new Error(err.errMsg || "站点接口请求失败"));
      },
    });
  });

/**
 * 请求站点只读 JSON 端点，带本地缓存与过期降级：
 * 缓存未过期且非强制刷新时直接返回缓存；请求失败时若有旧缓存则降级返回旧缓存。
 */
const get = async <T>(path: string, ttl: number, force = false): Promise<T> => {
  const cached = readCache<T>(path);

  if (!force && cached && Date.now() - cached.at < ttl) {
    return cached.data;
  }

  try {
    const data = await fetchJson<T>(path);

    writeCache(path, data);

    return data;
  } catch (e) {
    logger.error("站点接口请求失败", path, e);

    if (cached) {
      return cached.data;
    }

    throw e instanceof Error ? e : new Error("站点接口请求失败");
  }
};

export default { get };
