# AGENTS.md — proxy-node 维护不变量

给 AI / 自动化 Agent 的仓库操作手册。改代码前先读这份，改完必须跑「必跑命令」。

## 项目定位（不要破坏）

- 单文件 `setup.sh` 是**唯一脚本来源**；`setup-proxy.sh` 是逐字节副本，`setup.sh.sha256` 是清单。
- 面向小内存 VPS：无数据库、无常驻面板、无第三方上报、幂等安装、可回滚。
- 不追求做成 3x-ui 那样的全功能 Web 面板；只吸收订阅、配额、安全基线、可观测性。

## 硬不变量

1. **凭据安全**：`umask 077`；`state.env` 是数据文件，**绝不能 source**；`users.txt` 为 `uuid|name|created[|expire]`；所有分享链接/诊断报告输出前脱敏。
2. **原子写**：配置、`state.env`、`users.txt`、脚本副本一律「同目录临时文件 + mv」，不直接截断目标。
3. **改内核前先 check**：sing-box 换版本前用新内核 `check` 现有配置；保留 `.prev` 回滚；二进制必须过官方哈希。
4. **订阅白名单**：`server.py` 只响应 `/<token>/<ALLOW 中的文件>`，`hmac.compare_digest` 比 bytes，禁止目录列表、穿越、非普通文件。
5. **DNS 防泄露**：三端订阅由单一数据源（`CN_DIRECT` 等数组）渲染；默认关闭 IPv6 防 AAAA 绕过；STUN/WebRTC 拦截。
6. **版本严格递增**：改 `setup.sh` 必须递增 `SCRIPT_VERSION`，同步 `BUILD_DATE`、README 版本与哈希、CHANGELOG、docs badge；打不可变 tag `vX.Y.Z`。

## 改一处要同步改哪几处

| 改动 | 必须同步的位置 |
|---|---|
| 新增环境变量 | `setup.sh` 顶部注释 + `STATE_KEYS` + `apply_env_overrides`（若需持久化）+ `load_cn_direct` 白名单（若含凭据）+ README 变量表 + `docs/index.html` |
| 新增协议/端口 | `PROTOCOLS`/`canon_protocols`/`validate_ports` + `write_*_config` + `gen_links` + `user_links_for` + 三端订阅渲染 + `cmd_proto` + `proxy-healthcheck.sh` + `test/e2e-smoke.sh` |
| 改 `write_hy2_config` | `ensure_hy2` 的逐级回退 + `apply_egress` + `cmd_egress` + `test/egress_behavior.sh` |
| 改 `server.py` | `test/run.sh` 第 5 段（真实 HTTP 请求）+ `ALLOW` 白名单 + `gen_sub_files` 输出文件 |
| 改 `cmd_backup`/`cmd_restore` | `_restore_rollback` + `test/backup_restore_behavior.sh` |
| 改 `users.txt` 列 | `find_user_line` + `cmd_user` 各分支 + `build_clients_json` + `test/run.sh` 的 `read -r u n d e` 断言 |
| 改 systemd 单元 | `install_healthcheck` / `install_inspect_timer` / `cmd_clean` / `stop_unused_services` / `residue_report` / `cmd_verify` |
| 改 CI | `test/run.sh` 第 11 段 CI 自检（有字符串硬断言） |

## 必跑命令（任何改动后）

```bash
bash scripts/stamp-build-date.sh   # BUILD_DATE 对齐最近一次 setup.sh 提交
bash scripts/sync-copies.sh        # 同步副本 + 重生成 setup.sh.sha256 + README 哈希
bash test/run.sh                   # 静态 + 沙箱行为回归（CI 下 SKIP = FAIL）
```

额外闸门：`shellcheck -S warning setup.sh setup-proxy.sh test/*.sh test/lib/*.sh scripts/*.sh` 零告警；`test/run.sh` 的死函数扫描要求所有函数都有调用点。

## 已知坑

- **`set -uo pipefail` 而非 `-e`**：失败靠显式 `|| die`；新增代码不要假设 errexit。
- **管道 + `grep -q`**：上游会吃 SIGPIPE(141)，在 pipefail 下假红；先落到变量再判断。
- **Windows/MSYS 开发**：`test/run.sh` 全量约 10 分钟；`bash` 沙箱内访问 `127.0.0.1` 走代理会失败，本地端口测试改用 PowerShell；CRLF 会被 CI 硬闸门拦下。
- **README 限 300 行**：`test/run.sh` 有硬断言；详细内容放 `docs/`。
- **GPG 签名**：`PN_UPDATE_PUBKEY` 支持本地公钥文件或 `https://`；`scripts/sign-release.sh` 生成 `setup.sh.asc` 与 `setup.sh.sha256.asc`，官方仓库默认不附带 `.asc`。
- **真机 E2E**：只在一次性 VPS 上跑，内置三道闸门；不要在生产代理机器上跑。
