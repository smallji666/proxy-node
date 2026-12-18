# proxy-node

[![version](https://img.shields.io/github/v/release/smallji666/proxy-node?label=version&color=blue)](https://github.com/smallji666/proxy-node/releases/latest)
[![license](https://img.shields.io/github/license/smallji666/proxy-node)](LICENSE)

一条命令在 VPS 部署 **Reality / Hysteria2 / SS2022 / AnyTLS / TUIC v5**。自带向导、VPS 优化、订阅生成、安全自检。面向小内存 VPS + 小火箭 / v2rayN / Clash。

- 5 协议自由组合，幂等安装，多设备凭据可单独吊销
- 三端订阅自带 DNS 分流 + STUN/WebRTC 拦截 + 未列域名全代理
- 二进制 SHA-256 校验、证书指纹固定、systemd 沙箱、订阅 token 常量时间比较
- 本地生成、不向第三方上报、输入先清洗再落盘

不想读文档？[打开命令生成器](docs/index.html)：点选协议和参数，直接吐出一条能粘到 SSH 的命令（含端口范围、字符白名单与 TCP/UDP 端口冲突的即时校验）。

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

向导可多选（`1 3` / `1,2,5`），回车默认 `Reality+Hysteria2`；跳过向导：`PROTOCOLS=reality,hy2 bash /root/setup-proxy.sh install`。装完信息在 `/root/proxy-info.txt`。

当前 **v1.0**。`proxy update` 不只比版本号，还比对脚本 SHA-256：清单可用时必须与仓库里的 `setup.sh.sha256` 一致才替换；官方 raw 拿不到时清单也会走两个镜像交叉核对。默认就是严格模式，官方和镜像都拿不到可信清单就拒绝更新；`PN_STRICT_UPDATE=0` 才退回"仅按下载物自证"的宽松模式（不建议）。

> 2026-11-29 之前装的机器，那份脚本只会比版本号，会一直说"已是最新"却什么也不换。这种机器**必须重跑一次上面的安装命令**，之后 `proxy update` 才正常。`proxy update --force` 只给已经拿到新版、想强制重写一遍的人用，老脚本不认这个参数。判断新旧看 `proxy version` 的版本号；构建日期只是发布元数据（CI 会校对），不是用户判据。

自更新不再只靠下载物自证：清单可用时必须与 `setup.sh.sha256` 一致；官方 raw 不可达时清单走镜像交叉核对，默认严格拒绝"三处都拿不到清单"的更新。哈希清单与脚本同仓库同主机，防的是单镜像投毒/局部劫持，不防仓库本身被攻陷。第二道锚是 detached 签名：官方公开仓库**目前不发布 `setup.sh.asc`**，自建源 / fork 可用 `scripts/sign-release.sh` 签名并分发公钥，用户配 `PN_UPDATE_PUBKEY=/path/to/pubkey.asc` 后才会验签。

---

## 管理命令

```bash
proxy                         # 交互菜单
proxy update / update install # 更新脚本 + 刷新单元 + 重新生成订阅 / 更新后立即重装
proxy update --force          # 强制重写(仅新版可用; 老机器重跑安装命令)
proxy update rollback         # 回滚上一版
proxy version / info / status
proxy wizard / optimize / timezone
proxy sub                     # 重新生成订阅
proxy sub --rotate            # 换掉订阅 token（链接泄露时用，旧链接立即失效，节点凭据不变）
proxy name <新名字>            # 改节点名(菜单里的 n), 只动显示名, 凭据不变
proxy rule [list|check|add|rm|update|geosite]  # 国内直连名单
proxy proto [list|add <协议>|rm <协议>]  # 协议增量管理(不重置凭据)
proxy traffic               # 实时流量统计(只读)
proxy restart / logs [hy2]
proxy audit [--dnsbl] / dnstest / speed / selftest / diag
proxy egress [socks5://…|off] # 上游出口(住宅 IP)
proxy verify [--fix]          # 安全自检
proxy user [list|add|link|rm] / reset / backup / restore <文件>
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
| `ENABLE_OBFS` / `HY2_HOP` | `0` / 空 | HY2 混淆 / 端口跳跃如 `20000-30000` |
| `ENABLE_IPV6` | `0` | 设为 `1` 时三端订阅放行 IPv6（仍 v4 优先）；默认关闭防 AAAA 绕过 |
| `HY2_BW_UP` / `HY2_BW_DOWN` | 空 | Brutal 带宽 Mbps，空=默认 BBR |
| `DEFAULT_NODE` | `reality` | 订阅默认节点 `reality`(稳)/`hy2`(快) |
| `XRAY_VERSION` | `latest` | 用官方 `.dgst` 校验，可设具体版本固定 |
| `HY2_VERSION` | `latest` | 用官方 `hashes.txt` 校验 |
| `SB_VERSION` | `latest` | 追官方最新版（用 GitHub Release 的 asset `digest` 校验）；换内核前先用新内核 `check` 现有配置，不通过就不换（旧内核继续跑，`.prev` 可回滚） |
| `SUB_HTTP` / `SUB_PORT` / `SUB_BIND` | `0`/随机/`127.0.0.1` | 订阅 HTTP 服务 |
| `EGRESS_URL` | 空 | 上游出口，也可 `proxy egress` 设置 |
| `PN_STRICT_UPDATE` | `1` | `1` = 拿不到 `setup.sh.sha256` 清单就拒绝自更新；`0` 才退回"仅按下载物自证"的宽松模式（不建议） |
| `DYNAMIC_SUB` | `0` | `1` = 动态订阅，按请求 Host 渲染节点地址（DDNS/换 IP 免重发订阅） |
| `SUB_HOST` | 空 | 固定对外域名；配了只认这个 Host，防 token 被拿去拼出指向别处的订阅 |
| `PN_UPDATE_PUBKEY` | 空 | 指向你信任的公钥文件，启用 detached GPG 签名校验（需本机有 `gpg`） |
| `HY2_INSECURE` / `ALLOW_UNVERIFIED_BIN` / `PN_NO_SELFUPDATE` | `0` | 调试/特殊场景 |
| `ASSUME_YES` | `0` | `1` = 全程不询问（自动化部署用；已有凭据仍复用，不会重置） |
| `PN_AUTO_RULES` | `1` | `0` = 安装时不拉远程直连名单，只用内置清单 |
| `SB_RULESET` | `1` | `0` = sing-box 订阅不生成 `rule_set`（客户端完全不能联网时用） |
| `SUB_SLIM` | `0` | `1` = sing-box 订阅只留 `rule_set`、不逐条列域名（264KB → 3.7KB）；必须与 `SB_RULESET` 同时开，否则自动忽略 |

```bash
VLESS_PORT=8443 HY2_PORT=8443 ENABLE_OBFS=1 HY2_HOP=20000-30000 bash /root/setup-proxy.sh install
REALITY_DEST=www.samsung.com bash /root/setup-proxy.sh install
```

**伪装站**从内置池随机挑（都是大站、不套 CF、国内可直连）。重装默认复用当前站，避免已发出去的客户端链接集体失效；只有 `proxy dest` 显式操作才换。换站会重签证书、重算指纹、重写全部订阅，成功后**所有客户端必须重新导入**。唯一例外：复用前复查 TLS 1.3，不达标的旧站（如 `www.bing.com`）会告警并重挑——留着它 REALITY 本来就不通。SNI 一行必须与客户端一字不差，抄错表现为握手失败。

---

## 本版修复

- **`proxy proto add/rm` 真的生效了**。旧版只 `export PROTOCOLS` 而没同步 `_RAW_PROTOCOLS`，`cmd_install` 一进来 `load_state` 就把组合盖回 state 旧值——命令报成功、退出码 0，协议组合一个都没变。已修复并补行为回归（"新组合不被 state 旧值盖回" + "拒绝移除最后一个协议"）。
- **隧道探测 JSON 转义**。`tunnel_config_json` 对 `DEST`/`PUB`/`SID` 自行转义引号与反斜杠，state.env 被手改坏也不会写出非法 JSON。
- **测试抽取库改为 heredoc 感知**。`setup.sh` 有 6 个函数的 heredoc 正文自带顶格 `}`，旧的"顶格 `}` 即函数结束"会截断函数；现在显式跳过 heredoc 正文，回归套件逐函数校验抽到了函数尾。`test/run.sh` 的 harness 与 `scripts/e2e-render.sh` 也改用同一份抽取库（顺手清掉 e2e-render 里一个已删除的旧函数名）。
- **shellcheck 闸门扩到全部脚本**：CI 与本地回归套件现在检查 `setup.sh`、`setup-proxy.sh`、`test/*.sh`、`test/lib/*.sh`、`scripts/*.sh`，零 warning。
- **真机 E2E 覆盖全协议**：从 `reality,hy2` 扩到 5 协议全开（含 sing-box 的 `ss2022`/`anytls`/`tuic`），并真跑一遍 `proxy proto rm/add` 往返。
- 文档：`PN_STRICT_UPDATE` 默认值更正为 `1`（与代码和正文"默认就是严格模式"一致）。

## 直连清单与订阅能力

### 国内直连清单补齐（243 → 8200+）

三件事一起改的：

1. **`proxy rule geosite` 递归展开 `include:category-*`**。旧实现把 include 一律丢掉，只拿到 1700 条内联域名；展开后 8200+ 条。
2. **安装时自动同步**远程全量快照，装完即完整覆盖，不用用户知道有这条命令。失败不阻断安装。
3. **远程清单产出真实增量**。之前 `cn-direct.txt` 和内置清单完全一致（diff 只差单段 `cn`），`proxy rule update` 拉下来新增为 0——通道建好了但里面没货。

配套的性能修复：`load_cn_direct` 的去重从 O(n²) 子串匹配换成关联数组。243 条时无感，8000 条会让渲染卡几十秒。

### 交互输入支持行编辑

向导里的输入框现在支持方向键、`Home`/`End`、`Ctrl+A`/`Ctrl+W`/`Ctrl+U`/`Ctrl+K`。以前按方向键会把 `^[[D` 这类转义序列原样写进变量——用户以为删掉了，其实塞进了一个不可见字符。

### sing-box 客户端补上长尾直连

三端里只有 sing-box 是"裸奔"的：小火箭有 `GEOIP,CN`、Clash 有 `GEOIP,CN` + `geosite:cn` 的 DNS 策略，而 sing-box 只有那份显式域名清单——清单外的中型国内站会被送进 `final`（代理），慢且属地显示境外。

现在路由里补了两个 remote rule_set：

```json
"rule_set": [
  { "tag": "cn-domain", "type": "remote", "format": "binary",
    "url": "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs",
    "download_detour": "hy2-out", "update_interval": "7d" },
  { "tag": "cn-ip", ... "geoip-cn.srs" ... }
]
```

关键在 `download_detour`：rule_set 是**客户端启动时**下载的，直连 GitHub 在国内基本不通，拉不到不是"降级运行"而是 sing-box 直接起不来。绑到默认出口后，只要节点本身能用就一定能拉到。

不想用（比如客户端完全不能联网）：`SB_RULESET=0 proxy sub`。

### 8k 清单带来的性能回归，一并修了

清单从 243 条涨到 8200 条后，原来不显眼的写法变成了瓶颈，实测并修复：

| 位置 | 修前 | 修后 |
|---|---|---|
| sing-box 域名数组（O(n²) 字符串拼接） | 5.3s | 0.2s |
| 单次订阅生成（`load_cn_direct` 被调 4 次） | 约 6s | 1.7s |
| 小火箭 / Clash / sing-box 渲染 | 1.8 / 1.8 / 7.0s | 0.19 / 0.24 / 0.23s |

`proxy rule list` 在终端里也只显示前 80 条了（管道输出不截断，`| grep` 照样拿全量）。

### Clash 订阅从 1.1MB 瘦到 36KB

远程清单是全量快照，旧写法把它逐条列进了 `clash.yaml` 的 `nameserver-policy` 和 `rules`——8200 行，1.1MB。但同一份配置里本来就有 `GEOSITE,cn` 和 `geosite:cn,private` 覆盖**同一批域名**（远程清单就是 `geosite:cn` 的离线快照），等于同一件事做了两遍。

现在只有**内置清单 + 用户自己加的域名**逐条写进 Clash 配置，远程全量交给 geosite 规则。覆盖范围不变，`clash.yaml` 从 1.1MB 降到 36KB，手机每次订阅刷新少下 1MB。

小火箭没有 geosite 概念、sing-box 要保留 `SB_RULESET=0` 时的兜底，这两端仍然逐条列全量（282KB / 264KB），有意的取舍。

真想让 sing-box 也瘦：`SUB_SLIM=1 proxy sub`，只留 `rule_set`，264KB → 3.7KB。代价是配置完全依赖客户端启动时下载规则集，所以它强制要求 `SB_RULESET` 开着——两个都关会变成「既没有规则集也没有域名列表」，国内域名全走代理且不报错，这种组合会被自动拒绝并告警。

### `proxy update` 现在会重新生成订阅

三端客户端配置不是仓库里的静态文件，是安装 / `proxy sub` 时现渲染的。以前 `proxy update` 只换脚本 + 刷新 systemd 单元，老机器更新完拿到的还是旧版 `singbox.json`——sing-box 的 `rule_set` 长尾兜底就永远不会出现在已有订阅里。现在 `update` 收尾会顺带重渲染一遍（回滚同样对称）。

---

## 动态订阅与协议管理

### 动态订阅（DDNS / 换 IP 免重发）

默认订阅文件把节点地址写死为部署时的 `SERVER_IP`，VPS 换 IP 或走 DDNS 就得让所有客户端重导。开启动态订阅后，订阅服务在**响应时**按请求 Host 渲染地址，磁盘上的静态文件不变：

```bash
DYNAMIC_SUB=1 SUB_HOST=node.example.com proxy sub
```

客户端用 `http://node.example.com:<SUB_PORT>/<token>/clash.yaml` 取订阅，节点地址自动变成 `node.example.com`。改 IP 只改 DNS，不用动客户端。

安全边界：
- 默认关闭；不开时行为与不开启时完全一致。
- Host 按 `valid_domain` 同等规则校验（禁控制字符、连续点、首尾连字符、超长、IPv6 字面量）；注入 Host 一律拒绝。
- 配了 `SUB_HOST` 就只认该域名；别人拿到 token 也拼不出指向任意地址的订阅。
- 渲染只替换写死的 `SERVER_IP` 字节串，不碰 UUID/密码/SNI/证书指纹；只在白名单文件、token 校验、目录穿越校验**全部通过之后**发生；不写盘、不上报。
- SSH 隧道用 `127.0.0.1` 取订阅时拿到的是原始静态文件（地址写死），不受影响。

### 协议增量管理

`PROTOCOLS=... install` 是"最终状态"语义——少写一个协议就会停掉对应服务。`proxy proto` 从 state 读当前组合再改：

```bash
proxy proto list              # 看当前组合与可选协议
proxy proto add tuic          # 只加 TUIC，其余不动
proxy proto rm hy2            # 只停 HY2，其余不动
```

复用 install 的幂等流程，凭据和端口不变；最后一个协议不能删；add/rm 与其它写操作共用安装锁。

### 实时流量统计

```bash
proxy traffic                 # 各协议下行/上行/连接数，只读
```

从 systemd 的 `IOReadBytes`/`IOWriteBytes` 与 `ss` 连接数取数，零依赖。注意 systemd IO 计数含少量磁盘 IO，是趋势指示，不是计费级别精确值；精确统计请用 vnstat 或云厂商面板。HY2 是 QUIC，`ss -tn` 数不到连接，显示为 `UDP` 而不是谎报 0。

### geosite 规则同步

```bash
proxy rule geosite            # 从 v2fly/domain-list-community 同步国内域名
```

从 `geolocation-cn` 取**纯后缀域名**，并**递归展开 `include:category-*`**——这一点很关键：上游正文里 159 行是 include，真正的域名大头在分类里，只取内联域名只能拿到约 1700 条，展开后是 8200 条以上。明确排除 `@!cn`、`@ads`、`keyword`、`regexp`、`full`——这些会误伤境外域名，把它们的 DNS 导到国内明文，正是本项目最怕的泄露。

展开有硬边界：深度 ≤ 4 层、列表 ≤ 400 个、累计 ≤ 8MB，include 成环也不会转死；单个分类拉不到只跳过它，不影响其它分类。结果写进用户名单（可用 `proxy rule rm` 撤单条）。

### 装完即同步完整清单

以前国内清单要用户自己敲 `proxy rule geosite`，默认只有内置的 243 条——**能力有，默认值小**。现在安装流程会自己拉一次仓库里的全量快照（约 105KB、8200+ 条），装完就是完整覆盖：

- 拉取失败只告警，**不阻断安装**，内置 243 条照样能用（少几个域名不影响节点连通）；
- 走和自更新同一套校验：官方源优先，退镜像时要求两个镜像哈希一致；
- 不想让它联网：`PN_AUTO_RULES=0 bash setup-proxy.sh install`；
- 快照由 `scripts/gen-cn-direct.sh` 从 geosite 生成，过滤逻辑直接从 `setup.sh` 抽函数复用，不在第二处重写。

---

## 国内直连名单

三端订阅共用同一份域名清单（内置 + 用户 + 远程去重）。国内域名走 DIRECT 用国内 DNS，境外走代理远端解析——这是"国内站显示国内、国外站显示国外"的关键。

| 来源 | 条数 | 说明 |
|---|---|---|
| 内置 | 243 + 65 关键词 | 人工精选，按电商/视频/CDN 分组，永远可用 |
| 远程 | 8200+ | 安装时自动同步，geosite 全量快照（含 include 展开） |
| 用户 | 自定 | `proxy rule add`，优先级最高，不会被覆盖 |

```bash
proxy rule                    # 看当前生效全部域名
proxy rule check              # 检查格式
proxy rule add taobao.com     # 加域名
proxy rule rm  taobao.com     # 移除
proxy rule update             # 更新远程名单
proxy rule geosite            # 从上游实时全量同步(含 include 展开)
```

用户名单 `/etc/proxy-node/user-direct.txt`（一行一域名，`#` 注释）；`proxy rule add/rm` 改完会自动重新生成订阅并提示，不用重装（也可手动 `proxy sub`）。远程名单来自仓库 `cn-direct.txt`，官方源优先，镜像需两个哈希一致才采用。只收 100% 境内域名——一个境外域名混进来，它的 DNS 就走国内明文，比多漏几个国内站严重得多。**资源域名要单独收**：主域名进了名单、图片 CDN 没进，表现是页面能开、图片转圈。

内置清单与远程快照不要求一致：`aliyuncs.com`、`aaplimg.com`、`jd.hk`、`chinadaily.com.cn` 这类上游没有但确实该直连的站只在内置清单里，渲染时合并，所以不会被快照顶掉。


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

`SUB_HTTP=1` 起静态服务，默认只监听 `127.0.0.1`，只响应 `/<token>/<白名单文件名>`，其余 404。手机取订阅先建 SSH 隧道。

**纯节点链接**（`base64`/`links`/`v2rayn*.txt`）不含 DNS 字段，需客户端自己配分流；要开箱即用的防泄露用 `shadowrocket.conf` / `clash.yaml` / `singbox.json`。

**v2rayN 的默认出口**：服务端 Xray ≥ 26.9.8 时 sing-box 的 REALITY 客户端连不上（`sing-box#4520`，见 FAQ），所以 `singbox.json` / `v2rayn-routed.json` 把默认出口设为 HY2。**注意 HY2 走 UDP 443，部分国内线路 QoS 严重**；实测纯 vless 链接 + Xray + REALITY（TCP 443）稳定性明显更好，所以 v2rayN 首选原生链接。

---

## 客户端配置

"送中" = Google 把你当中国大陆用户。根因是**客户端先在本地解析域名**：系统 DNS 拿到国内 CDN IP → 代理只能连那个 IP。服务端已从 ClientHello 捞回域名自己重解析（REALITY `sniffing`+`destOverride`、HY2 `sniff`+`rewriteDomain`、sing-box route sniff），这层不需客户端配合。订阅再做远端解析（Clash 用 `enhanced-mode: fake-ip` 拿 `198.18.x.x` 假地址；sing-box 用 `dns.final: remote` 让真域名原样送服务端），默认**关 IPv6 防 AAAA 绕过**。双栈 VPS / 客户端确认无 v6 直连风险时可用 `ENABLE_IPV6=1` 放行（三端仍保持 v4 优先），`proxy sub` 重新生成订阅即可生效。

**v2rayN（首选原生链接）**：导入 `v2rayn.txt` 里的 `vless://` 链接 → 自动用 Xray 内核、端口 10808、REALITY 走 TCP 443，最稳。原生链接不带 DNS 字段，务必手动配：路由模式选「绕过大陆」（不要全局）、路由域名解析策略选 `IPIfNonMatch`（不要 `AsIs`）、代理目标解析策略保持 `Default`（改成 `UseIP`/`UseIPv4` 就是送中）、TUN 的 MTU 填 1500 并关严格路由。**最后到「设置 → 参数设置」确认系统代理已启用**——代理地址配好但开关没开，浏览器仍走直连，表现就是"完全没反应"。

`v2rayn-routed.json`（备选）用 sing-box 自定义配置，自带 DNS 分流和 STUN 拦截，但实测该内核实例偶发监听器关闭（进程活着端口却 `CLOSED`），且 HY2 的 UDP 易被 QoS。如果要用它：配置里的入站端口固定 10808（v2rayN 不改自定义配置的端口，只按全局端口检测）；改过 v2rayN 本地端口就把配置里的 10808 同步改掉。

**小火箭**：导入 `base64.txt`（节点）→ `shadowrocket.conf`（长按「使用配置」）→ 首页「全局路由」选「配置」→ 选节点。DNS 已配好：`FINAL,PROXY,force-remote-dns` 让境外域名服务端解析，`dns-server` / `direct-dns-server` 用国内 DoH 让直连域名拿到国内 CDN（开 VPN 也能刷抖音），`stun-response-ip` 填真实出口 IP 避免 WebRTC 误报泄露。抖音 App 实际调用的 API/HTTPDNS/视频 CDN（`amemv.com`、`iesdouyin.com`、`bytedns.com`、`douyinvod.com`、`bytecdn.com` 等）已列入直连白名单；旧版只列 `douyin.com` / `snssdk.com` 时这些请求会经境外 VPS，表现为「开 VPN 刷不了抖音」，请重新导入最新版 `shadowrocket.conf`。

**Clash**：用 **mihomo ≥ 1.19.10**，或用 **FlClash ≥ 0.9.6**（内核已换成 Concord，实测 `concord -t` 校验本脚本生成的 `clash.yaml` 零告警）；老 Clash 不支持 fake-ip，会静默回退系统 DNS。导入 `clash.yaml` 即用。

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
