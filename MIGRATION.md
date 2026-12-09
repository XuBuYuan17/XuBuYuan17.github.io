# 部署架构迁移方案（rsync 原地更新 → 版本化原子部署）

迁移完成并观察稳定后，本文件可删除（RUNBOOK.md 长期保留）。

## 真实环境核查结论（2026-12-09 只读检查实测）

| 检查项 | 实测结果 | 结论 |
|---|---|---|
| 系统/文件系统 | Rocky 9.8，xfs，12G 可用 | xfs 完整支持 symlink 与原子 rename |
| 工具链 | tar/gzip/ssh/scp/curl/ln/flock/docker/rsync 全在 | 新方案零安装 |
| web 容器 | `1Panel-openresty-YOJA`，挂载 `/opt/1panel/www → /www` (rw) | 双视角模型与 WSL 测试一致 |
| nginx 配置 | `/opt/1panel/www/conf.d/blog.conf`，`root /www/sites/blog/index/public;`，无 disable_symlinks | 默认跟随 symlink，只需改一行 root |
| 证书/acme/日志 | ssl 在 /www/sites/blog/ssl，acme 走 /usr/share/nginx/html，均在站点 root 外 | 切 root 不影响 HTTPS |
| 健康检查 | HTTP 走 301 跳转、IP 直连 HTTPS 被 SNI 拒绝；`curl --resolve 域名:443:127.0.0.1` 本地回环验证 200，证书完整校验 | 远程脚本用 --resolve 方案，301/404 均判失败 |
| 部署身份 | blogdeploy 账号不存在；CI 公钥（注释 github-actions-blog-deploy）在 root 的 authorized_keys，指纹与本机 vps_blog_deploy.pub 一致 | 沿用 root，Secret VPS_USER=root |
| 目录属主 | index/ 为 xzz:1000，public/ 为 1001:1001（容器 UID），other 位均有读权限 | root 写入无阻碍，nginx 读取无阻碍 |

## 已完成的本地验证（证据）

- WSL Debian ext4 共 54 项次测试通过：相对符号链接双视角、原子切换、
  坏包/健康检查失败自动回滚、flock 并发、版本清理、rollback/list、--resolve 透传
- 官方文档：60 天自动停用只针对含 schedule 的工作流；
  GITHUB_TOKEN 的 push 不触发新 workflow，workflow_dispatch 是明确例外
- 整包实测 7.2MB / 84 文件；action 全部解析到 commit SHA

## 阶段 B：VPS 结构迁移（一次，约 5 分钟，零停机）

```bash
# 变量
SITE=/opt/1panel/www/sites/blog/index
CN=1Panel-openresty-YOJA
TS=legacy-$(date +%Y%m%d)

# B1. 当前线上版本固化为第一个 release
mkdir -p "$SITE/releases"
cp -a "$SITE/public" "$SITE/releases/$TS"

# B2. 建立相对符号链接并校验
ln -sfn "releases/$TS" "$SITE/current"
test -s "$SITE/current/index.html" && echo "current 校验 OK"

# B3. 备份并修改 nginx 配置（只改 root 一行）
cp /opt/1panel/www/conf.d/blog.conf /opt/1panel/www/conf.d/blog.conf.bak-$(date +%Y%m%d)
#   root /www/sites/blog/index/public;  →  root /www/sites/blog/index/current;

# B4. 校验并热加载
docker exec "$CN" nginx -t && docker exec "$CN" nginx -s reload

# B5. 两级验证（--resolve：本地回环 + 真实域名 SNI/证书，301/404 均判失败）
curl -fsS --resolve blog.xubuyuan.top:443:127.0.0.1 https://blog.xubuyuan.top/ -o /dev/null && echo 本地OK
curl -fsS https://blog.xubuyuan.top/ -o /dev/null && echo 公网OK
```

旧 public 目录与 blog.conf.bak 全程保留。
**B 阶段回退（30 秒）**：root 行改回 public → nginx -t → reload。

## 阶段 C：仓库切换（新分支，授权后 push 生效）

- 新增 `deploy/remote-deploy.sh`（54 项次测试已过）
- 重写 `.github/workflows/deploy.yml`：push/dispatch，
  ssh-agent + scp + 原子部署，action pin SHA，concurrency 排队不取消
- 新增 `.github/workflows/bangumi.yml`：每日两次刷新追番，gh workflow run 显式触发部署
- 新增 `RUNBOOK.md`、`.gitattributes`（强制 .sh/yml 为 LF）；Secrets 零新增
- 上线顺序：`gh workflow enable "Build and Deploy"` → 合分支 push → 盯首次运行全绿

**C 阶段回退**：revert 工作流改动并 push，旧 rsync 流程、public 目录均还在。

## 阶段 D：观察一周后收尾

- 删除旧 public（确认 current 链路稳定后）
- 可选安全加固（独立变更，不与本次绑定）：新建 blogdeploy 账号、
  迁移 CI 公钥、chown 站点目录、Secret VPS_USER 改为 blogdeploy、收回 root 直连

## 风险对照

| 风险 | 对策 |
|---|---|
| nginx symlink 行为异常 | 只读检查已确认无 disable_symlinks；B5 立即两级验证，失败即回退 |
| 首版新流程部署失败 | 远程脚本校验不过不切 current，线上保持 legacy |
| root 部署面过大 | 本次沿用现状不扩大变更；加固方案已备，独立执行 |
| 工作流休眠 | 先 enable；新 deploy.yml 不含 schedule，今后不再被自动停用 |
