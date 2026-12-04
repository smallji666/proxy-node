#!/usr/bin/env bash
# 真机 E2E 冒烟: 只在专用、可随时重装的自托管 runner 上运行。
# 三道闸门缺一不可, 防止有人在本地开发机上误跑:
#   1) root
#   2) /etc/proxy-node-e2e-allowed 内容恰好是 proxy-node-e2e-ok
#   3) 环境变量 PN_E2E_CONFIRM=1
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
MARK=/etc/proxy-node-e2e-allowed

bail(){ echo "E2E 拒绝启动: $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || bail "需要 root"
[ -f "$MARK" ] || bail "缺少专用机器标记 ${MARK}(内容须为 proxy-node-e2e-ok)"
[ "$(cat "$MARK" 2>/dev/null | tr -d '[:space:]')" = "proxy-node-e2e-ok" ] \
  || bail "${MARK} 内容不正确"
[ "${PN_E2E_CONFIRM:-0}" = "1" ] || bail "请显式设置 PN_E2E_CONFIRM=1"
command -v systemctl >/dev/null 2>&1 || bail "没有 systemd"
systemctl is-system-running >/dev/null 2>&1 || bail "systemd 未正常运行"

cd "$ROOT"
# 先确认这份 checkout 与仓库清单一致; 否则 E2E 测的是被本地改过的脚本。
sha256sum -c setup.sh.sha256 || bail "checkout 的 setup.sh 与 setup.sh.sha256 不一致"

echo "== 1. 真机安装(幂等入口 --clean) =="
# PN_NO_SELFUPDATE=1 必须给: 否则 install 会先 exec 远端 main,
# workflow_dispatch 选了别的分支也测不到那个提交, nightly 变成"测线上旧版"。
ASSUME_YES=1 PN_NO_SELFUPDATE=1 PROTOCOLS="reality,hy2" bash setup.sh install --clean

echo "== 2. 服务真实性检查 =="
for svc in xray hysteria-server; do
  systemctl is-active --quiet "$svc" || bail "服务未启动: $svc"
  systemctl is-enabled --quiet "$svc" || bail "服务未设自启: $svc"
done

echo "== 3. 订阅产物检查 =="
TOKEN=$(sed -n 's/^SUB_TOKEN=//p' /etc/proxy-node/state.env 2>/dev/null | tr -d "'")
[ -n "$TOKEN" ] || bail "state.env 里没有 SUB_TOKEN"
SDIR="/var/www/proxy-sub/$TOKEN"
for f in v2rayn.txt shadowrocket.conf clash.yaml singbox.json client-guide.md; do
  [ -s "$SDIR/$f" ] || bail "订阅文件缺失或为空: $f"
done
[ -s /root/proxy-info.txt ] || bail "proxy-info.txt 为空"

echo "== 4. 自带自检 =="
bash setup.sh verify || bail "proxy verify 未通过"
bash setup.sh dnstest || bail "proxy dnstest 未通过"

echo "== 5. 管理命令冒烟 =="
bash setup.sh version
bash setup.sh status >/dev/null
bash setup.sh info >/dev/null
bash setup.sh sub >/dev/null
bash setup.sh backup "${TMPDIR:-/tmp}/proxy-node-e2e-backup.tar.gz"
rm -f "${TMPDIR:-/tmp}/proxy-node-e2e-backup.tar.gz"

if [ "${PN_E2E_KEEP:-0}" = "1" ]; then
  echo "== 保留现场(PN_E2E_KEEP=1) =="
else
  echo "== 6. 清理 =="
  ASSUME_YES=1 bash setup.sh clean --all
fi
echo "E2E OK"
