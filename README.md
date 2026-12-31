# proxy-node

[![version](https://img.shields.io/github/v/release/smallji666/proxy-node?label=version&color=blue)](https://github.com/smallji666/proxy-node/releases/latest)
[![license](https://img.shields.io/github/license/smallji666/proxy-node)](LICENSE)

一条命令在 VPS 部署 **Reality / Hysteria2 / SS2022 / AnyTLS / TUIC v5**。自带向导、VPS 优化、UA 自适应订阅、加密备份、每日巡检与告警、安全自检。面向小内存 VPS + 小火箭 / v2rayN / Clash。

- 5 协议自由组合，幂等安装，多设备凭据可单独吊销
- 三端订阅自带 DNS 分流 + STUN/WebRTC 拦截 + 未列域名全代理
- 二进制 SHA-256 校验、证书指纹固定、systemd 沙箱、订阅 token 常量时间比较
- 本地生成、不向第三方上报、输入先清洗再落盘

不想读文档？[打开在线命令生成器](https://smallji666.github.io/proxy-node/)（GitHub Pages 网页，参数只在浏览器本地拼接；[源码](docs/index.html)）：点选协议和参数，直接吐出一条能粘到 SSH 的命令（含端口范围、字符白名单、端口跳跃上下界与 TCP/UDP 端口及跳跃区间重叠的即时校验）。与主流高星项目的能力对标见 [docs/COMPARISON.md](docs/COMPARISON.md)，维护不变量见 [AGENTS.md](AGENTS.md)。

装完敲 `proxy` 就是这个界面（按 `menu()` 里的真实文案绘制，不是真机截图）：

<img src="docs/menu-preview.svg" alt="proxy-node 管理菜单" width="680">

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

上面的一键命令从可变的 `raw/main` 下载，属首次安装 TOFU：README 内嵌哈希与脚本同通道，只能发现下载损坏或镜像缓存滞后，**防不了仓库本身被替换**。想走独立下载路径 + 清单校验 + 不可变版本，用 GitHub Release 附件（CI 在每个不可变 tag 全绿后自动发布 `setup.sh` 和 `setup.sh.sha256`）：

d=$(mktemp -d)&&cd "$d"&&curl -fsSLO https://github.com/smallji666/proxy-node/releases/latest/download/setup.sh&&curl -fsSLO https://github.com/smallji666/proxy-node/releases/latest/download/setup.sh.sha256&&sha256sum -c setup.sh.sha256&&install -m755 setup.sh /root/setup-proxy.sh&&cd /root&&rm -rf "$d"&&bash /root/setup-proxy.sh

也可按不可变 tag 固定版本下载：`https://raw.githubusercontent.com/smallji666/proxy-node/v1.1.0/setup.sh`。Release 正文同样写有脚本 SHA-256；要防维护者账号本身被替换，再配 `PN_UPDATE_PUBKEY`（本地公钥文件或 `https://` 地址）启用 GPG 验签。仓库内脚本当前哈希如下：

脚本 SHA-256：`cf5a4ae580ac1a37ed5db4921b5b0b14080f6d41934c5f642cfd905e004fb0e0`（与 `setup.sh.sha256` 一致，由 `scripts/sync-copies.sh` 自动更新）

向导可多选（`1 3` / `1,2,5`），回车默认 `Reality+Hysteria2`；跳过向导：`PROTOCOLS=reality,hy2 bash /root/setup-proxy.sh install`。装完信息在 `/root/proxy-info.txt`。

当前 **v1.1.0**。`proxy update` 不只比版本号，还比对脚本 SHA-256：清单可用时必须与仓库里的 `setup.sh.sha256` 一致才替换；官方 raw 拿不到时清单走两个镜像交叉核对。默认严格模式，官方和镜像都拿不到可信清单就拒绝更新（`PN_STRICT_UPDATE=0` 才退回“仅按下载物自证”，不建议）。自建源 / fork 可用 `scripts/sign-release.sh` 生成 `setup.sh.asc` 与 `setup.sh.sha256.asc`，用户配 `PN_UPDATE_PUBKEY=/path/to/pubkey.asc` 或 `https://.../pubkey.asc` 后启用 GPG 验签。

> 装过 2026-12-19 之前旧历史版本（v1.0–v1.4）的机器：旧代码只比版本号，或认为远端重置后的 v1.0 不比本地新（不降级），`proxy update` 会直接跳过，旧版也没有 `--force`，**必须重跑一次上面的安装命令**；`proxy update --force` 只给已拿到新版、想强制重写的人用。

---

## 管理命令

```bash
proxy                         # 交互菜单（7 个分类，二级菜单）
proxy update / update install # 更新脚本 + 刷新单元 + 重新生成订阅 / 更新后立即重装
proxy update --force          # 强制重写(仅新版可用; 老机器重跑安装命令)
proxy update rollback         # 回滚上一版
proxy version / info / status [--json]
proxy inspect [--json|--prom] # 每日巡检: 服务/证书到期/IP 变化/内核指纹, 告警推 PN_WEBHOOK
proxy wizard / optimize / timezone
proxy sub                     # 重新生成订阅
proxy sub --rotate            # 换掉订阅 token（链接泄露时用，旧链接立即失效，节点凭据不变）
proxy name <新名字>            # 改节点名, 只动显示名, 凭据不变
proxy rule [list|check|add|rm|update|geosite]  # 国内直连名单
proxy proto [list|add <协议>|rm <协议>]  # 协议增量管理(不重置凭据)
proxy traffic                 # 实时流量统计(只读)
proxy restart / logs [xray|hy2|sb|hop]
proxy audit [--dnsbl] / dnstest / speed / selftest / diag
proxy egress [socks5://…|off] # 上游出口(住宅 IP)
proxy verify [--fix]          # 安全自检
proxy user [list|add|link|rm|expire <名字> <+天数|YYYY-MM-DD|off>] / reset
proxy backup [--encrypt] / restore <文件>  # .enc 自动解密; 口令 PN_BACKUP_PASS
proxy install --clean / clean [--all]
proxy upgrade [xray] [latest|版本号] / upgrade --rollback  # 只升级 Xray
proxy upgrade hy2 [版本] / upgrade singbox [版本]  # 走 install 幂等重装, 追最新或固定版本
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
| `ENABLE_OBFS` / `HY2_HOP` | `0` / 空 | HY2 混淆 / 端口跳跃如 `20000-30000`（需 1-65535 且起点<终点；若覆盖 SS2022/TUIC 的 UDP 端口会拒绝安装，防 REDIRECT 劫持） |
| `ENABLE_IPV6` | `0` | 设为 `1` 时三端订阅放行 IPv6（仍 v4 优先）；默认关闭防 AAAA 绕过 |
| `HY2_BW_UP` / `HY2_BW_DOWN` | 空 | Brutal 带宽 Mbps，空=默认 BBR |
| `DEFAULT_NODE` | `reality` | 订阅默认节点 `reality`(稳)/`hy2`(快) |
| `XRAY_VERSION` | `latest` | 用官方 `.dgst` 校验，可设具体版本固定 |
| `HY2_VERSION` | `latest` | 用官方 `hashes.txt` 校验 |
| `SB_VERSION` | `latest` | 追官方最新版（用 GitHub Release 的 asset `digest` 校验）；换内核前先用新内核 `check` 现有配置，不通过就不换（旧内核继续跑，`.prev` 可回滚） |
| `SUB_HTTP` / `SUB_PORT` / `SUB_BIND` | `0`/随机/`127.0.0.1` | 订阅 HTTP 服务 |
| `EGRESS_URL` | 空 | 上游出口，也可 `proxy egress` 设置 |
| `PN_STRICT_UPDATE` | `1` | `1` = 拿不到 `setup.sh.sha256` 清单就拒绝自更新；`0` 才退回“仅按下载物自证”的宽松模式（不建议） |
| `DYNAMIC_SUB` | `0` | `1` = 动态订阅，按请求 Host 渲染节点地址（DDNS/换 IP 免重发订阅） |
| `SUB_HOST` | 空 | 固定对外域名；配了只认这个 Host，防 token 被拿去拼出指向别处的订阅 |
| `PN_UPDATE_PUBKEY` | 空 | 指向你信任的公钥文件或 `https://` 地址，启用 detached GPG 签名校验（需本机有 `gpg`） |
| `PN_WEBHOOK` / `PN_METRICS` | 空 / `0` | 巡检告警推送（`tg:<token>:<chat_id>` / `wecom:<key>` / 自定义 URL）；`1` 时写 `<token>/metrics.txt` Prometheus 指标 |
| `PN_BACKUP_PASS` / `PN_BACKUP_ENCRYPT` / `PN_AUTO_EXPIRE` | 空 / `0` / `0` | 加密备份口令与开关（`backup --encrypt`）；`1` 时巡检自动吊销到期设备 |
| `HY2_INSECURE` / `ALLOW_UNVERIFIED_BIN` / `PN_NO_SELFUPDATE` | `0` | 调试/特殊场景 |
| `ASSUME_YES` | `0` | `1` = 全程不询问（自动化部署用；已有凭据仍复用，不会重置） |
| `PN_AUTO_RULES` | `1` | `0` = 安装时不拉远程直连名单，只用内置清单 |
| `SB_RULESET` | `1` | `0` = sing-box 订阅不生成 `rule_set`（客户端完全不能联网时用） |
| `SUB_SLIM` | `0` | `1` = sing-box 订阅只留 `rule_set`、不逐条列域名（264KB → 3.7KB）；必须与 `SB_RULESET` 同时开，否则自动忽略 |

```bash
VLESS_PORT=8443 HY2_PORT=8443 ENABLE_OBFS=1 HY2_HOP=20000-30000 bash /root/setup-proxy.sh install
REALITY_DEST=www.samsung.com bash /root/setup-proxy.sh install
```

**伪装站**从内置池随机挑（都是大站、不套 CF、国内可直连）。重装默认复用当前站，避免已发出去的客户端链接集体失效；只有 `proxy dest` 显式操作才换。换站会重签证书、重算指纹、重写全部订阅，成功后**所有客户端必须重新导入**。SNI 一行必须与客户端一字不差，抄错表现为握手失败。

---

## 国内直连名单

三端订阅共用同一份域名清单（内置 + 用户 + 远程去重）。国内域名走 DIRECT 用国内 DNS，境外走代理远端解析——这是“国内站显示国内、国外站显示国外”的关键。

| 来源 | 条数 | 说明 |
|---|---|---|
| 内置 | 243 + 65 关键词 | 人工精选，按电商/视频/CDN 分组，永远可用 |
| 远程 | 8200+ | 安装时自动同步 geosite 全量快照（递归展开 include），失败只告警不阻断安装 |
| 用户 | 自定 | `proxy rule add`，优先级最高，不会被覆盖 |

```bash
proxy rule                    # 看当前生效的域名（终端只显示前 80 条，管道输出不截断）
proxy rule check              # 检查格式
proxy rule add taobao.com     # 加域名
proxy rule rm  taobao.com     # 移除
proxy rule update             # 更新远程名单
proxy rule geosite            # 从 v2fly/domain-list-community 实时同步（递归展开 include）
```

`proxy rule add/rm` 改完会自动重新生成订阅并提示，不用重装（也可手动 `proxy sub`）。用户名单 `/etc/proxy-node/user-direct.txt`（一行一域名，`#` 注释）。远程名单官方源优先，镜像需两个哈希一致才采用；不想安装时联网同步用 `PN_AUTO_RULES=0`。只收 100% 境内域名——一个境外域名混进来，它的 DNS 就走国内明文。**资源域名要单独收**：主域名进了名单、图片 CDN 没进，表现是页面能开、图片转圈。

---

## 订阅文件

输出到 `/var/www/proxy-sub/<随机token>/`：

```
v2rayn.txt / -safe.txt      v2rayN 首选：纯节点链接 + Xray 内核（REALITY TCP 443，最稳）
shadowrocket.conf           iOS 小火箭，直连域名国内 DNS + 境外域名远端解析，FINAL 全代理兜底，导入即用（首选）
clash.yaml                  Clash/mihomo / FlClash ≥ 0.9.6，fake-ip + 国内分流；需 mihomo ≥ 1.19.10
singbox.json / -compat.json sing-box 1.13+ / 1.12（格式在 1.11~1.14 连改三次）
v2rayn-routed.json          v2rayN 备选：sing-box 自定义配置，自带 DNS 分流但见下方限制
base64.txt / links.txt      通用订阅 / 原始链接
client-guide.md             客户端配置指南
```

`SUB_HTTP=1` 起静态服务，默认只监听 `127.0.0.1`，只响应 `/<token>/<白名单文件名>`，其余 404（连续失败触发 429 限流防 token 枚举）。手机取订阅先建 SSH 隧道。客户端可只填一个 `/<token>/sub` 地址：服务端按 User-Agent 自动返回对应格式（也支持 `?format=clash.yaml` 覆盖），小火箭返回节点并附 `X-Proxy-Node-Config` 头提示另导配置。

**纯节点链接**（`base64`/`links`/`v2rayn*.txt`）不含 DNS 字段，需客户端自己配分流；要开箱即用的防泄露用 `shadowrocket.conf` / `clash.yaml` / `singbox.json`。

**v2rayN 的默认出口**：服务端 Xray ≥ 26.9.8 时 sing-box 的 REALITY 客户端连不上（`sing-box#4520`，见 FAQ），所以 `singbox.json` / `v2rayn-routed.json` 把默认出口设为 HY2。**注意 HY2 走 UDP 443，部分国内线路 QoS 严重**；实测纯 vless 链接 + Xray + REALITY（TCP 443）稳定性明显更好，所以 v2rayN 首选原生链接。

---

## 进阶用法

**动态订阅（DDNS / 换 IP 免重发）**

```bash
DYNAMIC_SUB=1 SUB_HOST=node.example.com proxy sub
```

订阅服务在响应时按请求 Host 渲染节点地址，改 IP 只改 DNS，不用动客户端。默认关闭；配了 `SUB_HOST` 就只认该域名，别人拿到 token 也拼不出指向任意地址的订阅；SSH 隧道用 `127.0.0.1` 取订阅拿到的是原始静态文件。

**协议增量管理**

```bash
proxy proto list              # 看当前组合与可选协议
proxy proto add tuic          # 只加 TUIC，其余不动
proxy proto rm hy2            # 只停 HY2，其余不动
```

`PROTOCOLS=... install` 是最终状态语义（少写会停掉对应服务）；`proxy proto` 从 state 读当前组合再改，复用幂等流程，凭据和端口不变，最后一个协议不能删。

**实时流量**

```bash
proxy traffic                 # 各协议下行/上行/连接数，只读
```

从 systemd 的 IO 计数与 `ss` 连接数取数，零依赖；是趋势指示，不是计费级精确值。

---

## 客户端配置

“送中” = Google 把你当中国大陆用户。根因是**客户端先在本地解析域名**：系统 DNS 拿到国内 CDN IP → 代理只能连那个 IP。服务端已从 ClientHello 捞回域名自己重解析（REALITY `sniffing`+`destOverride`、HY2 `sniff`+`rewriteDomain`、sing-box route sniff），这层不需客户端配合。订阅再做远端解析（Clash 用 `enhanced-mode: fake-ip` 拿 `198.18.x.x` 假地址；sing-box 用 `dns.final: remote` 让真域名原样送服务端），默认**关 IPv6 防 AAAA 绕过**。双栈 VPS / 客户端确认无 v6 直连风险时可用 `ENABLE_IPV6=1` 放行（三端仍保持 v4 优先），`proxy sub` 重新生成订阅即可生效。

**v2rayN（首选原生链接）**：导入 `v2rayn.txt` 里的 `vless://` 链接 → 自动用 Xray 内核、端口 10808、REALITY 走 TCP 443，最稳。原生链接不带 DNS 字段，务必手动配：路由模式选「绕过大陆」（不要全局）、路由域名解析策略选 `IPIfNonMatch`（不要 `AsIs`）、代理目标解析策略保持 `Default`（改成 `UseIP`/`UseIPv4` 就是送中）、TUN 的 MTU 填 1500 并关严格路由。**最后到「设置 → 参数设置」确认系统代理已启用**——代理地址配好但开关没开，浏览器仍走直连，表现就是“完全没反应”。

`v2rayn-routed.json`（备选）用 sing-box 自定义配置，自带 DNS 分流和 STUN 拦截，但实测该内核实例偶发监听器关闭（进程活着端口却 `CLOSED`），且 HY2 的 UDP 易被 QoS。如果要用它：配置里的入站端口固定 10808（v2rayN 不改自定义配置的端口，只按全局端口检测）；改过 v2rayN 本地端口就把配置里的 10808 同步改掉。

**小火箭**：导入 `base64.txt`（节点）→ `shadowrocket.conf`（长按「使用配置」）→ 首页「全局路由」选「配置」→ 选节点。DNS 已配好：`FINAL,PROXY,force-remote-dns` 让境外域名服务端解析，`dns-server` / `direct-dns-server` 用国内 DoH 让直连域名拿到国内 CDN（开 VPN 也能刷抖音），`stun-response-ip` 填真实出口 IP 避免 WebRTC 误报泄露。抖音 App 实际调用的 API/HTTPDNS/视频 CDN（`amemv.com`、`iesdouyin.com`、`bytedns.com`、`douyinvod.com`、`bytecdn.com` 等）已列入直连白名单；旧版只列 `douyin.com` / `snssdk.com` 时这些请求会经境外 VPS，表现为「开 VPN 刷不了抖音」，请重新导入最新版 `shadowrocket.conf`。

**Clash**：用 **mihomo ≥ 1.19.10**，或用 **FlClash ≥ 0.9.6**（内核已换成 Concord，实测 `concord -t` 校验本脚本生成的 `clash.yaml` 零告警）；老 Clash / Clash Premium 虽支持 fake-ip，但不支持 VLESS + REALITY（更不支持 X25519MLKEM768），导入后节点握手失败。导入 `clash.yaml` 即用。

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

动态 IP 要配 DDNS；两跳延迟上升；上游挂了不自动回落直连（防暴露）；WARP 段同样被标机房。对 **reality / hy2 / ss2022 / anytls / tuic** 全部生效：HY2 服务端官方支持 `socks5`/`http` 出站，已与其余协议一起接上游（HTTP 上游不支持 UDP，建议用 `socks5://`；内核过旧会自动退回直连并告警）。

### Claude / Anthropic 风控

没有任何脚本能保证不封号，能做的是把可控信号收拾干净。**最易触发封号是真实 IP 短暂暴露**（代理断几秒、大陆 IP 漏出）。**用配置模式就不用切全局。**

网传“Claude 分流域名清单”（除 `claude.ai`/`anthropic.com` 外还有 intercom 客服、datadog 监控、stripe 支付、sentry、sift 反欺诈、googleapis 推送等第三方域名）是给“只代理列名域名、其余默认直连”的配置用的——漏一个就从真实 IP 出去。本订阅反过来：`FINAL,PROXY,force-remote-dns` 是“除国内白名单外**全部**走代理”，这批域名一个都不用列就全在代理里。只有纯节点链接才需切全局兜底。

**别照抄清单里的 IP-CIDR 规则**（如 `IP-CIDR,34.8.0.0/16,PROXY`）：按官方 README 的 `no-resolve` 语义，域名请求撞到 IP 类规则会先向本地 DNS 查询判断 IP，正好把解析暴露给运营商；又会让域名请求跳过该规则，等于白写。靠兜底代理覆盖即可。**TikTok 域名不用单独列**：兜底全代理已把所有非白名单域名钉在同一出口、DNS 走境外。真正决定风控的是 SIM 卡地区 / GPS / 系统语言时区 / 出口 IP 是否机房段。

---

## 常见问题

- **升级后 Reality 连不上、HY2 能用** → 客户端没发 REALITY 要求的 X25519MLKEM768 key share。时间线（已实测）：Xray **v25.5.16** 起支持该混合密钥交换，**v26.9.8 起服务端强制要求**，不带就静默回退伪装站，客户端只见 `REALITY authentication failed`。按内核处理：xray 原生支持；**mihomo ≥ 1.19.10** 需 `reality-opts` 下写 `support-x25519mlkem768: true`（本脚本 `clash.yaml` 按服务端版本自动写）；sing-box 截至 1.14.4 不支持，见下条。按顺序试 `proxy upgrade --rollback` → `REALITY_FP=firefox proxy sub` → `REALITY_DEST=random` 重装 → 换端口 → 先用 HY2。
- **sing-box 内核连 REALITY 必然失败（`reality verification failed`）** → Xray ≥ 26.9.8 要求 ClientHello 带 X25519MLKEM768 key share，sing-box 的 uTLS 模板不带，上游 [SagerNet/sing-box#4520](https://github.com/SagerNet/sing-box/issues/4520) 至今未修（1.14.4 实测，换指纹/关 uTLS 都无效）。脚本把 `singbox.json` / `v2rayn-routed.json` 默认出口切到 HY2；要用 REALITY 就换 mihomo / FlClash（`clash.yaml`）或 xray 内核（`v2rayn.txt`）。想让 sing-box 也用 REALITY，只能把服务端降到 **26.9.8 之前**（如 `XRAY_VERSION=26.6.27 bash /root/setup-proxy.sh install`），代价是放弃后续更新。
- **sing-box 会不会自动升最新版 / 升挂了怎么退** → 默认追官方最新版，官方 API 可达就装最新，不可达沿用本机版本，绝不降级。哈希取 GitHub Release 资产的 `digest`（`sha256:…`），不一致拒绝安装。换内核前先用新内核 `check` 现有配置，不通过就放弃升级、旧内核继续跑。出问题把 `/usr/local/bin/sing-box.prev` 改回 `sing-box` 再 `systemctl restart sing-box`。
- **开代理后国内网站打不开** → 小火箭 DNS 覆写留空或 `223.5.5.5`、全局路由选「配置」；v2rayN 域名解析策略改 `IPIfNonMatch`、路由模式选「绕过大陆」。
- **开 TUN 完全没网** → MTU 填 1500、关严格路由、管理员运行；`ping 1.1.1.1` 通=DNS 问题，不通=网卡/路由没起来。
- **v2rayN 导入配置后完全没反应** → 先确认「系统代理」开关开了（代理地址配好但开关关着，浏览器就走直连）；再看内核监听端口和配置里的入站端口是否一致。
- **连不上不知哪环** → `proxy diag` 生成脱敏报告（UUID/密码/token 已脱敏）。
- **`proxy` 提示 Permission denied** → `chmod +x /root/setup-proxy.sh`。
- **换端口连不上** → 云安全组跟着改（HY2 是 UDP，别只放行 TCP）。
- **想升级 hysteria2 / sing-box 内核** → `proxy upgrade hy2` / `proxy upgrade singbox`（等价于 `bash /root/setup-proxy.sh install`，幂等、不会重置凭据；不带版本追最新版，带版本如 `proxy upgrade hy2 2.13.0` 固定到该版本）；只想升 Xray 用 `proxy upgrade`。
- **客户端出现 IPv6 泄露 / 送中** → 确认没设 `ENABLE_IPV6=1`；设过就去掉后 `proxy sub` 重新生成订阅，三端开关会一起回到关闭状态。

---

## 开发与验证

`setup.sh` 是唯一脚本来源；仓库内的 `setup-proxy.sh` 是 `scripts/sync-copies.sh` 生成的同字节副本（仓库外一级的本地副本仅在你已存在它或设 `PN_SYNC_OUTER=1` 时顺带同步/检查）。改动脚本后必须：

```bash
bash scripts/stamp-build-date.sh   # 构建日期对齐最近一次提交(提交前也可直接设当天)
bash scripts/sync-copies.sh        # 同步仓库副本 + 重生成 setup.sh.sha256 + 更新 README 哈希
bash test/run.sh                   # 静态 + 沙箱行为回归
```

CI 校验两份脚本逐字节一致、哈希清单匹配、构建日期对齐、shellcheck `-S warning` 零告警，并校验 shellcheck 压缩包固定 SHA-256（`actions/checkout` 按 commit SHA 钉死，由 Dependabot 每周跟进）。**版本规则：每次改 `setup.sh` 发布都把 `SCRIPT_VERSION` 递增（如 `1.0.1`）并同步 README 当前版本与 docs badge，打对应不可变 tag `vX.Y.Z`（tag 名必须与版本号一致，CI 强制核对），不再覆盖旧 tag。** tag push 后 CI 跑完全量检查（含变异测试）会自动创建/更新 GitHub Release（钉在 tag 提交，附 `setup.sh` 和 `setup.sh.sha256`）。

真机 E2E 只在带 `vps-smoke` label 的自托管 runner 上**手动触发**（runner 未常驻时不设定时；需 root + 标记文件 + 环境变量三道闸门）；也可直接在任何**一次性 VPS** 上跑（不依赖 GitHub runner）：

```bash
printf 'proxy-node-e2e-ok\n' > /etc/proxy-node-e2e-allowed && PN_E2E_CONFIRM=1 bash test/e2e-smoke.sh
```

E2E 会真装五协议并验证：服务自启、五协议真实客户端回环握手与转发（`selftest` 5/5 通且 0 跳过）、`verify`/`dnstest`、端口跳跃规则落地与重叠区间拦截、`SUB_HTTP` 白名单 200 与越权 404、`proto` 增删、备份；默认收尾 `clean --all`（设 `PN_E2E_KEEP=1` 保留现场）。普通回归套件只做静态 + 沙箱验证，不真装服务。

---

## 卸载

```bash
proxy clean          # 清服务与配置，保留 proxy 命令
proxy clean --all    # 连管理命令一起删
```

## License / 边界

[MIT](LICENSE)。真实 VPS 重装复验、客户端 dnsleaktest 实测、各内核版本启动回退只能在真机验证；本仓库回归是静态断言 + 沙箱抽函数，不宣称真机通过。
