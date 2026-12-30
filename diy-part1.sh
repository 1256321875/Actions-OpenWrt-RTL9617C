#!/bin/bash
#
# 基于 P3TERX/Actions-OpenWrt 模板改造
# File name: diy-part1.sh
# Description: RTL9617C OpenWrt DIY script part 1（在 feeds update 之前运行，cwd = openwrt 根目录）
#
# 本仓库（Actions-OpenWrt-RTL9617C）用途：
#   把 crysister/rtl9617c-immortalwrt 编成固件，内置插件组合：
#     - RTL9617C 全套原生 PON / PE / QoS-v2 / FXS / WFO（来自 feeds/rtl9617c 与 rtl9617c_toys）
#     - honk（eBPF 透明代理，kenzok8/openwrt-honk）
#     - oxidns（svenshi/luci-app-oxidns）、easytier（EasyTier/luci-app-easytier）
#     - IPK/APK 安装器（dhxdltx/IPK-installer）
#     - 上游新插件 multiwan / client-stats / pon-bridge 直接由 rtl9617c / rtl9617c_toys feed 提供，无需在此克隆
#     - Vantage 主题 + 仪表盘（anothaDev/luci-theme-vantage，追加 src-git feed，构建时自动取最新 tag）
#     - MaoFan（猫饭）主题 + 仪表盘（huladabang/luci-theme-maofan，构建时自动检测最新 Release 并解包进 files/，默认主题）
#     - Lumen 边缘网关（xxosdev/luci-app-lumen，单包仓库，克隆到 package/custom，构建时自动取最新 tag）
#     - 已移除：luci-theme-argon（MaoFan 取代其为默认主题）
#   已移除（2026-12-17）：frpc、zerotier、homeproxy、gecoosac、FTTR、squishybird
#

set -o pipefail

echo "=========================================="
echo "拉取可选插件 (diy-part1.sh - RTL9617C)"
echo "=========================================="

# 修复 crysister/rtl9617c-immortalwrt 上游 image/Makefile 中的包名拼写错误：
# net/conntrack-tools 只产出 conntrack / conntrackd，没有名为 conntrack-tools 的包，
# 在 PER_DEVICE_ROOTFS=y 下会导致最后 apk 组装 rootfs 报 "conntrack-tools (no such package)"。
# 上游 2026-12-22 起 target/linux/rtl9617c 改名为 target/linux/taurus，两套目录都探测。
IMG_MK=""
for d in taurus rtl9617c; do
  if [ -f "target/linux/$d/image/Makefile" ]; then
    IMG_MK="target/linux/$d/image/Makefile"
    break
  fi
done
if [ -n "$IMG_MK" ] && grep -qw 'conntrack-tools' "$IMG_MK"; then
  sed -i 's/\bconntrack-tools\b/conntrack/g' "$IMG_MK"
  echo "✅ 已修正 $IMG_MK 中的 conntrack-tools -> conntrack"
fi

PKG_DIR="package/custom"
mkdir -p "$PKG_DIR"

clone() {  # clone <url> <dir> [branch]
  local url="$1" dir="$2" br="$3"
  [ -d "$dir" ] && { echo "已存在，跳过: $dir"; return 0; }
  echo "--- git clone $url -> $dir ---"
  if [ -n "$br" ]; then
    git clone --depth 1 -b "$br" "$url" "$dir" 2>&1 | tail -3
  else
    git clone --depth 1 "$url" "$dir" 2>&1 | tail -3
  fi
  if [ -d "$dir" ]; then
    echo "✅ 克隆成功: $dir"
    return 0
  fi
  echo "::error::克隆失败: $url"
  return 1
}

# 从 GitHub 仓库 tags 中挑出最新的「稳定版本」tag（不依赖 GitHub API，避免匿名限流）。
# 用法：latest_git_tag <仓库 URL> <tag 正则> <回退 tag>
latest_git_tag() {
  local url="$1" pat="$2" fallback="$3" tag=""
  tag="$(timeout 40 git ls-remote --tags --refs "$url" 2>/dev/null \
    | awk '{print $2}' | sed 's#^refs/tags/##' \
    | grep -E "$pat" | sort -V | tail -n 1 || true)"
  if [ -n "$tag" ]; then
    printf '%s\n' "$tag"
  else
    echo "::warning::无法获取 ${url} 的最新 tag，回退到 ${fallback}" >&2
    printf '%s\n' "$fallback"
  fi
}

# 取 EasyTier 内核最新稳定版（纯数字 tag，排除 rc/beta），并确认对应 aarch64 预编译包已上传。
# 上游 luci-app-easytier 的 version.mk 更新经常滞后（内核已发 v2.7.2 时它仍写 2.7.0），
# 而 easytier/Makefile 是直接按 PKG_VERSION 下载官方 release zip，
# 所以只拉 main 分支不改 version.mk 的话，编出来仍然是旧内核。
# 用法：latest_easytier_version <回退版本号>
latest_easytier_version() {
  local fallback="$1" tag ver code tags
  tags="$(timeout 40 git ls-remote --tags --refs https://github.com/EasyTier/EasyTier 2>/dev/null \
    | awk '{print $2}' | sed 's#^refs/tags/##' \
    | grep -E '^v?[0-9]+(\.[0-9]+)+$' | sort -Vr | head -n 5 || true)"
  for tag in $tags; do
    ver="${tag#v}"
    if command -v curl >/dev/null 2>&1; then
      code="$(curl -sIL --max-time 15 -o /dev/null -w '%{http_code}' \
        "https://github.com/EasyTier/EasyTier/releases/download/v${ver}/easytier-linux-aarch64-v${ver}.zip" || true)"
      [ "$code" = "200" ] || continue
    fi
    printf '%s\n' "$ver"
    return 0
  done
  echo "::warning::无法获取 EasyTier 最新正式版，回退到上游 version.mk 的 ${fallback}" >&2
  printf '%s\n' "$fallback"
}

# ---------------------------------------------------------
# IPK/APK 安装器 feed（dhxdltx/IPK-installer）
# 顶层就是标准 OpenWrt 包目录，直接 src-git 接入即可；feed 名只能用 \w，
# 用下划线不用连字符，否则 scripts/feeds 解析 feeds.conf.default 会报语法错。
# 三个包：luci-app-pkg-installer -> pkg-installer -> pkg-installer-apk。
# ---------------------------------------------------------
if ! grep -q 'src-git ipk_installer ' feeds.conf.default; then
  echo "src-git ipk_installer https://github.com/dhxdltx/IPK-installer.git" >> feeds.conf.default
  echo "✅ 已追加 IPK 安装器 feed: ipk_installer"
fi

# ---------------------------------------------------------
# Vantage 主题/仪表盘 feed（anothaDev/luci-theme-vantage）
# 仓库根目录就是标准 OpenWrt feed（子目录 luci-theme-vantage / luci-app-vantage /
# luci-app-vantage-aps / -traffic / -tailscale / -updater），官方文档即要求
# `src-git vantage <url>`。i18n 中文包由 luci.mk 按 po/zh_Hans 自动生成。
# 版本：默认 auto = 构建时用 git ls-remote 取最新稳定 tag（当前最新 v1.5.2）；
#       检测失败回退 VANTAGE_FALLBACK_TAG (v1.4.0，曾随固件构建验证过)。
#       想固定版本：运行本脚本前 export VANTAGE_TAG=v1.4.0，或改下面的默认值。
# ---------------------------------------------------------
VANTAGE_URL="https://github.com/anothaDev/luci-theme-vantage.git"
VANTAGE_TAG="${VANTAGE_TAG:-auto}"
VANTAGE_FALLBACK_TAG="v1.4.0"

if ! grep -q 'src-git vantage ' feeds.conf.default; then
  if [ "$VANTAGE_TAG" = "auto" ]; then
    VANTAGE_TAG="$(latest_git_tag "$VANTAGE_URL" '^v?[0-9]+(\.[0-9]+)+$' "$VANTAGE_FALLBACK_TAG")"
  fi
  echo "src-git vantage ${VANTAGE_URL};${VANTAGE_TAG}" >> feeds.conf.default
  echo "✅ 已追加 Vantage 主题 feed: vantage (tag ${VANTAGE_TAG})"
fi

# --- Honk 透明代理 feed（kenzok8/openwrt-honk）---
# 依赖的 v2ray-geoip / v2ray-geosite 在 immortalwrt/packages 的 v2ray-geodata 里已有，
# 不要加 kenzok8/small（会与现有包重名冲突）
if ! grep -q 'src-git honk ' feeds.conf.default; then
  echo 'src-git honk https://github.com/kenzok8/openwrt-honk.git' >> feeds.conf.default
  echo "✅ 已追加 honk feed"
fi

# ---------------------------------------------------------
# 插件开关
# ---------------------------------------------------------

ADD_PASSWALL2=false     # luci-app-passwall2
ADD_OPENCLASH=false     # luci-app-openclash ⚠ 依赖 Ruby/Rust，编译极慢
ADD_MOSDNS=false        # luci-app-mosdns
ADD_LUCKY=false         # luci-app-lucky（DDNS + socat）

ADD_OXIDNS=true         # oxidns
ADD_EASYTIER=true       # easytier
ADD_LUMEN=true          # luci-app-lumen（xxosdev/luci-app-lumen，纯 C 边缘网关）

# ---------------------------------------------------------
# passwall2
# ---------------------------------------------------------
if [ "$ADD_PASSWALL2" = "true" ]; then
  clone https://github.com/Openwrt-Passwall/openwrt-passwall2 "$PKG_DIR/openwrt-passwall2" main
  clone https://github.com/xiaorouji/openwrt-passwall-packages "$PKG_DIR/openwrt-passwall-packages" main
fi

# ---------------------------------------------------------
# openclash
# ---------------------------------------------------------
if [ "$ADD_OPENCLASH" = "true" ]; then
  echo "::warning::OpenClash 会触发 Ruby/Rust 编译，耗时极长"
  clone https://github.com/vernesong/OpenClash "$PKG_DIR/OpenClash" master
  mv "$PKG_DIR/OpenClash/luci-app-openclash" "$PKG_DIR/luci-app-openclash" 2>/dev/null
  rm -rf "$PKG_DIR/OpenClash"
fi

# ---------------------------------------------------------
# mosdns
# ---------------------------------------------------------
if [ "$ADD_MOSDNS" = "true" ]; then
  MD_TMP="$(mktemp -d)/mosdns"
  if clone https://github.com/sbwml/luci-app-mosdns "$MD_TMP" v5 \
     && [ -f "$MD_TMP/luci-app-mosdns/Makefile" ]; then
    rm -rf "$PKG_DIR/luci-app-mosdns" "$PKG_DIR/geo2txt"
    cp -r "$MD_TMP/luci-app-mosdns" "$PKG_DIR/"
    if [ -f "$MD_TMP/geo2txt/Makefile" ]; then
      cp -r "$MD_TMP/geo2txt" "$PKG_DIR/"
      echo "✅ 已拷贝: geo2txt（luci-app-mosdns 依赖）"
    fi
    echo "✅ 已拷贝: luci-app-mosdns（本体用 feeds）"
  else
    echo "::error::luci-app-mosdns 拉取失败或结构变化"
  fi
  rm -rf "$MD_TMP"
fi

# --- lucky ---
if [ "$ADD_LUCKY" = "true" ]; then
  clone https://github.com/sirpdboy/luci-app-lucky "$PKG_DIR/luci-app-lucky" main
fi

# --- OxiDNS：纯 LuCI 插件（Makefile 用 $(TOPDIR)/feeds/luci/luci.mk） ---
if [ "$ADD_OXIDNS" = "true" ]; then
  clone https://github.com/svenshi/luci-app-oxidns "$PKG_DIR/luci-app-oxidns" main
  [ -f "$PKG_DIR/luci-app-oxidns/Makefile" ] || { echo "::error::luci-app-oxidns 未拉到"; exit 1; }
fi

# --- EasyTier：仓库内有 easytier / luci-app-easytier + 共享 version.mk ---
# 版本：默认 auto = 构建时取 EasyTier 内核最新正式 tag，覆盖上游 version.mk 里滞后的 EASYTIER_VERSION
#       （easytier/Makefile 按 PKG_VERSION 下载官方预编译 zip，不改 version.mk 就还是旧版）。
#       同时把 LuCI 里「GitHub 接口失败时的默认回退版本」从写死的 v2.7.0 改成同一个版本。
#       检测失败则保留上游 version.mk 原值。想固定版本：运行前 export EASYTIER_VERSION=2.7.2。
EASYTIER_VERSION="${EASYTIER_VERSION:-auto}"
if [ "$ADD_EASYTIER" = "true" ]; then
  ET_TMP="$(mktemp -d)/easytier-src"
  if clone https://github.com/EasyTier/luci-app-easytier "$ET_TMP" main \
     && [ -f "$ET_TMP/easytier/Makefile" ] \
     && [ -f "$ET_TMP/luci-app-easytier/Makefile" ]; then
    rm -rf "$PKG_DIR/easytier" "$PKG_DIR/luci-app-easytier"
    cp -r "$ET_TMP/easytier" "$PKG_DIR/easytier"
    cp -r "$ET_TMP/luci-app-easytier" "$PKG_DIR/luci-app-easytier"
    cp -f "$ET_TMP/version.mk" "$PKG_DIR/version.mk"   # 两个 Makefile 都 -include ../version.mk，必须一起带上

    ET_UPSTREAM_VER="$(sed -n 's/^EASYTIER_VERSION=//p' "$PKG_DIR/version.mk" 2>/dev/null | tr -d '\r' | head -n 1)"
    [ -n "$ET_UPSTREAM_VER" ] || ET_UPSTREAM_VER="2.7.0"
    if [ "$EASYTIER_VERSION" = "auto" ]; then
      ET_VER="$(latest_easytier_version "$ET_UPSTREAM_VER")"
    else
      ET_VER="${EASYTIER_VERSION#v}"
    fi
    if [ -n "$ET_VER" ] && [ "$ET_VER" != "$ET_UPSTREAM_VER" ]; then
      sed -i "s/^EASYTIER_VERSION=.*/EASYTIER_VERSION=${ET_VER}/" "$PKG_DIR/version.mk"
      echo "ℹ️ EasyTier 版本: 上游 version.mk=${ET_UPSTREAM_VER} → ${ET_VER}"
    else
      ET_VER="$ET_UPSTREAM_VER"
      echo "ℹ️ EasyTier 版本: ${ET_VER}（与上游 version.mk 一致）"
    fi
    # LuCI 的状态页版本取自 easytier-core -V（已是新版）；这里同步「下载/回退默认值」，避免界面兜底仍指向 v2.7.0
    for etf in \
      "$PKG_DIR/luci-app-easytier/luasrc/controller/easytier.lua" \
      "$PKG_DIR/luci-app-easytier/root/usr/share/easytier/download.sh" \
      "$PKG_DIR/luci-app-easytier/root/etc/init.d/easytier"; do
      [ -f "$etf" ] && sed -i "s/\"v2\.7\.0\"/\"v${ET_VER}\"/g" "$etf"
    done
    echo "✅ 已就绪: easytier / luci-app-easytier (EasyTier ${ET_VER})"
  else
    echo "::error::EasyTier 拉取失败或结构变化"; exit 1
  fi
  rm -rf "$ET_TMP"
fi

# --- Lumen：单包仓库（仓库根目录即 Makefile），直接克隆到 package/custom ---
# 与 oxidns 同样不走 feed。版本：默认 auto = 构建时取最新 tag（当前仅 v1.2.1-r9）；
# 检测失败回退 LUMEN_FALLBACK_TAG。想固定版本：运行前 export LUMEN_TAG=v1.2.1-r9。
# 依赖：luci-base / rpcd / ucode(-mod-fs/-uci/-ubus) / libopenssl / libuci /
#       libjson-c / nftables-json / ca-bundle（均已在 config 或由 + 依赖自动选中）。
LUMEN_URL="https://github.com/xxosdev/luci-app-lumen"
LUMEN_TAG="${LUMEN_TAG:-auto}"
LUMEN_FALLBACK_TAG="v1.2.1-r9"
if [ "$ADD_LUMEN" = "true" ]; then
  if [ "$LUMEN_TAG" = "auto" ]; then
    LUMEN_TAG="$(latest_git_tag "$LUMEN_URL" '^v?[0-9]+(\.[0-9]+)+(-r[0-9]+)?$' "$LUMEN_FALLBACK_TAG")"
  fi
  LUMEN_TMP="$(mktemp -d)/luci-app-lumen"
  if clone "$LUMEN_URL" "$LUMEN_TMP" "$LUMEN_TAG" \
     && [ -f "$LUMEN_TMP/Makefile" ]; then
    rm -rf "$PKG_DIR/luci-app-lumen"
    cp -a "$LUMEN_TMP" "$PKG_DIR/luci-app-lumen"
    rm -rf "$PKG_DIR/luci-app-lumen/.git" "$PKG_DIR/luci-app-lumen/.github"
    echo "✅ 已就绪: luci-app-lumen (tag ${LUMEN_TAG})"
  else
    echo "::error::Lumen 拉取失败或结构变化"; exit 1
  fi
  rm -rf "$LUMEN_TMP"
fi

# 推进 packages feed 到包含 rust "disable ci llvm download" 修复的上游提交
# 仅当当前仍是旧 pin 时才替换，避免以后上游更新 pin 后被反向降级
if [ -f feeds.conf.default ] && \
   grep -q 'immortalwrt/packages\.git\^7a34fbb3596b47fd6d6438263f2d3d578c8f5c7c' feeds.conf.default; then
  sed -i 's#immortalwrt/packages\.git\^7a34fbb3596b47fd6d6438263f2d3d578c8f5c7c#immortalwrt/packages.git^a8bb6e7864de58165d50f1251a659ff7d53f2a20#' feeds.conf.default
  echo "✅ packages feed 已推进到 a8bb6e78（含 rust ci-llvm 修复）"
fi


# ---------------------------------------------------------
# MaoFan（猫饭）主题 + 仪表盘（huladabang/luci-theme-maofan）
#
# 不把主题源码/二进制塞进本仓库：构建时从官方 GitHub Release 下载
#   maofan-data_<ver>_all.ipk
#   luci-app-maofan_<ver>_all.ipk
#   luci-theme-maofan_<ver>_all.ipk
#   maofan-stun-linux-arm64（零依赖 STUN 探测工具，RTL9617C 为 aarch64）
# 按官方 install.sh 的「解包模式」（tar.gz 内的 data.tar.gz）直接释放到
# files/，随后 workflow 会把 files/ 整体移进 openwrt/files 打进 rootfs。
# 默认主题、主题注册、collector 服务启用由仓库内的
#   files/etc/config/luci
#   files/etc/uci-defaults/99-luci-theme-maofan
# 负责。argon 主题已从 configs/rtl9617c.config 与 .config 中移除。
#
# 版本：默认 auto = 构建时自动检测最新 Release
#   1) mao.fan 官方 latest.json（给出包版本号）；
#   2) git ls-remote 最新稳定 tag（不依赖 GitHub API，避免匿名限流）；
#   3) GitHub API releases/latest；
#   4) 全失败则回退 MAOFAN_FALLBACK_TAG / MAOFAN_FALLBACK_VER。
# 包文件名会以该 Release 的 SHA256SUMS.txt 为准校正（自动适配 -r1 / -r2 等后缀），
# 再按 SHA256 校验（校验不上直接失败）。
# 想固定旧版本：运行脚本前 export MAOFAN_TAG=v1.3.4 MAOFAN_VER=1.3.4-r1
# （两者都手动指定时完全跳过联网检测）。
# ---------------------------------------------------------
MAOFAN_REPO="huladabang/luci-theme-maofan"
MAOFAN_TAG="${MAOFAN_TAG:-auto}"
MAOFAN_VER="${MAOFAN_VER:-auto}"
MAOFAN_FALLBACK_TAG="v1.3.6"
MAOFAN_FALLBACK_VER="1.3.6-r1"
MAOFAN_STUN_ASSET="maofan-stun-linux-arm64"

# 从 latest.json 的包版本号推 Release tag：1.3.6 -> v1.3.6；1.3.6-r2 -> v1.3.6
maofan_tag_from_ver() {
  local v="$1"
  v="${v#v}"
  printf 'v%s\n' "${v%-r*}"
}

# 由 Release tag 推 ipk 包版本：v1.3.6 -> 1.3.6-r1；v1.3.6-r2 -> 1.3.6-r2
maofan_ver_from_tag() {
  local t="${1#v}"
  case "$t" in
    *-r*) printf '%s\n' "$t" ;;
    *)    printf '%s-r1\n' "$t" ;;
  esac
}

# 解析出最终使用的「<tag> <ver>」输出到 stdout（诊断信息走 stderr，避免被捕获）
resolve_maofan_version() {
  local tag="$MAOFAN_TAG" ver="$MAOFAN_VER" latest=""

  # 两者都手动指定：直接用，不联网
  if [ "$tag" != "auto" ] && [ "$ver" != "auto" ]; then
    echo "$tag $ver"
    return 0
  fi

  if [ "$tag" = "auto" ]; then
    # 1) 官方 latest.json（拿到的是包版本号）
    latest="$(curl -fsSL --connect-timeout 10 --max-time 20 'https://mao.fan/openwrt/theme/latest.json' 2>/dev/null \
      | tr -d '\n' | sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 || true)"
    if [ -n "$latest" ]; then
      tag="$(maofan_tag_from_ver "$latest")"
    fi
    # 2) git ls-remote 最新稳定 tag
    if [ "$tag" = "auto" ]; then
      latest="$(timeout 40 git ls-remote --tags --refs "https://github.com/${MAOFAN_REPO}.git" 2>/dev/null \
        | awk '{print $2}' | sed 's#^refs/tags/##' \
        | grep -E '^v?[0-9]+(\.[0-9]+)+(-r[0-9]+)?$' | sort -V | tail -n 1 || true)"
      [ -n "$latest" ] && tag="$latest"
    fi
    # 3) GitHub API releases/latest
    if [ "$tag" = "auto" ]; then
      latest="$(curl -fsSL --connect-timeout 10 --max-time 20 "https://api.github.com/repos/${MAOFAN_REPO}/releases/latest" 2>/dev/null \
        | tr -d '\n' | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 || true)"
      [ -n "$latest" ] && tag="$latest"
    fi
    # 4) 全部失败：回退内置可用版本
    if [ "$tag" = "auto" ]; then
      echo "::warning::MaoFan 最新版本检测失败，回退到 ${MAOFAN_FALLBACK_TAG} (${MAOFAN_FALLBACK_VER})" >&2
      echo "${MAOFAN_FALLBACK_TAG} ${MAOFAN_FALLBACK_VER}"
      return 0
    fi
    # 统一带 v 前缀（git/API 可能返回 1.3.6 无 v）
    case "$tag" in v*) ;; *) tag="v$tag" ;; esac
  fi

  if [ "$ver" = "auto" ]; then
    ver="$(maofan_ver_from_tag "$tag")"
  fi
  echo "$tag $ver"
}

add_maofan() {
  local workspace files_dir tmp fname base ok ipk fx f sums_ver
  local pkgs resolved
  workspace="${GITHUB_WORKSPACE:-$(cd "$(dirname "$0")" && pwd)}"
  files_dir="$workspace/files"
  if [ ! -d "$files_dir" ]; then
    echo "::error::未找到 files 目录: $files_dir"
    return 1
  fi

  # 解析版本（自动检测最新，失败回退；也可用环境变量固定）
  resolved="$(resolve_maofan_version)"
  MAOFAN_TAG="${resolved%% *}"
  MAOFAN_VER="${resolved##* }"
  if [ -z "$MAOFAN_TAG" ] || [ "$MAOFAN_TAG" = "auto" ] || [ -z "$MAOFAN_VER" ] || [ "$MAOFAN_VER" = "auto" ]; then
    echo "::error::MaoFan 版本解析失败（tag=${MAOFAN_TAG} ver=${MAOFAN_VER}）"
    return 1
  fi
  echo "ℹ️ MaoFan 构建版本: Release ${MAOFAN_TAG}（ipk ${MAOFAN_VER}）"

  tmp="$(mktemp -d)"

  # 先取 SHA256SUMS.txt（同时用于确定实际包版本与完整性校验）
  ok=0
  for base in \
    "https://github.com/${MAOFAN_REPO}/releases/download/${MAOFAN_TAG}" \
    "https://mao.fan/openwrt/theme/releases/${MAOFAN_TAG}"; do
    if curl -fsSL --retry 2 --retry-delay 2 --connect-timeout 15 --max-time 120 \
         -o "$tmp/SHA256SUMS.txt" "$base/SHA256SUMS.txt"; then
      ok=1
      break
    fi
  done
  if [ "$ok" != "1" ]; then
    echo "::error::MaoFan SHA256SUMS.txt 下载失败（Release ${MAOFAN_TAG}，GitHub 与 mao.fan CDN 均不可用）"
    rm -rf "$tmp"
    return 1
  fi

  # 以 SHA256SUMS.txt 中的实际包名为准校正包版本（例如 -r2 后缀）
  sums_ver="$(awk '{print $2}' "$tmp/SHA256SUMS.txt" | sed -n 's/^maofan-data_\(.*\)_all\.ipk$/\1/p' | head -n 1)"
  if [ -n "$sums_ver" ] && [ "$sums_ver" != "$MAOFAN_VER" ]; then
    echo "ℹ️ 按 SHA256SUMS.txt 校正 MaoFan 包版本: ${MAOFAN_VER} -> ${sums_ver}"
    MAOFAN_VER="$sums_ver"
  fi
  pkgs="maofan-data_${MAOFAN_VER}_all.ipk luci-app-maofan_${MAOFAN_VER}_all.ipk luci-theme-maofan_${MAOFAN_VER}_all.ipk"

  # 下载三件套与 STUN（优先 GitHub Release，失败自动切 mao.fan 官方 CDN）
  for fname in $pkgs $MAOFAN_STUN_ASSET; do
    ok=0
    for base in \
      "https://github.com/${MAOFAN_REPO}/releases/download/${MAOFAN_TAG}" \
      "https://mao.fan/openwrt/theme/releases/${MAOFAN_TAG}"; do
      if curl -fsSL --retry 2 --retry-delay 2 --connect-timeout 15 --max-time 300 \
           -o "$tmp/$fname" "$base/$fname"; then
        ok=1
        break
      fi
    done
    if [ "$ok" != "1" ]; then
      echo "::error::MaoFan 下载失败: $fname（Release ${MAOFAN_TAG}，GitHub 与 mao.fan CDN 均不可用）"
      rm -rf "$tmp"
      return 1
    fi
  done

  # SHA256 校验（对应 release 的 SHA256SUMS.txt）
  : > "$tmp/verify.sums"
  for fname in $pkgs $MAOFAN_STUN_ASSET; do
    grep -F "  $fname" "$tmp/SHA256SUMS.txt" >> "$tmp/verify.sums" || true
  done
  if [ -s "$tmp/verify.sums" ]; then
    if ! (cd "$tmp" && sha256sum -c verify.sums >/dev/null); then
      echo "::error::MaoFan 安装包 SHA256 校验失败"
      rm -rf "$tmp"
      return 1
    fi
    echo "✅ MaoFan 安装包 SHA256 校验通过"
  else
    echo "::warning::SHA256SUMS.txt 中未找到 MaoFan 安装包条目，跳过校验"
  fi

  # 三件套 ipk 解包（.ipk 为 tar.gz 包装，内含 data.tar.gz）→ 直接落到 files/
  for fname in $pkgs; do
    ipk="$tmp/$fname"
    fx="$tmp/unpack_$(basename "$fname" .ipk)"
    mkdir -p "$fx"
    if ! tar -xzf "$ipk" -C "$fx"; then
      echo "::error::解包失败: $fname"
      rm -rf "$tmp"
      return 1
    fi
    if [ ! -f "$fx/data.tar.gz" ]; then
      echo "::error::$fname 结构异常（缺少 data.tar.gz）"
      rm -rf "$tmp"
      return 1
    fi
    if ! tar -xzf "$fx/data.tar.gz" --no-same-owner -C "$files_dir"; then
      echo "::error::释放文件失败: $fname"
      rm -rf "$tmp"
      return 1
    fi
  done

  # STUN 探测工具（aarch64 静态二进制）
  install -D -m 0755 "$tmp/$MAOFAN_STUN_ASSET" "$files_dir/usr/libexec/maofan-stun" || {
    echo "::error::安装 maofan-stun 失败"
    rm -rf "$tmp"
    return 1
  }

  rm -rf "$tmp"

  # 关键文件存在性检查
  for f in \
    www/luci-static/maofan/cascade.css \
    www/luci-static/maofan/login.css \
    usr/share/ucode/luci/template/themes/maofan/header.ut \
    usr/share/maofan/collector.uc \
    etc/init.d/maofan-collector \
    usr/libexec/maofan-stun; do
    if [ ! -e "$files_dir/$f" ]; then
      echo "::error::MaoFan 解包不完整，缺少 files/$f"
      return 1
    fi
  done
  echo "✅ MaoFan ${MAOFAN_TAG} / ${MAOFAN_VER} 三件套 + STUN 已解包到 files/"
}

add_maofan

echo "=========================================="
echo "diy-part1.sh 完成"
echo "=========================================="
