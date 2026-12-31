# 与主流项目的对标（v1.1.0）

Star 数为 2026-12 公开检索口径，随时间变动；能力条目以各项目 README / Release 说明为准，未逐项实机验证。

## 定位分野

| 形态 | 代表 | 优势 | 代价 |
|---|---|---|---|
| Web 面板 | 3x-ui (~49k★)、Hiddify、Marzban、s-ui | 多用户/多节点/流量统计/API/Bot，运维友好 | 常驻服务 + 数据库，小内存 VPS 负担大，纯脚本自动化弱 |
| Shell 脚本 | v2ray-agent (~22k★)、233boy、fscarmen、NodeKing、proxy-node | 单文件、幂等、零依赖、贴近内核 | 多为单机、无 Web UI |

**proxy-node 的选择**：守住「无数据库、无常驻面板、装完即用、默认安全、可回滚」的脚本形态，只裁取面板类的订阅服务器、配额/到期、安全基线、可观测性四项核心能力。

## 能力矩阵

| 能力 | 3x-ui | v2ray-agent | Hiddify | NodeKing | proxy-node v1.1.0 |
|---|---|---|---|---|---|
| 五协议自由组合（Reality/HY2/SS2022/AnyTLS/TUIC） | 部分 | 部分 | 是 | 部分 | **是** |
| 订阅 UA 自适应多格式 | 是 | 否 | 是 | 否 | **是**（`<token>/sub` + `?format=`） |
| 订阅动态渲染 / 固定 Host / token 轮换 | 部分 | 否 | 部分 | 否 | **是**（DYNAMIC_SUB / SUB_HOST / `--rotate`） |
| 上游住宅出口覆盖全部协议 | 是 | 部分 | 部分 | 部分 | **是**（含 HY2 socks5/http outbound） |
| 多设备凭据独立吊销 + 到期限制 | 是 | 否 | 是 | 否 | **是**（`user expire` + 巡检告警/自动吊销） |
| 加密备份 | SQLite 备份 | 否 | 是 | AES-256 vault | **是**（AES-256-CBC + PBKDF2 200000 轮） |
| 供应链校验（官方哈希 + 可选 GPG + 镜像交叉核对 + 回滚） | 是 | 部分 | 部分 | 部分 | **是**（`PN_STRICT_UPDATE` / `PN_UPDATE_PUBKEY` 支持 URL） |
| 内核升级前 check + `.prev` 回滚 | 部分 | 是 | 部分 | 是 | **是** |
| 定时巡检 + webhook 通知 | Bot | 证书续期 | Bot | 否 | **是**（每日 timer + TG/企微/自定义 + Prometheus） |
| 结构化状态输出 | REST API | 否 | 否 | 否 | **是**（`inspect --json` / `--prom`） |
| 安全自检 / DNS 泄露诊断 | 部分 | 否 | 部分 | 部分 | **是**（verify / dnstest / audit / selftest / diag） |
| 命令生成器（参数即时校验） | 否 | 否 | 否 | 否 | **是**（GitHub Pages） |
| AI Agent 友好（AGENTS.md + llms.txt + --config-only） | CLAUDE.md | 否 | 否 | 是 | **是** |
| CI 全量回归 + 变异测试 + 自动 Release | 部分 | 否 | 部分 | 否 | **是**（1569+ 断言、shellcheck 零告警、12 项变异） |

## 借鉴来源

- 3x-ui：UA 自适应订阅、订阅 token 生命周期、安全硬化基线（限速/Fail2ban 思路）
- Marzban / s-ui：到期与配额维度、订阅内容头
- Hiddify：多协议组合与巡检通知
- NodeKing：AGENTS.md / llms.txt、加密凭据留存、SSH 加固思路
- fscarmen / 233boy：多客户端订阅格式适配
- Hysteria 官方服务端配置：`socks5` / `http` outbound 支撑 HY2 上游出口

## 不做的取舍

- 不做 Web 面板与数据库：与「小内存 VPS、无守护进程、幂等脚本」定位冲突。
- 不做多节点集中管控：单机脚本定位；多机场景建议各机独立部署后用客户端组合订阅。
- 不做 IPv6-only VPS：链接格式各协议不同（需方括号），且会冲击默认关 IPv6 防 AAAA 绕过的安全基线；留待后续大版本单独设计。
