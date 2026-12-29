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
#     - Vantage 主题 + 仪表盘（anothaDev/luci-theme-vantage，追加 src-git feed，锁定 tag v1.4.0）
#     - MaoFan（猫饭）主题 + 仪表盘（huladabang/luci-theme-maofan，构建时下载官方 Release ipk 解包进 files/，默认主题）
#     - Lumen 边缘网关（xxosdev/luci-app-lumen，单包仓库，克隆到 package/custom，锁定 tag v1.2.1-r9）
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
# `src-git vantage <url>`；锁定 tag v1.4.0（与设备端手动安装的 APK 版本一致，
# 想升级只改这里的 tag）。i18n 中文包由 luci.mk 按 po/zh_Hans 自动生成。
# ---------------------------------------------------------
if ! grep -q 'src-git vantage ' feeds.conf.default; then
  echo 'src-git vantage https://github.com/anothaDev/luci-theme-vantage.git;v1.4.0' >> feeds.conf.default
  echo "✅ 已追加 Vantage 主题 feed: vantage (tag v1.4.0)"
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

# --- EasyTier：仓库内有 easytier / easytier-noweb / luci-app-easytier + 共享 version.mk ---
if [ "$ADD_EASYTIER" = "true" ]; then
  ET_TMP="$(mktemp -d)/easytier-src"
  if clone https://github.com/EasyTier/luci-app-easytier "$ET_TMP" main \
     && [ -f "$ET_TMP/easytier/Makefile" ] \
     && [ -f "$ET_TMP/luci-app-easytier/Makefile" ]; then
    rm -rf "$PKG_DIR/easytier" "$PKG_DIR/luci-app-easytier"
    cp -r "$ET_TMP/easytier" "$PKG_DIR/easytier"
    cp -r "$ET_TMP/luci-app-easytier" "$PKG_DIR/luci-app-easytier"
    cp -f "$ET_TMP/version.mk" "$PKG_DIR/version.mk"   # 两个 Makefile 都 -include ../version.mk，必须一起带上
    echo "✅ 已就绪: easytier / luci-app-easytier"
  else
    echo "::error::EasyTier 拉取失败或结构变化"; exit 1
  fi
  rm -rf "$ET_TMP"
fi

# --- Lumen：单包仓库（仓库根目录即 Makefile），直接克隆到 package/custom ---
# 与 oxidns 同样不走 feed；锁定 tag v1.2.1-r9（与设备端已装 APK 版本一致）。
# 依赖：luci-base / rpcd / ucode(-mod-fs/-uci/-ubus) / libopenssl / libuci /
#       libjson-c / nftables-json / ca-bundle（均已在 config 或由 + 依赖自动选中）。
if [ "$ADD_LUMEN" = "true" ]; then
  LUMEN_TMP="$(mktemp -d)/luci-app-lumen"
  if clone https://github.com/xxosdev/luci-app-lumen "$LUMEN_TMP" v1.2.1-r9 \
     && [ -f "$LUMEN_TMP/Makefile" ]; then
    rm -rf "$PKG_DIR/luci-app-lumen"
    cp -a "$LUMEN_TMP" "$PKG_DIR/luci-app-lumen"
    rm -rf "$PKG_DIR/luci-app-lumen/.git" "$PKG_DIR/luci-app-lumen/.github"
    echo "✅ 已就绪: luci-app-lumen (tag v1.2.1-r9)"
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
# 升级主题：同时修改 MAOFAN_TAG / MAOFAN_VER；如需校验可对照 release 的
# SHA256SUMS.txt（脚本会自动下载并校验，校验不上会直接失败）。
# ---------------------------------------------------------
MAOFAN_TAG="v1.3.4"
MAOFAN_VER="1.3.4-r1"
MAOFAN_STUN_ASSET="maofan-stun-linux-arm64"

add_maofan() {
  local workspace files_dir tmp fname base ok ipk fx f
  workspace="${GITHUB_WORKSPACE:-$(cd "$(dirname "$0")" && pwd)}"
  files_dir="$workspace/files"
  if [ ! -d "$files_dir" ]; then
    echo "::error::未找到 files 目录: $files_dir"
    return 1
  fi

  local pkgs="maofan-data_${MAOFAN_VER}_all.ipk luci-app-maofan_${MAOFAN_VER}_all.ipk luci-theme-maofan_${MAOFAN_VER}_all.ipk"

  tmp="$(mktemp -d)"

  # 下载（优先 GitHub Release，失败自动切 mao.fan 官方 CDN）
  for fname in $pkgs $MAOFAN_STUN_ASSET SHA256SUMS.txt; do
    ok=0
    for base in \
      "https://github.com/huladabang/luci-theme-maofan/releases/download/${MAOFAN_TAG}" \
      "https://mao.fan/openwrt/theme/releases/${MAOFAN_TAG}"; do
      if curl -fsSL --retry 2 --retry-delay 2 --connect-timeout 15 --max-time 300 \
           -o "$tmp/$fname" "$base/$fname"; then
        ok=1
        break
      fi
    done
    if [ "$ok" != "1" ]; then
      echo "::error::MaoFan 下载失败: $fname（GitHub Release 与 mao.fan CDN 均不可用）"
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
  echo "✅ MaoFan ${MAOFAN_VER} 三件套 + STUN 已解包到 files/"
}

add_maofan

echo "=========================================="
echo "diy-part1.sh 完成"
echo "=========================================="
