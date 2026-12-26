# RUNBOOK — 青鸢之亭

本文档记录当前站点架构、日常操作、部署故障处理与重建步骤。旧的 VPS / openresty / rsync 发布链路已退出，历史说明已删除。

## 1. 架构总览

```
本地 / Obsidian 写作
      │ git push origin main
      ▼
GitHub 仓库 XuBuYuan17/XuBuYuan17.github.io
      │
      ├─ Build and Deploy（.github/workflows/deploy.yml）
      │    push / workflow_dispatch 触发
      │    npm ci → hexo clean && hexo generate
      │    → configure-pages → upload-pages-artifact → deploy-pages
      │    → （可选）清除 EdgeOne 缓存 → 双入口验证
      │
      └─ Bangumi Data（.github/workflows/bangumi.yml）
           cron 每日 03:17 / 15:17 UTC（北京时间 11:17 / 23:17）
           更新 source/_data/bangumis.json → commit → gh workflow run "Build and Deploy"

GitHub Pages：https://xubuyuan17.github.io/（源站，不绑定自定义域）
      ▲
EdgeOne：CNAME blog.xubuyuan.top → blog.xubuyuan.top.eo.dnse1.com
         源站 xubuyuan17.github.io（HTTPS/443），回源 HOST = xubuyuan17.github.io
      ▲
https://blog.xubuyuan.top/
```

要点：

- **push 到 main 即生产发布**，没有撤销窗口；拿不准先在本地 `npx hexo clean; npx hexo generate` 验证。
- GitHub Pages 使用官方 Actions 部署（`build_type: workflow`），**不要在仓库 Settings → Pages 绑定自定义域**，否则 `xubuyuan17.github.io` 会被 301 且与 EdgeOne 冲突。
- 旧 VPS 上的站点不再随仓库更新，仅作为迁移过渡期的回退源保留（如仍在运行）。

## 2. 关键文件

| 路径 | 说明 |
|---|---|
| `_config.yml` | Hexo 站点配置：`theme: chan`、`archive_generator.per_page: 0`、追番插件与本地搜索配置 |
| `themes/chan/_config.yml` | 主题配置：导航、头像、默认明暗、侧栏位置、CC 协议等 |
| `themes/chan/layout/` | 页面模板（首页 / 文章 / 分类标签归档 / 装备 / 关于 / 订阅） |
| `themes/chan/source/styles/chan.css` | 全部样式与设计 tokens（明暗双主题） |
| `themes/chan/source/scripts/main.js` | 全部交互脚本（主题切换、侧栏、搜索、目录、阅读进度、灯箱、动画等） |
| `themes/chan/scripts/feed.js` | RSS / Atom 生成器（无额外依赖） |
| `themes/chan/scripts/helpers.js` | 模板辅助函数（文章纯文本摘要） |
| `source/_data/announcements.yml` | 首页公告数据，可自定义发布多条 |
| `source/_data/equipment.yml` | 装备页数据 |
| `source/_data/bangumis.json` | 追番缓存，由工作流自动更新 |
| `source/about/index.md` | 关于页正文 |
| `source/subscribe/index.md` | 订阅页（使用主题 `subscribe` 布局） |
| `themes/chan/scripts/` | 主题脚本（自动被 Hexo 加载） |

## 3. 站点功能说明

- **主题与配色**：默认深色，可在右上角切换并记住选择；设计 tokens 在 `chan.css` 顶部 `:root` / `html[data-theme="dark"]`。
- **刷新 / 直接打开**：播放“留白排版”入场动画（`reload` 强制播放；站内点击跳转和浏览器前进后退跳过）。
- **站内跳转**：View Transitions 过渡，文章标题共享元素；不支持的环境退回轻量淡入。
- **首页公告**：编辑 `source/_data/announcements.yml`。字段：`id`、`content`、`title`、`date`、`level`（info / update / important）、`expires`、`link`、`link_text`、`dismissible`、`pin`。访客关闭状态按 `id` 存在浏览器本地，换新 `id` 可重新推送。
- **装备页**：编辑 `source/_data/equipment.yml`；支持分组、类别、设备字段（`name`、`specification`、`description`、`image`、`link`）；页面支持封面图片点击放大预览。
- **归档页**：横向时间线，整页展示（`archive_generator.per_page: 0`）。
- **文章页**：目录高亮、字号切换、阅读进度、回到顶部、代码复制与语言标记、图片预览、标题锚点、上一篇/下一篇。
- **订阅**：`/subscribe/` 页 + `/rss.xml`、`/atom.xml`；生成器读取全部文章按时间倒序取最新 20 篇，`<head>` 已输出自动发现链接。

## 4. 日常流程

### 本地预览

```powershell
blog preview
# 或
npx hexo server --port 4000
```

### 本地构建验证

```powershell
npx hexo clean
npx hexo generate
```

退出码应为 0；检查 `public/` 产物：

- 文章 HTML 数量与 `source/_posts/` 一致（有分页时按每页 10 篇计）
- `search.xml`
- `bangumi/index.html`
- `equipment/index.html`、`about/index.html`、`subscribe/index.html`
- `categories/index.html`、`tags/index.html`、`archives/index.html`（无 `archives/page/2`）
- `rss.xml`、`atom.xml`（合法 XML，条目数 = 文章数，最多 20）

### 发布

```powershell
blog publish
```

等价于校验 + 本地构建 + commit + `git push origin main`，随后 GitHub Actions 自动部署。

## 5. GitHub Pages 部署工作流

`deploy.yml` 步骤：

1. checkout / setup-node 24 / `npm ci`
2. `npx hexo clean && npx hexo generate`
3. `actions/configure-pages` → `actions/upload-pages-artifact`（`public/`）→ `actions/deploy-pages`
4. 可选：`Purge EdgeOne cache`（配置了 `EO_ZONE_ID / EO_SECRET_ID / EO_SECRET_KEY` 才执行，失败不阻塞部署）
5. 公网验证：`https://xubuyuan17.github.io/` 与 `https://blog.xubuyuan.top/`

所有第三方 action 均 pin 到 commit SHA。`concurrency: pages` 排队不取消。

## 6. EdgeOne 配置与常见故障

| 现象 | 原因 | 处理 |
|---|---|---|
| 自定义域名还是旧页面 / 旧主题 | EdgeOne 回源仍指向旧 VPS，或缓存未刷新 | 控制台把源站改为 `xubuyuan17.github.io`（HTTPS 443），回源 HOST 设为 `xubuyuan17.github.io`，然后刷新缓存 |
| 自定义域名 404 | 回源 HOST 仍是加速域名，GitHub Pages 不识别 | 回源 HOST 改为 `xubuyuan17.github.io` |
| 部署成功但域名没更新 | 未刷新 EdgeOne 缓存 | 控制台手动刷新，或配置 `EO_*` secrets 让工作流自动刷新 |
| `github.io` 301 到自定义域名 | 在 Pages 设置里误绑了自定义域 | 清空 Settings → Pages → Custom domain |
| `github.io` 404 | Pages 来源不是 GitHub Actions 或部署未成功 | 检查 Settings → Pages 与 Actions 日志 |
| 部署日志 `Purge EdgeOne cache` 跳过 | 未配置 `EO_*` secrets | 正常跳过；需要自动刷新时在 Secrets 配置三项 |
| Actions 构建失败 | 模板/插件报错 | 本地 `npx hexo clean && npx hexo generate` 复现并修复后再推送 |

### 可选 secrets（自动刷新 EdgeOne）

| Secret | 用途 |
|---|---|
| `EO_ZONE_ID` | EdgeOne 站点 ID |
| `EO_SECRET_ID` | 腾讯云子账号 SecretId（仅授予缓存刷新权限） |
| `EO_SECRET_KEY` | 对应 SecretKey |

### 回滚

- 代码回滚：`git revert <commit>` 后 push，触发一次新部署（禁止 force push）。
- 域名回退：在 EdgeOne 把源站改回旧 VPS（若仍可用）；这是临时手段。

## 7. 首次部署 / 灾难恢复

需要的外部资产（存密码管理器，仓库内没有）：域名 DNS（DNSPod）、EdgeOne 控制台、图床凭据（`~/.blog/config.json`）。

1. 克隆仓库并 `npm ci`，确认 `npx hexo clean; npx hexo generate` 成功。
2. GitHub 仓库 Settings → Pages：Source 选 **GitHub Actions**，Custom domain 留空。
3. push `main`，确认 Build and Deploy 成功、`https://xubuyuan17.github.io/` 显示新站。
4. EdgeOne：域名 `blog.xubuyuan.top`；DNS CNAME → `blog.xubuyuan.top.eo.dnse1.com`；源站 `xubuyuan17.github.io` HTTPS 443；回源 HOST `xubuyuan17.github.io`；证书由 EdgeOne/1Panel 体系维持。
5. 按需配置 `EO_*` secrets。

## 8. 凭据与安全

- 图床凭据只在 `~/.blog/config.json`（仓库外）；模板 `tools/blog.config.example.json` 无真实密钥。
- `.gitignore` 中凭据预防规则（`.blog/`、`*.secret.json`、`.env` 等）不得删除。
- 仓库内不得出现任何真实 token / 私钥；发现疑似泄漏立即处理。
