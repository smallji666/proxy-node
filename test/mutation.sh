#!/usr/bin/env bash
# 变异测试: 验证回归套件是否真的能抓到 bug, 而不是一堆假绿的静态断言。
#
# 原理: 把整个项目复制到临时目录, 在副本的 setup.sh 上注入一个已知缺陷,
#       跑完整回归。回归必须判 FAIL —— 如果注入了 bug 还是全绿, 说明那一带
#       的断言是纸糊的, 这才是真正要补测试的地方。
#
# 这个脚本只读原项目, 所有修改都在临时副本里进行, 交付脚本一根手指都不碰。
# 每个变异在独立目录并行跑, 结果写文件后统一汇总。
#
# 注意: 12 个变异全跑一遍回归约需 5~7 分钟, 不放进每次 PR 的快闸门。
# CI 里只在定时 / 手动触发 / 发版 tag 跑; PR 只跑常规回归。
# 本脚本定位是定期专项体检, 验证回归套件没有退化成假绿。
#
# 并行度有上限: 每个变异都要跑一整套回归(CI 上约 1 分钟), 12 个同时上
# 会把 2 核的 GitHub 托管 runner 打满, 实测 runner 会被直接关停(exit 143,
# "runner has received a shutdown signal")。默认按 CPU 核数限流(上限 4),
# 可用 MUTATION_JOBS 覆盖; CI 工作流显式设为 2。
#
# 用法:
#   bash test/mutation.sh              # 跑全部变异
#   bash test/mutation.sh <关键词>     # 只跑名字含该关键词的变异
#   bash test/mutation.sh --list       # 列出所有变异
#   MUTATION_JOBS=2 bash test/mutation.sh  # 指定并行度
set -uo pipefail

if [ -d /tmp ] && [ -w /tmp ]; then export TMPDIR=/tmp; fi
unset -f rm 2>/dev/null || true

ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 1
FILTER="${1:-}"

# 并行度: 默认 = CPU 核数, 封顶 4; MUTATION_JOBS 显式指定时优先。
JOBS="${MUTATION_JOBS:-}"
if [ -z "$JOBS" ]; then
  JOBS=$(nproc 2>/dev/null || echo 2)
  [ "$JOBS" -ge 1 ] 2>/dev/null || JOBS=2
  [ "$JOBS" -le 4 ] || JOBS=4
fi
case "$JOBS" in
  ''|*[!0-9]*) JOBS=2 ;;
  *) [ "$JOBS" -ge 1 ] || JOBS=1 ;;
esac

# 变异清单用 python 字符串定义, 避免 bash 用 | 分隔时被原文里的管道符切断。
# 每条: (名字, 原文, 注入后的文本)。原文必须逐字节匹配且只匹配一次 ——
# 匹配不到会报 MATCH-FAIL, 不能让"没注入成功"伪装成"测试抓到了"。
read -r -d '' MUTDEF <<'PYEOF' || true
[
 ("delete-install-check",
  '  if ! install -m 755 "$bin" "$SB_BIN"; then',
  '  if install -m 755 "$bin" "$SB_BIN"; then'),
 ("blind-rollback",
  '    if [ -x "${SB_BIN}.prev" ]; then',
  '    if [ -x "${SB_BIN}.prev" ] || [ -f /dev/null ]; then'),
 ("loose-timezone",
  '  if [[ ! "$tz" =~ ^(UTC|[A-Za-z_]+(/[A-Za-z0-9_+-]+)*)$ ]]; then',
  '  if [ -z "$tz" ]; then'),
 ("no-cred-die",
  '            die "state.env 里的 REALITY 凭据 ${k} 含非法字符',
  '            warn "state.env 里的 REALITY 凭据 ${k} 含非法字符'),
 ("unlocked-backup",
  '    sub|name|user|egress|backup|rule|inspect)',
  '    sub|name|user|egress|rule|inspect)'),
 ("unlocked-rule",
  '    sub|name|user|egress|backup|rule|inspect)',
  '    sub|name|user|egress|backup|inspect)'),
 ("no-clean-dest",
  '"${STATE_DIR}.before-dest" "${STATE_DIR}.before-dest.svc"',
  '"${STATE_DIR}.never-existed"'),
 # 以下四条是产物级变异: 改的是真实生成物/行为, 不再只改源码字符串,
 # 由 optimization_behavior.sh / clash_yaml_behavior.sh 的产物断言负责抓。
 ("swallow-sub-failure",
  'gen_sub_files || die "订阅文件生成失败, 旧订阅可能仍在提供',
  'gen_sub_files || true #'),
 ("no-info-on-rollback",
  '    write_info_file\n    return 0',
  '    :\n    return 0'),
 ("ipv6-switch-ignored",
  'echo "ipv6: ${_v6}"',
  'echo "ipv6: false"'),
 ("ipv6-server-listen-fixed",
  '"listen": "$(xray_listen_addr)"',
  '"listen": "0.0.0.0"'),
 ("log-redact-disabled",
  "    -e 's#([A-Za-z][A-Za-z0-9+.-]*://)[^/@[:space:]]+:[^/@[:space:]]+@#\\1<已隐去>@#g' \\",
  "    -e 's#ZZZZZZZZ#YYYYYYYY#g' \\"),
]
PYEOF

if [ "$FILTER" = "--list" ]; then
  printf '%s\n' "$MUTDEF" | grep -oP '\(\s*"\K[^"]+' || true
  exit 0
fi

RESULT_DIR=$(mktemp -d "$TMPDIR/mutres.XXXXXXXX") || exit 1
trap 'rm -rf "$RESULT_DIR"' EXIT

# 必须完整复制项目: run.sh 的"仓库内/外层 setup-proxy.sh 逐字节一致"和
# "CI 工作流文件存在"两条闸门都要在临时目录里成立, 否则任何变异都会因为
# 与注入无关的基础设施 FAIL 被误判为 KILLED —— 变异闸门就成假绿了。
copy_project(){
  local work="$1"
  mkdir -p "$work/proj/test" "$work/proj/.github/workflows"
  cp "$ROOT/setup.sh" "$ROOT/setup-proxy.sh" "$ROOT/README.md" "$ROOT/CHANGELOG.md" \
     "$ROOT/cn-direct.txt" "$work/proj/" 2>/dev/null
  # 根目录文档(AGENTS.md / llms.txt 等)也要带齐: 未变异基线若缺文件而 FAIL,
  # 后面每个变异都会被误判成"抓到了", 变异闸门变成假绿。
  cp "$ROOT"/*.md "$ROOT"/llms.txt "$work/proj/" 2>/dev/null || true
  cp -r "$ROOT/test/." "$work/proj/test/" 2>/dev/null
  cp -r "$ROOT/docs" "$work/proj/" 2>/dev/null
  # 整个 .github 都复制(workflows + dependabot.yml), 并让 test/run.sh 若检查
  # .gitignore 也有文件可读 —— 缺文件导致的 FAIL 会把变异测试变成假 KILL。
  cp -r "$ROOT/.github/." "$work/proj/.github/" 2>/dev/null
  cp "$ROOT/.gitignore" "$work/proj/" 2>/dev/null || true
  # 发布元数据(scripts / sha256 清单)也要带上: CI 工作流新增了哈希清单与副本
  # 一致性步骤, 变异副本缺这些文件会因基础设施 FAIL 被误判成 KILLED。
  cp -r "$ROOT/scripts" "$work/proj/" 2>/dev/null
  cp "$ROOT/setup.sh.sha256" "$work/proj/" 2>/dev/null
  # run.sh 还要求 E2E 工作流文件存在(e2e.yml 检查为存在才查, 一并带上更完整)。
  cp "$ROOT/.github/workflows/e2e.yml" "$work/proj/.github/workflows/e2e.yml" 2>/dev/null
  # 两份脚本副本先按未变异版本放置; 注入后 run_one 会同步成同一份变异版本。
  cp "$ROOT/setup.sh" "$work/proj/setup-proxy.sh" 2>/dev/null
  cp "$ROOT/setup.sh" "$work/setup-proxy.sh" 2>/dev/null
}

# CI 严格模式需要 shellcheck / flock; 本地没装时退回普通模式, 否则
# 基线和每个变异都会因为"SKIP 在 CI 下不允许"而假红(和注入的 bug 无关)。
ci_mode(){
  if command -v shellcheck >/dev/null 2>&1 && command -v flock >/dev/null 2>&1; then
    printf 'true'
  else
    printf ''
  fi
}

# 未变异基线必须全绿, 否则变异结果毫无意义。
baseline_ok(){
  local work out rc fl cimode
  cimode=$(ci_mode)
  work=$(mktemp -d "$TMPDIR/base.XXXXXXXX") || return 1
  copy_project "$work"
  out=$(cd "$work/proj/test" && CI="$cimode" bash run.sh 2>&1); rc=$?
  fl=$(printf '%s\n' "$out" | grep -c '^FAIL ' || true)
  rm -rf "$work"
  [ "$rc" -eq 0 ] && [ "$fl" -eq 0 ]
}

run_one(){
  local name="$1" work
  work=$(mktemp -d "$TMPDIR/mut.XXXXXXXX") || { printf 'FAIL %s 无法建临时目录\n' "$name" > "$RESULT_DIR/$name"; return; }
  copy_project "$work"

  python3 - "$work/proj/setup.sh" "$MUTDEF" "$name" <<'PY' 2>/dev/null
import sys, ast
p, raw, want = sys.argv[1], sys.argv[2], sys.argv[3]
items = ast.literal_eval(raw)
hit = [x for x in items if x[0] == want]
if len(hit) != 1:
    sys.exit(f"找不到变异 {want}")
f, t = hit[0][1], hit[0][2]
s = open(p, encoding='utf-8').read()
n = s.count(f)
if n != 1:
    sys.exit(f"期望 1 处匹配, 实际 {n} 处")
open(p, 'w', encoding='utf-8').write(s.replace(f, t, 1))
PY
  if [ $? -ne 0 ]; then
    printf 'FAIL %s 变异注入失败(原文对不上)\n' "$name" > "$RESULT_DIR/$name"
    rm -rf "$work"; return
  fi
  # 注入后两份副本必须同步, 否则 md5 闸门抢先 FAIL, 结果同样不可信。
  cp -f "$work/proj/setup.sh" "$work/proj/setup-proxy.sh"
  cp -f "$work/proj/setup.sh" "$work/setup-proxy.sh"

  local out rc p fl cimode
  cimode=$(ci_mode)
  out=$(cd "$work/proj/test" && CI="$cimode" bash run.sh 2>&1); rc=$?
  p=$(printf '%s\n' "$out" | grep -c '^PASS ' || true)
  fl=$(printf '%s\n' "$out" | grep -c '^FAIL ' || true)
  # 基线已证明基础设施全绿; 这里还要求真的有 FAIL 断言, 而不是脚本异常退出。
  if [ "$rc" -ne 0 ] && [ "$fl" -gt 0 ]; then
    printf 'KILLED %s 回归抓到了(FAIL=%s)\n' "$name" "$fl" > "$RESULT_DIR/$name"
  else
    printf 'SURVIVED %s 注入 bug 后回归未报 FAIL(rc=%s, FAIL=%s, PASS=%s) <<< 测试盲区\n' \
      "$name" "$rc" "$fl" "$p" > "$RESULT_DIR/$name"
  fi
  rm -rf "$work"
}

if ! baseline_ok; then
  echo "FAIL 未变异基线不是全绿, 变异结果无意义(先修回归套件)"
  exit 1
fi
echo "OK 未变异基线全绿"

mapfile -t NAMES < <(printf '%s\n' "$MUTDEF" | grep -oP '\(\s*"\K[^"]+' || true)
TOTAL=0
BATCH=0
for name in "${NAMES[@]}"; do
  case "$name" in *"$FILTER"*) ;; *) continue ;; esac
  TOTAL=$((TOTAL + 1))
  run_one "$name" &
  BATCH=$((BATCH + 1))
  # 每凑够 JOBS 个就等这一批跑完再开下一批: 比 wait -n 兼容性稳
  # (bash 4.3 才有 wait -n), 也比 13 个一起上省内存。
  if [ "$BATCH" -ge "$JOBS" ]; then
    wait
    BATCH=0
  fi
done
wait

KILLED=0; SURVIVED=0
for name in "${NAMES[@]}"; do
  case "$name" in *"$FILTER"*) ;; *) continue ;; esac
  [ -f "$RESULT_DIR/$name" ] || { echo "FAIL $name 没有结果文件"; SURVIVED=$((SURVIVED+1)); continue; }
  cat "$RESULT_DIR/$name"
  if grep -q '^KILLED' "$RESULT_DIR/$name"; then KILLED=$((KILLED+1)); else SURVIVED=$((SURVIVED+1)); fi
done

echo "------------------------------------------------------------"
echo "变异总数 ${TOTAL}  抓到 ${KILLED}  漏掉 ${SURVIVED}"
[ "$TOTAL" -gt 0 ] || { echo "没有跑任何变异"; exit 1; }
[ "$SURVIVED" -eq 0 ] || exit 1
echo "OK: 回归套件抓到了全部注入缺陷"
exit 0
