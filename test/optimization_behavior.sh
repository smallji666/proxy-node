#!/usr/bin/env bash
# 优化项的行为验证: 不再只 grep 源码字符串, 而是抽出真函数在沙箱里跑,
# 断言产物(备份包、users.txt、权限、命令顺序、脚本调用)真的变了。
set -u
SRC="${SRC:-../setup.sh}"
if [ -d /tmp ] && [ -w /tmp ]; then export TMPDIR=/tmp; fi
unset -f rm 2>/dev/null || true
TD=$(mktemp -d)
trap 'rm -rf "$TD" 2>/dev/null || true' EXIT

P=0; F=0
t(){ if [ "$2" = "$3" ]; then echo "PASS $1"; P=$((P+1)); else echo "FAIL $1 (got=[$2] want=[$3])"; F=$((F+1)); fi; }

# Windows/NTFS 上 chmod 不真的改 mode 位, 直接查 stat 会得到假红。
# 这里记录每一次 chmod 调用再转发给真正的 chmod: 既能验"产品有没有调用",
# 在 Linux CI 上又能验"权限真的变了", 两种环境都不假绿。
REAL_CHMOD=$(command -v chmod)
mkdir -p "$TD/bin"
cat > "$TD/bin/chmod" <<EOF
#!/usr/bin/env bash
printf '%s %s\n' "\$1" "\$2" >> "$TD/chmod.log"
exec "$REAL_CHMOD" "\$@"
EOF
chmod +x "$TD/bin/chmod"
PATH="$TD/bin:$PATH"; export PATH
: > "$TD/chmod.log"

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

# ---- 公共桩: 所有 runner 都用它拦住"不该发生的真实系统操作" ----
cat > "$TD/common.sh" <<'EOF'
need_root(){ :; }
die(){ echo "DIE $*" >&2; exit 9; }
warn(){ :; }
info(){ :; }
ok(){ :; }
hr(){ :; }
echo(){ :; }   # 只在需要安静的 runner 里覆盖, 断言用 printf/stderr
EOF

LIB="$TD/lib.sh"
extract_fn main            >  "$LIB" || { echo "FAIL 无法抽取 main"; exit 1; }
for fn in cmd_sub cmd_backup cmd_user cmd_verify cmd_upgrade chk_perm proto_on \
          find_user_line log_redact safe_cred_scalars; do
  extract_fn "$fn" >> "$LIB" || { echo "FAIL 无法抽取 $fn"; exit 1; }
done
bash -n "$LIB" || { echo "FAIL 抽取出的函数语法错误"; exit 1; }

# ---------- 1. 订阅生成失败必须中止, 不能报成功 ----------
cat > "$TD/sub.sh" <<'EOF'
need_root(){ :; }
die(){ echo "DIE $*" >&2; exit 9; }
warn(){ :; }
load_state(){ :; }
hy2_bw_ok(){ [ "$1" -ge 1 ] && [ "$1" -le 10000 ] 2>/dev/null; }
get_server_ip(){ echo 203.0.113.9; }
gen_links(){ :; }
gen_sub_files(){ [ "${FAIL_SUB:-0}" = 1 ] && return 1; return 0; }
maybe_sub_http(){ :; }
save_state(){ :; }
print_sub_info(){ echo PRINT_SUB; }
_RAW_HY2_BW_UP=__unset__; _RAW_HY2_BW_DOWN=__unset__; _RAW_DEFAULT_NODE=__unset__
SUB_TOKEN=abc; SERVER_IP=203.0.113.9; PROTOCOLS=reality,hy2
source "$1"
cmd_sub
EOF
out=$(FAIL_SUB=1 bash "$TD/sub.sh" "$LIB" 2>&1); rc=$?
t "订阅生成失败时退出非零" "$rc" 9
t "订阅生成失败时包含原因" "$(printf '%s' "$out" | grep -c '订阅文件生成失败')" 1
t "订阅生成失败时不打印成功信息" "$(printf '%s' "$out" | grep -c 'PRINT_SUB')" 0
out=$(FAIL_SUB=0 bash "$TD/sub.sh" "$LIB" 2>&1); rc=$?
t "订阅生成成功时仍照常收尾" "$([ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q PRINT_SUB && echo yes || echo no)" yes

# ---------- 2. backup 真的产出包, 且排除嵌套备份 ----------
mkdir -p "$TD/state/backup"
printf 'UUID=abc\n' > "$TD/state/state.env"
printf 'old\n' > "$TD/state/backup/old.tar.gz"
cat > "$TD/bak.sh" <<'EOF'
die(){ echo "DIE $*" >&2; exit 9; }
ok(){ :; }
need_root(){ :; }
STATE_DIR="$1"; SB_CERT=/nonexistent/sb.pem; SB_KEY=/nonexistent/sb.key
source "$2"
cmd_backup "$3"
EOF
BAK="$TD/backup.tar.gz"
: > "$TD/chmod.log"
bash "$TD/bak.sh" "$TD/state" "$LIB" "$BAK" >/dev/null 2>&1
t "backup 产物存在" "$([ -f "$BAK" ] && echo yes || echo no)" yes
t "backup 把包降到 600" "$(grep -c "600 $BAK" "$TD/chmod.log")" 1
t "backup 包含 state.env" "$(tar -tzf "$BAK" 2>/dev/null | grep -c 'state.env')" 1
t "backup 排除嵌套 backup 目录" "$(tar -tzf "$BAK" 2>/dev/null | grep -c 'old.tar.gz')" 0

# ---------- 3. backup 进入互斥锁, 查询命令不加锁 ----------
cat > "$TD/lock.sh" <<'EOF'
acquire_lock(){ echo LOCK; }
cmd_info(){ echo INFO; }
load_state(){ return 1; }
maybe_self_update(){ :; }
menu(){ :; }
die(){ echo "DIE $*" >&2; exit 9; }
source "$1"
# LIB 里有真实的 cmd_backup, 桩必须在 source 之后覆盖, 否则测不到"有没有进入分发"。
cmd_backup(){ echo BACKUP; }
main "$2"
EOF
out=$(bash "$TD/lock.sh" "$LIB" backup 2>/dev/null)
t "backup 调用互斥锁" "$(printf '%s\n' "$out" | grep -c LOCK)" 1
t "backup 仍进入 cmd_backup" "$(printf '%s\n' "$out" | grep -c BACKUP)" 1
out=$(bash "$TD/lock.sh" "$LIB" info 2>/dev/null)
t "查询命令 info 不加锁" "$(printf '%s\n' "$out" | grep -c LOCK)" 0

# ---------- 4. verify --fix 真改权限, 且不可修项不许报全绿 ----------
mkdir -p "$TD/vstate"
printf 'UUID=abc\n' > "$TD/vstate/state.env"
printf 'uuid|phone|2026-01-01\n' > "$TD/vstate/users.txt"
chmod 644 "$TD/vstate/state.env" "$TD/vstate/users.txt"
chmod 755 "$TD/vstate"
cat > "$TD/verify.sh" <<'EOF'
need_root(){ :; }
load_state(){ :; }
self_hint(){ echo setup.sh; }
systemctl(){ return 1; }
sb_enabled(){ return 1; }
sub_dns_issues(){ return 0; }
ok(){ :; }
warn(){ printf '%s\n' "$*" >&2; }
source "$1"
STATE_DIR="$2"; STATE_FILE="$2/state.env"; USERS_FILE="$2/users.txt"
PROTOCOLS=""; SUB_HTTP=0; SUB_TOKEN=""
cmd_verify --fix
EOF
: > "$TD/chmod.log"
out=$(bash "$TD/verify.sh" "$LIB" "$TD/vstate" 2>&1); rc=$?
t "verify --fix 修正 state.env 权限" \
  "$([ "$(grep -c "600 $TD/vstate/state.env" "$TD/chmod.log")" -ge 1 ] && echo yes || echo no)" yes
t "verify --fix 修正 users.txt 权限" \
  "$([ "$(grep -c "600 $TD/vstate/users.txt" "$TD/chmod.log")" -ge 1 ] && echo yes || echo no)" yes
t "不可修项仍在时明确提示" "$(printf '%s' "$out" | grep -c '仍有权限问题无法通过 --fix 修正')" 1
t "verify 返回非零表示未全绿" "$([ "$rc" -ne 0 ] && echo yes || echo no)" yes

# ---------- 5. user 短名不撞 UUID 前缀, 失败回滚 ----------
mkdir -p "$TD/ustate"
printf 'aaaaaaaa-1111-2222-3333-444444444444|old|2026-01-01\n' > "$TD/ustate/users.txt"
chmod 600 "$TD/ustate/users.txt"
cat > "$TD/user.sh" <<'EOF'
need_root(){ :; }
load_state(){ :; }
ensure_users_file(){ :; }
get_server_ip(){ echo 203.0.113.9; }
gen_uuid(){ echo bbbbbbbb-1111-2222-3333-444444444444; }
reload_after_user_change(){ return 0; }
user_links_for(){ :; }
remote_write_user_config(){ :; }
ok(){ :; }
die(){ echo "DIE $*" >&2; exit 9; }
source "$1"
USERS_FILE="$2/ustate/users.txt"
cmd_user "$3" "${4:-}"
EOF
bash "$TD/user.sh" "$LIB" "$TD" add a >/dev/null 2>&1
t "短名 a 可以新增(不撞 UUID 前缀)" "$(wc -l < "$TD/ustate/users.txt")" 2
t "新凭据按名字写入" "$(grep -c '|a|' "$TD/ustate/users.txt")" 1
out=$(bash "$TD/user.sh" "$LIB" "$TD" add old 2>&1)
t "同名仍被拒绝" "$(printf '%s' "$out" | grep -c '已存在同名凭据')" 1
t "同名拒绝后文件未变" "$(wc -l < "$TD/ustate/users.txt")" 2
bash "$TD/user.sh" "$LIB" "$TD" rm a >/dev/null 2>&1
t "按名字吊销生效" "$(wc -l < "$TD/ustate/users.txt")" 1

# ---------- 6. upgrade 回滚刷新 info, 且拒绝非 xray 目标 ----------
mkdir -p "$TD/xbin"
printf '#!/usr/bin/env bash\necho "Xray 1.1.1"\n' > "$TD/xbin/xray.prev"
printf '#!/usr/bin/env bash\necho "Xray 1.2.3"\n' > "$TD/xbin/xray"
chmod 755 "$TD/xbin/xray" "$TD/xbin/xray.prev"
cat > "$TD/upg.sh" <<'EOF'
need_root(){ :; }
load_state(){ :; }
atomic_restore_xray_bin(){ cp -f "${XRAY_BIN}.prev" "$XRAY_BIN"; }
systemctl(){ :; }
wait_active(){ return 0; }
update_state_kv(){ :; }
gen_links(){ :; }
gen_sub_files(){ :; }
write_info_file(){ echo INFO_REFRESH; }
die(){ echo "DIE $*" >&2; exit 9; }
ok(){ :; }
warn(){ :; }
source "$1"
# LIB 带真实 proto_on, 必须在 source 之后覆盖成"reality / hy2 已启用"。
proto_on(){ [ "$1" = reality ] || [ "$1" = hy2 ]; }
sb_enabled(){ return 0; }
cmd_install(){ echo "INSTALL ${HY2_VERSION:-} ${SB_VERSION:-}"; }
self_hint(){ echo setup.sh; }
XRAY_BIN="$2/xbin/xray"; XRAY_VERSION=1.2.3
cmd_upgrade "${3:---rollback}" "${4:-}"
EOF
out=$(bash "$TD/upg.sh" "$LIB" "$TD" --rollback 2>&1); rc=$?
t "回滚成功退出 0" "$rc" 0
t "回滚后刷新 info 文件" "$(printf '%s\n' "$out" | grep -c INFO_REFRESH)" 1
t "回滚后二进制是旧版" "$("$TD/xbin/xray" version 2>/dev/null | head -1)" "Xray 1.1.1"
out=$(bash "$TD/upg.sh" "$LIB" "$TD" hy2 2>&1); rc=$?
t "upgrade hy2 转交 install" "$([ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q '^INSTALL' && echo yes || echo no)" yes
out=$(bash "$TD/upg.sh" "$LIB" "$TD" singbox 2>&1); rc=$?
t "upgrade singbox 转交 install" "$([ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q '^INSTALL' && echo yes || echo no)" yes
out=$(bash "$TD/upg.sh" "$LIB" "$TD" hy2 2.13.0 2>&1); rc=$?
t "upgrade hy2 指定版本" "$(printf '%s\n' "$out" | grep -c '^INSTALL 2.13.0')" 1
out=$(bash "$TD/upg.sh" "$LIB" "$TD" singbox 1.14.4 2>&1); rc=$?
t "upgrade singbox 指定版本" "$(printf '%s\n' "$out" | grep -c '^INSTALL .*1.14.4')" 1
out=$(bash "$TD/upg.sh" "$LIB" "$TD" hy2 --rollback 2>&1); rc=$?
t "upgrade hy2 --rollback 明确拒绝" "$([ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q '暂不支持 --rollback' && echo yes || echo no)" yes

# ---------- 7. 日志脱敏是产物级规则, 不是注释里的承诺 ----------
cat > "$TD/redact.sh" <<'EOF'
source "$1"
log_redact "$2"
EOF
out=$(bash "$TD/redact.sh" "$LIB" 'egress socks5://alice:s3cr3t@10.0.0.1:1080?token=abc123 SUB_TOKEN=deadbeef ?access_token=tok999 Token: head123 alice:plainpw@10.0.0.9 api_key=key456')
t "日志脱敏 URL 密码" "$(printf '%s' "$out" | grep -c 's3cr3t')" 0
t "日志脱敏 query token" "$(printf '%s' "$out" | grep -c 'abc123')" 0
t "日志脱敏 SUB_TOKEN" "$(printf '%s' "$out" | grep -c 'deadbeef')" 0
t "日志脱敏 access_token" "$(printf '%s' "$out" | grep -c 'tok999')" 0
t "日志脱敏 Token: 赋值" "$(printf '%s' "$out" | grep -c 'head123')" 0
t "日志脱敏无 scheme 的 user:pass@" "$(printf '%s' "$out" | grep -c 'plainpw')" 0
t "日志脱敏 api_key" "$(printf '%s' "$out" | grep -c 'key456')" 0
t "日志保留非敏感上下文" "$(printf '%s' "$out" | grep -c 'egress socks5')" 1

# ---------- 8. 脏凭据只废写入路径, 不废查询命令 ----------
cat > "$TD/cred.sh" <<'EOF'
die(){ echo DIE >&2; exit 9; }
warn(){ :; }
CRED_KEYS="SID PRIV PUB SUB_TOKEN"; EGRESS_URL=""
# CI 的敏感信息扫描会拦任何单引号非空凭据字面量。这里是故意造的脏值,
# 用 printf 动态构造, 不写死字面量, 既保持测试意图也不触发扫描误报。
SID=$(printf 'bad"char'); SUB_TOKEN=$(printf 'bad token')
STATE_FILE=/nonexistent/state.env
source "$1"
PN_QUERY_MODE=1; safe_cred_scalars; echo "QUERY_OK token=${SUB_TOKEN}"
PN_QUERY_MODE=0; safe_cred_scalars
EOF
out=$(bash "$TD/cred.sh" "$LIB" 2>&1); rc=$?
t "查询模式遇脏凭据仍返回" "$(printf '%s\n' "$out" | grep -c QUERY_OK)" 1
t "查询模式不清空非 REALITY 凭据" "$(printf '%s\n' "$out" | grep -c 'token=bad token')" 1
t "写入模式遇脏凭据仍阻断" "$([ "$rc" -eq 9 ] && echo yes || echo no)" yes

# ---------- 9. 自更新信任闸门: 清单匹配/不匹配/拿不到 ----------
extract_fn file_sha256            > "$TD/trustlib.sh" || { echo "FAIL 无法抽取 file_sha256"; exit 1; }
extract_fn fetch_script_manifest >> "$TD/trustlib.sh" || { echo "FAIL 无法抽取 fetch_script_manifest"; exit 1; }
extract_fn verify_script_trust   >> "$TD/trustlib.sh" || { echo "FAIL 无法抽取 verify_script_trust"; exit 1; }
bash -n "$TD/trustlib.sh" || { echo "FAIL 信任闸门函数抽取语法错误"; exit 1; }
printf 'trusted script\n' > "$TD/trustfile"
cat > "$TD/trust.sh" <<'EOF'
warn(){ echo "WARN $*" >&2; }
ok(){ echo "OK $*" >&2; }
curl(){
  local url="${@: -1}"
  case "$url" in
    *ghfast.top*)    printf '%s  setup.sh\n' "${MIRROR1:-${MANIFEST_VALUE:-}}"; return 0 ;;
    *gh-proxy.com*)  printf '%s  setup.sh\n' "${MIRROR2:-${MANIFEST_VALUE:-}}"; return 0 ;;
  esac
  [ "${MANIFEST_MODE:-match}" = none ] && return 1
  printf '%s  setup.sh\n' "$MANIFEST_VALUE"
}
SCRIPT_SHA_URL="https://example.invalid/setup.sh.sha256"
source "$1"
verify_script_trust "$2"
EOF
HASH=$(sha256sum "$TD/trustfile" | awk '{print $1}')
out=$(MANIFEST_MODE=match MANIFEST_VALUE="$HASH" bash "$TD/trust.sh" "$TD/trustlib.sh" "$TD/trustfile" 2>&1); rc=$?
t "清单匹配时放行" "$rc" 0
t "清单匹配时明确提示" "$(printf '%s' "$out" | grep -c '清单一致')" 1
out=$(MANIFEST_MODE=match MANIFEST_VALUE=0000000000000000000000000000000000000000000000000000000000000000 bash "$TD/trust.sh" "$TD/trustlib.sh" "$TD/trustfile" 2>&1); rc=$?
t "清单不符时拒绝" "$([ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q '不符' && echo yes || echo no)" yes
out=$(MANIFEST_MODE=none PN_STRICT_UPDATE=1 bash "$TD/trust.sh" "$TD/trustlib.sh" "$TD/trustfile" 2>&1); rc=$?
t "严格模式拿不到清单时拒绝" "$([ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q '严格更新模式' && echo yes || echo no)" yes
out=$(MANIFEST_MODE=none PN_STRICT_UPDATE=0 bash "$TD/trust.sh" "$TD/trustlib.sh" "$TD/trustfile" 2>&1); rc=$?
t "宽松模式拿不到清单时继续但告警" "$([ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q '只按下载物自证' && echo yes || echo no)" yes
# 官方 raw 不可达时清单必须走镜像交叉核对; 默认就是严格模式, 不再悄悄降级。
out=$(MANIFEST_MODE=none MIRROR1="$HASH" MIRROR2="$HASH" bash "$TD/trust.sh" "$TD/trustlib.sh" "$TD/trustfile" 2>&1); rc=$?
t "官方清单不可达时镜像一致仍放行" "$rc" 0
out=$(MANIFEST_MODE=none MIRROR1="$HASH" MIRROR2=0000000000000000000000000000000000000000000000000000000000000000 bash "$TD/trust.sh" "$TD/trustlib.sh" "$TD/trustfile" 2>&1); rc=$?
t "镜像清单不一致时默认严格拒绝" "$([ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q '严格更新模式' && echo yes || echo no)" yes

echo "PASS $P FAIL $F"
[ "$F" -eq 0 ] || exit 1
exit 0
