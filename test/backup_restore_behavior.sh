#!/usr/bin/env bash
# 验证 backup / restore 的安全边界。
#
# 为什么单独测: 这两条命令是"迁移"唯一路径, 坏了就是丢数据; 而它们都以 root
# 跑 tar, 一个路径判断失误就能覆盖系统文件。这里的断言全部落在"拒绝"分支上 ——
# 每个用例都必须在真正动系统之前就 die, 跑完不会碰 /etc 下的任何东西。
#
# 覆盖:
#   backup  —— 路径含 .. / 目标是链接 / 目标已存在 / 父目录是链接 / 父目录落在
#              系统目录 / 父目录不存在 / 无内容可备份; 正常包的权限与内容。
#   restore —— 包内 .. 穿越 / 绝对路径 / 符号链接 / 缺 state.env / state.env
#              语法坏 / 夹带命令行 / 缺必填键; 正常包在确认前可安全取消。
#
# 平台差异: Windows / 部分容器建不了 symlink, chmod 也不生效。这类用例不静默
# SKIP —— 改成断言源码里那道闸门还在(与 run.sh 里 diag_out_path 的处理一致),
# 保证安全性质始终被覆盖; CI 是 Linux, 会走真实路径分支。
set -u
SRC="${SRC:-../setup.sh}"   # 允许用环境变量指向变异版本做变异测试
if [ -d /tmp ] && [ -w /tmp ]; then export TMPDIR=/tmp; fi
TD=$(mktemp -d)
trap 'rm -rf "$TD"' EXIT
FNS="$TD/f.sh"
MOCKF="$TD/mock.sh"

# 抽取与完整性校验交给共享库: 少一个函数 / 抽到半截 / 语法错都直接失败。
# shellcheck source=lib/extract.sh
. "$(dirname "$0")/lib/extract.sh"
extract_fns "$SRC" "$FNS" cmd_backup cmd_restore _restore_rollback \
  || { echo "FAIL 无法抽取备份/恢复相关函数"; exit 1; }

# 全部副作用在这里挡掉: need_root 不查 root, die 只退出, ask_yes 由 ASK 控制,
# _restore_rollback 变空函数(否则 die 触发的 EXIT trap 会去动真目录)。
# 必须在 source 之后加载, 才能覆盖抽取文件里的同名定义。
cat > "$MOCKF" <<'MOCK'
need_root(){ :; }
die(){ printf 'DIE:%s\n' "$*" >&2; exit 9; }
ok(){ :; }
warn(){ :; }
info(){ printf '%s\n' "$*"; }
err(){ :; }
ask_yes(){ return "${ASK:-0}"; }
_restore_rollback(){ :; }
get_server_ip(){ echo "203.0.113.9"; }
MOCK

P=0; F=0
t(){ if [ "$2" = "$3" ]; then echo "PASS $1"; P=$((P+1)); else echo "FAIL $1 (got=[$2] want=[$3])"; F=$((F+1)); fi; }

# 在独立子 shell 里跑: cmd_backup/cmd_restore 都装 EXIT trap, 同进程连跑会互相干扰。
r(){
  local fn="$1"; shift
  bash -c 'source "$1"; source "$2"; shift 2; '"$fn"' "$@"' _ "$FNS" "$MOCKF" "$@" 2>&1
}

export STATE_DIR="$TD/state"
mkdir -p "$STATE_DIR"
printf 'UUID=u1\nPRIV=p1\n' > "$STATE_DIR/state.env"
BK="$TD/bk"; mkdir -p "$BK"
# 幂等: 若上一次运行 die 失效(桩没生效)把测试包真的写进了系统目录, 这里清掉。
# 文件名字是本测试专用的, 不会误删别人的东西。
rm -f /etc/pn-test-backup.tar.gz 2>/dev/null || true

# ---- backup: 拒绝分支(全部在 tar 之前 die, 不写盘) ----
t "backup 拒绝含 .. 的路径" \
  "$(r cmd_backup "$BK/../evil.tar.gz" | grep -c '不能含')" "1"
t "backup 拒绝覆盖已存在的文件" \
  "$(: > "$BK/exist.tar.gz"; r cmd_backup "$BK/exist.tar.gz" | grep -c '拒绝覆盖')" "1"
# Windows 的 /etc 是 MSYS 映射, cd -P 解析出来不是 /etc, 那道 case 自然不命中;
# 只有真 Linux 才有意义。解析不出 /etc 就退化成查源码闸门。
if [ -d /etc ] && [ "$(cd -P /etc 2>/dev/null && pwd -P)" = "/etc" ]; then
  t "backup 拒绝落在系统目录" \
    "$(r cmd_backup "/etc/pn-test-backup.tar.gz" | grep -c '系统目录')" "1"
else
  t "backup 拒绝落在系统目录(静态)" "$(grep -c '备份目录解析后落在系统目录' "$SRC")" "1"
fi
t "backup 拒绝不存在的父目录" \
  "$(r cmd_backup "$TD/no-such-dir/b.tar.gz" | grep -c '备份目录不存在')" "1"

# 符号链接: 能建就测真实行为, 建不了就查源码闸门
if ln -s /tmp/pn-nope "$TD/sl" 2>/dev/null && [ -L "$TD/sl" ]; then
  t "backup 拒绝符号链接目标" \
    "$(r cmd_backup "$TD/sl" | grep -c '备份目标是符号链接')" "1"
  mkdir -p "$TD/realdir"; ln -sfn "$TD/realdir" "$TD/dirlnk" 2>/dev/null
  t "backup 拒绝符号链接父目录" \
    "$(r cmd_backup "$TD/dirlnk/b.tar.gz" | grep -c '备份目录是符号链接')" "1"
else
  t "backup 拒绝符号链接目标(静态)" "$(grep -c '备份目标是符号链接' "$SRC")" "1"
  t "backup 拒绝符号链接父目录(静态)" "$(grep -c '备份目录是符号链接' "$SRC")" "1"
fi

# ---- backup: 正常路径 ----
OUT="$BK/ok.tar.gz"
r cmd_backup "$OUT" >/dev/null
t "backup 正常产出文件" "$([ -f "$OUT" ] && echo yes || echo no)" "yes"
# chmod 在 Windows 上是模拟的, 用"建个文件 chmod 600 再读回"探测平台是否支持
PROBE="$TD/perm"; : > "$PROBE"; chmod 600 "$PROBE" 2>/dev/null
if [ "$(stat -c '%a' "$PROBE" 2>/dev/null)" = "600" ]; then
  t "backup 产物权限 600" "$(stat -c '%a' "$OUT" 2>/dev/null)" "600"
else
  t "backup 产物权限 600(静态)" \
    "$([ "$(grep -c 'chmod 600 "$out"' "$SRC")" -ge 1 ] && echo yes || echo no)" "yes"
fi
t "backup 包内含 state.env" "$(tar -tzf "$OUT" 2>/dev/null | grep -c 'etc-proxy-node/state.env')" "1"
t "backup 包内不含 backup 子目录" "$(tar -tzf "$OUT" 2>/dev/null | grep -c 'etc-proxy-node/backup')" "0"
# 没开 hy2 / sing-box 时不能凭空建出这两个目录(restore 到新机会被当成残留)
t "backup 不打包空的证书目录" "$(tar -tzf "$OUT" 2>/dev/null | grep -c 'etc-hysteria/$\|etc-sing-box/$')" "0"

EMPTY="$TD/empty-state"; mkdir -p "$EMPTY"
t "backup 无内容时拒绝出包" \
  "$(STATE_DIR="$EMPTY" r cmd_backup "$BK/empty.tar.gz" | grep -c '没有可备份的内容')" "1"

# ---- restore: 包校验分支 ----
t "restore 无参数时给用法" "$(r cmd_restore | grep -c '用法: proxy restore')" "1"
t "restore 文件不存在时给用法" "$(r cmd_restore "$TD/nope.tar.gz" | grep -c '用法: proxy restore')" "1"

D="$TD/mk"; mkdir -p "$D"
printf 'x\n' > "$D/f"
# --transform 让成员名变成 ../f: GNU tar 会存成穿越路径
tar -czf "$TD/bad-dotdot.tar.gz" -C "$D" --transform='s|^f$|../f|' f 2>/dev/null
tar -czf "$TD/bad-abs.tar.gz" -P "$D/f" 2>/dev/null
tar -czf "$TD/bad-nostate.tar.gz" -C "$D" f 2>/dev/null

# 符号链接成员用 Python 直接写 tar 头, 不依赖 ln -s(Windows 建不了)
python3 - "$TD/bad-symlink.tar.gz" <<'PY' 2>/dev/null
import sys, tarfile
with tarfile.open(sys.argv[1], "w:gz") as t:
    ti = tarfile.TarInfo("link")
    ti.type = tarfile.SYMTYPE
    ti.linkname = "/etc/passwd"
    ti.mode = 0o777
    t.addfile(ti)
PY

mkstate(){ # $1=包路径  $2=state.env 内容
  local w="$TD/w-$RANDOM"
  mkdir -p "$w/etc-proxy-node"
  printf '%s' "$2" > "$w/etc-proxy-node/state.env"
  tar -czf "$1" -C "$w" etc-proxy-node 2>/dev/null
  rm -rf "$w"
}
mkstate "$TD/bad-syntax.tar.gz" 'if [ ; then
'
mkstate "$TD/bad-cmd.tar.gz" 'UUID=u1
rm -rf /
'
mkstate "$TD/bad-missing.tar.gz" 'PRIV=p1
PUB=q1
SID=s1
SUB_TOKEN=t1
'

t "restore 拒绝 .. 穿越" "$(r cmd_restore "$TD/bad-dotdot.tar.gz" | grep -c '非法路径')" "1"
t "restore 拒绝绝对路径成员" "$(r cmd_restore "$TD/bad-abs.tar.gz" | grep -c '非法路径')" "1"
if [ -s "$TD/bad-symlink.tar.gz" ]; then
  t "restore 拒绝符号链接成员" "$(r cmd_restore "$TD/bad-symlink.tar.gz" | grep -c '非普通文件')" "1"
else
  t "restore 拒绝符号链接成员(静态)" "$(grep -c '备份包内含非普通文件' "$SRC")" "1"
fi
t "restore 拒绝缺 state.env 的包" "$(r cmd_restore "$TD/bad-nostate.tar.gz" | grep -c '没有 state.env')" "1"
t "restore 拒绝语法损坏的 state.env" \
  "$(ASK=0 r cmd_restore "$TD/bad-syntax.tar.gz" | grep -c '语法损坏')" "1"
t "restore 拒绝夹带命令行的 state.env" \
  "$(ASK=0 r cmd_restore "$TD/bad-cmd.tar.gz" | grep -c '含非键值的行')" "1"
t "restore 拒绝缺必填键的 state.env" \
  "$(ASK=0 r cmd_restore "$TD/bad-missing.tar.gz" | grep -c '缺少 UUID')" "1"
# 正常包在"确认?"这一步取消: 必须干净退出, 不动现有配置
t "restore 可在确认前取消" "$(ASK=1 r cmd_restore "$OUT" | grep -c '已取消')" "1"

echo "----------------------------------------"
echo "  PASS $P   FAIL $F"
[ "$F" -eq 0 ]
