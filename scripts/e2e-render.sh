#!/usr/bin/env bash
# 端到端验证: 用仓库里真实的 cn-direct.txt(8200+ 条) 渲染三端配置并校验。
# 目的不是替代 test/ 里的行为测试, 而是回答"用户真拿到手的文件长什么样、能不能用"。
set -u
if [ -d /tmp ] && [ -w /tmp ]; then export TMPDIR=/tmp; fi
unset -f rm 2>/dev/null || true
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$REPO/setup.sh"
# shellcheck source=../test/lib/extract.sh
. "$REPO/test/lib/extract.sh"
OUT=/tmp/e2e
rm -rf "$OUT"; mkdir -p "$OUT/state"
cp "$REPO/cn-direct.txt" "$OUT/state/remote-direct.txt"
: > "$OUT/state/user-direct.txt"

extract(){ # $1=目标文件, 其余=函数名
  local dst="$1"; shift
  # 抽取走共享库(heredoc 感知), 不再手抄 awk: 与 test/lib/extract.sh 同一口径。
  extract_block "$SRC" "$dst" '# ======================= 客户端防护规则: 单一数据源' \
    '# ===================== 单一数据源结束' || { echo "FATAL 数据源块抽取失败"; exit 1; }
  EXTRACT_APPEND=1 extract_fns "$SRC" "$dst" "$@" \
    || { echo "FATAL 函数抽取失败: $*"; exit 1; }
}

extract "$OUT/f_clash.sh" proto_on primary_uuid ss_pass_for derive_hex derive_ss_key \
  render_stun_clash render_cn_clash render_cn_dns_clash load_cn_direct valid_domain \
  xray_ver_ge clash_mlkem_ok write_clash_yaml
extract "$OUT/f_sr.sh" uri_fragment sub_shadowrocket_ok write_shadowrocket_conf \
  load_cn_direct valid_domain render_cn_sr_suffix render_cn_sr_keyword render_stun_sr
extract "$OUT/f_sb.sh" proto_on primary_uuid ss_pass_for derive_hex derive_ss_key \
  effective_default_node hy2_bw_ok sb_tls xray_ver_ge sb_reality_ok \
  render_cn_dns_sb_keyword render_cn_sb_suffix render_cn_sb_keyword \
  load_cn_direct valid_domain write_sb_client

export STATE_DIR="$OUT/state"
export CN_DIRECT_REMOTE_FILE="$OUT/state/remote-direct.txt"
export CN_DIRECT_FILE="$OUT/state/user-direct.txt"

COMMON='
warn(){ :; }
die(){ echo "DIE $*" >&2; exit 9; }
source "$1"
NODE_NAME="Test-Node"
SERVER_IP="203.0.113.9"
VLESS_PORT=443; HY2_PORT=8443; DEST="www.bing.com"
# 占位公钥/指纹用合法格式: 否则 concord -t 之类真实校验器会因格式报错,
# 分不清是"渲染坏了"还是"测试夹具是假的"。
PUB="AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"; SID="a1b2c3d4"; REALITY_FP="chrome"
UUID="11111111-2222-3333-4444-555555555555"; USERS_FILE="/nonexistent"
HY2_PASS="hy2pass"; HY2_PIN="PIN"; CERT_HEX="AABBCCDDEEFF00112233445566778899AABBCCDDEEFF00112233445566778899"
CERT_SPKI_B64="SPKI"
ENABLE_OBFS="1"; OBFS_PASS="obfspass"; HY2_HOP=""
HY2_BW_UP=""; HY2_BW_DOWN=""
SS2022_PORT=8388; ANYTLS_PORT=8444; TUIC_PORT=8445
SS2022_PASS="c3MtMjAyMi1wYXNz"; ANYTLS_PASS="anytlspass"; TUIC_PASS="tuicpass"; TUIC_UUID="$UUID"
SB_PIN="SPKI"
XRAY_VERSION="26.11.9"; XRAY_BIN="/nonexistent-xray"; ENABLE_IPV6=0
PROTOCOLS="reality,hy2,ss2022,anytls,tuic"; DEFAULT_NODE="reality"
DNS_DOH_CN="https://doh.pub/dns-query"; DNS_DOH_CN2="https://dns.alidns.com/dns-query"
'

printf '%s\nwrite_clash_yaml "$2" "" "" reality\n' "$COMMON" > "$OUT/r_clash.sh"
printf '%s\nwrite_shadowrocket_conf "$2" reality\n' "$COMMON" > "$OUT/r_sr.sh"
printf '%s\nwrite_sb_client compat "$2"\n' "$COMMON" > "$OUT/r_sb.sh"

echo "== 渲染 =="
t0=$(date +%s%N)
bash "$OUT/r_clash.sh" "$OUT/f_clash.sh" "$OUT/clash.yaml" 2>&1 | head -3
t1=$(date +%s%N)
bash "$OUT/r_sr.sh" "$OUT/f_sr.sh" "$OUT/shadowrocket.conf" 2>&1 | head -3
t2=$(date +%s%N)
bash "$OUT/r_sb.sh" "$OUT/f_sb.sh" "$OUT/singbox.json" 2>&1 | head -3
t3=$(date +%s%N)
echo "clash:  $(( (t1-t0)/1000000 ))ms"
echo "小火箭: $(( (t2-t1)/1000000 ))ms"
echo "singbox: $(( (t3-t2)/1000000 ))ms"

echo "== 体积 =="
ls -la "$OUT"/*.yaml "$OUT"/*.conf "$OUT"/*.json 2>/dev/null | awk '{printf "  %-46s %8d bytes\n", $9, $5}'

echo "== 校验(五协议全开) =="
fail=0
for n in VLESS HY2 SS2022 AnyTLS TUIC; do
  if grep -q "name: \"Test-Node-${n}\"" "$OUT/clash.yaml"; then
    echo "  clash.yaml 节点 ${n}: OK"
  else
    echo "  clash.yaml 缺节点 ${n}" >&2; fail=1
  fi
done
for n in vless-out hy2-out ss2022-out anytls-out tuic-out; do
  if grep -q "\"tag\": \"${n}\"" "$OUT/singbox.json"; then
    echo "  singbox.json 出口 ${n}: OK"
  else
    echo "  singbox.json 缺出口 ${n}" >&2; fail=1
  fi
done
if command -v python3 >/dev/null 2>&1; then
  python3 -c 'import json,sys; json.load(open(sys.argv[1])); print("  singbox.json: JSON 合法")' "$OUT/singbox.json" \
    || { echo "  singbox.json 不是合法 JSON" >&2; fail=1; }
else
  echo "  跳过 JSON 解析(无 python3)"
fi
# 小火箭配置本身只放 DNS/规则, 节点由 base64.txt 导入, 所以查配置骨架而不是协议名
for pat in '^\[General\]' '^\[Rule\]' 'FINAL,PROXY,force-remote-dns' '^stun-response-ip = '; do
  grep -qE "$pat" "$OUT/shadowrocket.conf" || { echo "  shadowrocket.conf 缺 ${pat}" >&2; fail=1; }
done
echo "  shadowrocket.conf 配置骨架: OK"
if command -v concord >/dev/null 2>&1; then
  concord -t -c "$OUT/clash.yaml" || { echo "  concord 校验 clash.yaml 失败" >&2; fail=1; }
else
  echo "  跳过 concord 校验(未安装; FlClash/Concord 兼容性需另测)"
fi
if [ "$fail" -ne 0 ]; then
  echo "FAIL: 五协议渲染校验未通过" >&2
  exit 1
fi
echo "OK: 五协议三端渲染校验通过"
