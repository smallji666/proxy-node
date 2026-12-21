# 变更记录

## v1.0

首个公开版本（2026-12-19）。

- 一条命令在 VPS 部署 Reality / Hysteria2 / SS2022 / AnyTLS / TUIC 五协议：幂等安装、协议级增删（`proxy proto`）、多设备凭据单独吊销。
- 三端订阅（v2rayN / 小火箭 / Clash·mihomo·FlClash / sing-box）自带 DNS 分流、fake-ip 与国内直连清单（内置 + 用户 + 远程全量 8200+，支持 geosite 同步与远程更新）。
- 二进制 SHA-256 / 官方哈希 / 证书指纹固定 / systemd 沙箱 / 订阅 token 常量时间比较 / 订阅服务不列目录。
- 在线命令生成器（`docs/index.html`）：端口范围、字符白名单、TCP/UDP 端口冲突即时校验。
- 管理命令：`sub`、`rule`、`proto`、`user`、`egress`、`verify`、`dnstest`、`selftest`、`speed`、`diag`、`backup`、`restore`、`update`、`upgrade`、`dest`、`traffic`、`audit`、`optimize`、`clean` 等；交互菜单精简为 7 个一级入口（二级菜单展开），README 精简到 300 行以内。
- 自更新带 `setup.sh.sha256` 清单校验与可选 GPG 验签；`restore` 带持久化回滚日志；健康检查覆盖 xray / hysteria2 / sing-box / proxy-sub / hy2-hop。
- 回归：`test/run.sh` 全量 1523 PASS / 0 FAIL，`shellcheck -S warning` 全脚本 0 告警；变异测试按核数限流（CI 钉死 2 路），避免 12 路并行把 2 核 runner 打满后收到关停信号（exit 143）。
- 发布后修订：README 补全「版本重置前旧历史版本必须重跑安装命令」提示并内嵌当前脚本 SHA-256（CI 与 `sync-copies.sh` 校验同步）；`e2e.yml` 暂停定时触发（自托管 runner 未常驻，原定时任务只会排队 24h 后被取消），改为手动触发；修正 CI 变异数量注释（12 个）；移除工作区遗留的 `shadowrocket-douyin-fix.conf`（旧版手工配置，含真实出口 IP）。
