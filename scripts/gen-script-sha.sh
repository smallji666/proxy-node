#!/usr/bin/env bash
# 生成 setup.sh 的独立哈希清单, 供 proxy update / 自动更新做交叉校验。
# 每次改动 setup.sh 后必须重跑本脚本, 否则 CI 的清单一致性闸门会报红。
set -euo pipefail

cd "$(dirname "$0")/.."
if command -v sha256sum >/dev/null 2>&1; then
  sha256sum setup.sh > setup.sh.sha256
elif command -v shasum >/dev/null 2>&1; then
  shasum -a 256 setup.sh | sed 's|  setup.sh$|  setup.sh|' > setup.sh.sha256
else
  echo "需要 sha256sum 或 shasum" >&2
  exit 1
fi
cat setup.sh.sha256
