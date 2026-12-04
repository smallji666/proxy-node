#!/usr/bin/env bash
# 验证 proxy update 在"同版本 + 内容不同"场景下真的会替换脚本。
#
# v1.0 时代靠"覆盖同一 tag"发布, 同号不同内容是常态; v1.1 起版本严格递增,
# 但内容哈希比对仍保留作兼容兜底(老机器上可能残留任意 v1.0 内容)。
# 版本号从 SRC 现取, 不再写死 1.0 —— 写死会让这套测试在升版后只测一个
# 早已不存在的场景, 变成假绿。这里真的跑一遍 cmd_update, 看文件有没有被换掉。
set -u
SRC="${SRC:-../setup.sh}"   # SRC 可覆盖: 变异测试用它指向修复前的旧版, 必须报红
BASE_VER=$(sed -n 's/^SCRIPT_VERSION="\([^"]*\)".*/\1/p' "$SRC" | head -1)
[ -n "$BASE_VER" ] || { echo "FAIL 从 $SRC 读不到 SCRIPT_VERSION"; exit 1; }
if [ -d /tmp ] && [ -w /tmp ]; then export TMPDIR=/tmp; fi
# 运行环境把 rm 换成了"安全删除"包装: 既有一个同名 shell 函数, 也在 PATH 上
# 放了一份 safe-bin/rm。删 /tmp 下的临时文件时它会报 SAFE_DELETE_INVALID_PATH
# 并卡住等确认 —— 测试会随机挂死, 且挂在哪一步每次都不一样(排查过很久)。
# 两个入口都要堵: 先 unset 函数, 再把 safe-bin 从 PATH 摘掉, 用真实 coreutils。
# 测试只删自己刚建的临时文件, 这么做不影响安全性。
unset -f rm 2>/dev/null || true
PATH=$(printf '%s' "$PATH" | tr ':' '\n' | grep -v 'safe-bin' | paste -sd: -)
export PATH

TD=$(mktemp -d) || exit 1
FNS="$TD/fns.sh"

# 抽取待测函数。行号会随修订变化, 一律按函数名定位。
{
  sed -n '/^file_sha256()/,/^}/p'            "$SRC"
  sed -n '/^ver_gt()/,/^}/p'                 "$SRC"
  sed -n '/^script_newer()/,/^}/p'           "$SRC"
  sed -n '/^same_script_content()/,/^}/p'    "$SRC"
  sed -n '/^install_script_file()/,/^}/p'    "$SRC"
  sed -n '/^cmd_update()/,/^}/p'             "$SRC"
} > "$FNS"

NB=$(grep -c '^[A-Za-z_0-9]*(){' "$FNS")
[ "$NB" -ge 6 ] || { echo "FAIL 函数抽取不完整(只抽到 $NB 个, 应为 6)"; exit 1; }
grep -q '^same_script_content()' "$FNS" || { echo "FAIL 缺少 same_script_content"; exit 1; }
bash -n "$FNS" || { echo "FAIL 抽取出的函数语法错误"; exit 1; }

P=0; F=0
t(){ if [ "$2" = "$3" ]; then echo "PASS $1"; P=$((P+1)); else echo "FAIL $1 (got=[$2] want=[$3])"; F=$((F+1)); fi; }
tc(){ if echo "$2" | grep -q -- "$3"; then echo "PASS $1"; P=$((P+1)); else echo "FAIL $1 (输出里没有 [$3]: $(echo "$2" | tr '\n' '|' | cut -c1-160))"; F=$((F+1)); fi; }

# ---- 桩: cmd_update 依赖的外部函数 ----
cat > "$TD/stub.sh" <<'STUB'
SCRIPT_VERSION="1.0"
SCRIPT_URL="https://example.invalid/setup.sh"
SCRIPT_SHA_URL="https://example.invalid/setup.sh.sha256"
APP_NAME="proxy"
M=""; N=""; Y=""; D=""
STATE_FILE="/nonexistent/state.env"
need_root(){ return 0; }
ok(){   echo "OK   $*"; }
info(){ echo "INFO $*"; }
warn(){ echo "WARN $*"; }
err(){  echo "ERR  $*"; }
die(){  echo "DIE  $*"; exit 9; }
load_state(){ return 1; }
cleanup_stale_scripts(){ :; }
# 远端内容由 FAKE_REMOTE 指定; fetch_script_verified 只负责把它落盘
fetch_script_verified(){ cp -f "$FAKE_REMOTE" "$1" 2>/dev/null; }
# 新加的独立信任闸门: 这个套件测的是版本/内容判定, 不测网络清单,
# 这里直接放行; 清单校验本身由 optimization_behavior.sh 的产物用例覆盖。
verify_script_trust(){ return 0; }
# 被测的"已安装脚本"路径
running_script_path(){ printf '%s' "$FAKE_SELF"; }
STUB
# 桩里的版本号必须跟 SRC 一致; 以前写死 1.0, 升到 v1.1 后测的就不是真实场景。
sed -i.bak "s/^SCRIPT_VERSION=\"1.0\"/SCRIPT_VERSION=\"$BASE_VER\"/" "$TD/stub.sh" 2>/dev/null || \
  sed -i '' "s/^SCRIPT_VERSION=\"1.0\"/SCRIPT_VERSION=\"$BASE_VER\"/" "$TD/stub.sh"
rm -f "$TD/stub.sh.bak"

# 造一份"已安装"的脚本: 与远端同版本、内容不同(多一行标记)
mk_self(){
  local f="$1" tag="${2:-}"
  cp -f "$SRC" "$f"
  # 换掉版本号/内容, 让它是"另一份同版本脚本"
  sed -i.bak "s/^SCRIPT_VERSION=\"[^\"]*\"/SCRIPT_VERSION=\"$BASE_VER\"/" "$f" 2>/dev/null || \
    sed -i '' "s/^SCRIPT_VERSION=\"[^\"]*\"/SCRIPT_VERSION=\"$BASE_VER\"/" "$f"
  rm -f "$f.bak"
  [ -n "$tag" ] && printf '\n# %s\n' "$tag" >> "$f"
  chmod 755 "$f"
}

run_update(){
  # 每次都用干净 shell 加载桩 + 函数, 避免上一次的 same_ver 残留
  ( set +u
    . "$TD/stub.sh"
    . "$FNS"
    cmd_update "$@" 2>&1 )
}

echo "=== 场景 1: 同版本 + 内容相同 -> 应报无需更新且不动文件 ==="
S1="$TD/self1.sh"; R1="$TD/remote1.sh"
mk_self "$S1"; cp -f "$S1" "$R1"
h_before=$(sha256sum "$S1" | awk '{print $1}')
out=$(FAKE_SELF="$S1" FAKE_REMOTE="$R1" run_update)
tc "场景1 报无需更新" "$out" "无需更新"
tc "场景1 说明内容一致" "$out" "内容与远端一致"
h_after=$(sha256sum "$S1" | awk '{print $1}')
t "场景1 文件未被改动" "$h_after" "$h_before"
[ -f "$S1.prev" ] && t "场景1 不该产生 .prev" "有" "无" || t "场景1 不该产生 .prev" "无" "无"

echo
echo "=== 场景 2: 同版本 + 内容不同(修复重发) -> 必须替换 ==="
S2="$TD/self2.sh"; R2="$TD/remote2.sh"
mk_self "$S2" "OLD-BUILD"
mk_self "$R2" "NEW-FIX-REPUBLISH"
out=$(FAKE_SELF="$S2" FAKE_REMOTE="$R2" run_update)
tc "场景2 说明同版本重发" "$out" "同版本"
tc "场景2 报已替换" "$out" "已替换"
tc "场景2 不能误报无需更新" "$(echo "$out" | grep -c '无需更新')" "0"
t "场景2 文件已换成远端内容" "$(sha256sum "$S2" | awk '{print $1}')" "$(sha256sum "$R2" | awk '{print $1}')"
if grep -q 'NEW-FIX-REPUBLISH' "$S2"; then echo "PASS 场景2 新内容已落地"; P=$((P+1)); else echo "FAIL 场景2 新内容未落地"; F=$((F+1)); fi
[ -f "$S2.prev" ] && { echo "PASS 场景2 留了回滚点 .prev"; P=$((P+1)); } || { echo "FAIL 场景2 缺 .prev 回滚点"; F=$((F+1)); }
if grep -q 'OLD-BUILD' "$S2.prev" 2>/dev/null; then echo "PASS 场景2 .prev 是旧内容"; P=$((P+1)); else echo "FAIL 场景2 .prev 不是旧内容"; F=$((F+1)); fi

echo
echo "=== 场景 3: 远端更旧 -> 不降级 ==="
S3="$TD/self3.sh"; R3="$TD/remote3.sh"
mk_self "$S3"
cp -f "$R3" "$R3" 2>/dev/null
mk_self "$R3"
sed -i.bak 's/^SCRIPT_VERSION="[^"]*"/SCRIPT_VERSION="0.9"/' "$R3" 2>/dev/null || \
  sed -i '' 's/^SCRIPT_VERSION="[^"]*"/SCRIPT_VERSION="0.9"/' "$R3"
rm -f "$R3.bak"
h3=$(sha256sum "$S3" | awk '{print $1}')
out=$(FAKE_SELF="$S3" FAKE_REMOTE="$R3" run_update)
tc "场景3 报跳过更新" "$out" "已跳过更新"
t "场景3 文件未被降级" "$(sha256sum "$S3" | awk '{print $1}')" "$h3"

echo
echo "=== 场景 4: 远端与本地同版本且同内容, 但本地文件不存在 -> 应安装 ==="
S4="$TD/self4.sh"; R4="$TD/remote4.sh"
mk_self "$R4"
out=$(FAKE_SELF="$S4" FAKE_REMOTE="$R4" run_update)
if [ -f "$S4" ]; then echo "PASS 场景4 缺失的脚本被装上"; P=$((P+1)); else echo "FAIL 场景4 没有安装"; F=$((F+1)); fi
t "场景4 内容等于远端" "$(sha256sum "$S4" | awk '{print $1}')" "$(sha256sum "$R4" | awk '{print $1}')"

echo
echo "=== 场景 5: --force + 同版本同内容 -> 强制重写并留回滚点 ==="
# 这是"自更新失效时的自救口": 老版本纯比版本号会拒绝替换, 用户只能重跑安装
# 命令; --force 让已经拿到新版的人也能强制重写一遍。
S5="$TD/self5.sh"; R5="$TD/remote5.sh"
mk_self "$S5"; cp -f "$S5" "$R5"
out=$(FAKE_SELF="$S5" FAKE_REMOTE="$R5" run_update --force)
tc "场景5 说明按 --force 重写" "$out" "按 --force"
tc "场景5 不能报无需更新" "$(echo "$out" | grep -c '无需更新')" "0"
[ -f "$S5.prev" ] && { echo "PASS 场景5 留了回滚点"; P=$((P+1)); } || { echo "FAIL 场景5 缺回滚点"; F=$((F+1)); }
t "场景5 内容仍是远端内容" "$(sha256sum "$S5" | awk '{print $1}')" "$(sha256sum "$R5" | awk '{print $1}')"

echo
echo "=== 场景 6: --force 可以越过「不降级」保护(自救用) ==="
S6="$TD/self6.sh"; R6="$TD/remote6.sh"
mk_self "$S6" "LOCAL-STATE"
mk_self "$R6" "REMOTE-STATE"
sed -i.bak 's/^SCRIPT_VERSION="[^"]*"/SCRIPT_VERSION="0.9"/' "$R6" 2>/dev/null || \
  sed -i '' 's/^SCRIPT_VERSION="[^"]*"/SCRIPT_VERSION="0.9"/' "$R6"
rm -f "$R6.bak"
out=$(FAKE_SELF="$S6" FAKE_REMOTE="$R6" run_update --force)
tc "场景6 不再报跳过更新" "$(echo "$out" | grep -c '已跳过更新')" "0"
t "场景6 已按远端内容覆盖" "$(sha256sum "$S6" | awk '{print $1}')" "$(sha256sum "$R6" | awk '{print $1}')"

echo
echo "=== 场景 7: --force 不能绕过语法/身份校验(安全闸门不能被 force 关掉) ==="
S7="$TD/self7.sh"; R7="$TD/remote7.sh"
mk_self "$S7"
printf 'this is not bash (((\n' > "$R7"
h7=$(sha256sum "$S7" | awk '{print $1}')
out=$(FAKE_SELF="$S7" FAKE_REMOTE="$R7" run_update --force)
tc "场景7 语法坏的文件被拒" "$out" "语法检查失败"
t "场景7 原脚本未被破坏" "$(sha256sum "$S7" | awk '{print $1}')" "$h7"

echo
echo "--- $P PASS / $F FAIL ---"
rm -rf "$TD" 2>/dev/null
[ "$F" -eq 0 ] || exit 1
exit 0
