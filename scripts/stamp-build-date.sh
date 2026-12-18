#!/usr/bin/env bash
# 发版前给 setup.sh 打构建日期戳。默认取"最近一次修改 setup.sh 的提交日期",
# 与 CI 的判据完全一致 —— 以前默认取当天, 跨日提交必然报红。
# 需要补打某一天时用 PN_BUILD_DATE=YYYY-MM-DD 覆盖。
set -euo pipefail

cd "$(dirname "$0")/.."
if [ -z "${PN_BUILD_DATE:-}" ] && command -v git >/dev/null 2>&1 && [ -d .git ]; then
  stamp=$(git log -1 --date=short --format=%cd -- setup.sh 2>/dev/null || true)
else
  stamp=""
fi
[ -n "$stamp" ] || stamp=$(date +%F)
stamp="${PN_BUILD_DATE:-$stamp}"
case "$stamp" in
  [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
  *) echo "PN_BUILD_DATE 必须是 YYYY-MM-DD" >&2; exit 1 ;;
esac

tmp=$(mktemp)
awk -v d="$stamp" '
  /^BUILD_DATE=/ { print "BUILD_DATE=\"" d "\""; next }
  { print }
' setup.sh > "$tmp"
mv -f "$tmp" setup.sh
chmod 755 setup.sh
echo "BUILD_DATE=$stamp"
