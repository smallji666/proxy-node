#!/usr/bin/env bash
# setup.sh 是脚本唯一来源。本脚本把它同步到仓库别名和工作区根目录副本,
# 并重生成哈希清单。任何改动 setup.sh 后都要跑一次。
#   --check  只校验三份是否一致, 不写任何文件(本地自查用; CI 只能校验仓库内两份)。
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
src="$repo/setup.sh"
dst_repo="$repo/setup-proxy.sh"
dst_root="$(dirname "$repo")/setup-proxy.sh"
mode="${1:-}"
[ -z "$mode" ] || [ "$mode" = "--check" ] || { echo "用法: $0 [--check]" >&2; exit 2; }
[ -f "$src" ] || { echo "唯一来源不存在: $src" >&2; exit 1; }

check_only=0
[ "$mode" = "--check" ] && check_only=1

bad=0
for dst in "$dst_repo" "$dst_root"; do
  if [ ! -f "$dst" ]; then
    echo "目标文件不存在: $dst" >&2
    bad=1
    continue
  fi
  if cmp -s "$src" "$dst"; then
    echo "已一致: $dst"
    continue
  fi
  if [ "$check_only" = "1" ]; then
    echo "不一致: $dst (请运行 scripts/sync-copies.sh)" >&2
    bad=1
    continue
  fi
  # 同目录临时文件 + mv: cp -f 先截断目标, 中途断电/被 kill 会留下半截脚本,
  # 而 setup-proxy.sh 是用户的一键命令兼容入口, 半截文件比不同步更糟。
  tmp=$(mktemp "$(dirname "$dst")/.sync.XXXXXXXX") || { echo "无法创建临时文件: $dst" >&2; exit 1; }
  cat "$src" > "$tmp" || { rm -f "$tmp"; exit 1; }
  chmod --reference="$src" "$tmp" 2>/dev/null || chmod 755 "$tmp" 2>/dev/null || true
  mv -f "$tmp" "$dst" || { rm -f "$tmp"; exit 1; }
  echo "已同步: $dst"
done

if [ "$check_only" = "1" ]; then
  (cd "$repo" && sha256sum -c setup.sh.sha256) || bad=1
  want_sha=$(awk 'NR==1{print $1}' "$repo/setup.sh.sha256" 2>/dev/null || true)
  if [ -z "$want_sha" ] || ! grep -qF "$want_sha" "$repo/README.md" 2>/dev/null; then
    echo "README 内嵌的脚本哈希与 setup.sh.sha256 不一致 (请运行 scripts/sync-copies.sh)" >&2
    bad=1
  fi
  [ "$bad" -eq 0 ] || exit 1
  echo "三份副本与哈希清单均已对齐"
  exit 0
fi

bash "$repo/scripts/gen-script-sha.sh" >/dev/null
echo "哈希清单已更新: $repo/setup.sh.sha256"

# README 内嵌的脚本哈希同步更新: 用户从可信渠道拿到的 README 可直接对照下载物,
# 不用再打开第二个文件。CI 与 --check 都会校验这一行与 setup.sh.sha256 一致。
readme="$repo/README.md"
sha=$(awk 'NR==1{print $1}' "$repo/setup.sh.sha256")
if [ -f "$readme" ] && grep -q '^脚本 SHA-256：' "$readme"; then
  rtmp=$(mktemp "$repo/.readme.XXXXXXXX") || exit 1
  if awk -v h="$sha" '
      /^脚本 SHA-256：/ {
        print "脚本 SHA-256：`" h "`（与 `setup.sh.sha256` 一致，由 `scripts/sync-copies.sh` 自动更新）"
        next
      }
      { print }
    ' "$readme" > "$rtmp" && mv -f "$rtmp" "$readme"; then
    echo "README 脚本哈希已同步: ${sha:0:12}"
  else
    rm -f "$rtmp"
    echo "README 脚本哈希更新失败" >&2
    exit 1
  fi
fi
