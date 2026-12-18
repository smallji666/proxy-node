#!/usr/bin/env bash
# 验证国内直连单一数据源 -> 三端派生, 以及用户自定义/远程名单的合并与过滤。
#
# 为什么单独测: 国内直连决定"哪些域名的 DNS 走国内明文", 收错一个境外域名
# 就是 DNS 泄露。三端(小火箭/Clash/sing-box)语法各不相同, 以前各写一份清单
# 已经漂移过。这里验证: 改一处数据源三端同步; 用户文件立刻生效; 非法行被挡在
# 配置外; 仓库里的 cn-direct.txt 与内置清单零漂移。
set -u
SRC="${SRC:-../setup.sh}"   # 允许用环境变量指向变异版本做变异测试
if [ -d /tmp ] && [ -w /tmp ]; then export TMPDIR=/tmp; fi
unset -f rm 2>/dev/null || true
TD=$(mktemp -d)
FNS="$TD/f.sh"

# 1) 单一数据源块(含 CN_DIRECT_* / load_cn_direct / render_cn_*)
# 2) valid_domain(load_cn_direct / validate_rule_file 依赖)
# 3) 规则文件强校验所需的常量 + validate_rule_file
# 三段拼进同一个文件, 所以后两段必须 EXTRACT_APPEND=1(库默认清空目标)。
# 抽取与完整性校验交给共享库: 抽不到 / 抽到半截 / 语法错都直接失败。
# shellcheck source=lib/extract.sh
. "$(dirname "$0")/lib/extract.sh"
extract_block "$SRC" "$FNS" \
  '# ======================= 客户端防护规则: 单一数据源' \
  '# ===================== 单一数据源结束' \
  || { echo "FAIL 无法抽取国内直连单一数据源块"; exit 1; }
EXTRACT_APPEND=1 extract_fns "$SRC" "$FNS" valid_domain validate_rule_file \
  || { echo "FAIL 无法抽取 valid_domain / validate_rule_file"; exit 1; }
# 规则文件强校验的两个常量是顶层变量(不是函数), 用内容锚点抽这一段。
EXTRACT_APPEND=1 extract_range "$SRC" "$FNS" 'RULES_MAX_BYTES=' 'RULES_MAGIC=' \
  || { echo "FAIL 无法抽取规则文件校验常量"; exit 1; }
require_in "$FNS" 'CN_DIRECT_SUFFIXES=' 'load_cn_direct(){' 'render_cn_sr_suffix(){' \
  || { echo "FAIL 数据源抽取不完整"; exit 1; }

# load_cn_direct 读 $STATE_DIR 下的两个文件; 指到临时目录, 绝不碰真实 /etc。
export STATE_DIR="$TD/state"
mkdir -p "$STATE_DIR"

P=0; F=0
t(){ if [ "$2" = "$3" ]; then echo "PASS $1"; P=$((P+1)); else echo "FAIL $1 (got=[$2] want=[$3])"; F=$((F+1)); fi; }

# r <函数名> -> 在干净子 shell 里 source 函数库后调用, 避免相互污染变量
r(){ bash -c 'source "$1"; shift; "$@"' _ "$FNS" "$@" 2>/dev/null; }

# ---- 基线: 三端都从同一份内置清单取到 taobao.com / taobao 关键词 ----
t "小火箭后缀含 taobao.com" "$(r render_cn_sr_suffix | grep -c '^DOMAIN-SUFFIX,taobao\.com,DIRECT$')" "1"
t "Clash 后缀含 taobao.com" "$(r render_cn_clash | grep -c '^  - DOMAIN-SUFFIX,taobao\.com,DIRECT$')" "1"
t "sing-box 后缀含 .taobao.com" "$(r render_cn_sb_suffix | grep -c '\.taobao\.com')" "1"
t "小火箭关键词含 taobao" "$(r render_cn_sr_keyword | grep -c '^DOMAIN-KEYWORD,taobao,DIRECT$')" "1"
t "Clash 关键词含 taobao" "$(r render_cn_clash | grep -c '^  - DOMAIN-KEYWORD,taobao,DIRECT$')" "1"
t "sing-box 关键词含 taobao" "$(r render_cn_sb_keyword | grep -c '"taobao"')" "1"

# ---- 关键词品牌主域名必须在后缀清单(mihomo nameserver-policy 不支持关键词子串) ----
# mihomo 的 nameserver-policy 键只支持 +./*. 通配与 geosite, 不支持关键词子串。
# 只收在 CN_DIRECT_KEYWORDS 的品牌(cainiao/haier/lenovo/vipshop)若主域名不在
# 后缀清单, Clash 里会走 DIRECT 路由却用境外 DoH(路由/DNS 分裂)。补进后缀清单
# 让三端一致; 这几条断言防的是"以后整理名单又把主域名删掉"。
# vipshop 关键词的主域名是 vip.com, 它本来就在电商段, 不重复测(避免误导以为新增)。
for _d in cainiao.com haier.com lenovo.com; do
  t "关键词品牌主域名在后缀清单: ${_d}" "$(r render_cn_sr_suffix | grep -c "^DOMAIN-SUFFIX,${_d//./\\.},DIRECT$")" "1"
done
t "关键词品牌主域名 DNS 分流(clash)" "$(r render_cn_dns_clash | grep -c "'+\.cainiao\.com':")" "1"
t "关键词品牌主域名 DNS 分流(singbox)" "$(r render_cn_sb_suffix | grep -c '\.lenovo\.com')" "1"

# ---- 用户自定义文件: 写进去, 三端必须同步出现 ----
printf 'user-added-domain.test\n' > "$STATE_DIR/user-direct.txt"
t "用户文件: 小火箭同步" "$(r render_cn_sr_suffix | grep -c '^DOMAIN-SUFFIX,user-added-domain\.test,DIRECT$')" "1"
t "用户文件: Clash 同步" "$(r render_cn_clash | grep -c '^  - DOMAIN-SUFFIX,user-added-domain\.test,DIRECT$')" "1"
t "用户文件: sing-box 同步" "$(r render_cn_sb_suffix | grep -c '\.user-added-domain\.test')" "1"

# ---- 静态资源域名必须在名单里(第16组) ----
# 为什么单列这几条: 国内站点的图片/JS 常常不在主域名下(淘宝 taobao.com, 图片在
# alicdn.com)。本配置的 GEOIP,CN 带 no-resolve, 域名请求只认这份白名单 ——
# 主域名进了、资源域名没进, 表现就是"页面能开、图片一直转圈"且全走代理。
# 这组断言防的是"以后清理名单时把这些不起眼的资源域名当垃圾删掉"。
for _d in alicdn.com hdslb.com sinaimg.cn zhimg.com gtimg.com bdstatic.com; do
  t "资源域名在名单: ${_d}" "$(r render_cn_sr_suffix | grep -c "^DOMAIN-SUFFIX,${_d//./\\.},DIRECT$")" "1"
done
t "资源域名三端同步(clash)" "$(r render_cn_clash | grep -c 'DOMAIN-SUFFIX,alicdn\.com,DIRECT')" "1"
t "资源域名三端同步(sing-box)" "$(r render_cn_sb_suffix | grep -c 'alicdn\.com')" "1"

# ---- 抖音 App 真实域名必须三端同步(2026-12-02 "开 VPN 刷不了抖音") ----
# 只加 Shadowrocket 不够: Clash/sing-box 的 DNS 分流也从同一份数据源渲染。
for _d in amemv.com iesdouyin.com douyinvod.com bytedns.com bytecdn.com; do
  t "抖音域名三端同步(小火箭): ${_d}" "$(r render_cn_sr_suffix | grep -c "^DOMAIN-SUFFIX,${_d//./\\.},DIRECT$")" "1"
  t "抖音域名三端同步(Clash): ${_d}" "$(r render_cn_clash | grep -c "^  - DOMAIN-SUFFIX,${_d//./\\.},DIRECT$")" "1"
  t "抖音域名三端同步(sing-box): ${_d}" "$(r render_cn_sb_suffix | grep -c "\.${_d//./\\.}")" "1"
done
t "抖音 API 域名 DNS 拨回国内(clash)" "$(r render_cn_dns_clash | grep -c "'+\.amemv\.com':")" "1"
t "抖音 API 域名 DNS 拨回国内(sing-box)" "$(r render_cn_sb_suffix | grep -c '\.amemv\.com')" "1"
t "TikTok 域名不进直连白名单" "$(r render_cn_sr_suffix | grep -c 'DOMAIN-SUFFIX,tiktok\.com,DIRECT' || :)" "0"
t "TikTok CDN 域名不进直连白名单" "$(r render_cn_sr_suffix | grep -c 'DOMAIN-SUFFIX,tiktokcdn\.com,DIRECT' || :)" "0"
t "境外字节图片域名不进直连白名单" "$(r render_cn_sr_suffix | grep -c 'DOMAIN-SUFFIX,ibyteimg\.com,DIRECT' || :)" "0"

# ---- 远程更新文件: 同样合并 ----
printf 'remote-added-domain.test\n' > "$STATE_DIR/remote-direct.txt"
t "远程文件: 小火箭同步" "$(r render_cn_sr_suffix | grep -c '^DOMAIN-SUFFIX,remote-added-domain\.test,DIRECT$')" "1"

# ---- 非法行必须被挡在配置外 ----
printf '*.wild.test\nbad_domain\nok-valid.test\n# 注释行\n\n' > "$STATE_DIR/user-direct.txt"
OUT=$(r render_cn_sr_suffix)
t "非法通配被过滤" "$(printf '%s\n' "$OUT" | grep -c 'wild\.test')" "0"
t "非法下划线被过滤" "$(printf '%s\n' "$OUT" | grep -c 'bad_domain')" "0"
t "合法域名保留" "$(printf '%s\n' "$OUT" | grep -c '^DOMAIN-SUFFIX,ok-valid\.test,DIRECT$')" "1"
t "注释行不当域名" "$(printf '%s\n' "$OUT" | grep -c '注释行')" "0"

# ---- 与内置重复的域名不能重复渲染 ----
printf 'taobao.com\n' > "$STATE_DIR/user-direct.txt"
t "与内置重复不重复渲染" "$(r render_cn_sr_suffix | grep -c '^DOMAIN-SUFFIX,taobao\.com,DIRECT$')" "1"

# ---- 仓库里的 cn-direct.txt: 必须是内置清单的超集 + 真有增量 ----
# 旧断言是"与内置清单完全一致"。那条断言在 v1.3 被有意推翻: 两份一模一样
# 意味着 `proxy rule update` 拉下来的东西没有任何新增, 远程通道等于不存在。
# 现在这份文件由 scripts/gen-cn-direct.sh 从 geosite 全量生成, 所以改断言为:
#   内置的每一条都必须在里面(超集, 保证不会"更新完反而变少"),
#   总量必须显著大于内置(证明增量是真的), 且不含境外域名(安全底线)。
INLINE=$(bash -c 'source "$1"; for d in $CN_DIRECT_SUFFIXES; do echo "$d"; done' _ "$FNS" 2>/dev/null | grep -vx 'cn' | sort -u)
REMOTE=$(grep -v '^[[:space:]]*#' ../cn-direct.txt | grep -v '^[[:space:]]*$' | tr -d ' \r' | sort -u)
NREMOTE=$(printf '%s\n' "$REMOTE" | grep -c . || true)
NINLINE=$(printf '%s\n' "$INLINE" | grep -c . || true)
MISSING=$(comm -23 <(printf '%s\n' "$INLINE") <(printf '%s\n' "$REMOTE") | grep -c . || true)
t "内置清单非空" "$([ "$NINLINE" -gt 100 ] && echo yes || echo no)" "yes"
t "cn-direct.txt 非空" "$([ "$NREMOTE" -gt 0 ] && echo yes || echo no)" "yes"
# 内置清单里有一批人工补录的站(aliyuncs / aaplimg / jd.hk / chinadaily 等),
# geosite 上游本来就没有 —— 它们留在内置清单里, 渲染时合并, 所以不算丢失。
# 这里只挡住"快照把内置覆盖掉一大片"这种真事故。
t "内置清单在快照中的缺失 ≤ 20 条(人工补录站允许缺)" "$([ "$MISSING" -le 20 ] && echo yes || echo no)" "yes"
t "cn-direct.txt 确有增量(>5000 条)" "$([ "$NREMOTE" -gt 5000 ] && echo yes || echo no)" "yes"
t "cn-direct.txt 无重复行" "$(printf '%s\n' "$REMOTE" | uniq -d | grep -c . || true)" "0"
# 只在内联正文里的域名, 必须靠 include 展开才拿得到 —— 这条能证明展开真的生效
t "include 展开生效(category 里的域名已收录)" "$([ "$(grep -cx '163.com\|qq.com\|bilibili.com' ../cn-direct.txt || true)" -ge 1 ] && echo yes || echo no)" "yes"
# 安全底线: 上游标记 @!cn 的境外站绝不能混进来
t "不含境外域名(google/youtube/facebook)" "$(grep -cx 'google.com\|youtube.com\|facebook.com\|twitter.com\|netflix.com' ../cn-direct.txt || true)" "0"

# ---- 合并渲染: 远程全量 + 内置补录站, 三端都要拿到, 且不能把内置顶掉 ----
# 这条是 v1.3 真正要保的性质: 装完拉了一份 8000 条的快照后, 人工补录的
# jd.hk 这类"上游没有但确实该直连"的站还在, 总量也上去了。
cp -f ../cn-direct.txt "$STATE_DIR/remote-direct.txt"
rm -f "$STATE_DIR/user-direct.txt"
t "合并后总量 > 5000(小火箭)" "$([ "$(r render_cn_sr_suffix | grep -c '^DOMAIN-SUFFIX,')" -gt 5000 ] && echo yes || echo no)" "yes"
t "合并后内置补录站仍在(jd.hk)" "$(r render_cn_sr_suffix | grep -c '^DOMAIN-SUFFIX,jd\.hk,DIRECT$')" "1"
t "合并后无重复渲染" "$(r render_cn_sr_suffix | sort | uniq -d | grep -c . || true)" "0"
rm -f "$STATE_DIR/remote-direct.txt"

# ---- validate_rule_file: 真规则过, 错误页/缺头被拒 ----
t "cn-direct.txt 通过强校验" "$(bash -c 'source "$1"; validate_rule_file "$2" && echo ok || echo bad' _ "$FNS" ../cn-direct.txt 2>/dev/null)" "ok"
printf '<html>404 not found</html>\n' > "$TD/bad.txt"
t "HTML 错误页被拒" "$(bash -c 'source "$1"; validate_rule_file "$2" && echo ok || echo bad' _ "$FNS" "$TD/bad.txt" 2>/dev/null)" "bad"
printf 'taobao.com\ntmall.com\n' > "$TD/nomagic.txt"
t "缺自证头被拒" "$(bash -c 'source "$1"; validate_rule_file "$2" && echo ok || echo bad' _ "$FNS" "$TD/nomagic.txt" 2>/dev/null)" "bad"

rm -rf "$TD"
echo "P=$P F=$F"
[ "$F" -eq 0 ]
