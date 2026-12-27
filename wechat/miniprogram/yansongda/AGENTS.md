# AGENTS.md

## 项目概述

该目录是微信小程序前端，使用 TypeScript 与微信小程序原生目录结构。**包管理器固定为 Bun**（非 pnpm/npm/yarn/deno）。

小程序工程根目录为 `wechat/miniprogram/yansongda/`，其中真正的小程序源码位于 `src/`（由 `project.config.json` 中 `miniprogramRoot: "src/"` 指定）。

## 目录结构

```
wechat/miniprogram/yansongda/
  src/                         # 小程序业务代码（miniprogramRoot）
  package.json                 # 脚本定义与依赖声明
  bun.lock                     # Bun 锁文件（必须提交）
  bunfig.toml                  # bun fmt / bun lint 配置
  tsconfig.json                # TypeScript 配置
  project.config.json          # 微信开发者工具配置
  project.private.config.json  # 个人本地配置（不提交）
  CHANGELOG.md
  .gitignore
```

`src/` 常见子目录：

- `src/pages/`：页面
- `src/components/`：组件
- `src/api/`：接口调用
- `src/utils/`：工具函数
- `src/types/`：类型声明
- `src/constant/`：常量定义
- `src/custom-tab-bar/`：自定义 tabBar
- `src/miniprogram_npm/`：微信开发者工具构建的 npm 产物（不提交）

## 路径别名

`tsconfig.json` 中已配置以下别名（基于工程根目录）：

- `@api/*`       → `src/api/*`
- `@utils/*`     → `src/utils/*`
- `@constant/*`  → `src/constant/*`
- `@components/*`→ `src/components/*`
- `types/*`      → `src/types/*`
- `tdesign-miniprogram/*` → `src/miniprogram_npm/tdesign-miniprogram/*`（运行时）或 `node_modules/tdesign-miniprogram/miniprogram_dist/*`（类型检查）

新增源码目录时，如需暴露给业务层 import，请同步更新 `tsconfig.json` 的 `paths`。

## 包管理与依赖

- **包管理器**：Bun（不是 pnpm）
- **锁文件**：`bun.lock`（必须提交）
- **安装依赖**：`bun install`
- **依赖解析**：Bun 通过 `package.json` 的 `dependencies` / `devDependencies` 自动创建 `node_modules/` 并保持 `bun.lock` 同步

## 构建 / 检查命令

所有命令在 `wechat/miniprogram/yansongda/` 目录下执行，使用 `bun run`：

```bash
bun install                     # 安装依赖（首次或依赖变更后）
bun run fmt:check               # 格式化检查（src）
bun run fmt                     # 自动格式化（src，含 import 排序）
bun run lint:check              # lint 检查（src）
bun run lint                    # lint 自动修复（src）
bun run typecheck               # TypeScript 类型检查（tsc --noEmit）
```

## 代码风格规范

- 使用 Bun 内置 `bun fmt`（格式化）与 `bun lint`（lint），无第三方依赖；配置文件为 `wechat/miniprogram/yansongda/bunfig.toml`（仅 `[fmt] sortImports = true`，其余取 Bun 默认：2 空格缩进、双引号、分号、printWidth 80、trailingComma all）
- 格式化与 lint 范围固定为 `src`（`src/miniprogram_npm/` 由 `.gitignore` 自动排除）
- `bun fmt` / `bun lint` 是 Bun ≥ 1.5.0 的内置命令；`package.json` 存在同名脚本时 `bun fmt` / `bun lint` 会优先执行脚本，因此脚本内一律带 `--no-script`
- 规则抑制注释使用 ESLint 语法（`// eslint-disable-next-line <rule> -- 原因`），不再使用 `biome-ignore`
- 提交前运行 `bun run fmt:check` 与 `bun run lint:check`，需要自动修复时运行 `bun run fmt` / `bun run lint`

## 开发约束

- 新增页面、组件、接口、工具函数时，优先沿用 `src/` 下现有目录组织
- 类型声明优先放在 `src/types/`
- 与后端 API 对接时，字段命名和含义应与后端保持一致，避免前端自行发明新语义
- 修改公共常量、接口模型或页面交互时，尽量保持微信小程序现有用法一致，避免无关重构

## CI 与提交流程

- 前端 CI 检查为：`bun install && bun run fmt:check && bun run lint:check && bun run typecheck`（CI 使用 Bun latest）
- 禁止提交：`node_modules/`、`src/miniprogram_npm/`、`project.private.config.json`、`.idea/`、`.vscode/`
- 必须提交：`bun.lock`

## 联动开发说明

- 本小程序是 yansongda.cn 个人站的移动端镜像，数据全部来自站点的只读 JSON 端点（`https://yansongda.cn/api/*.json`，契约见站点仓库 README「数据端点」），不再依赖 `application-rs` 后端
- 站点接口为只读 GET + CORS 通配，小程序端无需登录态；新增/调整字段需同步站点仓库端点与 `src/types/site.d.ts`
- 生产环境需在微信公众平台配置 request 合法域名 `https://yansongda.cn`

## NOTES

- 页面结构与站点导航一一对应：首页（`pages/home`）、文章列表/详情（`pages/post`）、项目（`pages/project`）、关于我（`pages/about`，即 tabBar 的「我的」）
- 站点数据请求统一走 `src/utils/site-request.ts`（本地缓存 + 过期降级），正文 HTML 由 `src/utils/site-html.ts` 转成 rich-text 可渲染的内联样式 HTML 并按 h2/h3 切片以支持目录跳转
- 站外链接（GitHub / 项目地址 / 联系方式）统一用 `wx.setClipboardData` 复制，不做 `web-view`
- 当前 CI 已接入 `bun run fmt:check`、`bun run lint:check` 与 `bun run typecheck`。
