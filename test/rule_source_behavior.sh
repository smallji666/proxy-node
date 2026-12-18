#!/usr/bin/env bash
# 架构守卫: 验证"规则单一数据源 -> 三端派生"真的成立。
# 手法: 篡改数据源(加一个 STUN 域名), 三个 render_* 输出必须同时包含它;
# 再把数据源改回去, 输出也必须跟着消失。这才是防漂移的实质测试 ——
# 静态断言只能证明"字符串存在", 证明不了"改一处三端同步"。
set -u
SRC="${SRC:-../setup.sh}"   # 允许用环境变量指向变异版本做变异测试
if [ -d /tmp ] && [ -w /tmp ]; then export TMPDIR=/tmp; fi
unset -f rm 2>/dev/null || true
TD=$(mktemp -d)
FNS="$TD/f.sh"

# 抽取数据源块(含三个渲染器), 按具名注释块定位。
# 抽取与完整性校验交给共享库: 抽不到 / 抽空 / 语法错都直接失败。
# shellcheck source=lib/extract.sh
. "$(dirname "$0")/lib/extract.sh"
extract_block "$SRC" "$FNS" \
  '# ======================= 客户端防护规则: 单一数据源' \
  '# ===================== 单一数据源结束' \
  || { echo "FAIL 无法抽取单一数据源块"; exit 1; }
require_in "$FNS" 'STUN_DOMAINS=' \
  render_stun_sr render_stun_clash render_stun_sb_domains render_stun_sb_ports \
  || { echo "FAIL 渲染器抽取不完整"; exit 1; }

P=0; F=0
t(){ if [ "$2" = "$3" ]; then echo "PASS $1"; P=$((P+1)); else echo "FAIL $1 (got=[$2] want=[$3])"; F=$((F+1)); fi; }

CANARY="stun.canary.example.test"
render_all(){
  bash -c '
    source "$1"
    shift
    render_stun_sr
    echo "---"
    render_stun_clash
    echo "---"
    render_stun_sb_domains
    echo "---"
    render_stun_sb_ports
  ' _ "$FNS" 2>/dev/null
}

BASE=$(render_all)
t "基线: 小火箭规则存在" "$(printf '%s\n' "$BASE" | grep -c 'REJECT-NO-DROP')" "7"
t "基线: Clash 域名规则存在" "$(printf '%s\n' "$BASE" | grep -c 'DOMAIN-SUFFIX.*REJECT$')" "7"
t "基线: Clash UDP 端口规则存在" "$(printf '%s\n' "$BASE" | grep -c 'NETWORK,udp')" "3"
t "基线: sing-box JSON 数组非空" "$([ -n "$(printf '%s\n' "$BASE" | tail -1)" ] && echo yes || echo no)" "yes"

# 篡改数据源: 数组末尾加一条。变异体先用 sed 造出来, 再用同一个库入口抽块 ——
# 抽取口径必须和基线完全一致, 否则"变异生效"可能只是抽取方式变了。
sed "s/^STUN_DOMAINS=(/STUN_DOMAINS=($CANARY /" "$SRC" > "$TD/mutant-src.sh"
extract_block "$TD/mutant-src.sh" "$TD/mutant.sh" \
  '# ======================= 客户端防护规则: 单一数据源' \
  '# ===================== 单一数据源结束' \
  || { echo "FAIL 无法从变异体抽取单一数据源块"; exit 1; }
MUT=$(bash -c 'source "$1"; render_stun_sr; echo "---"; render_stun_clash; echo "---"; render_stun_sb_domains; echo "---"; render_stun_sb_ports' _ "$TD/mutant.sh" 2>/dev/null)

t "变异: 小火箭同步新增域名" "$(printf '%s\n' "$MUT" | grep -c "DOMAIN-SUFFIX,${CANARY},REJECT-NO-DROP")" "1"
t "变异: Clash 同步新增域名" "$(printf '%s\n' "$MUT" | grep -c "DOMAIN-SUFFIX,${CANARY},REJECT$")" "1"
t "变异: sing-box 同步新增域名" "$(printf '%s\n' "$MUT" | grep -c "^\"${CANARY}\"")" "1"
t "变异: 三端总数都+1" "$(printf '%s\n' "$MUT" | grep -c 'REJECT-NO-DROP')" "8"

# 反向: 基线不含 canary(证明上面不是恒真)
t "基线不含 canary(反向守卫)" "$(printf '%s\n' "$BASE" | grep -c "$CANARY" || true)" "0"

# ---------------------------------------------------------------- 端口维度
# 端口列表同样只允许一份。以前 sing-box 的 "port"/"port_range" 是手写常量,
# 把 STUN_WEBRTC_PORTS 抄了第二遍 —— 改上面漏下面, sing-box 端少拦一个端口,
# WebRTC 照样漏真实 IP, 而三端"看起来"都配好了。
SB_PORTS_BASE=$(printf '%s\n' "$BASE" | tail -1)
t "基线: sing-box 单端口列表" "$(printf '%s' "$SB_PORTS_BASE" | grep -c '"port": \[3478, 5349\]')" "1"
t "基线: sing-box 端口区间转成冒号语法" "$(printf '%s' "$SB_PORTS_BASE" | grep -c '"port_range": \["19302:19309"\]')" "1"

# 往端口数据源里加一个单端口, 三端必须同时出现。
# 变异体先落成文件再抽块: 库的两个入口都清空目标, 管道里直接抽会覆盖。
sed 's/^STUN_WEBRTC_PORTS=(/STUN_WEBRTC_PORTS=(40000 /' "$SRC" > "$TD/mutport-src.sh"
extract_block "$TD/mutport-src.sh" "$TD/mutport.sh" \
  '# ======================= 客户端防护规则: 单一数据源' \
  '# ===================== 单一数据源结束' \
  || { echo "FAIL 无法从端口变异体抽取单一数据源块"; exit 1; }
MP=$(bash -c 'source "$1"; render_stun_clash; echo "---"; render_stun_sb_ports' _ "$TD/mutport.sh" 2>/dev/null)
t "端口变异: Clash 同步新增" "$(printf '%s\n' "$MP" | grep -c 'DST-PORT,40000')" "1"
t "端口变异: sing-box 同步新增" "$(printf '%s\n' "$MP" | tail -1 | grep -c '"port": \[40000, 3478, 5349\]')" "1"

# 再加一个区间, sing-box 必须转成冒号写法而不是照抄连字符
sed 's/^STUN_WEBRTC_PORTS=(/STUN_WEBRTC_PORTS=(40000-40010 /' "$SRC" > "$TD/mutrange-src.sh"
extract_block "$TD/mutrange-src.sh" "$TD/mutrange.sh" \
  '# ======================= 客户端防护规则: 单一数据源' \
  '# ===================== 单一数据源结束' \
  || { echo "FAIL 无法从区间变异体抽取单一数据源块"; exit 1; }
MR=$(bash -c 'source "$1"; render_stun_sb_ports' _ "$TD/mutrange.sh" 2>/dev/null)
t "区间变异: 转成冒号语法" "$(printf '%s' "$MR" | grep -c '"port_range": \["40000:40010", "19302:19309"\]')" "1"
t "区间变异: 不残留连字符写法" "$(printf '%s' "$MR" | grep -c '40000-40010')" "0"

echo "P=$P F=$F"
[ "$F" -eq 0 ]
