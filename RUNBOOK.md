# 博客运维手册（RUNBOOK）

本手册是博客系统的唯一恢复入口。任何场景下，先读这里再动手。

## 0. 系统拓扑（一句话版）

本地 Markdown → git push main → GitHub Actions 构建整包 → scp 到 VPS →
`remote-deploy.sh` 解包到 releases/ 并原子切换 current → openresty 容器挂载读取。

## 1. 休眠归来（半年没碰博客）

按顺序执行，任一步失败看对应章节：

```powershell
git pull
npm ci
gh workflow list --all          # 看有没有 disabled_inactivity 的工作流
# 若 Bangumi Data 被停用（Build and Deploy 不含 schedule，不会被停用）：
gh workflow enable "Bangumi Data"
blog doctor                     # 本地环境诊断
```

然后正常 `blog new` 写文章、`blog publish` 发布。发布链路是 push 触发，
不受 60 天休眠规则影响；只有定时的追番工作流可能被停用，且不影响发文。

## 2. 一次正常发布背后发生了什么

1. `blog publish` 本地校验 + `hexo generate` + commit + push main
2. GitHub Actions（Build and Deploy）：npm ci → 构建 → 打 tar 包
3. ssh-agent 加载 VPS_SSH_KEY，scp 上传压缩包与 remote-deploy.sh
4. 远程脚本：解包到 `releases/<时间戳>-<随机>/` → 校验 index.html →
   原子切换 `current` 符号链接 → 本地 curl 健康检查（失败自动回滚上一版）
5. runner 再从公网验证 https://blog.xubuyuan.top/ 返回 2xx

线上任何时刻只指向一个完整版本，不存在"传一半"的中间态。

## 3. 发布失败怎么办

| 现象 | 处理 |
|---|---|
| 构建步骤失败 | 线上完全不受影响，本地修完重新 push |
| scp/SSH 失败 | 线上不受影响；检查 VPS 状态与 GitHub Secrets |
| 健康检查失败，日志出现"自动回滚" | 脚本已把 current 切回上一版，线上仍是旧站；排查新包问题后重发 |
| 公网验证步骤失败但远程部署成功 | 登 VPS 手动 `curl -fsS --resolve blog.xubuyuan.top:443:127.0.0.1 https://blog.xubuyuan.top/`，区分是站点问题还是网络问题 |

## 4. 手动回滚（新版本内容有问题）

```bash
# 在 VPS 上（root 执行）
BLOG_SITE_ROOT=/opt/1panel/www/sites/blog/index bash ~/remote-deploy.sh list
BLOG_SITE_ROOT=/opt/1panel/www/sites/blog/index bash ~/remote-deploy.sh rollback
# rollback 默认回到上一个版本；指定版本：rollback 20261209-161532-1989
```

秒级生效，无需重新构建、无需 GitHub。回滚后另开一次修正提交正常发布即可。

## 5. VPS 重建（机器丢失或更换）

需要的外部资产（不在仓库里，存密码管理器）：

- VPS 控制台权限、域名 DNS 管理权限
- CI 部署密钥对（GitHub Secret VPS_SSH_KEY 的对应私钥；丢失就重新生成一对）
- 图床凭据（~/.blog/config.json 的内容）

步骤：

1. 1Panel 安装 openresty，建立站点目录 `/opt/1panel/www/sites/blog/index/`
2. 把 CI 公钥写入 root 的 `/root/.ssh/authorized_keys`（当前部署身份为 root）
3. openresty 站点配置（容器内视角）：`root /www/sites/blog/index/current;`，
   配好 server_name 与 acme 证书（nginx 的 if 与 .well-known 的坑见搬家文章）
4. 确保容器挂载 `/opt/1panel/www → /www`
5. GitHub 仓库 Settings → Secrets 核对 VPS_SSH_KEY / VPS_HOST / VPS_USER
6. Actions 手动 dispatch 一次 Build and Deploy，整站自动重建
7. 验证：公网 curl 2xx、`remote-deploy.sh list` 能看到 release

## 6. GitHub 不可用（仓库平台事故或迁平台）

- 文章与完整历史在本地 git 仓库；VPS 的 current 仍是一份完整静态快照
- 新平台建仓库 push，建三个同名 Secrets，拷贝两个 workflow 文件
- 图床 URL 是绝对地址，文章不受影响
- 建议日常保留第二个 remote 做异地镜像：
  `git remote add mirror <另一平台地址>`，publish 后 `git push mirror main`

## 7. 图床失效

- 旧图 URL 裂开但文章正文、排版、其余功能完好
- 新图床改 `~/.blog/config.json` 的 provider 即可，发布链路不动
- 用对象存储类（R2/S3）时启用整桶导出，迁移用 rclone copy，不依赖手工下载

## 8. 密钥清单

| 名称 | 位置 | 用途 |
|---|---|---|
| VPS_SSH_KEY | GitHub Secrets | CI 登录 VPS 的 ED25519 私钥（root 身份） |
| VPS_HOST / VPS_USER | GitHub Secrets | VPS 地址与账号（root） |
| 部署公钥 | VPS /root/.ssh/authorized_keys，注释 github-actions-blog-deploy | 与上面私钥配对 |
| 图床 token/AK/SK | 本机 ~/.blog/config.json（仓库外） | blog upload |
| VPS root 登录密钥 | 本机 ~/.ssh（rainyun-rcs-HKey.pem） | 人工运维，CI 不持有 |

## 9. 版本保留策略

- 远程保留最近 5 个 release（BLOG_KEEP 可调），每个约 12MB，占用可忽略
- current 指向的版本永不被清理
- 锁文件 .deploy.lock 是正常文件，flock 用，不要手工删除（删了也不影响数据，只失去并发保护）
