# AGENTS.md — AI 协作规范

本文件约束所有 AI 代理（Claude Code、Copilot Agent 等）在本仓库中的行为。人类协作者也建议遵守。

## 1. 项目与发布模型

- Hexo 8 静态博客，主题 chan（基于 fork 定制）以普通文件存放在 `themes/chan/`（vendored，非 submodule）。
- 发布链路：`git push origin main` → GitHub Actions（`.github/workflows/deploy.yml`）→ `hexo generate` → GitHub Pages；对外由 EdgeOne 加速域名 `blog.xubuyuan.top` 访问。
- **push 到 main 即生产发布，没有撤销窗口。** AI 不得自行 push、不得修改 workflow、不得尝试任何本地部署动作。
- 本地 `_config.yml` 的 `deploy.type` 为空，`hexo deploy` 是空操作，不要启用它。

## 2. 日常命令（tools/blog.ps1）

| 命令 | 作用 |
|---|---|
| `blog new "标题"` | 创建文章并打开编辑器（`-NoEdit` 跳过打开） |
| `blog edit [关键词]` | 打开文章；无参数打开最近修改的一篇 |
| `blog preview [-Port 4000] [-Clean] [-Draft]` | 本地预览，Ctrl+C 停止 |
| `blog upload [-Path 文件...]` | 上传图片；无参数读剪贴板截图，链接自动入剪贴板 |
| `blog publish` | 校验、本地构建、commit、push（唯一发布动作） |
| `blog status` | 仓库与环境状态，只读 |
| `blog doctor [-Fix] [-InitConfig] [-CheckNet]` | 环境诊断与自愈 |

## 3. 文章创建规范

- 一律用 `blog new "标题"` 创建，**不要手工拼文件名或改名**；文件名由 Hexo slugize 生成（中文保留、空格转连字符），front-matter 的 `title` 保留原始标题。
- front-matter 必备 `title`、`date`、`tags`、`categories`；`abbrlink` 由 hexo-abbrlink 在首次 `hexo generate` 时自动回填，**不要手写或修改**。
- 新文章的 tags/categories 统一 YAML 列表写法（存量文章中的字符串写法保留，不回溯修改）：
  ```yaml
  tags:
    - 标签
  categories:
    - 分类
  ```
- 正文使用标准 Markdown + Hexo 已支持的语法；代码块注明语言。

## 4. 图片铁律

1. 文章图片**必须**是图床远程 URL（`https://...`），上传只走 `blog upload`。
2. 禁止把文章图片放进 `source/`（`source/img/` 仅限头像、背景等站点素材）。
3. 禁止开启 post asset folder、禁止 `![[...]]` 等 Obsidian wikilink/embed 语法、禁止相对路径图片。
4. 图床凭据只存在仓库外的 `~/.blog/config.json`；**任何 token、密钥不得写入仓库、日志、提交信息或对话外的请求**。
5. 无凭据调试上传链路时只能用 `blog upload -DryRun`。

## 5. 修改边界（白名单制）

- 允许直接修改：`source/_posts/` 中的新文章、`source/about/`、`source/subscribe/`、`source/_data/` 数据文件、根级文档（`README.md`、`AGENTS.md`、`RUNBOOK.md`）、`tools/` 下的 CLI。
- 不要新建仓库根 `scripts/` 目录：Hexo 会自动加载其中的文件作为插件，CLI 刻意放在 `tools/` 避开该约定。
- 除非用户明确点名，禁止修改：`themes/` 整个目录、`_config.yml`、`.github/`、`package.json` 与 `package-lock.json`、历史文章的 front-matter。
- 不做无关重构；不新增 npm 依赖；不引入数据库、常驻进程或 Web 管理系统。
- 历史文章正文（含其中对旧工作流的叙述）只改正事实性错误，且需用户确认。

## 6. Git 与发布纪律

- 只有用户明确表达“发布 / push / 上线”时，才能执行 `blog publish` 或等价的 commit + push；其余情况改动保留在工作区或本地分支。
- commit message 沿用中文前缀约定：`post:` 文章、`fix:` 修复、`chore:` 杂项、`sync:` 同步。
- 禁止 force push、禁止 `--no-verify`、禁止自动 pull/rebase（落后远程时停下来交用户决策）。
- 工作区出现未跟踪文件时不得擅自 `git add -A`，逐一确认路径。

## 7. 验证要求

- 内容或配置改动后，以 `npx hexo clean; npx hexo generate` 退出码 0 为准；检查 `public/` 产物（文章 HTML 数、`search.xml`、`bangumi/index.html`、`subscribe/index.html`、`rss.xml`、`atom.xml`）。
- **不许把 push 当验证。** 本地构建不过的内容不得进入提交。
- CLI 改动后按 `README.md` 的命令清单做手工验证，上传类测试默认 `-DryRun`。

## 8. 凭据与安全

- 仓库内任何文件不得出现真实密钥；发现疑似泄漏立即告知用户，不要自行传播。
- `.gitignore` 中的凭据预防规则（`.blog/`、`*.secret.json`、`.env` 等）不得删除。
- 向外部服务发请求时不得携带用户身份信息（用户名、邮箱、域名以外的个人数据）。
