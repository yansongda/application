import type { PostContent, PostSection } from "types/site";

const PRE_EXTRA =
  "display:block;padding:12px;border-radius:8px;font-size:12px;line-height:1.7;overflow-x:auto;";
const IMG_EXTRA =
  "display:block;max-width:100%;height:auto;margin:12px 0;border-radius:12px;";
const TABLE_EXTRA = "width:100%;border-collapse:collapse;font-size:13px;";
const CELL_EXTRA = "padding:6px 8px;border:1px solid #e5e7eb;";
const BLOCKQUOTE_EXTRA =
  "margin:12px 0;padding:8px 12px;border-left:3px solid #d1d5db;color:#4b5563;";
const LINK_EXTRA = "color:#2563eb;";
const INLINE_CODE_EXTRA =
  "padding:1px 4px;border-radius:4px;background-color:#f3f4f6;font-size:13px;";
const H2_EXTRA =
  "margin:28px 0 12px;font-size:20px;font-weight:700;line-height:1.4;color:#171717;";
const H3_EXTRA =
  "margin:20px 0 8px;font-size:16px;font-weight:700;line-height:1.4;color:#262626;";
const P_EXTRA = "margin:12px 0;";
const LIST_EXTRA = "margin:12px 0;padding-left:20px;";
const LI_EXTRA = "margin:6px 0;";

const PRE_PLACEHOLDER = "@@PRE_BLOCK_@@";
const HEADING = /<h([23])\b[^>]*>([\s\S]*?)<\/h\1>/g;

interface RawSection {
  title: string;
  depth: number;
  raw: string;
}

/** 给标签追加内联样式并去掉 class（rich-text 不支持外部 class 样式） */
const withStyle = (tag: string, extra: string): string => {
  const cleaned = tag.replace(/\sclass=("[^"]*"|'[^']*')/g, "");
  const matched = cleaned.match(/\sstyle=("([^"]*)"|'([^']*)')/);

  if (matched) {
    const existing = (matched[2] ?? matched[3] ?? "").trim();
    const prefix =
      existing === "" || existing.endsWith(";") ? existing : `${existing};`;

    return cleaned.replace(matched[0], ` style="${prefix}${extra}"`);
  }

  return cleaned.replace(/(\/?>)$/, ` style="${extra}"$1`);
};

const stripTags = (html: string): string =>
  html
    .replace(/<[^>]+>/g, "")
    .replace(/\s+/g, " ")
    .trim();

/** 把正文 HTML 转换成 rich-text 可直接渲染的内联样式 HTML */
const styleHtml = (html: string): string => {
  const preBlocks: string[] = [];
  const protectedHtml = html.replace(
    /<pre\b[^>]*>[\s\S]*?<\/pre>/g,
    (block) => {
      preBlocks.push(
        block.replace(/<pre\b[^>]*>/, (tag) => withStyle(tag, PRE_EXTRA)),
      );

      return `${PRE_PLACEHOLDER}${preBlocks.length - 1}@@`;
    },
  );

  const styled = protectedHtml
    .replace(/<h2\b[^>]*>/g, (tag) => withStyle(tag, H2_EXTRA))
    .replace(/<h3\b[^>]*>/g, (tag) => withStyle(tag, H3_EXTRA))
    .replace(/<p\b[^>]*>/g, (tag) => withStyle(tag, P_EXTRA))
    .replace(/<(?:ul|ol)\b[^>]*>/g, (tag) => withStyle(tag, LIST_EXTRA))
    .replace(/<li\b[^>]*>/g, (tag) => withStyle(tag, LI_EXTRA))
    .replace(/<img\b[^>]*>/g, (tag) => withStyle(tag, IMG_EXTRA))
    .replace(/<table\b[^>]*>/g, (tag) => withStyle(tag, TABLE_EXTRA))
    .replace(/<(?:th|td)\b[^>]*>/g, (tag) => withStyle(tag, CELL_EXTRA))
    .replace(/<blockquote\b[^>]*>/g, (tag) => withStyle(tag, BLOCKQUOTE_EXTRA))
    .replace(/<a\b[^>]*>/g, (tag) => withStyle(tag, LINK_EXTRA))
    .replace(/<code\b[^>]*>/g, (tag) => withStyle(tag, INLINE_CODE_EXTRA));

  return styled.replace(
    new RegExp(`${PRE_PLACEHOLDER}(\\d+)@@`, "g"),
    (_match, index: string) => preBlocks[Number(index)],
  );
};

/** 以 h2/h3 为界把正文切分为多个区块，便于目录跳转（rich-text 内节点无法定位） */
const splitSections = (html: string): RawSection[] => {
  const matches = [...html.matchAll(HEADING)];

  if (matches.length === 0) {
    return [{ title: "", depth: 0, raw: html }];
  }

  const sections: RawSection[] = [];
  const preamble = html.slice(0, matches[0].index ?? 0);

  if (preamble.trim() !== "") {
    sections.push({ title: "", depth: 0, raw: preamble });
  }

  matches.forEach((match, index) => {
    const start = match.index ?? 0;
    const end =
      index + 1 < matches.length
        ? (matches[index + 1].index ?? html.length)
        : html.length;

    sections.push({
      title: stripTags(match[2]),
      depth: Number(match[1]),
      raw: html.slice(start, end),
    });
  });

  return sections;
};

const buildContent = (html: string): PostContent => {
  // 标题锚点（<a class="heading-anchor">）在 rich-text 内不可点击，直接去掉保留文字
  const cleaned = html.replace(
    /<a\b[^>]*class="heading-anchor"[^>]*>([\s\S]*?)<\/a>/g,
    "$1",
  );

  const sections = splitSections(cleaned)
    .filter((section) => section.raw.trim() !== "")
    .map<PostSection>((section, index) => ({
      id: `sec-${index}`,
      title: section.title,
      depth: section.depth,
      html: styleHtml(section.raw),
    }));

  return {
    sections,
    toc: sections
      .filter((section) => section.depth > 0)
      .map((section) => ({
        id: section.id,
        title: section.title,
        depth: section.depth,
      })),
  };
};

export { buildContent };
