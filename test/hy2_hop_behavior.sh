#!/usr/bin/env bash
# HY2_HOP 端口跳跃归一化、非法区间拦截与 UDP 业务端口重叠防护的行为验证。
# 直接抽取真实函数跑, 不只做静态字符串 grep。
set -u
SRC="${SRC:-../setup.sh}"
if [ -d /tmp ] && [ -w /tmp ]; then export TMPDIR=/tmp; fi
TD=$(mktemp -d)
trap 'rm -rf "$TD"' EXIT

# shellcheck source=lib/extract.sh
. "$(dirname "$0")/lib/extract.sh"
FNS="$TD/fns.sh"
extract_fns "$SRC" "$FNS" valid_port proto_on normalize_hy2_hop hop_overlaps_udp validate_ports \
  || { echo "FAIL 无法抽取端口跳跃相关函数"; exit 1; }

P=0; F=0
t(){ if [ "$2" = "$3" ]; then echo "PASS $1"; P=$((P+1)); else echo "FAIL $1 (got=[$2] want=[$3])"; F=$((F+1)); fi; }

# 用法: run_norm <hop> -> 输出 "归一化后的HY2_HOP|WARN次数"
run_norm(){
  bash -u -c '
    warn(){ W=$((W+1)); }
    W=0; HY2_HOP="$1"
    source "$2"
    normalize_hy2_hop
    printf "%s|%s" "$HY2_HOP" "$W"
  ' _ "$1" "$FNS"
}

t "正常区间保持不变"       "$(run_norm '20000-30000')" "20000-30000|0"
t "前导零归一化为十进制"   "$(run_norm '020000-030000')" "20000-30000|0"
t "起点大于终点被清空并告警" "$(run_norm '30000-20000')" "|1"
t "起终点相等被拒绝"       "$(run_norm '20000-20000')" "|1"
t "前导零伪装相等也被拒(020000-20000)" "$(run_norm '020000-20000')" "|1"
t "端口 0 被拒绝"          "$(run_norm '0-30000')" "|1"
t "终点超 65535 被拒绝"    "$(run_norm '20000-70000')" "|1"
t "多段区间被拒绝"         "$(run_norm '20000-30000-40000')" "|1"
t "无横线被拒绝"           "$(run_norm '20000')" "|1"
t "超长数字溢出攻击被拒绝" "$(run_norm '99999999999999999999-30000')" "|1"
t "空值保持为空且不告警"   "$(run_norm '')" "|0"

# 用法: run_overlap <protocols> <hop> <tuic_port> <ss_port> -> yes/no (1=重叠)
run_overlap(){
  bash -u -c '
    HY2_PORT=443 PROTOCOLS="$1" HY2_HOP="$2" TUIC_PORT="$3" SS2022_PORT="$4"
    source "$5"
    if hop_overlaps_udp; then echo yes; else echo no; fi
  ' _ "$1" "$2" "$3" "$4" "$FNS"
}

t "区间不含 TUIC 端口: 不重叠"     "$(run_overlap 'reality,hy2,tuic' '8000-9000' '9100' '8445')" "no"
t "区间覆盖 TUIC 端口: 重叠"       "$(run_overlap 'reality,hy2,tuic' '8000-9000' '8500' '8445')" "yes"
t "区间左边界等于 TUIC 端口算重叠" "$(run_overlap 'reality,hy2,tuic' '8443-9000' '8443' '8445')" "yes"
t "区间右边界等于 TUIC 端口算重叠" "$(run_overlap 'reality,hy2,tuic' '8000-8443' '8443' '8445')" "yes"
t "未启用的 TUIC 端口不参与重叠"   "$(run_overlap 'reality,hy2' '8000-9000' '8443' '8445')" "no"
t "区间覆盖 SS2022 端口: 重叠"     "$(run_overlap 'reality,hy2,ss2022' '8000-9000' '8443' '8500')" "yes"
t "HY2_PORT 自身落进区间不算重叠"  "$(run_overlap 'reality,hy2' '400-500' '8443' '8445')" "no"

# validate_ports 端到端(抽取真实 validate_ports): 重叠必须 die, 合法必须放行
run_vp(){
  bash -u -c '
    die(){ echo "DIE:$*"; exit 1; }
    warn(){ :; }
    VLESS_PORT=443 HY2_PORT=443 ANYTLS_PORT=8444 SUB_PORT=38080 SUB_HTTP=0
    PROTOCOLS="$1" HY2_HOP="$2" TUIC_PORT="$3" SS2022_PORT="$4"
    source "$5"
    validate_ports && echo VP_OK
  ' _ "$1" "$2" "$3" "$4" "$FNS" 2>&1
}
out=$(run_vp 'reality,hy2,tuic' '20000-30000' '8443' '8445')
t "validate_ports 放行不重叠跳跃" "$out" "VP_OK"
out=$(run_vp 'reality,hy2,tuic' '8000-9000' '8500' '8445')
t "validate_ports 拒绝覆盖 TUIC 的跳跃区间" "$(printf '%s' "$out" | grep -c '端口跳跃区间')" "1"
out=$(run_vp 'reality,hy2,ss2022' '8000-9000' '8443' '8500')
t "validate_ports 拒绝覆盖 SS2022 的跳跃区间" "$(printf '%s' "$out" | grep -c '端口跳跃区间')" "1"

# valid_port 超长数字防溢出
vlong=$(bash -u -c 'source "$1"; valid_port 99999999999999999999 && echo ok || echo no' _ "$FNS")
t "valid_port 拒绝超长溢出数字" "$vlong" "no"

echo "----------------------------------------"
echo "  PASS $P   FAIL $F"
[ "$F" -eq 0 ]
