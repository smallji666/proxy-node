#!/usr/bin/env bash
# 验证 restore 的持久化回滚日志: 进程被 kill -9 / 断电时 EXIT trap 不会执行,
# 下次运行必须能靠 STATE_DIR 外的标记文件自动回滚, 且不能误伤正常状态。
set -u
SRC="${SRC:-../setup.sh}"
if [ -d /tmp ] && [ -w /tmp ]; then export TMPDIR=/tmp; fi
unset -f rm 2>/dev/null || true
TD=$(mktemp -d)
trap 'rm -rf "$TD"' EXIT

# shellcheck source=lib/extract.sh
. "$(dirname "$0")/lib/extract.sh"
FNS="$TD/f.sh"
MOCK="$TD/mock.sh"
extract_fns "$SRC" "$FNS" restore_pending_recover _restore_rollback \
  || { echo "FAIL 无法抽取 restore_pending_recover/_restore_rollback"; exit 1; }

cat > "$MOCK" <<'MOCK'
warn(){ printf 'WARN %s\n' "$*"; }
ok(){ printf 'OK %s\n' "$*"; }
_reset_svc_restore(){ echo SVC_RESTORE; }
MOCK

P=0; F=0
t(){ if [ "$2" = "$3" ]; then echo "PASS $1"; P=$((P+1)); else echo "FAIL $1 (got=[$2] want=[$3])"; F=$((F+1)); fi; }

ST="$TD/state"
SB="$TD/sb"
mkdir -p "$ST" "$SB"

run_recover(){
  bash -c 'source "$1"; source "$2"; STATE_DIR="$3"; SB_DIR="$4"; restore_pending_recover' \
    _ "$FNS" "$MOCK" "$ST" "$SB" 2>&1
}

# ---- 1. 没有标记文件时完全不动 ----
printf 'UUID=new\n' > "$ST/state.env"
out=$(run_recover); rc=$?
t "无标记时返回 0" "$rc" "0"
t "无标记时无输出" "$out" ""
t "无标记时不改 state" "$(cat "$ST/state.env")" "UUID=new"

# ---- 2. 标记 + 备份齐全: 自动回滚并清标记 ----
mkdir -p "$ST.before-restore"
printf 'UUID=old\n' > "$ST.before-restore/state.env"
printf 'old-extra\n' > "$ST.before-restore/users.txt"
printf 'STARTED_AT=2026-01-01T00:00:00Z\n' > "$ST.restore-pending"
out=$(run_recover); rc=$?
t "有标记时返回 0" "$rc" "0"
t "回滚恢复 state.env" "$(cat "$ST/state.env")" "UUID=old"
t "回滚恢复其它状态文件" "$([ -f "$ST/users.txt" ] && echo yes || echo no)" "yes"
t "回滚调用服务配置还原" "$(printf '%s\n' "$out" | grep -c SVC_RESTORE)" "1"
t "回滚后删除标记" "$([ -f "$ST.restore-pending" ] && echo yes || echo no)" "no"

# ---- 3. 标记在但备份目录不在: 拒绝假装成功, 保留标记 ----
printf 'UUID=new2\n' > "$ST/state.env"
rm -rf "$ST.before-restore"
printf 'STARTED_AT=2026-01-01T00:00:00Z\n' > "$ST.restore-pending"
out=$(run_recover); rc=$?
t "缺备份时返回非 0" "$([ "$rc" -ne 0 ] && echo yes || echo no)" "yes"
t "缺备份时保留标记" "$([ -f "$ST.restore-pending" ] && echo yes || echo no)" "yes"
t "缺备份时不改 state" "$(cat "$ST/state.env")" "UUID=new2"

# ---- 4. EXIT trap 路径(_restore_rollback)也要清标记 ----
mkdir -p "$ST.before-restore"
printf 'UUID=old-trap\n' > "$ST.before-restore/state.env"
printf 'STARTED_AT=2026-01-01T00:00:00Z\n' > "$ST.restore-pending"
out=$(bash -c 'source "$1"; source "$2"; STATE_DIR="$3"; SB_DIR="$4"
  _RESTORE_STARTED=1; _RESTORE_BACKUP="${STATE_DIR}.before-restore"
  _RESTORE_CERT_BACKUP="${STATE_DIR}.before-restore.certs"; _RESTORE_TMP=""
  _restore_rollback' _ "$FNS" "$MOCK" "$ST" "$SB" 2>&1); rc=$?
t "trap 回滚返回 0" "$rc" "0"
t "trap 回滚恢复 state.env" "$(cat "$ST/state.env")" "UUID=old-trap"
t "trap 回滚后删除标记" "$([ -f "$ST.restore-pending" ] && echo yes || echo no)" "no"

echo "----------------------------------------"
echo "  PASS $P   FAIL $F"
[ "$F" -eq 0 ]
