#!/usr/bin/env bash
# 静态博客版本化部署（原子切换 + 健康检查 + 自动回滚）
# 用法:
#   remote-deploy.sh deploy   <package.tar.gz>
#   remote-deploy.sh rollback [release-name]
#   remote-deploy.sh list
# 环境变量:
#   BLOG_SITE_ROOT   站点根（含 releases/ 与 current），必填
#   BLOG_KEEP        保留 release 数，默认 5
#   BLOG_HEALTH_URL     健康检查地址，默认 http://127.0.0.1/
#   BLOG_HEALTH_RESOLVE 形如 host:port:IP，传给 curl --resolve，
#                        实现“本地回环 + 真实域名 SNI/证书校验”
set -euo pipefail

: "${BLOG_SITE_ROOT:?需设置 BLOG_SITE_ROOT}"
KEEP="${BLOG_KEEP:-5}"
HEALTH_URL="${BLOG_HEALTH_URL:-http://127.0.0.1/}"
HEALTH_RESOLVE="${BLOG_HEALTH_RESOLVE:-}"
RELEASES_DIR="$BLOG_SITE_ROOT/releases"
CURRENT="$BLOG_SITE_ROOT/current"
LOCK="$BLOG_SITE_ROOT/.deploy.lock"

log() { echo "[deploy] $*"; }
die() { echo "[deploy][错误] $*" >&2; exit 1; }

with_lock() {
  exec 9>"$LOCK"
  flock --exclusive --timeout 120 9 || die "获取部署锁超时（可能有另一个部署在运行）"
  "$@"
}

health_check() {
  local resolve_arg=()
  [ -n "$HEALTH_RESOLVE" ] && resolve_arg=(--resolve "$HEALTH_RESOLVE")
  for i in 1 2 3; do
    if curl -fsS -o /dev/null --max-time 10 "${resolve_arg[@]}" "$HEALTH_URL"; then
      return 0
    fi
    log "健康检查第 $i 次失败，1 秒后重试..."
    sleep 1
  done
  return 1
}

current_target() { readlink "$CURRENT" 2>/dev/null || true; }

switch_to() {
  local target="$1"   # releases/xxx 形式
  ln -sfn "$target" "$CURRENT.new.$$"
  mv -Tf "$CURRENT.new.$$" "$CURRENT"
}

cleanup_old() {
  local cur
  cur=$(current_target)
  # current 永远不删；按时间倒序，仅保留最近 KEEP 个非当前版本
  ls -1dt "$RELEASES_DIR"/*/ 2>/dev/null \
    | while read -r d; do
        case "releases/$(basename "$d")" in "$cur") continue;; esac
        echo "$d"
      done \
    | tail -n +"$((KEEP + 1))" \
    | while read -r old; do
        log "清理旧版本: $old"
        rm -rf "$old"
      done
}

cmd_deploy() {
  local pkg="$1"
  [ -f "$pkg" ] || die "压缩包不存在: $pkg"
  mkdir -p "$RELEASES_DIR"

  local ts rel previous
  ts=$(date +%Y%m%d-%H%M%S)-$RANDOM
  rel="$RELEASES_DIR/$ts"
  mkdir -p "$rel"
  if ! tar xzf "$pkg" -C "$rel"; then
    rm -rf "$rel"; die "解包失败，已清理半成品，线上未受影响"
  fi
  [ -s "$rel/index.html" ] || { rm -rf "$rel"; die "校验失败：index.html 缺失或为空，拒绝切换"; }

  previous=$(current_target)
  log "新版本: releases/$ts"
  [ -n "$previous" ] && log "当前版本: $previous"

  switch_to "releases/$ts"
  log "已原子切换 current"

  if ! health_check; then
    if [ -n "$previous" ]; then
      log "健康检查失败，自动回滚到: $previous"
      switch_to "$previous"
      die "新版本未通过健康检查，已回滚；请排查后重新发布"
    fi
    die "健康检查失败且无历史版本可回滚，请人工检查 web 服务"
  fi

  log "健康检查通过"
  cleanup_old
  log "部署完成: releases/$ts"
}

cmd_rollback() {
  local want="$1"
  mkdir -p "$RELEASES_DIR"
  local cur target
  cur=$(current_target)
  if [ -n "$want" ]; then
    target="releases/$want"
    [ -d "$BLOG_SITE_ROOT/$target" ] || die "指定版本不存在: $want"
  else
    # 默认回滚到仅次于 current 的最新 release
    target=$(ls -1dt "$RELEASES_DIR"/*/ 2>/dev/null \
      | while read -r d; do
          case "releases/$(basename "$d")" in "$cur") continue;; esac
          echo "releases/$(basename "$d")"; break
        done)
    [ -n "$target" ] || die "没有可回滚的历史版本"
  fi
  switch_to "$target"
  log "已回滚到: $target"
  health_check || die "回滚后健康检查仍失败，请检查 web 服务本身"
  log "回滚完成"
}

cmd_list() {
  echo "current -> $(current_target)"
  ls -1dt "$RELEASES_DIR"/*/ 2>/dev/null | while read -r d; do
    printf '  %s' "releases/$(basename "$d")"
    [ "releases/$(basename "$d")" = "$(current_target)" ] && printf '  <== current'
    echo
  done
}

case "${1:-}" in
  deploy)   [ $# -eq 2 ] || die "用法: $0 deploy <package.tar.gz>"; with_lock cmd_deploy "$2" ;;
  rollback) shift; with_lock cmd_rollback "${1:-}" ;;
  list)     cmd_list ;;
  *)        die "未知命令: ${1:-}（支持 deploy/rollback/list）" ;;
esac
