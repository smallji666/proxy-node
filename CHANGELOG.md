# 变更记录

## v1.1.0

对标 3x-ui / v2ray-agent / Hiddify / Marzban / NodeKing 等主流项目，补齐订阅、配额、安全、可观测性与 AI 友好能力，守住「无数据库、无常驻面板、幂等可回滚」定位。详见 [docs/COMPARISON.md](docs/COMPARISON.md)。

- **五协议全覆盖上游出口**：核实 Hysteria2 官方服务端支持 `socks5`/`http` outbound，修复 `apply_egress` 与 `write_hy2_config` 的过时结论；只开 HY2 也可走住宅出口，老内核自动逐级回退直连并告警；HTTP 上游不支持 UDP 明确提示。
- **订阅服务器升级**：新增 `/<token>/sub` UA 自适应多格式与 `?format=` 覆盖、`Content-Disposition`/`X-Proxy-Node-Format` 头、小火箭 `X-Proxy-Node-Config` 提示、同 IP 连续 404 触发 429 限流防 token 枚举。
- **加密备份与恢复**：`proxy backup --encrypt` 用 AES-256-CBC + PBKDF2(200000 轮) 加密（口令取 `PN_BACKUP_PASS` 或交互输入，不落盘），`proxy restore` 自动识别 `.enc` 并沿用全部路径穿越/类型/state.env 校验链。
- **供应链验签增强**：`PN_UPDATE_PUBKEY` 支持 `https://` 公钥地址；`scripts/sign-release.sh` 同时生成 `setup.sh.asc` 与 `setup.sh.sha256.asc`。
- **每日巡检与可观测性**：新增 `proxy inspect [--json|--prom]`、`proxy status --json` 与 `proxy-inspect.timer`；检查服务、证书 30 天内到期、公网 IP 变化、内核二进制哈希、用户到期；告警通过 `PN_WEBHOOK` 推送 Telegram / 企业微信 / 自定义 URL；`PN_METRICS=1` 时写 `<token>/metrics.txt` Prometheus 指标。
- **设备到期限制**：`users.txt` 第 4 列可选 `YYYY-MM-DD`，新增 `proxy user expire <名字> <YYYY-MM-DD|+天数|off>`；巡检告警，`PN_AUTO_EXPIRE=1` 可自动吊销。
- **命令生成器与 AI 友好**：Pages 生成器 badge 升 v1.1.0 并新增 Prometheus 指标开关；新增 `AGENTS.md`、`llms.txt`、`docs/COMPARISON.md`。
- 回归：`test/egress_behavior.sh` 更新并扩充至 34 条断言，同步更新 egress/用户列表静态闸门；`test/run.sh` 全量回归与 shellcheck 零告警通过。

## v1.0.1

首个严格递增的补丁版本：从 v1.0.1 起不再覆盖旧 tag/Release，tag push 全绿后由 CI 自动发布 Release 并上传 `setup.sh` 与 `setup.sh.sha256`。

- 端口跳跃加固：`HY2_HOP` 统一去前导零归一化（新增 `normalize_hy2_hop`），修复 `020000-20000` 数值相等却按字符串比较放行的问题；`validate_ports` 与 `setup_hy2_hop` 双重拦截跳跃区间覆盖 `SS2022_PORT`/`TUIC_PORT` 等 UDP 业务端口（防止 iptables REDIRECT 劫持其他协议流量）；`valid_port` 限制 5 位防算术溢出。
- 在线命令生成器：开启 GitHub Pages（`main /docs`，含 `.nojekyll`），README 改为链接 `https://smallji666.github.io/proxy-node/`；生成器新增 `safeHop`（上下界、起止大小、去前导零）与跳跃区间覆盖 UDP 冲突检测，端口冲突比较修复前导零漏报（`0443` vs `443`），版本 badge 对齐 v1.0.1。
- 仓库与开发体验解耦：`sync-copies.sh` 默认只维护仓库内 `setup-proxy.sh`，外层副本仅在已存在或 `PN_SYNC_OUTER=1` 时处理；`test/run.sh` 外层比对只认本项目脚本；`.gitignore` 去掉 `*config.json`/`*config.yaml` 宽泛匹配；修正 README「老 Clash 不支持 fake-ip」为真实原因（不支持 VLESS REALITY / X25519MLKEM768）。
- 自更新加固：体积下限从 100KB 提到 350KB（`maybe_self_update` 与 `cmd_update` 双覆盖，适配当前约 600KB 脚本体量），清理「200KB / v1.1 起」等过时注释。
- CI 与供应链加固：shellcheck 压缩包强制核对固定 SHA-256；`actions/checkout` 按 commit SHA 钉死并设 `persist-credentials: false`，新增 Dependabot 周更配置；`verify` job 加 `timeout-minutes: 30`；CI 新增 `release` job（`needs: verify`，tag 全绿后建 Release、附产物与哈希说明）。
- 首次安装渠道补强：README 明确 TOFU 边界，新增从 `releases/latest/download/` 下载 `setup.sh` + `setup.sh.sha256` 执行 `sha256sum -c` 后再安装的方式及按不可变 tag 固定下载地址。
- E2E 增强与测试扩充：`e2e-smoke.sh` 新增五协议真实客户端 `selftest`（5/5 通且 0 跳过）、`HY2_HOP` 落地与重叠拦截、`SUB_HTTP` 200/404 实测，支持直接在一次性 VPS 手动执行；新增 `test/hy2_hop_behavior.sh` 22 条行为断言，生成器新增 8 条 JS 行为断言及多项 CI/README 静态闸门（本地全量 1569 PASS / 0 FAIL，shellcheck 0 告警）。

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
