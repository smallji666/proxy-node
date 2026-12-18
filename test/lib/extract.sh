#!/usr/bin/env bash
# 行为测试的共享抽取库。
#
# 为什么要有这个文件:
#   22 个 behavior 脚本各自用 awk / sed 从 setup.sh 里抠函数体再 source,
#   写法有四种变体, 自检也各写各的(多数是"数一下函数个数 >= N")。
#   数个数只能发现"全空", 抽到**半截函数**照样能骗过去; 更脆的两个用
#   "硬编码行号 + esac" 定位: 源码前面插一行注释就整体错位, 而且切歪了
#   不会报错 —— 断言会跑在半个 case 上, 全绿。
#
# 这里把"抽取 + 完整性校验"收进一处, 四个约定:
#   1) 抽不到 = 立刻失败, 绝不产出空文件或半截文件;
#   2) 抽取边界只认**结构**(函数定义行 / 具名注释块 / 内容锚点),
#      不认行号 —— 源码增删注释不会让测试错位;
#   3) 锚点默认按**字面**匹配, 不当正则。要正则必须显式写 `re:` 前缀 ——
#      否则调用方一定会踩转义: `case "${HY2_VERSION:-latest}" in` 里的 `{}`
#      会被 awk 当成区间量词, `$` 被当成锚点, 整个锚点静默匹配不到;
#   4) 调用方不需要再自己写"抽到了吗"的检查, 库保证抽不到就 return 1。
#
# 用法:
#   . "$(dirname "$0")/lib/extract.sh"
#   extract_fns  "$SRC" "$FNS" fn1 fn2 ...              # 按函数名抽, 追加到目标
#   extract_block "$SRC" "$OUT" 'BEGIN' 'END'           # 按具名注释块抽
#   extract_range "$SRC" "$OUT" 'START' 'END' [wrap_fn] # 按内容锚点抽一段
#   require_in   "$FILE" keyword...                     # 断言抽出的内容含关键分支
#
# 三个 extract_* 默认都是"先清空目标再写", 这样调用方不用先 rm。
# 要把多段拼进同一个文件(例如"数据源块 + 若干函数"), 在后续调用前加
# `EXTRACT_APPEND=1` —— 库的两个入口都清空目标, 直接连着调会互相覆盖。
#
# 所有函数: 成功 return 0; 失败时向 stderr 打印 "FAIL ..." 并 return 1。

# 目标文件准备: 默认清空; EXTRACT_APPEND=1 时保留已有内容。
_extract_out_ok(){
  local out="$1"
  [ -n "$out" ] || { echo "FAIL 抽取库: 没有给输出路径" >&2; return 1; }
  if [ "${EXTRACT_APPEND:-0}" = "1" ]; then
    [ -f "$out" ] || : > "$out" || { echo "FAIL 抽取库: 无法写入 $out" >&2; return 1; }
  else
    : > "$out" || { echo "FAIL 抽取库: 无法写入 $out" >&2; return 1; }
  fi
  return 0
}

# 源文件不存在 / 不可读时统一报错, 避免各脚本各写一遍。
_extract_src_ok(){
  local src="$1"
  [ -n "$src" ] || { echo "FAIL 抽取库: 没有给源文件路径" >&2; return 1; }
  [ -f "$src" ] || { echo "FAIL 抽取库: 源文件不存在: $src" >&2; return 1; }
  [ -r "$src" ] || { echo "FAIL 抽取库: 源文件不可读: $src" >&2; return 1; }
  return 0
}

# 按函数名抽取一个函数的完整定义(从 `name(){` 到配对的顶格 `}`), 追加到 out。
# 只认顶格定义行: setup.sh 里全部函数都是 `name(){` 顶格开头。
# 边界判定必须**跳过 heredoc 正文**: "顶格 } 即结束"只在不在 heredoc 里时才成立。
# 有 6 个函数的 heredoc 正文里本身就有顶格 `}`(logrotate 配置块 / xray JSON /
# 健康检查脚本 / server.py 的 ALLOW 字典 / 隧道 JSON 等)。以前注释声称"已用 awk
# 全量扫过没有", 实际早就不成立 —— 抽这些函数会截在 heredoc 中途, heredoc 未闭合
# 让 bash -n 失败(响亮失败, 不会假绿), 但会让人误以为抽取库坏了。这里显式跟踪
# heredoc 起止, 只有不在 heredoc 内的顶格 `}` 才结束函数。
# 约定: 同一行最多一个 heredoc(setup.sh 全部如此, 由 run.sh 的全量函数抽取自检兜底)。
_extract_one_fn(){
  local src="$1" out="$2" fn="$3" body
  body=$(awk -v n="$fn" '
    $0 ~ "^" n "\\(\\)\\{" { p=1 }
    p {
      print
      if (hd != "") {
        if ($0 == hd) hd = ""
        next
      }
      if ($0 == "}") exit
      line = $0
      while ((i = index(line, "<<")) > 0) {
        pre = (i == 1) ? "" : substr(line, i - 1, 1)
        rest = substr(line, i + 2)
        line = rest
        # 只认命令位置的 heredoc 起始: 前面是行首/空白/`(`; `<<<` 是 here-string
        if (pre != "" && pre != " " && pre != "\t" && pre != "(") continue
        if (substr(rest, 1, 1) == "<") continue
        if (substr(rest, 1, 1) == "-") rest = substr(rest, 2)
        sub(/^[ \t]+/, "", rest)
        q = substr(rest, 1, 1)
        if (q == "\047" || q == "\"") rest = substr(rest, 2)
        if (match(rest, /^[A-Za-z_][A-Za-z0-9_]*/)) hd = substr(rest, 1, RLENGTH)
      }
    }
  ' "$src")
  # 空 = 没找到定义行; 有定义但没闭合 = 抽到半截。两种都必须失败, 因为
  # 半截函数 source 进去要么语法错, 要么(更糟)静默少了一半逻辑。
  [ -n "$body" ] || { echo "FAIL 抽取库: 函数 ${fn} 在 ${src} 里没有找到" >&2; return 1; }
  printf '%s\n' "$body" | grep -q "^${fn}(){" \
    || { echo "FAIL 抽取库: 函数 ${fn} 抽取结果不含定义行" >&2; return 1; }
  printf '%s\n' "$body" | tail -1 | grep -qx '}' \
    || { echo "FAIL 抽取库: 函数 ${fn} 没有闭合(抽取到半截)" >&2; return 1; }
  printf '%s\n' "$body" >> "$out" || return 1
  return 0
}

# extract_fns <src> <out> <fn>...
# 先写空文件再逐个追加: out 里已有的内容会被清掉, 调用方不用先 rm。
# 任何一个函数抽不到就整体失败 —— 宁可整个测试不跑, 也不要跑一个缺函数的桩。
extract_fns(){
  local src="$1" out="$2"; shift 2
  _extract_src_ok "$src" || return 1
  _extract_out_ok "$out" || return 1
  [ "$#" -gt 0 ] || { echo "FAIL 抽取库: 没有给函数名" >&2; return 1; }
  local fn
  for fn in "$@"; do
    _extract_one_fn "$src" "$out" "$fn" || return 1
  done
  # 最后整体过一遍语法: 逐个函数各自合法, 拼在一起仍可能因结构冲突出错。
  bash -n "$out" 2>/dev/null || { echo "FAIL 抽取库: 抽取结果语法错误($out)" >&2; return 1; }
  return 0
}

# extract_block <src> <out> <begin> <end>
# 按**具名注释块**抽取(例如"单一数据源"那段)。
# begin 含在结果里, end **不**含(它通常是"xxx 结束"标记)。
# 用注释块而不是行号: 块内增删代码不影响边界, 而行号会随任何改动漂移。
extract_block(){
  local src="$1" out="$2" b="$3" e="$4" body
  _extract_src_ok "$src" || return 1
  [ -n "$out" ] || { echo "FAIL 抽取库: 没有给输出路径" >&2; return 1; }
  body=$(awk -v b="$b" -v e="$e" '
    BEGIN {
      bre = (substr(b,1,3) == "re:"); ere = (substr(e,1,3) == "re:")
      bs = bre ? substr(b,4) : b
      es = ere ? substr(e,4) : e
    }
    !p { if (bre ? ($0 ~ bs) : (index($0, bs) > 0)) { p=1; print; next } }
    p  { if (ere ? ($0 ~ es) : (index($0, es) > 0)) { exit } print }
  ' "$src")
  [ -n "$body" ] || { echo "FAIL 抽取库: 注释块 [${b}] 在 ${src} 里没有找到" >&2; return 1; }
  # 块必须真的有内容。begin 和 end 紧挨着(空块)通常意味着 end 锚点写错了,
  # 或者 begin 匹配到的是别处 —— 两种都会让后面的断言跑在空内容上。
  printf '%s\n' "$body" | grep -qv '^[[:space:]]*$' \
    || { echo "FAIL 抽取库: 注释块 [${b}] 是空的(end 锚点可能写错)" >&2; return 1; }
  _extract_out_ok "$out" || return 1
  printf '%s\n' "$body" >> "$out" || return 1
  return 0
}

# extract_range <src> <out> <start> <end> [wrap_fn]
# 按内容锚点抽一段**到 end 为止(含 end 行)**。用于"某个 case 分支"这类
# 不是独立函数、又必须整段拿走的结构 —— 替代原来的"硬编码行号 + esac"。
# wrap_fn 非空时把抽出的内容包进 `wrap_fn(){ ... }`: 抽 case 分支时必须包,
# 否则 source 进去的是一段裸 case, 语法直接错。
extract_range(){
  local src="$1" out="$2" s="$3" e="$4" wrap="${5:-}" body
  _extract_src_ok "$src" || return 1
  [ -n "$out" ] || { echo "FAIL 抽取库: 没有给输出路径" >&2; return 1; }
  body=$(awk -v s="$s" -v e="$e" '
    BEGIN {
      sre = (substr(s,1,3) == "re:"); ere = (substr(e,1,3) == "re:")
      ss = sre ? substr(s,4) : s
      es = ere ? substr(e,4) : e
    }
    !p { if (sre ? ($0 ~ ss) : (index($0, ss) > 0)) p=1 }
    p  {
      print
      if (ere ? ($0 ~ es) : (index($0, es) > 0)) { done=1; exit }
    }
    END { if (p && !done) exit 3 }
  ' "$src")
  local rc=$?
  [ "$rc" -ne 3 ] || { echo "FAIL 抽取库: 锚点 [${e}] 没有出现在 [${s}] 之后(结构变了?)" >&2; return 1; }
  [ -n "$body" ] || { echo "FAIL 抽取库: 锚点 [${s}] 在 ${src} 里没有找到" >&2; return 1; }
  _extract_out_ok "$out" || return 1
  # 用 if 而不是 `[ -n "$wrap" ] && ...`: 后者在 wrap 为空时会让整组命令的
  # 返回值变成 1, 配合下面的 `|| return 1` 直接把"没给 wrap 的正常调用"判失败。
  {
    if [ -n "$wrap" ]; then printf '%s(){\n' "$wrap"; fi
    printf '%s\n' "$body"
    if [ -n "$wrap" ]; then printf '}\n'; fi
  } >> "$out" || return 1
  bash -n "$out" 2>/dev/null || { echo "FAIL 抽取库: 抽取结果语法错误($out)" >&2; return 1; }
  return 0
}

# require_in <file> <keyword>...
# 断言抽出来的内容里确实含关键分支/关键字。抽到了函数不等于抽全了:
# 原来只按行号切, 切歪了也不会报错, 断言跑在半个 case 上。
# 调用方用它把"我期望这段里有什么"写死, 抽歪立刻失败。
require_in(){
  local f="$1"; shift
  [ -f "$f" ] || { echo "FAIL 抽取库: require_in 的文件不存在: $f" >&2; return 1; }
  local kw
  for kw in "$@"; do
    grep -qF -- "$kw" "$f" \
      || { echo "FAIL 抽取库: ${f} 里缺少关键内容 [${kw}](抽取不完整)" >&2; return 1; }
  done
  return 0
}
