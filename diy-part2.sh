#!/bin/bash
#
# 基于 P3TERX/Actions-OpenWrt 模板改造
# File name: diy-part2.sh
# Description: RTL9617C OpenWrt DIY script part 2（在 .config 加载之后运行，cwd = openwrt 根目录）
#
#   1) 时区 Asia/Shanghai (CST-8)
#   2) 校验 files/www/iptv.m3u8 是否被带入（只校验，不生成）
#   3) 修补 honk control.sh：识别 modules.builtin 中无路径前缀的 sch_ingress（否则 preflight 误报缺模块）
#
# 本仓库原则：**除下面这两项，其余全部保持 ponwrt 上游默认**。
#   - 不改默认 LAN 地址（上游 192.168.1.1）
#   - 不改主机名（上游 OpenWrt）
#   - 不改主题（ponwrt 用 ImmortalWrt 的 luci feeds，默认已是 argon）
#   - 不加固件版本后缀（保持上游 DISTRIB_DESCRIPTION 原样）
#
# 想改其中任何一项时，在对应位置显式加回改写逻辑即可。

set -euo pipefail

echo "=========================================="
echo "默认值定制：时区 (diy-part2.sh)"
echo "=========================================="

# ---------------------------------------------------------
# 1. 修改 config_generate 的默认值（首次开机生成的 /etc/config/system）
#   只动时区，LAN / 主机名等保持上游。
# ---------------------------------------------------------
CFG="package/base-files/files/bin/config_generate"

if [ -f "$CFG" ]; then
  sed -i "s/option timezone.*/option timezone 'CST-8'/" "$CFG"
  sed -i "s/option zonename.*/option zonename 'Asia\/Shanghai'/" "$CFG"
  echo "✅ config_generate 默认时区 -> CST-8 / Asia/Shanghai"
else
  echo "::warning::未找到 $CFG，跳过默认值修改"
fi

# ---------------------------------------------------------
# 2. 校验 IPTV 列表已随 files/ 带入
#    workflow 在上一步已执行 `mv files openwrt/files`，OpenWrt 构建系统会把
#    files/ 的内容原样覆盖进 rootfs。这里只做存在性与内容校验，出问题早报错。
#    → 最终固件里的路径：/www/iptv.m3u8
#    → 访问地址：http://192.168.1.1/iptv.m3u8
# ---------------------------------------------------------
IPTV="files/www/iptv.m3u8"

if [ -f "$IPTV" ]; then
  if head -n 1 "$IPTV" | grep -q '^#EXTM3U'; then
    echo "✅ IPTV 列表已带入: /www/iptv.m3u8 ($(grep -c '^#EXTINF' "$IPTV") 个频道, $(wc -c < "$IPTV") 字节)"
  else
    echo "::error::$IPTV 首行不是 #EXTM3U，文件可能损坏"
    exit 1
  fi
else
  echo "::warning::files/www/iptv.m3u8 不存在，固件将不含 IPTV 列表"
fi

# ---------------------------------------------------------
# 3. 修补 honk 的 modules.builtin 检测（sch_ingress 在当前内核里是内置编译 =y）
#    OpenWrt 生成的 /lib/modules/$(uname -r)/modules.builtin 条目没有路径前缀
#    （形如 "sch_ingress.ko"），而 honk control.sh 的 module_available() 只匹配
#    "/sch_ingress.ko"，preflight 会误报“缺少内核模块 sch_ingress”，导致启不来。
#    补丁把正则改为 (^|/) 两种形式都能匹配；上游若已修复则自动跳过。
# ---------------------------------------------------------
HONK_CTL="package/feeds/honk/honk/files/control.sh"
[ -f "$HONK_CTL" ] || HONK_CTL="feeds/honk/honk/files/control.sh"
if [ -f "$HONK_CTL" ]; then
  OLD_RE_GREP='grep -Eq "/${1}\.ko$|/${module_path}\.ko$"'
  NEW_RE_GREP='grep -Eq "(^|/)${1}\.ko$|(^|/)${module_path}\.ko$"'
  # 上游 kenzok8/openwrt-honk 自行修复后的写法（两种模块名合并到一组括号里）
  UPSTREAM_RE_GREP='grep -Eq "(^|/)(${1}|${module_path})\.ko$"'
  if grep -Fq "$OLD_RE_GREP" "$HONK_CTL"; then
    # 用 awk 的字面量替换（index/substr），避开 sed 对 $ 与反斜杠的转义差异
    OLD="$OLD_RE_GREP" NEW="$NEW_RE_GREP" awk '
      BEGIN { old = ENVIRON["OLD"]; new = ENVIRON["NEW"] }
      { p = index($0, old); if (p > 0) $0 = substr($0, 1, p - 1) new substr($0, p + length(old)); print }
    ' "$HONK_CTL" > "$HONK_CTL.tmp" && mv "$HONK_CTL.tmp" "$HONK_CTL"
    echo "✅ 已修补 honk control.sh：modules.builtin 无路径前缀也能识别（sch_ingress 内置）"
  elif grep -Fq "$NEW_RE_GREP" "$HONK_CTL" || grep -Fq "$UPSTREAM_RE_GREP" "$HONK_CTL"; then
    echo "✅ honk control.sh 已支持 modules.builtin 无路径前缀匹配（补丁已打或上游已修复）"
  else
    echo "::warning::honk control.sh 未找到预期的 modules.builtin 检测行（上游可能已改动），请人工确认"
  fi
  if grep -Fq "$OLD_RE_GREP" "$HONK_CTL"; then
    echo "::error::honk control.sh 修补失败：旧检测逻辑仍存在"
    exit 1
  fi
else
  echo "::warning::未找到 honk control.sh，跳过 sch_ingress 内置检测修补"
fi

echo "=========================================="
echo "diy-part2.sh 完成"
echo "=========================================="
