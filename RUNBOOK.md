# 青鸢之亭 · 完整流程与运维手册

本手册是博客系统的唯一权威文档，覆盖日常操作、发布链路、故障处理与灾难恢复。
所有平台特性、路径、账号均为 2026-12 迁移时的实测结果，不是推测。

---

## 1. 系统全景

### 1.1 三层拓扑

```text
┌─────────────── 你的 Windows 电脑 ───────────────┐
│  git 仓库（Hexo 源站，纯 Markdown）              │
│  blog 命令（tools/blog.ps1，单文件 PowerShell）  │
│  图床凭据：~/.blog/config.json（仓库外）          │
└───────────────────┬─────────────────────────────┘
                    │ git push origin main（HTTPS）
                    ▼
┌─────────────── GitHub 仓库 ─────────────────────┐
│  Build and Deploy：push 触发，构建整包并部署      │
│  Bangumi Data：每日两次刷新追番，级联触发部署     │
│  Secrets：VPS_SSH_KEY / VPS_HOST / VPS_USER      │
└───────────────────┬─────────────────────────────┘
                    │ scp 整包 + ssh 远程命令（ED25519 密钥，root 身份）
                    ▼
┌─────────────── HK VPS（Rocky 9.8）──────────────┐
│  容器 1Panel-openresty-YOJA                       │
│  挂载 /opt/1panel/www → 容器内 /www               │
│  站点：/opt/1panel/www/sites/blog/index/          │
│    ├─ releases/<时间戳>-<随机>/   不可变版本      │
│    └─ current → releases/...      相对符号链接    │
│  nginx root：/www/sites/blog/index/current       │
└───────────────────┬─────────────────────────────┘
                    ▼
              https://blog.xubuyuan.top
```

### 1.2 核心设计原则

1. **内容与平台解耦**：文章是纯标准 Markdown，零 Hexo 标签插件、零本地图片依赖，换任何静态生成器都能接盘。
2. **服务目录与暂存区分离**：nginx 只读 `current` 符号链接；新版本在 `releases/` 里完整解包、校验后才原子切换，线上不存在"传到一半"的状态。
3. **本地无状态**：数据库、构建产物、部署动作都不在本地，换电脑只需 clone + `npm ci`。
4. **失败不污染线上**：构建失败不产生部署；解包/健康检查失败自动回滚；回滚本身只需改一个符号链接。

---

## 2. 新机器初始化（一次性）

前置：Windows 11、PowerShell 7.2+、Node.js 24、git、GitHub CLI（`gh auth login` 已认证）。

```powershell
git clone https://github.com/XuBuYuan17/XuBuYuan17.github.io.git
cd XuBuYuan17.github.io
npm ci
pwsh tools\blog.ps1 doctor -Fix          # 向 $PROFILE 注册全局 blog 函数（自动备份旧 profile）
pwsh tools\blog.ps1 doctor -InitConfig   # 生成 ~/.blog/config.json（仓库外，不入库）
# 编辑 ~/.blog/config.json 填入图床凭据，重开 PowerShell
blog doctor                              # 全部 OK 即就绪
```

---

## 3. 日常详细流程

### 3.1 写文章

```powershell
blog new "文章标题"
```

- 包装 `hexo new`：中文文件名原样保留、空格转连字符，front-matter 的 title 保留原文，自动打开编辑器（默认 VS Code）。
- front-matter 必备 `title / date / tags / categories`；`abbrlink` 由插件在首次构建时自动回填，**不要手写**。
- tags/categories 统一 YAML 列表写法：
  ```yaml
  tags:
    - 标签
  categories:
    - 分类
  ```
- 历史文章的字符串写法（`tags: note`）保留即可，不回溯修改。

### 3.2 插图（图片一律走图床，不进仓库）

```powershell
# 方式一：截图（Win+Shift+S）后直接执行，自动读剪贴板位图
blog upload
# 方式二：指定文件，支持多文件和通配符
blog upload -Path a.png b.jpg
blog upload -Path .\screenshots\*.png
# 输出 HTML 标签而非 Markdown
blog upload -Html
# 无图床凭据时演练全流程，不触网
blog upload -DryRun
```

行为：上传成功后 Markdown 链接自动复制到剪贴板，直接粘进文章；临时位图文件自动清理。
图床配置在 `~/.blog/config.json`，两个内置适配器：

- `lsky`：通用 Token/multipart 型，改字段即可兼容兰空 Lsky Pro、SM.MS、Chevereto（参数对照见 `tools/blog.config.example.json` 的 `_presets`）。
- `s3`：AWS SigV4 型，适配 Cloudflare R2、腾讯云 COS，`endpoint` 用于上传、`publicBaseUrl` 用于拼最终链接。

换图床只改配置里的 `provider` 指针，脚本不动。

### 3.3 本地预览

```powershell
blog preview              # http://localhost:4000/，Ctrl+C 停止
blog preview -Port 4010   # 端口占用时
blog preview -Clean       # 先清缓存
blog preview -Draft       # 含草稿
```

### 3.4 发布（唯一的上线动作）

```powershell
blog publish
```

执行前依次过七道门禁，任一失败立即中止、不做任何 git 写入：

1. 当前分支必须是 main；
2. `git fetch` 后若落后远程则中止（永不自动 pull/rebase）；
3. 未跟踪文件需显式确认（非交互环境用 `-IncludeUntracked`）；
4. front-matter 校验，缺 title/date 直接拦截；
5. 出现 `[[wikilink]]` 或本地相对路径图片直接拦截；
6. 本地 `hexo generate` 构建门禁（在 `git add` 之前跑，兼容 abbrlink 回填改写源文件）；
7. 自动生成中文 commit message（`post:/fix:/chore:` 前缀），commit 后 push main。

常用参数：`-Message "自定义信息"`、`-DryRun`（全流程演练不写入）、`-NoBuild`（跳过构建，风险自负）。
**push main 即触发线上部署，没有撤销窗口**；拿不准先 `-DryRun`。

### 3.5 状态与诊断

```powershell
blog status   # 只读：分支、改动计数、环境、配置 provider、文章数、构建时间
blog doctor   # 环境体检，FAIL 项附修复建议；-Fix 修全局命令，-CheckNet 探测图床连通性
```

---

## 4. 一次发布的完整技术链路

### 4.1 GitHub Actions（.github/workflows/deploy.yml）

push main 或手动 dispatch 触发，`concurrency: deploy` 排队不取消（保证部署完整跑完）：

1. checkout（action pin 到 commit SHA，不用浮动 tag）；
2. setup-node 24 + npm 缓存；
3. `npm ci`；
4. `hexo clean && hexo generate`；
5. `tar czf release.tar.gz -C public .`（全站约 84 文件、7.2MB）；
6. ssh-agent 加载 `VPS_SSH_KEY`；
7. `ssh-keyscan` 登记 VPS 主机密钥，**扫不到结果即中止**（不接受未知主机），再做一次 SSH 连通性测试；
8. scp 上传整包与 `deploy/remote-deploy.sh` 到 root 家目录；
9. 远程执行原子部署（见 4.2）；
10. runner 从公网验证 `https://blog.xubuyuan.top/` 返回 2xx。

### 4.2 VPS 端原子部署（deploy/remote-deploy.sh）

```text
解包 release.tar.gz → releases/<时间戳>-<随机>/
   ↓ 校验 index.html 存在且非空（失败：删半成品、退出，current 不动）
flock 互斥锁（.deploy.lock，并发部署排队，超时 120 秒）
   ↓
ln -sfn releases/<新版本> current.new && mv -Tf current.new current
   ↓ rename(2) 原子操作，切换无中间态
健康检查（失败：自动切回上一版并退出非零）
   ↓
清理第 6 个及更早的 release（current 指向的永不清理）
```

健康检查实测有效的唯一写法（HTTP 会 301、IP 直连 HTTPS 会被 SNI 拒绝）：

```bash
curl -fsS --resolve blog.xubuyuan.top:443:127.0.0.1 https://blog.xubuyuan.top/
```

域名走本地回环但保留真实 SNI 和完整证书校验，301/404 都判失败，失败重试 3 次。

### 4.3 追番工作流（.github/workflows/bangumi.yml）

- 触发器：每日 UTC 3:17/15:17（北京 11:17/23:17）+ 手动 dispatch。
- 动作：`hexo bangumi -u` 更新 `source/_data/bangumis.json`，有变化才 commit/push；B 站 API 失败时回退本地缓存，任务不失败。
- **平台限制**：GITHUB_TOKEN 发起的 push 不会触发新的 workflow（防递归），但 `workflow_dispatch` 是官方例外。因此 push 之后用 `gh workflow run "Build and Deploy"` 显式唤起部署，无需 PAT。
- 该工作流含 schedule，是唯一可能被 60 天规则停用的工作流；停用只影响追番新鲜度，发文链路不受影响。

---

## 5. GitHub 平台特性备忘（都踩过或实测过）

| 特性 | 事实 | 对策 |
|---|---|---|
| 60 天自动停用 | 仅针对含 `schedule` 的工作流，按仓库活动计时 | 部署工作流设计为 push-only，结构性免疫；追番工作流被停用后 `gh workflow enable "Bangumi Data"` |
| GITHUB_TOKEN 事件限制 | 其 push 不触发 workflow，dispatch 除外 | 追番工作流用 `gh workflow run` 级联 |
| 用户页仓库的 Pages | `用户名.github.io` 仓库无法 API 停用 Pages（422） | 已把 Pages 构建模式切到 workflow，push 不再产生失败的 legacy 构建 |
| Action 浮动 tag | 上游破坏性变更会直接打挂部署（本仓库踩过两次） | 三个 action 全部 pin commit SHA |
| SSH 主机验证 | `StrictHostKeyChecking=no` 等于不验证 | keyscan 失败即中止，拒绝未知主机 |
| nginx SNI | 按域名分发虚拟主机，IP 直连 TLS 握手失败 | 健康检查用 `--resolve` 而非改 Host 头 |
| OpenSSH PQ 警告 | 登录时的 post-quantum 提示 | 纯提醒，不影响功能，暂不处理 |

---

## 6. 休眠归来（半年到一年没碰）

```powershell
git pull
npm ci
gh workflow list --all          # Bangumi Data 若显示 disabled_inactivity：
gh workflow enable "Bangumi Data"
blog doctor                     # 本地环境诊断，按提示修复
```

然后照常 `blog new` / `blog upload` / `blog publish`。
部署工作流是 push 触发，不受休眠规则影响；VPS 上的 current 始终是完整静态站，即使 GitHub 异常，线上也照常可访问。

---

## 7. 版本回滚

### 7.1 查看版本

```bash
ssh hk
BLOG_SITE_ROOT=/opt/1panel/www/sites/blog/index bash ~/remote-deploy.sh list
# current -> releases/20261209-194419-20430
#   releases/20261209-194419-20430  <== current
#   releases/20261209-193818-16456
#   releases/legacy-20261209
```

### 7.2 回滚（秒级，不依赖 GitHub、不重新构建）

```bash
# 回到上一个版本
BLOG_SITE_ROOT=/opt/1panel/www/sites/blog/index bash ~/remote-deploy.sh rollback
# 回到指定版本
BLOG_SITE_ROOT=/opt/1panel/www/sites/blog/index bash ~/remote-deploy.sh rollback legacy-20261209
```

回滚后脚本自带健康检查。之后正常发一次修正提交即可，回滚不需要反向改 git 历史。

---

## 8. 故障处理手册

| 现象 | 先做什么 | 根因与处理 |
|---|---|---|
| push 报 schannel/TLS 握手失败 | `curl -I https://github.com` 测连通 | 国内网络瞬时抖动，网络恢复后重推；持续失败可 `git config http.version HTTP/1.1` |
| Actions 不触发 | `gh workflow list --all` 看状态 | 工作流被停用：`gh workflow enable "Build and Deploy"` |
| 构建步骤失败 | 看 Actions 日志 | 线上 current 不变，本地修复后重新 push |
| Trust VPS host key 步骤失败 | 检查 VPS 是否在线、22 端口 | keyscan 扫不到主机；VPS 故障或 IP 变更，恢复后重跑 |
| 部署日志出现"自动回滚" | 看同日志里健康检查失败原因 | 新版本未通过校验，线上仍是旧版；常见为构建产物结构异常 |
| 公网验证失败但部署成功 | VPS 上手动跑 4.2 的 curl 命令 | 区分站点问题与 runner 出网问题；站点 200 则是后者，无需处理 |
| 站点整体 502/无法访问 | `ssh hk` 后 `docker ps` 看 openresty 容器 | 容器异常：`docker restart 1Panel-openresty-YOJA`；current 是静态文件，重启无数据风险 |
| SSH 连上但 banner 超时 | 先查公网站点是否 200 | 多为宿主机维护或 sshd 瞬时压力（搬家文章记录过），等待即可，不要改配置 |
| 文章 URL 中文 404 | 浏览器直接点链接测试 | curl 不自动编码中文，浏览器正常即无问题 |
| 追番页数据不更新 | 手动 `gh workflow run "Bangumi Data"` | 定时工作流可能被停用或 B 站 API 波动；缓存兜底，页面不会空白 |

---

## 9. 灾难恢复

### 9.1 VPS 整机丢失/更换

需要的外部资产（存密码管理器，仓库里没有）：VPS 控制台、域名 DNS、CI 密钥对、图床凭据。

1. 1Panel 安装 openresty，建目录 `/opt/1panel/www/sites/blog/index/`；
2. 确认容器挂载 `/opt/1panel/www → /www`；
3. 把 CI 公钥写入 `/root/.ssh/authorized_keys`（密钥丢失就新生成一对，私钥更新到 GitHub Secret `VPS_SSH_KEY`）；
4. 站点 conf（`/opt/1panel/www/conf.d/blog.conf`）核心行：`root /www/sites/blog/index/current;`，配 server_name 与 acme 证书（nginx `if` 与 `.well-known` 的坑见《博客搬家到自建VPS》）；
5. GitHub 核对 Secrets：`VPS_SSH_KEY / VPS_HOST / VPS_USER`（当前 VPS_USER=root）；
6. Actions 手动 dispatch 一次 Build and Deploy，整站自动生成第一个 release；
7. 验证：公网 2xx、`remote-deploy.sh list` 能看到版本。

### 9.2 GitHub 不可用或迁平台

- 本地 git 含完整历史；VPS 的 current 是一份完整静态快照，可独立支撑访问。
- 新平台建仓库 push，建三个同名 Secrets，拷贝 `.github/workflows/` 两个文件即可。
- 建议长期保留第二个 remote 做异地镜像：
  ```powershell
  git remote add mirror <另一平台地址>
  git push mirror main
  ```

### 9.3 图床失效

- 旧图裂但文章正文与排版完好；新图床改 `~/.blog/config.json` 即可，发布链路不动。
- 对象存储类（R2/S3）启用整桶导出，迁移用 rclone 整桶复制，不手工搬图。

---

## 10. 凭据与密钥清单

| 名称 | 位置 | 用途 | 泄露影响与处置 |
|---|---|---|---|
| VPS_SSH_KEY | GitHub Secrets（ED25519 私钥） | CI 以 root 登录 VPS | 泄露即 VPS root 失陷：服务器换新密钥对并更新 Secret |
| VPS_HOST / VPS_USER | GitHub Secrets | VPS 地址与账号（root） | — |
| 部署公钥 | VPS `/root/.ssh/authorized_keys`，注释 github-actions-blog-deploy | 与上面私钥配对，指纹 `SHA256:ClMKYZ04sePM24J/plwq6rjJ8X/26DY/458yPCHphhM` | 删除该行即吊销 CI |
| 图床 token/AK/SK | 本机 `~/.blog/config.json`（仓库外，.gitignore 已预防） | blog upload | 图床控制台轮换 |
| VPS root 人工密钥 | 本机 `~/.ssh/rainyun-rcs-HKey.pem`，SSH config 别名 `hk` | 人工运维，CI 不持有 | 单独轮换 |

任何密钥不得写入仓库、日志、commit message。

---

## 11. 目录与版本策略

### 11.1 VPS 站点目录

```text
/opt/1panel/www/sites/blog/index/
├── releases/                  历史版本；current 永不清理，其余保留最近 5 个（BLOG_KEEP 可调）
│   ├── legacy-20261209/       迁移时固化的旧站，迁移期兜底，稳定后会随轮转被自动清理
│   └── <时间戳>-<随机>/
├── current -> releases/...    相对符号链接（必须相对，容器双路径挂载才能解析）
├── .deploy.lock               flock 锁文件，正常文件，勿手删
├── 404.html / index.html      1Panel 生成的默认页，nginx root 在 current 下，不读取
```

### 11.2 仓库关键路径

```text
tools/blog.ps1                  日常 CLI 唯一入口
tools/blog.config.example.json  图床配置模板（无密钥，可入库）
deploy/remote-deploy.sh         VPS 端原子部署脚本
.github/workflows/deploy.yml    构建与部署（push-only）
.github/workflows/bangumi.yml   追番数据（定时，独立生死）
source/_posts/                  文章（平铺 Markdown）
source/_data/bangumis.json      追番缓存（离线构建兜底）
themes/anzhiyu/                 主题（vendored，不手改）
AGENTS.md                       AI 协作规范
MIGRATION.md                    本次迁移记录，稳定后可删
```

### 11.3 容量

单个 release 约 12MB。清理规则：current 指向的版本永不删除，其余按时间倒序保留最近
`BLOG_KEEP`（默认 5）个，稳态总量约 6 个版本、70MB 上下，VPS 系统盘 30G 无压力。

---

## 12. 命令速查

```powershell
# 本地
blog new "标题"; blog upload; blog preview; blog publish; blog status; blog doctor

# GitHub
gh workflow list --all
gh workflow enable "Bangumi Data"
gh run list --limit 5
gh run watch <run-id>
gh workflow run "Bangumi Data"     # 手动刷新追番
```

```bash
# VPS（先 ssh hk）
BLOG_SITE_ROOT=/opt/1panel/www/sites/blog/index bash ~/remote-deploy.sh list
BLOG_SITE_ROOT=/opt/1panel/www/sites/blog/index bash ~/remote-deploy.sh rollback
docker exec 1Panel-openresty-YOJA nginx -t
docker exec 1Panel-openresty-YOJA nginx -s reload
tail -f /opt/1panel/apps/openresty/openresty/log/access.log   # 容器内映射 /var/log/nginx
```
