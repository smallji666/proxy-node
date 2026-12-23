#!/usr/bin/env bash
# 真机 E2E 冒烟: 只在专用、可随时重装的机器上运行(自托管 runner 或直接一次性 VPS)。
# 不依赖 GitHub runner, 在一次性 VPS 上手动跑:
#   printf 'proxy-node-e2e-ok\n' > /etc/proxy-node-e2e-allowed
#   PN_E2E_CONFIRM=1 bash test/e2e-smoke.sh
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

echo "== 1. 真机安装(幂等入口 --clean, 全协议) =="
# 全协议: 以前只装 reality,hy2, sing-box 侧(ss2022/anytls/tuic)的真机路径
# 从没被冒烟过 —— 沙箱行为测试覆盖不到"配置能起来 / 服务真监听 / 订阅真生成"。
# PN_NO_SELFUPDATE=1 必须给: 否则 install 会先 exec 远端 main,
# workflow_dispatch 选了别的分支也测不到那个提交, nightly 变成"测线上旧版"。
ASSUME_YES=1 PN_NO_SELFUPDATE=1 PROTOCOLS="reality,hy2,ss2022,anytls,tuic" bash setup.sh install --clean

echo "== 2. 服务真实性检查 =="
for svc in xray hysteria-server sing-box; do
  systemctl is-active --quiet "$svc" || bail "服务未启动: $svc"
  systemctl is-enabled --quiet "$svc" || bail "服务未设自启: $svc"
done

echo "== 3. 订阅产物检查 =="
TOKEN=$(sed -n 's/^SUB_TOKEN=//p' /etc/proxy-node/state.env 2>/dev/null | tr -d "'")
[ -n "$TOKEN" ] || bail "state.env 里没有 SUB_TOKEN"
SDIR="/var/www/proxy-sub/$TOKEN"
for f in v2rayn.txt shadowrocket.conf clash.yaml singbox.json singbox-compat.json client-guide.md; do
  [ -s "$SDIR/$f" ] || bail "订阅文件缺失或为空: $f"
done
[ -s /root/proxy-info.txt ] || bail "proxy-info.txt 为空"

echo "== 4. 自带自检 =="
bash setup.sh verify || bail "proxy verify 未通过"
bash setup.sh dnstest || bail "proxy dnstest 未通过"

echo "== 4b. 五协议真实客户端握手与转发(selftest) =="
# 只看 systemctl is-active 抓不到"进程活着但握手失败/转发不通"。selftest 用内核
# 客户端从回环真连五协议并请求境外 204。必须 5 个全通且 0 跳过 —— 跳过不算通过。
st_out=$(bash setup.sh selftest 2>&1) || { printf '%s\n' "$st_out"; bail "proxy selftest 失败"; }
printf '%s\n' "$st_out"
grep -q '全部通过: 5 个协议' <<< "$st_out" || bail "五协议未全部实测通过(存在失败或跳过)"

echo "== 4c. 端口跳跃(HY2_HOP)落地与重叠拦截 =="
HY2_HOP=20000-20100 PN_NO_SELFUPDATE=1 ASSUME_YES=1 bash setup.sh install
systemctl is-active --quiet hy2-hop || bail "开启 HY2_HOP 后 hy2-hop.service 未启动"
iptables -t nat -S PREROUTING 2>/dev/null | grep -F -- '--dport 20000:20100' | grep -q 'REDIRECT' \
  || bail "iptables 缺少 20000:20100 的 REDIRECT 规则"
# 覆盖 TUIC UDP 8443 的跳跃区间必须在 validate_ports 被拒(动系统配置前 die)
if ASSUME_YES=1 PN_NO_SELFUPDATE=1 HY2_HOP=8000-9000 PROTOCOLS="reality,hy2,tuic" \
     bash setup.sh install >/tmp/pn-hop-conflict.log 2>&1; then
  bail "覆盖 TUIC_PORT 的 HY2_HOP 重叠区间竟被放行"
fi
grep -q '端口跳跃区间' /tmp/pn-hop-conflict.log || {
  cat /tmp/pn-hop-conflict.log; bail "重叠拒绝的报错原因不符合预期"; }
rm -f /tmp/pn-hop-conflict.log
HY2_HOP="" PN_NO_SELFUPDATE=1 ASSUME_YES=1 bash setup.sh install
if systemctl is-active --quiet hy2-hop 2>/dev/null; then
  bail "关闭 HY2_HOP 后 hy2-hop 仍在运行"
fi

echo "== 5. 管理命令冒烟 =="
bash setup.sh version
bash setup.sh status >/dev/null
bash setup.sh info >/dev/null
bash setup.sh sub >/dev/null
bash setup.sh backup "${TMPDIR:-/tmp}/proxy-node-e2e-backup.tar.gz"
rm -f "${TMPDIR:-/tmp}/proxy-node-e2e-backup.tar.gz"

echo "== 5b. 协议增量命令(proto add/rm) =="
# 直接验证 proxy proto 的新组合能落到 state 并真正生效: 以前 _RAW_PROTOCOLS
# 没同步, 命令报成功、退出码 0, 协议组合却一个都没变。
bash setup.sh proto rm tuic
proto_list=$(bash setup.sh proto list)
grep -qE 'tuic[[:space:]]+未启用' <<< "$proto_list" || bail "proto rm tuic 未生效: $proto_list"
bash setup.sh proto add tuic
proto_list=$(bash setup.sh proto list)
grep -qE 'tuic[[:space:]]+已启用' <<< "$proto_list" || bail "proto add tuic 未生效: $proto_list"
systemctl is-active --quiet sing-box || bail "proto 往返后 sing-box 未运行"
bash setup.sh verify || bail "proto 往返后 verify 未通过"

echo "== 5c. 订阅 HTTP 服务(SUB_HTTP)白名单与 404 =="
SUB_HTTP=1 PN_NO_SELFUPDATE=1 ASSUME_YES=1 bash setup.sh install
systemctl is-active --quiet proxy-sub || bail "SUB_HTTP=1 后 proxy-sub 服务未启动"
SP=$(sed -n 's/^SUB_PORT=//p' /etc/proxy-node/state.env | tail -1 | tr -d "'[:space:]")
[ -n "$SP" ] || bail "state.env 里没有 SUB_PORT"
code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "http://127.0.0.1:${SP}/${TOKEN}/clash.yaml")
[ "$code" = "200" ] || bail "订阅白名单文件返回 $code (期望 200)"
code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "http://127.0.0.1:${SP}/")
[ "$code" = "404" ] || bail "订阅根路径返回 $code (期望 404, 目录可能被列出)"
code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "http://127.0.0.1:${SP}/wrongtoken/clash.yaml")
[ "$code" = "404" ] || bail "错误 token 返回 $code (期望 404)"

if [ "${PN_E2E_KEEP:-0}" = "1" ]; then
  echo "== 保留现场(PN_E2E_KEEP=1) =="
else
  echo "== 6. 清理 =="
  ASSUME_YES=1 bash setup.sh clean --all
fi
echo "E2E OK"
