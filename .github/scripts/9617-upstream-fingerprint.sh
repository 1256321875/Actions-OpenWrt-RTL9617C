#!/usr/bin/env bash
#
# File: .github/scripts/9617-upstream-fingerprint.sh
# Description: 计算 RTL9617C 上游指纹（主树 HEAD + feeds.conf.default 里 rtl9617c 系
#              feed 当前指向的提交），供「固件构建」写入 Release 与「上游巡检」比对。
#
# 用法: 9617-upstream-fingerprint.sh <rtl9617c源码树目录>
# 输出一行:
#   main=<40位sha> rtl9617c=<40位sha|固定sha|unknown> rtl9617c_toys=<...>
#
# 说明:
#   - feeds.conf.default 里 feed 写法支持三种（与 OpenWrt scripts/feeds 一致）:
#       src-git <name> <url>^<sha>     → 直接用固定 sha
#       src-git <name> <url>;<branch>  → git ls-remote 查分支/tag 当前指向
#       src-git <name> <url>           → 查默认分支 HEAD
#   - 两个 workflow 必须都用这份脚本，指纹算法才不会分叉。
#
set -euo pipefail

SRC="${1:?usage: $0 <openwrt-source-dir>}"

if [ ! -d "$SRC/.git" ] || [ ! -f "$SRC/feeds.conf.default" ]; then
  echo "error: $SRC 不是含 feeds.conf.default 的 rtl9617c 源码树" >&2
  exit 1
fi

MAIN="$(git -C "$SRC" rev-parse HEAD)"
OUT="main=${MAIN}"

for name in rtl9617c rtl9617c_toys; do
  spec="$(awk -v n="$name" '$1=="src-git" && $2==n {print $3; exit}' "$SRC/feeds.conf.default" || true)"
  if [ -z "$spec" ]; then
    OUT="${OUT} ${name}=none"
    continue
  fi

  sha=""
  case "$spec" in
    *";"*)
      url="${spec%%;*}"
      ref="${spec##*;}"
      sha="$(git ls-remote "$url" "refs/heads/${ref}" 2>/dev/null | awk 'NR==1{print $1}')"
      if [ -z "$sha" ]; then
        sha="$(git ls-remote "$url" "refs/tags/${ref}^{}" "refs/tags/${ref}" 2>/dev/null | awk 'NR==1{print $1}')"
      fi
      ;;
    *"^"*)
      sha="${spec##*^}"
      ;;
    *)
      sha="$(git ls-remote "$spec" HEAD 2>/dev/null | awk 'NR==1{print $1}')"
      ;;
  esac

  [ -n "$sha" ] || sha="unknown"
  OUT="${OUT} ${name}=${sha}"
done

echo "$OUT"
