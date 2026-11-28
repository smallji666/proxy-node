#!/usr/bin/env bash
# 复用伪装目标时必须复查 TLS 1.3 —— 隔离验证, 不联网, 不碰系统。
#
# 背景: REALITY 要求目标站支持 TLS 1.3。REALITY_DESTS 候选池里早就把 bing 剔掉了
# (实测只协商到 TLS 1.2), 但"复用上次装的伪装目标"是**另一条路径**: 旧版本脚本
# 挑的 www.bing.com 存在 state.env 里, 重装时只复查了 is_blocked(被墙/CDN 共用
# 证书链)就被原样搬过来。池子里剔了等于白剔, 用户实测就是这么撞上的:
#   [*] 复用伪装目标: www.bing.com
#   [OK] Xray 运行中: TCP 443, 伪装目标 www.bing.com
#
# 这里锁两件事:
#   1) 已知名单(bing)命中时直接判"该换", 不需要探测(省一次往返)
#   2) 不在名单里的走真实探测: 明确探到 1.2/1.1/1.0 才换; 探测失败不换
#      (探测失败 != 站点不可用, 网络抖一下就把能用的站换掉比留着更糟)
set -u
SRC="${SRC:-../setup.sh}"   # 允许用环境变量指向变异版本做变异测试
if [ -d /tmp ] && [ -w /tmp ]; then export TMPDIR=/tmp; fi
unset -f rm 2>/dev/null || true
TD=$(mktemp -d)
FNS="$TD/f.sh"

{
  grep -E '^(BLOCKED_DESTS|DEST_NO_TLS13)=' "$SRC"
  for fn in is_blocked dest_needs_replace; do
    awk -v n="$fn" '$0 ~ "^" n "\\(\\)\\{" {p=1} p{print} p && $0=="}"{exit}' "$SRC"
  done
} > "$FNS"

NB=$(grep -c '^[a-z_]*(){' "$FNS")
[ "$NB" -ge 2 ] || { echo "FAIL 函数抽取不完整(只抽到 $NB 个, 应为 2)"; exit 1; }
grep -q '^DEST_NO_TLS13=' "$FNS" || { echo "FAIL 未抽到 DEST_NO_TLS13 名单"; exit 1; }
grep -q 'www.bing.com' "$FNS" || { echo "FAIL DEST_NO_TLS13 里没有 bing"; exit 1; }
bash -n "$FNS" || { echo "FAIL 抽取出的函数语法错误"; exit 1; }

P=0; F=0
t(){ if [ "$2" = "$3" ]; then echo "PASS $1"; P=$((P+1)); else echo "FAIL $1 (got=[$2] want=[$3])"; F=$((F+1)); fi; }

# 运行器: $1=域名 $2=探测结果(mock) -> 打印 replace / keep
cat > "$TD/t.sh" <<'EOF'
set +u
source "$1"
# 覆盖真实探测: 只验判定逻辑, 不联网
dest_tls_info(){ printf '%s' "${MOCK_TLS:-none|none}"; }
if dest_needs_replace "$2"; then echo replace; else echo keep; fi
EOF

# $1=域名 $2=探测结果。注意是 $2 不是 $3 —— 写错过一次, 结果 mock 永远是
# 默认的 none|none, 而"探测不到就保留"正好让 TLS1.3 那条用例巧合通过,
# 掩盖了 TLS1.2 判定完全没被验证的事实。
run(){ MOCK_TLS="${2:-none|none}" bash "$TD/t.sh" "$FNS" "$1"; }

# --- 已知名单: 不探测也要判换 ---
t "bing 在已知名单: 直接换(不探测)" "$(MOCK_TLS='TLSv1.3|h2' bash "$TD/t.sh" "$FNS" www.bing.com)" replace
t "bing.com 根域同样命中"            "$(bash "$TD/t.sh" "$FNS" bing.com)" replace
t "cn.bing.com 同样命中"             "$(bash "$TD/t.sh" "$FNS" cn.bing.com)" replace

# --- 不在名单: 按真实探测结果判 ---
t "探测到 TLS1.3: 保留"        "$(run www.tesla.com 'TLSv1.3|h2')" keep
t "探测到 TLS1.2: 换"          "$(run example.com   'TLSv1.2|h2')" replace
t "探测到 TLS1.1: 换"          "$(run example.com   'TLSv1.1|h2')" replace
t "探测不到(none): 保留"       "$(run example.com   'none|none')" keep
t "空 DEST: 保留(交给挑选)"    "$(bash "$TD/t.sh" "$FNS" "")" keep

# --- 名单边界: 不能被前缀/子串误伤 ---
t "notbing.com 不误判"          "$(run notbing.com 'TLSv1.3|h2')" keep
t "bing.example.com 不误判"     "$(run bing.example.com 'TLSv1.3|h2')" keep

# --- 源码侧: 复用路径必须真的调用它, 且换不掉时有回退 ---
CODE=$(sed '/^[[:space:]]*#/d' "$SRC")
yesno(){ if [ "$2" = "yes" ]; then echo "PASS $1"; P=$((P+1)); else echo "FAIL $1"; F=$((F+1)); fi; }
has(){ case "$2" in *"$1"*) echo yes ;; *) echo no ;; esac; }

yesno "复用路径调用 dest_needs_replace" "$(has 'dest_needs_replace "$DEST"' "$CODE")"
yesno "换站时给出原站与新站"            "$(has '伪装目标已换为' "$CODE")"
yesno "换不掉时回退原站而不是中止"      "$(has '仍沿用' "$CODE")"
yesno "回退后提示 REALITY_DEST 解法"    "$(has 'REALITY_DEST=你的域名' "$CODE")"

echo "----------------------------------------"
echo "  PASS $P   FAIL $F"
[ "$F" -eq 0 ] || exit 1
