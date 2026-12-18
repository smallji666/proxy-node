#!/usr/bin/env bash
# 为 setup.sh 生成 detached GPG 签名 setup.sh.asc, 供配置了 PN_UPDATE_PUBKEY
# 的用户做第二道信任校验。官方公开仓库目前不发布 .asc, 这个脚本是给
# 自建源 / fork 的维护者用的。
#
# 用法:
#   PN_SIGN_KEY=<你的 key-id 或邮箱> bash scripts/sign-release.sh
#   bash scripts/sign-release.sh            # 用 GPG 默认密钥
set -euo pipefail

cd "$(dirname "$0")/.."
command -v gpg >/dev/null 2>&1 || { echo "需要 gpg" >&2; exit 1; }
[ -f setup.sh ] || { echo "找不到 setup.sh" >&2; exit 1; }

args=(--batch --yes --armor --detach-sign --output setup.sh.asc)
[ -n "${PN_SIGN_KEY:-}" ] && args+=(--local-user "$PN_SIGN_KEY")
gpg "${args[@]}" setup.sh
gpg --verify setup.sh.asc setup.sh >/dev/null 2>&1 || { echo "签名自检失败" >&2; exit 1; }
echo "已生成并自检: setup.sh.asc"
echo "把公钥分发给用户, 让他们在环境变量里配置 PN_UPDATE_PUBKEY=/path/to/pubkey.asc"
