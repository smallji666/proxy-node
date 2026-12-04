# proxy-node

[![version](https://img.shields.io/github/v/release/smallji666/proxy-node?label=version&color=blue)](https://github.com/smallji666/proxy-node/releases/latest)
[![license](https://img.shields.io/github/license/smallji666/proxy-node)](LICENSE)

一条命令在 VPS 部署 **Reality / Hysteria2 / SS2022 / AnyTLS / TUIC v5**。自带向导、VPS 优化、订阅生成、安全自检。面向小内存 VPS + 小火箭 / v2rayN / Clash。

- 5 协议自由组合，幂等安装，多设备凭据可单独吊销
- 三端订阅自带 DNS 分流 + STUN/WebRTC 拦截 + 未列域名全代理
- 二进制 SHA-256 校验、证书指纹固定、systemd 沙箱、订阅 token 常量时间比较
- 本地生成、不向第三方上报、输入先清洗再落盘

详细原理与排障见 [docs/index.html](docs/index.html)。

---

## 系统要求

Debian 11/12、Ubuntu 20.04/22.04/24.04、CentOS/Rocky/Alma 8/9；x86_64 / aarch64；**必须 systemd**；bash ≥ 4；root；内存 ≥ 512MB（低于 400MB 自动补 swap）；能访问 GitHub（带镜像兜底）。

**明确不支持**：Alpine / OpenWrt（musl + 无 systemd，官方二进制是 glibc）、无 systemd 的容器 / LXC / WSL、NAT 共享 IP 机（链接里会是内网 IP，需自己做端口映射）。

---

## 快速开始

VPS 上以 **root** 执行：

```bash
f=$(mktemp)&&curl -fsSL --connect-timeout 10 -m 120 https://raw.githubusercontent.com/smallji666/proxy-node/main/setup.sh -o "$f"&&bash -n "$f"&&install -m755 "$f" /root/setup-proxy.sh&&rm "$f"&&bash /root/setup-proxy.sh
```

不用 `curl | bash`：那样没法先验语法，且脚本不落盘就建不了 `proxy` 管理命令。**云安全组放行 TCP 443 和 UDP 443**（脚本改不了云控制台）。

向导可多选（`1 3` / `1,2,5`），回车默认 `Reality+Hysteria2`；跳过向导：`PROTOCOLS=reality,hy2 bash /root/setup-proxy.sh install`。装完信息在 `/root/proxy-info.txt`。

当前 **v1.1**（从这一版起每次发布递增版本并新建不可变 tag；v1.0 时代的旧机可能内容各异）。`proxy update` 不只比版本号，还比对脚本 SHA-256：清单可用时必须与仓库里的 `setup.sh.sha256` 一致才替换；官方 raw 拿不到时清单也会走两个镜像交叉核对。默认就是严格模式，官方和镜像都拿不到可信清单就拒绝更新；`PN_STRICT_UPDATE=0` 才退回"仅按下载物自证"的宽松模式（不建议）。

> 2026-11-29 之前装的机器，那份脚本只会比版本号，会一直说"已是最新"却什么也不换。这种机器**必须重跑一次上面的安装命令**，之后 `proxy update` 才正常。`proxy update --force` 只给已经拿到新版、想强制重写一遍的人用，老脚本不认这个参数。判断新旧看 `proxy version` 的版本号；构建日期只是发布元数据（CI 会校对），不是用户判据。

自更新不再只靠下载物自证：清单可用时必须与 `setup.sh.sha256` 一致；官方 raw 不可达时清单走镜像交叉核对，默认严格拒绝"三处都拿不到清单"的更新。哈希清单与脚本同仓库同主机，防的是单镜像投毒/局部劫持，不防仓库本身被攻陷。第二道锚是 detached 签名：官方公开仓库**目前不发布 `setup.sh.asc`**，自建源 / fork 可用 `scripts/sign-release.sh` 签名并分发公钥，用户配 `PN_UPDATE_PUBKEY=/path/to/pubkey.asc` 后才会验签。

---

## 管理命令

```bash
proxy                         # 交互菜单
proxy update / update install # 更新脚本 / 更新后立即重装
proxy update --force          # 强制重写(仅新版可用; 老机器重跑安装命令)
proxy update rollback         # 回滚上一版
proxy version / info / status
proxy wizard / optimize / timezone
proxy sub                     # 重新生成订阅
proxy rule [list|check|add|rm|update]  # 国内直连名单
proxy restart / logs [hy2]
proxy audit [--dnsbl] / dnstest / speed / selftest / diag
proxy egress [socks5://…|off] # 上游出口(住宅 IP)
proxy verify [--fix]          # 安全自检
proxy user [list|add|link|rm] / reset / backup / restore <文件>
proxy install --clean / clean [--all]
proxy upgrade [xray] [latest|版本号] / upgrade --rollback  # 只升级 Xray
# hysteria2 / sing-box 内核走 install(幂等, 凭据不变)
proxy dest [list|set 域名|set random]  # 伪装站
```

---

## 协议与环境变量

默认 `reality,hy2`。`PROTOCOLS` 是**最终状态**（少写会停掉对应服务）；后三个协议共用一个 sing-box 进程。

| 协议 | 内核 | 端口 | 适合 |
|---|---|---|---|
| `reality` | Xray | TCP 443 | 主力，借真实站点证书，抗封锁最强 |
| `hy2` | hysteria | UDP 443 | 弱网抗丢包 |
| `ss2022` | sing-box | TCP+UDP 8445 | 老客户端/IoT |
| `anytls` | sing-box | TCP 8444 | TLS 多路复用，特征接近 HTTPS |
| `tuic` | sing-box | UDP 8443 | QUIC over UDP |

| 变量 | 默认 | 说明 |
|---|---|---|
| `PROTOCOLS` | `reality,hy2` | 协议组合 |
| `VLESS_PORT` / `HY2_PORT` | `443` | 监听端口 |
| `SS2022_PORT` / `ANYTLS_PORT` / `TUIC_PORT` | `8445`/`8444`/`8443` | 扩展端口 |
| `REALITY_DEST` | 自动 | 伪装站；`random` 强制重选 |
| `REALITY_FP` | `chrome` | 客户端 uTLS 指纹，连不上试 `firefox`/`safari`/`ios` |
| `ENABLE_OBFS` / `HY2_HOP` | `0` / 空 | HY2 混淆 / 端口跳跃如 `20000-30000` |
| `ENABLE_IPV6` | `0` | 设为 `1` 时三端订阅放行 IPv6（仍 v4 优先）；默认关闭防 AAAA 绕过 |
| `HY2_BW_UP` / `HY2_BW_DOWN` | 空 | Brutal 带宽 Mbps，空=默认 BBR |
| `DEFAULT_NODE` | `reality` | 订阅默认节点 `reality`(稳)/`hy2`(快) |
| `XRAY_VERSION` | `latest` | 用官方 `.dgst` 校验，可设具体版本固定 |
| `HY2_VERSION` | `latest` | 用官方 `hashes.txt` 校验 |
| `SB_VERSION` | `latest` | 追官方最新版（用 GitHub Release 的 asset `digest` 校验）；换内核前先用新内核 `check` 现有配置，不通过就不换（旧内核继续跑，`.prev` 可回滚） |
| `SUB_HTTP` / `SUB_PORT` / `SUB_BIND` | `0`/随机/`127.0.0.1` | 订阅 HTTP 服务 |
| `EGRESS_URL` | 空 | 上游出口，也可 `proxy egress` 设置 |
| `PN_STRICT_UPDATE` | `0` | `1` = 拿不到 `setup.sh.sha256` 清单就拒绝自更新 |
| `PN_UPDATE_PUBKEY` | 空 | 指向你信任的公钥文件，启用 detached GPG 签名校验（需本机有 `gpg`） |
| `HY2_INSECURE` / `ALLOW_UNVERIFIED_BIN` / `PN_NO_SELFUPDATE` | `0` | 调试/特殊场景 |

```bash
VLESS_PORT=8443 HY2_PORT=8443 ENABLE_OBFS=1 HY2_HOP=20000-30000 bash /root/setup-proxy.sh install
REALITY_DEST=www.samsung.com bash /root/setup-proxy.sh install
```

**伪装站**从内置池随机挑（都是大站、不套 CF、国内可直连）。重装默认复用当前站，避免已发出去的客户端链接集体失效；只有 `proxy dest` 显式操作才换。换站会重签证书、重算指纹、重写全部订阅，成功后**所有客户端必须重新导入**。唯一例外：复用前复查 TLS 1.3，不达标的旧站（如 `www.bing.com`）会告警并重挑——留着它 REALITY 本来就不通。SNI 一行必须与客户端一字不差，抄错表现为握手失败。

---

## 国内直连名单

三端订阅共用同一份域名清单（内置 + 用户 + 远程去重）。国内域名走 DIRECT 用国内 DNS，境外走代理远端解析——这是"国内站显示国内、国外站显示国外"的关键。

```bash
proxy rule                    # 看当前生效全部域名
proxy rule check              # 检查格式
proxy rule add taobao.com     # 加域名
proxy rule rm  taobao.com     # 移除
proxy rule update             # 更新远程名单
```

用户名单 `/etc/proxy-node/user-direct.txt`（一行一域名，`#` 注释）；改完执行 `proxy sub` 生效，不用重装。远程名单来自仓库 `cn-direct.txt`，官方源优先，镜像需两个哈希一致才采用。只收 100% 境内域名——一个境外域名混进来，它的 DNS 就走国内明文，比多漏几个国内站严重得多。**资源域名要单独收**：主域名进了名单、图片 CDN 没进，表现是页面能开、图片转圈。

---

## 订阅文件

输出到 `/var/www/proxy-sub/<随机token>/`：

```
v2rayn.txt / -safe.txt      v2rayN 首选：纯节点链接 + Xray 内核（REALITY TCP 443，最稳）
shadowrocket.conf           iOS 小火箭，直连域名国内 DNS + 境外域名远端解析，FINAL 全代理兜底，导入即用（首选）
clash.yaml                  Clash/mihomo，fake-ip + 国内分流；需 mihomo ≥ 1.19.10
singbox.json / -compat.json sing-box 1.13+ / 1.12（格式在 1.11~1.14 连改三次）
v2rayn-routed.json          v2rayN 备选：sing-box 自定义配置，自带 DNS 分流但见下方限制
base64.txt / links.txt      通用订阅 / 原始链接
client-guide.md             客户端配置指南
```

`SUB_HTTP=1` 起静态服务，默认只监听 `127.0.0.1`，只响应 `/<token>/<白名单文件名>`，其余 404。手机取订阅先建 SSH 隧道。

**纯节点链接**（`base64`/`links`/`v2rayn*.txt`）不含 DNS 字段，需客户端自己配分流；要开箱即用的防泄露用 `shadowrocket.conf` / `clash.yaml` / `singbox.json`。

**v2rayN 的默认出口**：服务端 Xray ≥ 26.9.8 时 sing-box 的 REALITY 客户端连不上（`sing-box#4520`，见 FAQ），所以 `singbox.json` / `v2rayn-routed.json` 把默认出口设为 HY2。**注意 HY2 走 UDP 443，部分国内线路 QoS 严重**；实测纯 vless 链接 + Xray + REALITY（TCP 443）稳定性明显更好，所以 v2rayN 首选原生链接。

---

## 客户端配置

"送中" = Google 把你当中国大陆用户。根因是**客户端先在本地解析域名**：系统 DNS 拿到国内 CDN IP → 代理只能连那个 IP。服务端已从 ClientHello 捞回域名自己重解析（REALITY `sniffing`+`destOverride`、HY2 `sniff`+`rewriteDomain`、sing-box route sniff），这层不需客户端配合。订阅再做远端解析（Clash 用 `enhanced-mode: fake-ip` 拿 `198.18.x.x` 假地址；sing-box 用 `dns.final: remote` 让真域名原样送服务端），默认**关 IPv6 防 AAAA 绕过**。双栈 VPS / 客户端确认无 v6 直连风险时可用 `ENABLE_IPV6=1` 放行（三端仍保持 v4 优先），`proxy sub` 重新生成订阅即可生效。

**v2rayN（首选原生链接）**：导入 `v2rayn.txt` 里的 `vless://` 链接 → 自动用 Xray 内核、端口 10808、REALITY 走 TCP 443，最稳。原生链接不带 DNS 字段，务必手动配：路由模式选「绕过大陆」（不要全局）、路由域名解析策略选 `IPIfNonMatch`（不要 `AsIs`）、代理目标解析策略保持 `Default`（改成 `UseIP`/`UseIPv4` 就是送中）、TUN 的 MTU 填 1500 并关严格路由。**最后到「设置 → 参数设置」确认系统代理已启用**——代理地址配好但开关没开，浏览器仍走直连，表现就是"完全没反应"。

`v2rayn-routed.json`（备选）用 sing-box 自定义配置，自带 DNS 分流和 STUN 拦截，但实测该内核实例偶发监听器关闭（进程活着端口却 `CLOSED`），且 HY2 的 UDP 易被 QoS。如果要用它：配置里的入站端口固定 10808（v2rayN 不改自定义配置的端口，只按全局端口检测）；改过 v2rayN 本地端口就把配置里的 10808 同步改掉。

**小火箭**：导入 `base64.txt`（节点）→ `shadowrocket.conf`（长按「使用配置」）→ 首页「全局路由」选「配置」→ 选节点。DNS 已配好：`FINAL,PROXY,force-remote-dns` 让境外域名服务端解析，`dns-server` / `direct-dns-server` 用国内 DoH 让直连域名拿到国内 CDN（开 VPN 也能刷抖音），`stun-response-ip` 填真实出口 IP 避免 WebRTC 误报泄露。抖音 App 实际调用的 API/HTTPDNS/视频 CDN（`amemv.com`、`iesdouyin.com`、`bytedns.com`、`douyinvod.com`、`bytecdn.com` 等）已列入直连白名单；旧版只列 `douyin.com` / `snssdk.com` 时这些请求会经境外 VPS，表现为「开 VPN 刷不了抖音」，请重新导入最新版 `shadowrocket.conf`。

**Clash**：必须用 **mihomo 内核**（老 Clash 不支持 fake-ip，会静默回退系统 DNS），导入 `clash.yaml` 即用。

**所有客户端**：关掉浏览器/App 自带 DoH（Chrome/Edge 隐私设置、Firefox 网络设置、Safari 系统 DNS），否则绕过 fake-ip 把域名解析成国内 CDN IP。

**自测**：连上后跑 `dnsleaktest.com`(Extended) / `ipleak.net` / `browserleaks.com/webrtc`。只出现境外解析器正常，出现国内运营商 DNS 或真实 IP 就是有请求绕过代理。`proxy audit` 只看服务端侧；`proxy dnstest` 验三端订阅的 DNS 配置、DoH 端点、出口是否同源。但**客户端到底用了哪个 DNS，服务端测不到**，最终要你自己跑一次 dnsleaktest。判定 Google 地区拿出口国家做基准，别见 `google.com.hk` 就报送中。

---

## TikTok / Claude 与多账号

脚本只优化链路质量，账号安全一大半在脚本之外。服务端已做：出口 IP 稳定、一条线路一个出口、时间同步、独立凭据、服务端二次解析、订阅关 v6。改不了的硬伤：**机房 IP**（数据中心段权重天然低于住宅 IP）、无 PTR / 共享 IP 历史、客户端 DNS 泄露、浏览器指纹、账号行为。

唯一技术解是让最终出口不是机房 IP：有家宽/动态 IP 时放最外层。

```bash
proxy egress socks5://用户:密码@住宅机IP:1080   # 接上(会走隧道复测真实出口)
proxy egress                                   # 查看 + 实测
proxy egress off                               # 关闭
```

动态 IP 要配 DDNS；两跳延迟上升；上游挂了不自动回落直连（防暴露）；WARP 段同样被标机房。只对 **reality / ss2022 / anytls / tuic** 生效——hysteria2 由独立进程承载，不吃 xray/sing-box 的 outbounds，仍从本机 IP 直出。

### Claude / Anthropic 风控

没有任何脚本能保证不封号，能做的是把可控信号收拾干净。**最易触发封号是真实 IP 短暂暴露**（代理断几秒、大陆 IP 漏出）。**用配置模式就不用切全局。**

网传"Claude 分流域名清单"（除 `claude.ai`/`anthropic.com` 外还有 intercom 客服、datadog 监控、stripe 支付、sentry、sift 反欺诈、googleapis 推送等第三方域名）是给"只代理列名域名、其余默认直连"的配置用的——漏一个就从真实 IP 出去。本订阅反过来：`FINAL,PROXY,force-remote-dns` 是"除国内白名单外**全部**走代理"，这批域名一个都不用列就全在代理里。只有纯节点链接才需切全局兜底。

**别照抄清单里的 IP-CIDR 规则**（如 `IP-CIDR,34.8.0.0/16,PROXY`）：按官方 README 的 `no-resolve` 语义，域名请求撞到 IP 类规则会先向本地 DNS 查询判断 IP，正好把解析暴露给运营商；`又会让域名请求跳过该规则`，等于白写。靠兜底代理覆盖即可。**TikTok 域名不用单独列**：兜底全代理已把所有非白名单域名钉在同一出口、DNS 走境外。真正决定风控的是 SIM 卡地区 / GPS / 系统语言时区 / 出口 IP 是否机房段。

---

## 常见问题

- **升级后 Reality 连不上、HY2 能用** → 客户端没发 REALITY 要求的 X25519MLKEM768 key share。时间线（已实测）：Xray **v25.5.16** 起支持该混合密钥交换，**v26.9.8 起服务端强制要求**，不带就静默回退伪装站，客户端只见 `REALITY authentication failed`。按内核处理：xray 原生支持；**mihomo ≥ 1.19.10** 需 `reality-opts` 下写 `support-x25519mlkem768: true`（本脚本 `clash.yaml` 按服务端版本自动写）；sing-box 截至 1.14.4 不支持，见下条。按顺序试 `proxy upgrade --rollback` → `REALITY_FP=firefox proxy sub` → `REALITY_DEST=random` 重装 → 换端口 → 先用 HY2。
- **sing-box 内核连 REALITY 必然失败（`reality verification failed`）** → Xray ≥ 26.9.8 要求 ClientHello 带 X25519MLKEM768 key share，sing-box 的 uTLS 模板不带，上游 [SagerNet/sing-box#4520](https://github.com/SagerNet/sing-box/issues/4520) 至今未修（1.14.4 实测，换指纹/关 uTLS 都无效）。脚本把 `singbox.json` / `v2rayn-routed.json` 默认出口切到 HY2；要用 REALITY 就换 mihomo（`clash.yaml`）或 xray 内核（`v2rayn.txt`）。想让 sing-box 也用 REALITY，只能把服务端降到 **26.9.8 之前**（如 `XRAY_VERSION=26.6.27 bash /root/setup-proxy.sh install`），代价是放弃后续更新。
- **sing-box 会不会自动升最新版 / 升挂了怎么退** → 默认追官方最新版，官方 API 可达就装最新，不可达沿用本机版本，绝不降级。哈希取 GitHub Release 资产的 `digest`（`sha256:…`），不一致拒绝安装。换内核前先用新内核 `check` 现有配置，不通过就放弃升级、旧内核继续跑。出问题把 `/usr/local/bin/sing-box.prev` 改回 `sing-box` 再 `systemctl restart sing-box`。
- **开代理后国内网站打不开** → 小火箭 DNS 覆写留空或 `223.5.5.5`、全局路由选「配置」；v2rayN 域名解析策略改 `IPIfNonMatch`、路由模式选「绕过大陆」。
- **开 TUN 完全没网** → MTU 填 1500、关严格路由、管理员运行；`ping 1.1.1.1` 通=DNS 问题，不通=网卡/路由没起来。
- **v2rayN 导入配置后完全没反应** → 先确认「系统代理」开关开了（代理地址配好但开关关着，浏览器就走直连）；再看内核监听端口和配置里的入站端口是否一致。
- **连不上不知哪环** → `proxy diag` 生成脱敏报告（UUID/密码/token 已脱敏）。
- **`proxy` 提示 Permission denied** → `chmod +x /root/setup-proxy.sh`。
- **换端口连不上** → 云安全组跟着改（HY2 是 UDP，别只放行 TCP）。
- **想升级 hysteria2 / sing-box 内核** → `proxy upgrade` 只管 Xray；执行 `bash /root/setup-proxy.sh install`（幂等，不会重置凭据）即可按版本变量刷新其它内核。
- **客户端出现 IPv6 泄露 / 送中** → 确认没设 `ENABLE_IPV6=1`；设过就去掉后 `proxy sub` 重新生成订阅，三端开关会一起回到关闭状态。

---

## 开发与验证

`setup.sh` 是唯一脚本来源；`setup-proxy.sh`（仓库内和工作区外层）都是生成物。改动脚本后必须：

```bash
bash scripts/stamp-build-date.sh   # 构建日期对齐最近一次提交
bash scripts/sync-copies.sh        # 同步副本 + 重生成 setup.sh.sha256
cd test && bash run.sh             # 静态 + 沙箱行为回归
```

CI 会校验**仓库内**两份脚本（`setup.sh` / `setup-proxy.sh`）逐字节一致、哈希清单匹配、构建日期等于最近一次修改 `setup.sh` 的提交日期。工作区根目录那份副本不在 git 里，CI 看不到；本地用 `bash scripts/sync-copies.sh --check` 校验三份。变异测试（`bash test/mutation.sh`）在定时/手动触发时跑，专门验证回归套件不是假绿。

真机 E2E 只在带 `vps-smoke` label 的自托管 runner 上跑：机器上需先写好 `/etc/proxy-node-e2e-allowed`（内容 `proxy-node-e2e-ok`），工作流会注入 `PN_E2E_CONFIRM=1` 执行 `test/e2e-smoke.sh`。普通机器手动跑也必须同时满足 root + 标记文件 + 环境变量三道闸门，脚本会真的安装/启停服务，默认结束前 `proxy clean --all`（`PN_E2E_KEEP=1` 保留现场）。E2E 会先校验 checkout 哈希并设 `PN_NO_SELFUPDATE=1`，确保测的是当前提交而不是远端 main。回归套件（`test/run.sh`）本身仍只做静态 + 沙箱验证，绝不真装服务。

---

## 卸载

```bash
proxy clean          # 清服务与配置，保留 proxy 命令
proxy clean --all    # 连管理命令一起删
```

## License / 边界

[MIT](LICENSE)。真实 VPS 重装复验、客户端 dnsleaktest 实测、各内核版本启动回退只能在真机验证；本仓库回归是静态断言 + 沙箱抽函数，不宣称真机通过。
