#!/usr/bin/env bash
# 从 v2fly/domain-list-community 生成仓库根目录的 cn-direct.txt(国内直连全量快照)。
#
# 为什么需要这个脚本:
#   cn-direct.txt 是安装时 `proxy rule update` 拉取的数据源, 决定"开箱覆盖多少
#   国内站"。v1.2 时代它和 setup.sh 内置的 243 条完全一致(diff 只差单段 cn),
#   远程更新通道等于没有增量 —— 用户点一次更新, 新增域名是 0。
#   geolocation-cn 正文里 159 行是 `include:category-*`, 真正的域名大头在分类里;
#   只取内联域名会漏掉绝大部分。这里递归展开后按 setup.sh 的同一套规则过滤。
#
# 关键: 过滤逻辑不在这里重写。脚本运行时从 setup.sh 抽出 valid_domain 和
# geosite_filter 直接用 —— 两份实现迟早漂移, 而这份清单收错一个境外域名就是
# DNS 泄露(见 cn-direct.txt 头部的收录标准)。
#
# 用法:
#   scripts/gen-cn-direct.sh [输出文件]         # 默认 cn-direct.txt
#   GEOSITE_TARBALL=/path/master.tar.gz scripts/gen-cn-direct.sh
#     ↑ 已经有压缩包时直接复用, 不联网(内网/代理不通的机器用这个)
#
# 依赖: bash4 curl tar awk grep sort。不需要 root, 不写 /etc。
set -euo pipefail

# Git Bash 下 mktemp 默认给带盘符的 Windows 路径: tar 会把它当成远程主机名
# (`C:` -> "Cannot connect to C"), 清理时还会撞上本机的安全删除 shim。
# 统一到 /tmp, 并恢复真实 rm。Linux/CI 上这两步是空操作。
if [ -d /tmp ] && [ -w /tmp ]; then export TMPDIR=/tmp; fi
unset -f rm 2>/dev/null || true

repo=$(cd "$(dirname "$0")/.." && pwd)
src="$repo/setup.sh"
out="${1:-$repo/cn-direct.txt}"
[ -f "$src" ] || { echo "找不到 $src" >&2; exit 1; }

TMP=$(mktemp -d)
cleanup(){ rm -rf "$TMP"; }
trap cleanup EXIT

# ---- 1) 取仓库快照 ----
# 直接下 master.tar.gz 而不是逐个拉 300 多个 data 文件: 单文件一次请求,
# 几十秒变几秒, 也不受"代理只允许串行连接"的影响。
if [ -n "${GEOSITE_TARBALL:-}" ]; then
  [ -s "$GEOSITE_TARBALL" ] || { echo "GEOSITE_TARBALL 不可读: $GEOSITE_TARBALL" >&2; exit 1; }
  cp -f "$GEOSITE_TARBALL" "$TMP/repo.tgz"
  echo "复用本地压缩包: $GEOSITE_TARBALL"
else
  ok=0
  for u in \
    "https://ghfast.top/https://github.com/v2fly/domain-list-community/archive/refs/heads/master.tar.gz" \
    "https://gh-proxy.com/https://github.com/v2fly/domain-list-community/archive/refs/heads/master.tar.gz" \
    "https://codeload.github.com/v2fly/domain-list-community/tar.gz/refs/heads/master"; do
    echo "下载: ${u%%/https*}"
    if curl -fsSL --connect-timeout 10 --max-time 120 -o "$TMP/repo.tgz" "$u" 2>/dev/null \
       && tar tzf "$TMP/repo.tgz" >/dev/null 2>&1; then
      ok=1; break
    fi
  done
  [ "$ok" = "1" ] || { echo "三个源都拿不到仓库压缩包" >&2; exit 1; }
fi

mkdir -p "$TMP/repo"
tar xzf "$TMP/repo.tgz" -C "$TMP/repo" --strip-components=1
[ -d "$TMP/repo/data" ] || { echo "压缩包里没有 data/ 目录" >&2; exit 1; }

# ---- 2) 递归展开 include ----
# 深度上限 4、列表上限 400: include 成环或上游新增嵌套都不会把脚本拖死。
# tld-cn 跳过 —— 内容是单段后缀, 下游 valid_domain 本来就不收。
declare -A SEEN=()
queue="geolocation-cn"
SEEN[geolocation-cn]=1
: > "$TMP/flat.raw"
depth=0
while [ -n "$queue" ] && [ "$depth" -lt 4 ]; do
  nxt=""
  cnt=0
  for name in $queue; do
    f="$TMP/repo/data/$name"
    [ -s "$f" ] || continue
    cat "$f" >> "$TMP/flat.raw"
    cnt=$((cnt + 1))
    while IFS= read -r inc; do
      inc="${inc#include:}"
      inc="${inc%%[[:space:]]*}"
      [ -n "$inc" ] || continue
      [ "$inc" = "tld-cn" ] && continue
      [ -n "${SEEN[$inc]:-}" ] && continue
      SEEN[$inc]=1
      nxt="${nxt:+$nxt }$inc"
    done < <(grep '^include:' "$f" 2>/dev/null || true)
  done
  echo "  深度 ${depth}: ${cnt} 个列表"
  queue="$nxt"
  depth=$((depth + 1))
done
[ -s "$TMP/flat.raw" ] || { echo "展开结果为空" >&2; exit 1; }

# ---- 3) 用 setup.sh 里的同一套过滤 ----
# 抽函数体(和 test/*.sh 的做法一致): 不 source 整个 setup.sh, 否则会跑 main。
{
  awk '/^valid_domain\(\)\{/{p=1} p{print} p&&/^}$/{exit}' "$src"
  awk '/^geosite_filter\(\)\{/{p=1} p{print} p&&/^}$/{exit}' "$src"
} > "$TMP/filt.sh"
grep -q '^valid_domain(){' "$TMP/filt.sh" || { echo "抽取 valid_domain 失败" >&2; exit 1; }
grep -q '^geosite_filter(){' "$TMP/filt.sh" || { echo "抽取 geosite_filter 失败" >&2; exit 1; }
bash -n "$TMP/filt.sh" || { echo "抽取出来的函数语法错误" >&2; exit 1; }
# shellcheck disable=SC1090
. "$TMP/filt.sh"

geosite_filter "$TMP/flat.raw" "$TMP/clean.txt" || { echo "过滤失败(结果为空或非法)" >&2; exit 1; }
sort -u -o "$TMP/clean.txt" "$TMP/clean.txt"
n=$(grep -cv '^[[:space:]]*$\|^[[:space:]]*#' "$TMP/clean.txt")
[ "$n" -ge 1000 ] || { echo "只得到 ${n} 条, 明显少于预期(>1000), 拒绝写出" >&2; exit 1; }

# ---- 4) 写文件: 头部说明 + 域名 ----
cat > "$out" <<'HDR'
# proxy-node cn-direct
# 国内直连域名清单(远程更新源)。proxy rule update 会把它拉到
# /etc/proxy-node/remote-direct.txt, 与脚本内置清单合并去重后渲染进三端订阅
# (Shadowrocket / Clash / sing-box)。改完这份文件, 用户执行 proxy rule update
# 即可生效, 不用重装。
#
# 这份文件由 scripts/gen-cn-direct.sh 生成, 不要手改 —— 下次重新生成会被覆盖。
# 数据来源: v2fly/domain-list-community 的 geolocation-cn, 递归展开全部
# include:category-* 分类后, 按 setup.sh 的 geosite_filter 同一套规则过滤。
# 需要长期保留的自定义域名请写进用户名单(proxy rule add), 那份不会被覆盖。
#
# 收录标准: 只收 100% 确定境内、且 DNS 解析落在中国大陆的服务。
# 绝不收境外域名 —— 一个境外域名进这份名单, 它的 DNS 就会走国内明文,
# 属地检测立刻看到中国运营商, 比多漏几个国内站严重得多。
# 已排除: @!cn(上游明确境外) / @ads / keyword: / regexp: / full: / 单段后缀。
#
# 一行一个域名, # 开头是注释。
HDR
cat "$TMP/clean.txt" >> "$out"
echo "写出 $out: ${n} 条域名"
