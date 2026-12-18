#!/usr/bin/env bash
# 验证 state.env 的结构版本迁移(STATE_SCHEMA)。
#
# 为什么单独测: 没有版本号的时候, 老机器升级后键的**语义**变化只能靠默认值
# 静默兜底 —— 用户看不到任何异常, 但行为已经不是他装的时候那个了。加了版本号
# 之后要守住四件事, 任何一条写反了都不会有语法错误, 只在真实机器上才暴露:
#   1) 迁移只改内存, 绝不写盘 —— load_state 被 info/status/audit 调用,
#      那些只读命令不能顺手改用户的 state.env(它们也持不了锁);
#   2) 版本号落盘由 save_state 负责, 且写的是**当前版本常量**而不是内存值 ——
#      upgrade / 换内核这类路径根本没 load_state, 写内存值会把升过级的 state 标回旧版;
#   3) 磁盘版本比脚本新时必须阻断(写模式)或只告警(查询模式), 不能静默降级;
#   4) 查询模式告警后必须原地返回 —— 继续往下会把未来版本的 state 标回旧版本号。
set -u
SRC="${SRC:-../setup.sh}"   # 允许用环境变量指向变异版本做变异测试
if [ -d /tmp ] && [ -w /tmp ]; then export TMPDIR=/tmp; fi
unset -f rm 2>/dev/null || true
TD=$(mktemp -d)
FNS="$TD/f.sh"

# 1) 版本常量 + 迁移函数。常量是顶层变量, 用内容锚点抽; 函数交给共享库。
# shellcheck source=lib/extract.sh
. "$(dirname "$0")/lib/extract.sh"
extract_range "$SRC" "$FNS" 'STATE_SCHEMA_CURRENT=' 'STATE_SCHEMA_CURRENT=' \
  || { echo "FAIL STATE_SCHEMA_CURRENT 没抽到"; exit 1; }
EXTRACT_APPEND=1 extract_fns "$SRC" "$FNS" state_migrate \
  || { echo "FAIL 无法抽取 state_migrate"; exit 1; }
require_in "$FNS" 'STATE_SCHEMA_CURRENT=' 'state_migrate(){' \
  || { echo "FAIL state 迁移抽取不完整"; exit 1; }

P=0; F=0
t(){ if [ "$2" = "$3" ]; then echo "PASS $1"; P=$((P+1)); else echo "FAIL $1 (got=[$2] want=[$3])"; F=$((F+1)); fi; }

# 在干净子 shell 里跑一次迁移, 回显结果与 stderr。
# $1=磁盘版本(空串表示老机器没有这个键) $2=PN_QUERY_MODE
m(){
  local ver="$1" q="$2" out
  out=$(bash -c '
    set -uo pipefail
    PN_QUERY_MODE="$2"
    warn(){ printf "WARN %s\n" "$*" >&2; }
    die(){ printf "DIE %s\n" "$*" >&2; exit 1; }
    source "$1"
    [ -n "$3" ] && STATE_SCHEMA="$3"
    state_migrate
    printf "OK=%s\n" "${STATE_SCHEMA:-}"
  ' _ "$FNS" "$q" "$ver" 2>&1)
  printf '%s' "$out"
}

# ---- 1. 老机器(没有 STATE_SCHEMA 这一行) ----
out=$(m "" 0)
t "老机器迁移成功" "$(printf '%s\n' "$out" | grep -c '^OK=')" "1"
t "老机器升到当前版本" "$(printf '%s\n' "$out" | sed -n 's/^OK=//p')" "1"
t "老机器迁移不告警" "$(printf '%s\n' "$out" | grep -c '^WARN ')" "0"

# ---- 2. 幂等: 已经是当前版本, 再跑一次不能有任何变化 ----
out=$(m "1" 0)
t "当前版本再迁移仍成功" "$(printf '%s\n' "$out" | grep -c '^OK=')" "1"
t "当前版本迁移后版本不变" "$(printf '%s\n' "$out" | sed -n 's/^OK=//p')" "1"
t "当前版本迁移不告警" "$(printf '%s\n' "$out" | grep -c '^WARN ')" "0"

# ---- 3. 手改坏的值 ----
out=$(m "abc" 0)
t "非法版本号按 0 处理并告警" "$(printf '%s\n' "$out" | grep -c '^WARN ')" "1"
t "非法版本号仍升到当前" "$(printf '%s\n' "$out" | sed -n 's/^OK=//p')" "1"
out=$(m "-1" 0)
t "负数版本号按 0 处理" "$(printf '%s\n' "$out" | sed -n 's/^OK=//p')" "1"

# ---- 4. 磁盘版本比脚本新(脚本被回滚 / 手动换成旧版) ----
out=$(m "2" 0)
t "写模式遇未来版本必须阻断" "$(printf '%s\n' "$out" | grep -c '^DIE ')" "1"
t "写模式阻断后不能继续" "$(printf '%s\n' "$out" | grep -c '^OK=')" "0"

out=$(m "2" 1)
t "查询模式遇未来版本只告警" "$(printf '%s\n' "$out" | grep -c '^WARN ')" "1"
t "查询模式不阻断" "$(printf '%s\n' "$out" | grep -c '^DIE ')" "0"
# 这一条是本测试最关键的断言: 查询模式若继续往下走, 会把未来版本的 state
# 标回旧版本号 —— 那是一次真正的静默降级, 而且之后用新版脚本读时已经看不出
# 它曾经是新版本。必须原地返回, 保持磁盘上的原值。
t "查询模式不降级版本号" "$(printf '%s\n' "$out" | sed -n 's/^OK=//p')" "2"

# ---- 5. 结构闸门: 迁移不得写盘, 版本号只由 save_state 落盘 ----
# 先去掉整行注释再查: 上面那些说明文字里就写着 save_state / case, 不去掉的话
# 这两条断言会被自己的注释判红。
mig=$(awk '/^state_migrate\(\)\{/,/^}/' "$SRC" | sed '/^[[:space:]]*#/d')
t "迁移函数不写 state.env" \
  "$(printf '%s\n' "$mig" | grep -cE 'save_state|update_state_kv|>[[:space:]]*"?\$?\{?(STATE_FILE|STATE_DIR)')" "0"
t "迁移函数不产生文件" \
  "$(printf '%s\n' "$mig" | grep -cE '(^|[[:space:]])(cp|mv|tee|install|chmod|mkdir|touch)[[:space:]]')" "0"

# save_state 必须写当前版本常量, 不能写内存里的 STATE_SCHEMA:
# upgrade / 换内核这类路径没有 load_state, 内存值是空或上一轮遗留的。
save=$(awk '/^save_state\(\)\{/,/^}/' "$SRC")
t "save_state 写当前版本常量" \
  "$(printf '%s\n' "$save" | grep -c 'state_line STATE_SCHEMA "\$STATE_SCHEMA_CURRENT"')" "1"
t "save_state 不写内存里的版本值" \
  "$(printf '%s\n' "$save" | grep -c 'state_line STATE_SCHEMA "\${STATE_SCHEMA')" "0"

# load_state 必须调用迁移, 否则版本号永远是 0, 机制等于没加。
load=$(awk '/^load_state\(\)\{/,/^}/' "$SRC")
t "load_state 调用迁移" "$(printf '%s\n' "$load" | grep -c 'state_migrate')" "1"

# STATE_SCHEMA 必须在白名单里, 否则 load_state 读不到、update_state_kv 拒写。
t "STATE_SCHEMA 在 STATE_KEYS 白名单" \
  "$(sed -n 's/^STATE_KEYS="\(.*\)"/\1/p' "$SRC" | tr ' ' '\n' | grep -cx 'STATE_SCHEMA')" "1"
# 但它不是凭据, 不能进 CRED_KEYS —— 进了会被当密码校验字符集并要求有赋值来源。
t "STATE_SCHEMA 不在 CRED_KEYS" \
  "$(sed -n 's/^CRED_KEYS="\(.*\)"/\1/p' "$SRC" | tr ' ' '\n' | grep -cx 'STATE_SCHEMA')" "0"

# ---- 6. 未来加迁移级别时的形状: 必须是"逐级 while + case", 不能一次跳到当前 ----
# 写成 `STATE_SCHEMA=$STATE_SCHEMA_CURRENT` 就等于没有迁移 —— 中间级别的语义
# 变化会被整体跳过, 而这正是引入版本号要防的事。
t "迁移是逐级推进(有 while 循环)" \
  "$(printf '%s\n' "$mig" | grep -c 'while \[ "\$from" -lt "\$STATE_SCHEMA_CURRENT" \]')" "1"
# 函数里有两处 `case "$from"`: 一处是版本号合法性校验(在 while 之前), 一处是
# 迁移分级(在 while 之内)。要认的是后者 —— 只数总数的话, 把分级 case 删掉、
# 只留校验那个, 这条断言照样绿, 而迁移级别就再也没地方加了。
t "迁移按 from 分级(while 内有 case)" \
  "$(printf '%s\n' "$mig" | awk '
    /while \[ "\$from" -lt/ { inloop=1; next }
    inloop && /^[[:space:]]*case "\$from" in/ { n++; inloop=0 }
    END { print n+0 }
  ')" "1"

echo "  PASS $P  FAIL $F"
[ "$F" -eq 0 ]
