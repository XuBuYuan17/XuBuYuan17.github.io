# 青鸢之亭

个人 Hexo 博客源码，线上地址：<https://blog.xubuyuan.top>

写作流：Markdown 文章 + 独立图床 + git；推送到 `main` 后由 GitHub Actions 自动构建并 rsync 部署到自建 VPS（openresty 托管静态文件）。本地没有数据库、常驻服务或 Web 后台。

## 环境要求

- Windows 11 + PowerShell 7.2+
- Node.js 24、npm、git

## 首次初始化

```powershell
git clone https://github.com/XuBuYuan17/XuBuYuan17.github.io.git
cd XuBuYuan17.github.io
npm ci
pwsh tools\blog.ps1 doctor -Fix          # 注册全局 blog 命令（写 $PROFILE，自动备份）
pwsh tools\blog.ps1 doctor -InitConfig   # 生成 ~/.blog/config.json
# 编辑 ~/.blog/config.json 填入图床凭据，然后重开 PowerShell
blog doctor
```

## 命令速查

| 命令 | 说明 |
|---|---|
| `blog new "标题"` | 新建文章（中文文件名可用，空格自动转连字符）并打开编辑器 |
| `blog edit [关键词]` | 按名称片段打开文章；不带参数打开最近修改的一篇 |
| `blog preview` | 本地预览 <http://localhost:4000/>，Ctrl+C 停止；`-Port` 换端口、`-Clean` 清缓存、`-Draft` 含草稿 |
| `blog upload` | 上传剪贴板里的截图，Markdown 链接自动复制到剪贴板 |
| `blog upload -Path a.png b.jpg` | 上传指定文件（支持通配符）；`-Html` 输出 `<img>`，`-DryRun` 不触网演练 |
| `blog publish` | 校验内容 → 本地 `hexo generate` 门禁 → 自动生成提交信息 → commit → push，推送即触发线上部署 |
| `blog status` | 查看分支、改动、环境、配置与文章数（只读） |
| `blog doctor` | 诊断环境；`-Fix` 修复全局命令、`-InitConfig` 生成配置、`-CheckNet` 探测图床连通性 |

## 图片与图床

- 文章图片只允许图床远程 URL，不要放进 `source/`，也不要用相对路径或 Obsidian 语法。
- 配置文件：`~/.blog/config.json`（仓库外，不会提交）。模板见 `tools/blog.config.example.json`，内置两个适配器：
  - `lsky`：通用 Token/multipart 型，改字段即可兼容兰空 Lsky Pro、SM.MS、Chevereto，参数对照见模板的 `_presets`。
  - `s3`：AWS SigV4 型，实测目标 Cloudflare R2，同协议兼容腾讯云 COS；`endpoint` 用于上传，`publicBaseUrl` 用于拼最终链接（可接自定义 CDN 域名）。
- 换图床只需改配置里的 `provider` 和对应配置块，CLI 脚本不用动。新增适配器的方法见 `tools/blog.ps1` 中 adapter 区的统一签名。

## 发布模型

```
本地写 Markdown
   └─ blog upload（截图 → 图床 → 链接入剪贴板）
   └─ blog publish（校验 + 构建 + commit + push main）
        └─ GitHub Actions：hexo clean/generate → rsync → VPS openresty 目录
```

`blog publish` 的安全机制：只允许在 `main` 分支执行、落后远程时中止且不自动 pull、未跟踪文件需显式确认、wikilink/本地图片直接拦截、构建失败不提交、永不 force push。拿不准时先加 `-DryRun` 看全过程不写入。

## 常见问题

- **提示 node_modules 不存在**：仓库根执行 `npm ci`。
- **剪贴板取不到图**：先用 Win+Shift+S 或截图工具复制位图；也可以 `blog upload -Path 文件`。
- **4000 端口被占用**：`blog preview -Port 4010`。
- **push 被拒**：多为远程有新提交或认证失败，本地 commit 已保留，按 `blog status` 提示处理后重试。
- **`blog` 命令不识别**：重开 PowerShell，或执行 `. $PROFILE`；仍不行就跑 `blog doctor -Fix`。

## 目录说明

```
tools/blog.ps1                   单文件 CLI（全部日常操作）
tools/blog.config.example.json   图床/编辑器配置模板（无真实凭据）
deploy/remote-deploy.sh          VPS 端原子部署脚本（版本切换/回滚）
scaffolds/                       Hexo 文章模板
source/_posts/                   文章（平铺 Markdown）
source/_data/                    追番缓存、装备等站点数据
source/img/                      头像、背景等站点素材（非文章图床）
themes/anzhiyu/                  主题（vendored，勿手改）
.github/workflows/deploy.yml     构建与 VPS 部署流水线（push 触发）
.github/workflows/bangumi.yml    追番数据定时刷新
```

- 完整流程、故障处理与灾难恢复：[RUNBOOK.md](RUNBOOK.md)
- AI 协作者请先读 [AGENTS.md](AGENTS.md)。
