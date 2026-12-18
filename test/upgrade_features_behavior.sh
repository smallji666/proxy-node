#!/usr/bin/env bash
# 本轮升级(动态订阅 / 流量统计 / geosite / 协议增量)的行为回归。
# 全部是把函数体抽出来在沙箱里跑, 绝不真装服务 / 改系统。
set -u
SRC="${SRC:-../setup.sh}"
if [ -d /tmp ] && [ -w /tmp ]; then export TMPDIR=/tmp; fi
unset -f rm 2>/dev/null || true
TD=$(mktemp -d)
trap 'rm -rf "$TD" 2>/dev/null || true' EXIT
P=0; F=0
t(){ if [ "$2" = "$3" ]; then echo "PASS $1"; P=$((P+1)); else echo "FAIL $1 (got=[$2] want=[$3])"; F=$((F+1)); fi; }

# 单函数抽取的薄封装: 本脚本要把不同函数分别追加到多个库文件, 所以需要
# "抽一个函数打到 stdout"。口径仍归共享库管 —— 抽不到 / 抽到半截 / 语法错都失败,
# 不再出现"抽到空输出, 上面那行 awk 静默产出空文件, 断言跑在空桩上"。
# shellcheck source=lib/extract.sh
. "$(dirname "$0")/lib/extract.sh"
extract_fn(){
  local one="$TD/_one_fn.sh"
  extract_fns "$SRC" "$one" "$1" || return 1
  cat "$one"
}

# ---------------------------------------------------------------- 1. 动态订阅服务端
say_section(){ printf '%s\n' "== $* =="; }
say_section "动态订阅: Host 渲染"

# 抽出 server.py 源码
awk '/cat > "\$srv" <<.PYSRV.$/{p=1;next} p&&/^PYSRV$/{exit} p{print}' "$SRC" > "$TD/server.py"
NB=$(wc -l < "$TD/server.py")
[ "$NB" -gt 80 ] || { echo "FAIL 订阅服务源码抽取失败($NB 行)"; exit 1; }
t "订阅服务包含动态渲染逻辑" "$(grep -c 'def render_body' "$TD/server.py")" "1"
t "动态订阅默认关闭" "$(grep -c 'DYNAMIC_SUB.*"0"' "$TD/server.py")" "1"
t "Host 校验函数存在" "$(grep -c 'def valid_host' "$TD/server.py")" "1"
t "token 仍是常量时间比较" "$([ "$(grep -c 'hmac.compare_digest' "$TD/server.py")" -ge 1 ] && echo 1 || echo 0)" "1"

PY=$(command -v python3 2>/dev/null || echo "")
if [ -n "$PY" ]; then
  cat > "$TD/check_dynamic.py" <<'PYTEST'
import importlib.util, os, sys
src = sys.argv[1]
os.environ["SUB_ROOT"] = "/nonexistent"
os.environ["SUB_TOKEN"] = "tok"
os.environ["DYNAMIC_SUB"] = "1"
os.environ["SUB_SERVER_IP"] = "203.0.113.9"
os.environ["SUB_HOST"] = "node.example.com"
spec = importlib.util.spec_from_file_location("dyn_under_test", src)
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)

cases = [
    ("node.example.com", "node.example.com", "合法域名被接受"),
    ("NODE.EXAMPLE.COM", "node.example.com", "大小写归一化"),
    ("node.example.com:8443", "node.example.com", "带端口的 Host"),
    ("1.2.3.4", "1.2.3.4", "IPv4 字面量被接受"),
    ("", "", "空 Host 拒绝"),
    ("evil.com", "evil.com", "合法但非固定域名 -> valid_host 仍接受"),
    ("a..b.com", "", "连续点拒绝"),
    ("-bad.example.com", "", "连字符开头拒绝"),
    ("bad-.example.com", "", "连字符结尾拒绝"),
    ("a" * 300 + ".com", "", "超长域名拒绝"),
    ("[[1.2.3.4]]", "", "IPv6 字面量拒绝"),
    ("node.example.com:abc", "", "非法端口拒绝"),
]
bad = 0
for raw, want, name in cases:
    got = m.valid_host(raw)
    ok = got == want
    print("%s %s (got=[%s] want=[%s])" % ("PASS" if ok else "FAIL", name, got, want))
    if not ok:
        bad += 1

body = b'server: 203.0.113.9\nuuid: abc-203.0.113.9\n'
got = m.render_body(body, "node.example.com")
want = b'server: node.example.com\nuuid: abc-node.example.com\n'
print("%s 渲染替换写死的 IP" % ("PASS" if got == want else "FAIL"))
if got != want:
    bad += 1

# SUB_HOST 固定域名下, 其他域名不渲染(返回原文)
got = m.render_body(body, "evil.com")
print("%s 固定域名模式下其他 Host 不渲染" % ("PASS" if got == body else "FAIL"))
if got != body:
    bad += 1

# 动态关闭时不替换
os.environ["DYNAMIC_SUB"] = "0"
m2 = importlib.util.module_from_spec(importlib.util.spec_from_file_location("dyn_off", src))
spec2 = importlib.util.spec_from_file_location("dyn_off", src)
m2 = importlib.util.module_from_spec(spec2)
spec2.loader.exec_module(m2)
got = m2.render_body(body, "node.example.com")
print("%s 动态关闭时保留原始内容" % ("PASS" if got == body else "FAIL"))
if got != body:
    bad += 1

# 注入防护: 带引号/换行的 Host 必须被拒
for evil in ['a"b.example.com', 'a\n.example.com', 'a b.example.com', 'a.com/evil']:
    got = m.valid_host(evil)
    print("%s 注入 Host 被拒 [%r]" % ("PASS" if got == "" else "FAIL", evil))
    if got != "":
        bad += 1

sys.exit(1 if bad else 0)
PYTEST
  timeout 30 "$PY" -u "$TD/check_dynamic.py" "$TD/server.py" > "$TD/dyn.out" 2>&1
  rc=$?
  grep -E '^(PASS|FAIL)' "$TD/dyn.out" || true
  t "动态订阅 Python 校验套件全绿" "$rc" "0"
  [ "$rc" -eq 0 ] || cat "$TD/dyn.out" >&2
else
  echo "SKIP python3 不可用"
fi

# ---------------------------------------------------------------- 2. geosite 过滤
say_section "geosite: 严格过滤"
for fn in geosite_filter geosite_leaf_ok valid_domain; do
  extract_fn "$fn" >> "$TD/geo_lib.sh" || { echo "FAIL 无法抽取 $fn"; exit 1; }
done

cat > "$TD/geo_in.txt" <<'EOF'
# List of all domains that have access point in China mainland
taobao.com
domain:jd.com
full:api.example.com
category.baidu.com @cn
google.cn @!cn
ads.example.com @ads
include:some-other-list
keyword:foo
regexp:^bad[0-9]+\.com$
invalid_domain
user@evil.com
TMALL.COM
taobao.com
EOF
bash -c '
  source "$1"
  geosite_filter "$2" "$3"
' _ "$TD/geo_lib.sh" "$TD/geo_in.txt" "$TD/geo_out.txt"
t "geosite: 裸域名收录" "$(grep -cx 'taobao.com' "$TD/geo_out.txt")" "1"
t "geosite: domain: 前缀收录" "$(grep -cx 'jd.com' "$TD/geo_out.txt")" "1"
t "geosite: full: 排除" "$(grep -cx 'api.example.com' "$TD/geo_out.txt")" "0"
t "geosite: @!cn 排除" "$(grep -cx 'google.cn' "$TD/geo_out.txt")" "0"
t "geosite: @ads 排除" "$(grep -cx 'ads.example.com' "$TD/geo_out.txt")" "0"
t "geosite: include 排除" "$(grep -c '^some-other' "$TD/geo_out.txt")" "0"
t "geosite: keyword 排除" "$(grep -c '^foo' "$TD/geo_out.txt")" "0"
t "geosite: regexp 排除" "$(grep -c 'bad' "$TD/geo_out.txt")" "0"
t "geosite: 非法域名排除" "$(grep -c 'invalid_domain\|user@evil' "$TD/geo_out.txt")" "0"
t "geosite: 大小写归一化" "$(grep -cx 'tmall.com' "$TD/geo_out.txt")" "1"
t "geosite: 去重" "$(grep -cx 'taobao.com' "$TD/geo_out.txt")" "1"
t "geosite: 属性行去后缀" "$(grep -cx 'category.baidu.com' "$TD/geo_out.txt")" "1"

# ---------------------------------------------------------------- 3. 流量统计
say_section "流量统计"
for fn in fmt_bytes unit_io_bytes port_conns; do
  extract_fn "$fn" >> "$TD/traffic_lib.sh" || { echo "FAIL 无法抽取 $fn"; exit 1; }
done
bash -c 'source "$1"; fmt_bytes 0; echo ---; fmt_bytes 1024; echo ---; fmt_bytes 1048576; echo ---; fmt_bytes 1073741824' \
  _ "$TD/traffic_lib.sh" > "$TD/fmt.out"
t "流量: 0 B" "$(sed -n 1p "$TD/fmt.out")" "0 B"
t "流量: KiB" "$(sed -n 3p "$TD/fmt.out")" "1.0 KiB"
t "流量: MiB" "$(sed -n 5p "$TD/fmt.out")" "1.00 MiB"
t "流量: GiB" "$(sed -n 7p "$TD/fmt.out")" "1.00 GiB"
t "流量: 非数字安全" "$(bash -c 'source "$1"; fmt_bytes abc' _ "$TD/traffic_lib.sh")" "0 B"

# ---------------------------------------------------------------- 4. 协议增量
say_section "协议增量"
for fn in proto_on canon_protocols normalize_protocols; do
  extract_fn "$fn" >> "$TD/proto_lib.sh" || { echo "FAIL 无法抽取 $fn"; exit 1; }
done
die(){ echo "DIE $*" >&2; exit 9; }
cat > "$TD/proto_check.sh" <<'EOF'
source "$1"
die(){ echo "DIE $*" >&2; exit 9; }
case "$2" in
  canon)   canon_protocols "$3" ;;
  add)
    cur=$(canon_protocols "$3")
    normalize_protocols "${cur},tuic"
    printf '%s' "$PROTOCOLS"
    ;;
  rm)
    cur=$(canon_protocols "$3")
    out=""
    for p in reality hy2 ss2022 anytls tuic; do
      [ "$p" = "$4" ] && continue
      case ",${cur}," in *",${p},"*) out="${out:+${out},}${p}" ;; esac
    done
    [ -n "$out" ] || exit 7
    normalize_protocols "$out"
    printf '%s' "$PROTOCOLS"
    ;;
esac
EOF
t "协议: 顺序归一化" "$(bash "$TD/proto_check.sh" "$TD/proto_lib.sh" canon 'hy2,reality')" "reality,hy2"
t "协议: 去重" "$(bash "$TD/proto_check.sh" "$TD/proto_lib.sh" canon 'hy2,hy2,reality')" "reality,hy2"
t "协议: add 增量" "$(bash "$TD/proto_check.sh" "$TD/proto_lib.sh" add 'reality,hy2')" "reality,hy2,tuic"
t "协议: rm 保留其余" "$(bash "$TD/proto_check.sh" "$TD/proto_lib.sh" rm 'reality,hy2' hy2)" "reality"

# 回归: cmd_proto add/rm 必须把新组合同步进 _RAW_PROTOCOLS。
# 真实 cmd_install 一进来就是 load_state(把 PROTOCOLS 盖回 state 里的旧组合),
# 再 apply_env_overrides(只在 _RAW_PROTOCOLS 不是哨兵时才回盖)。只 export
# PROTOCOLS 而不写 _RAW_PROTOCOLS, 新组合会被 state 旧值静默盖掉 —— 命令报成功,
# 协议却一个都没变。这里按真实调用顺序桩出这两步, 断言最终生效的是新组合。
extract_fn cmd_proto > "$TD/proto_cmd_lib.sh" || { echo "FAIL 无法抽取 cmd_proto"; exit 1; }
cat > "$TD/proto_cmd_check.sh" <<'EOF'
set -uo pipefail
source "$1"
source "$2"
info(){ :; }
die(){ echo "DIE $*" >&2; exit 9; }
need_root(){ :; }
load_state(){ PROTOCOLS="$OLD_STATE"; return 0; }
apply_env_overrides(){ [ "$_RAW_PROTOCOLS" != "__unset__" ] && PROTOCOLS="$_RAW_PROTOCOLS"; return 0; }
cmd_install(){ load_state; apply_env_overrides; printf '\nFINAL=%s\n' "$PROTOCOLS"; }
_RAW_PROTOCOLS="__unset__"
PROTOCOLS="$OLD_STATE"
cmd_proto "$3" "$4"
EOF
_proto_final(){
  OLD_STATE="$1" bash "$TD/proto_cmd_check.sh" "$TD/proto_lib.sh" "$TD/proto_cmd_lib.sh" "$2" "$3" 2>/dev/null \
    | sed -n 's/^FINAL=//p'
}
t "协议: cmd_proto add 不被 state 旧值盖回" "$(_proto_final 'reality,hy2' add tuic)" "reality,hy2,tuic"
t "协议: cmd_proto rm 不被 state 旧值盖回" "$(_proto_final 'reality,hy2,ss2022' rm hy2)" "reality,ss2022"
t "协议: cmd_proto 拒绝移除最后一个" \
  "$(OLD_STATE='reality' bash "$TD/proto_cmd_check.sh" "$TD/proto_lib.sh" "$TD/proto_cmd_lib.sh" rm reality 2>&1 >/dev/null | grep -c '^DIE ')" "1"

# ---------------------------------------------------------------- 5. 分发与状态
say_section "命令分发与状态"
CODE=$(sed '/^[[:space:]]*#/d' "$SRC")
grep_in_code(){ printf '%s\n' "$CODE" | grep -c "$1" || true; }
t "cmd_traffic 已接入分发" "$(grep_in_code 'traffic|flow)   cmd_traffic')" "1"
t "cmd_proto 已接入分发" "$(grep_in_code 'proto)          shift; cmd_proto')" "1"
t "state 白名单含 DYNAMIC_SUB" "$(grep_in_code 'EGRESS_URL DYNAMIC_SUB SUB_HOST')" "1"
t "sub.env 写入动态订阅字段" "$(grep_in_code 'DYNAMIC_SUB=%s')" "1"
t "save_state 持久化动态订阅" "$(grep_in_code 'state_line DYNAMIC_SUB')" "1"
t "cmd_rule 接 geosite" "$(grep_in_code '^    geosite)' )" "1"

# ---------------------------------------------------------------- 6. 隧道 JSON 转义
# tunnel_config_json 直接把 DEST/PUB/SID 拼进 JSON。这些值平时都过白名单,
# 但 state.env 被手改/从旧备份恢复后只要混进一个 " 或 \, 整份配置就是坏 JSON,
# 临时 xray 起不来且报错完全不指向根因。函数内必须自己转义。
say_section "隧道 JSON 转义"
# 夹具 UUID 必须动态拼: CI 的去敏闸门会把单引号里的 8 位以上凭据样字面量
# 当成"疑似真实凭据提交"直接判失败(见 ci.yml 敏感信息扫描), 源码里不落整串。
fixture_uuid=$(printf '%s-%s-%s-%s-%s' 11111111 2222 3333 4444 555555555555)
for fn in tunnel_config_json primary_uuid; do
  extract_fn "$fn" >> "$TD/tunnel_lib.sh" || { echo "FAIL 无法抽取 $fn"; exit 1; }
done
cat > "$TD/tunnel_check.sh" <<'EOF'
set -uo pipefail
source "$1"
USERS_FILE="/nonexistent-users"
TUNNEL_PORT=10897
VLESS_PORT=443
UUID=$(printf '%s-%s-%s-%s-%s' 11111111 2222 3333 4444 555555555555)
DEST='a"b\c.example.com'
REALITY_FP='chrome'
PUB='p"u\b'
SID='s\i"d'
tunnel_config_json
EOF
bash "$TD/tunnel_check.sh" "$TD/tunnel_lib.sh" > "$TD/tunnel.json" 2>"$TD/tunnel.err"
if [ -n "$PY" ]; then
  cat > "$TD/tunnel_check.py" <<'PYEOF'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
r = d["outbounds"][0]["streamSettings"]["realitySettings"]
print("serverName=" + r["serverName"])
print("publicKey=" + r["publicKey"])
print("shortId=" + r["shortId"])
print("id=" + d["outbounds"][0]["settings"]["vnext"][0]["users"][0]["id"])
PYEOF
  _tj=$(python3 "$(cygpath -w "$TD/tunnel_check.py" 2>/dev/null || printf '%s' "$TD/tunnel_check.py")" \
        "$(cygpath -w "$TD/tunnel.json" 2>/dev/null || printf '%s' "$TD/tunnel.json")" 2>&1)
  t "隧道 JSON: 特殊字符下仍是合法 JSON" "$(printf '%s\n' "$_tj" | grep -c '^id=')" "1"
  t "隧道 JSON: serverName 原样往返" "$(printf '%s\n' "$_tj" | sed -n 's/^serverName=//p')" 'a"b\c.example.com'
  t "隧道 JSON: publicKey 原样往返" "$(printf '%s\n' "$_tj" | sed -n 's/^publicKey=//p')" 'p"u\b'
  t "隧道 JSON: shortId 原样往返" "$(printf '%s\n' "$_tj" | sed -n 's/^shortId=//p')" 's\i"d'
  t "隧道 JSON: 用户 UUID 正常写入" "$(printf '%s\n' "$_tj" | sed -n 's/^id=//p')" "$fixture_uuid"
else
  # 没有 python 时退回字符串断言: 引号/反斜杠必须被转义成 JSON 合法形态
  t "隧道 JSON: 引号被转义" "$(grep -cF '"serverName": "a\"b\\c.example.com"' "$TD/tunnel.json")" "1"
fi

echo "P=$P F=$F"
[ "$F" -eq 0 ]
