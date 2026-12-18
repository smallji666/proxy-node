#!/usr/bin/env bash
# 验证 geosite 递归展开: include:category-* 必须真的展开, 且有硬边界。
#
# 为什么单独测: geolocation-cn 正文里 159 行是 include, 真正的域名大头在分类里。
# 旧实现把 include 一律丢掉, 于是"同步 geosite"只拿到约 1700 条内联域名 ——
# 这是"国内域名收录不全"的根因。递归展开本身有两个容易写错的地方:
#   1) include 成环(上游真出现过互相引用)会让脚本永远转下去;
#   2) 上游异常/网络半截时不能把结果写成半份, 也不能把安装卡死。
# 这两条都不会在语法检查里暴露, 只能靠行为测试。
set -u
SRC="${SRC:-../setup.sh}"
if [ -d /tmp ] && [ -w /tmp ]; then export TMPDIR=/tmp; fi
unset -f rm 2>/dev/null || true
TD=$(mktemp -d)
FNS="$TD/f.sh"

# 抽出 geosite 展开那一段(常量 + geosite_leaf_ok + geosite_fetch_one + geosite_fetch_tree)。
# 按具名注释块抽, 交给共享库: 块锚点写错 / 块为空 / 语法错都直接失败。
# shellcheck source=lib/extract.sh
. "$(dirname "$0")/lib/extract.sh"
extract_block "$SRC" "$FNS" \
  '# ---------------- geosite 递归展开' \
  '# 下载规则文件到 $out' \
  || { echo "FAIL 无法抽取 geosite 递归展开段"; exit 1; }
require_in "$FNS" 'geosite_fetch_tree(){' 'geosite_leaf_ok(){' \
  || { echo "FAIL geosite 展开函数抽取不完整"; exit 1; }
# warn 是脚本里的输出函数, 这里给个静默桩, 避免污染断言
cat >> "$FNS" <<'STUB'
warn(){ :; }
ok(){ echo "$*"; }
STUB
bash -n "$FNS" || { echo "FAIL 抽取语法错误"; exit 1; }

P=0; F=0
t(){ if [ "$2" = "$3" ]; then echo "PASS $1"; P=$((P+1)); else echo "FAIL $1 (got=[$2] want=[$3])"; F=$((F+1)); fi; }

# 夹具: 一个小的 geosite 树, 覆盖 正常嵌套 / 环 / tld-cn / 缺文件
FIX="$TD/fix"
mkdir -p "$FIX"
printf '# fixture\ninclude:category-a\ninclude:tld-cn\n163.com\n' > "$FIX/geolocation-cn"
printf 'include:category-b\nqq.com\n' > "$FIX/category-a"
printf 'include:category-a\nbilibili.com\n' > "$FIX/category-b"   # 故意成环
printf 'cn\ncom\n' > "$FIX/tld-cn"                                  # 单段后缀, 必须跳过

# 用夹具替换网络抓取: 只改 geosite_fetch_one, 被测的展开逻辑一行没动。
# 注意签名: geosite_fetch_one <列表名> <目标文件>。
# 外层套 timeout: 展开逻辑若写错(比如环没挡住)会真的转下去, 这里 30s 掐掉,
# 让测试红掉而不是把整套回归挂死。
tree_run(){
  local dir="$1" out="$2" depthcap="${3:-}"
  FIXDIR="$dir" CAP="$depthcap" timeout 30 bash -c '
    source "$1"
    [ -n "${CAP:-}" ] && GEOSITE_MAX_DEPTH="$CAP"
    geosite_fetch_one(){ [ -s "$FIXDIR/$1" ] || return 1; cp -f "$FIXDIR/$1" "$2"; }
    geosite_fetch_tree "$2"
  ' _ "$FNS" "$out" 2>/dev/null
  return $?
}

# ---- 1) 正常展开: 三层 include 都要进来, 环不能死循环 ----
tree_run "$FIX" "$TD/out.raw"
trc=$?
t "展开成功返回 0" "$trc" "0"
t "内联域名在结果里(163.com)" "$(grep -cx '163\.com' "$TD/out.raw" 2>/dev/null || true)" "1"
t "一层 include 展开(category-a -> qq.com)" "$(grep -cx 'qq\.com' "$TD/out.raw" 2>/dev/null || true)" "1"
t "二层 include 展开(category-b -> bilibili.com)" "$(grep -cx 'bilibili\.com' "$TD/out.raw" 2>/dev/null || true)" "1"
t "include 成环不会死循环(30s 内返回)" "$([ "$trc" -ne 124 ] && echo yes || echo no)" "yes"
t "tld-cn 被跳过(不收单段后缀)" "$(grep -cx 'cn\|com' "$TD/out.raw" 2>/dev/null || true)" "0"

# ---- 2) 根列表拉不到: 必须返回非 0, 让调用方保持现状 ----
EMPTYDIR="$TD/empty"; mkdir -p "$EMPTYDIR"
tree_run "$EMPTYDIR" "$TD/rootfail.raw"
t "根列表失败返回非 0" "$?" "1"

# ---- 3) 子分类缺失: 其余分类照常合并, 不能整棵树失败 ----
rm -f "$FIX/category-b"
tree_run "$FIX" "$TD/partial.raw"
t "子分类缺失仍返回 0" "$?" "0"
t "子分类缺失不影响已取到的部分" "$(grep -cx 'qq\.com' "$TD/partial.raw" 2>/dev/null || true)" "1"

# ---- 4) 深度上限: 链条超过 GEOSITE_MAX_DEPTH 时截断, 不无限展开 ----
FIX2="$TD/fix2"; mkdir -p "$FIX2"
printf 'include:l1\nroot.com\n' > "$FIX2/geolocation-cn"
i=1
while [ "$i" -le 6 ]; do
  printf 'include:l%d\nl%d.com\n' $((i + 1)) "$i" > "$FIX2/l$i"
  i=$((i + 1))
done
printf 'leaf.com\n' > "$FIX2/l7"
tree_run "$FIX2" "$TD/depth.raw" 3
t "深度上限内返回 0" "$?" "0"
t "深度上限生效(超过 3 层的 leaf.com 不在结果里)" "$(grep -cx 'leaf\.com' "$TD/depth.raw" 2>/dev/null || true)" "0"
t "深度上限内应取到的仍在(l2.com)" "$(grep -cx 'l2\.com' "$TD/depth.raw" 2>/dev/null || true)" "1"

# ---- 5) 半截/错误页不算有效列表 ----
printf '' > "$TD/empty.txt"
t "空文件被 leaf_ok 拒绝" \
  "$(bash -c 'source "$1"; geosite_leaf_ok "$2" && echo ok || echo bad' _ "$FNS" "$TD/empty.txt" 2>/dev/null)" "bad"
printf '<html><body>404</body></html>\n' > "$TD/html.txt"
t "HTML 错误页被 leaf_ok 拒绝" \
  "$(bash -c 'source "$1"; geosite_leaf_ok "$2" && echo ok || echo bad' _ "$FNS" "$TD/html.txt" 2>/dev/null)" "bad"
t "正常列表被 leaf_ok 接受" \
  "$(bash -c 'source "$1"; geosite_leaf_ok "$2" && echo ok || echo bad' _ "$FNS" "$FIX/geolocation-cn" 2>/dev/null)" "ok"

# ---- 6) 并入用户名单: 只追加新的, 不重复写, 不动已有注释行 ----
# 这一段测的是 geosite_sync_user_list 的合并语义。它曾经每写一条都 grep 一次
# 文件, 8000 条等于 8000 次进程启动; 现在是一次读入 + 一次追加, 但"只追加
# 新的"这个语义不能因为换实现而变 —— 重复写会让名单无限膨胀, 而 load_cn_direct
# 虽然会去重, 文件本身却越来越大。
awk '/^geosite_sync_user_list\(\)\{/{p=1} p{print} p&&/^}$/{exit}' "$SRC" >> "$FNS"
grep -q '^geosite_sync_user_list(){' "$FNS" || { echo "FAIL geosite_sync_user_list 没抽到"; exit 1; }
bash -n "$FNS" || { echo "FAIL 抽取后语法错误"; exit 1; }
SUSER="$TD/state"; mkdir -p "$SUSER"
printf '# 用户自己的注释\nqq.com\nmy-site.example\n' > "$SUSER/user-direct.txt"
cat > "$TD/merge.sh" <<'MERGEEOF'
ok(){ echo "$*"; }
warn(){ :; }
STATE_DIR="$3"
CN_DIRECT_FILE="$3/user-direct.txt"
source "$1"
# 桩: 抓取和过滤都跳过, 直接给定"上游清单"
geosite_fetch_tree(){ printf "qq.com\nnew1.example\nnew2.example\n" > "$1"; }
geosite_filter(){ cp -f "$1" "$2"; }
geosite_sync_user_list
echo "RC=$?"
MERGEEOF
out=$(bash "$TD/merge.sh" "$FNS" _ "$SUSER" 2>/dev/null)
t "合并成功返回 0" "$(printf '%s\n' "$out" | grep -c '^RC=0$')" "1"
t "只追加新域名(2 条)" "$(grep -c '^new[12]\.example$' "$SUSER/user-direct.txt")" "2"
t "已存在的域名不重复写" "$(grep -cx 'qq\.com' "$SUSER/user-direct.txt")" "1"
t "已有注释行保留" "$(grep -cx '# 用户自己的注释' "$SUSER/user-direct.txt")" "1"
t "用户原有域名保留" "$(grep -cx 'my-site\.example' "$SUSER/user-direct.txt")" "1"
# 再跑一次必须一条都不加(幂等), 否则每次同步都会把文件翻倍
out2=$(bash "$TD/merge.sh" "$FNS" _ "$SUSER" 2>/dev/null)
t "重复执行幂等(新增 0 条)" "$(printf '%s\n' "$out2" | grep -c '新增 0 个域名')" "1"
t "重复执行后总条数不变" "$(grep -cv '^[[:space:]]*#\|^[[:space:]]*$' "$SUSER/user-direct.txt")" "4"

# ---- 7) include 名字必须是白名单: 挡住 ../ 路径穿越 ----
# 列表名会直接拼进文件路径和 URL。上游或镜像一旦给出 `include:../../etc/x`,
# 不挡就是 root 往任意路径写文件。这里记录 fetch 收到的每个名字, 断言没有
# 任何一个带路径分隔符或 ".."。
FIX3="$TD/fix3"; mkdir -p "$FIX3"
printf 'include:../evil\ninclude:..%%2fevil\ninclude:good\nreal.com\n' > "$FIX3/geolocation-cn"
printf 'good.com\n' > "$FIX3/good"
CALLS="$TD/calls.txt"; : > "$CALLS"
FIXDIR="$FIX3" CALLS="$CALLS" timeout 30 bash -c '
  source "$1"
  geosite_fetch_one(){ printf "%s\n" "$1" >> "$CALLS"; [ -s "$FIXDIR/$1" ] || return 1; cp -f "$FIXDIR/$1" "$2"; }
  geosite_fetch_tree "$2"
' _ "$FNS" "$TD/trav.raw" 2>/dev/null
t "穿越型 include 不被传下去" "$(grep -c '\.\.\|/' "$CALLS" || true)" "0"
t "合法分类仍然被拉取(good)" "$(grep -cx 'good' "$CALLS" || true)" "1"
t "穿越场景下正常内容不受影响" "$(grep -cx 'good\.com' "$TD/trav.raw" 2>/dev/null || true)" "1"
t "没有在临时目录外写出文件" "$(if [ -f "$TD/evil" ] || [ -f "$TD/../evil" ]; then echo bad; else echo ok; fi)" "ok"

rm -rf "$TD"
echo "P=$P F=$F"
[ "$F" -eq 0 ]
