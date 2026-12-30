# Actions-OpenWrt-RTL9617C

用 GitHub Actions 编译 **Realtek RTL9617C（Taurus）** 10G-PON 光猫的原生 OpenWrt 固件（Linux 6.18）。

源码、feeds 与机型定义来自上游 [`lyq1996/rtl9617c-openwrt`](https://github.com/lyq1996/rtl9617c-openwrt)（默认分支 `refactor`，已内置 [`crysister/rtl9617c-packages`](https://github.com/crysister/rtl9617c-packages) 聚合源），同时兼容切换至 [`crysister/rtl9617c-immortalwrt`](https://github.com/crysister/rtl9617c-immortalwrt)。本仓库在保留 RTL9617C 全套原生硬件卸载的基础上，内置常用插件组合与 IPTV 列表定制，并与 Airoha AN758x 仓库（[`jsntit/Actions-OpenWrt-Pon`](https://github.com/jsntit/Actions-OpenWrt-Pon)）完全解耦，独立享有 10 GB Actions 缓存与独立 Release 管理。

一共三个 workflow，各管一件事：

| Workflow | 干什么 | 什么时候用 |
|---|---|---|
| **Toolchain Builder** | 只编工具链（约 20~40 分钟），结果存进缓存 | 上游升了 GCC / 改了 `toolchain/`，或者想提前把工具链准备好 |
| **RTL9617C OpenWrt Builder** | 编固件并发布 Release（tag 前缀 `rtl9617c-`） | 平时编固件都走这个 |
| **Update Checker** | 每 6 小时检查 `crysister/rtl9617c-immortalwrt@master` 及其 `rtl9617c` / `rtl9617c_toys` feed 的提交（上游指纹）；发现尚无对应的「同指纹 + 目标机型组合」Release 时，**自动触发 RTL9617C OpenWrt Builder（`profile=youhua_pt1500_h10_2p5g+tianyi_tyfca1_2p5g`）一次编出 PT1500-H10-CT 与 TYFCA1 两款固件并发布同一个 Release** | 全自动巡检 + 自动构建，也可手动点一次立即检查 |

工具链编一次可以一直复用，固件构建会自动跳过那一段。两者通过**工具链指纹**（`.github/scripts/toolchain-fingerprint.sh`）对上同一份缓存。

---

## 快速开始

### 平时编固件

1. 打开仓库的 **Actions** 页面，左侧选 **RTL9617C OpenWrt Builder**
2. 点 **Run workflow**，核对参数（默认分支 `main`）：
   - **source**：默认 `lyq1996/rtl9617c-openwrt`（也可选 `crysister/rtl9617c-immortalwrt` 或 `fork`）
   - **branch**：默认 `auto`，**按 `source` 自动切换**（`lyq1996` → `refactor`，`crysister` → `master`），无需手动修改；需要编指定分支时才手填覆盖
   - **soc**：`rtl9617c`
   - **profile**：下拉选机型；默认第一项 `youhua_pt1500_h10_2p5g+tianyi_tyfca1_2p5g` = 一次同时编 **PT1500-H10-CT + TYFCA1** 两款（Update Checker 自动构建用的就是它）；`A+B` 可任意组合多款；`all` = 全部 10 款（仅手动使用）
   - **profile_custom**：一般留空；上游新增下拉里还没有的机型时才填，**填了会覆盖上面的选择**（同样支持 `A+B`）
   - **config_file**：`auto`（自动加载 `configs/rtl9617c.config`）
   - **reuse_toolchain**：`true`（默认）= 命中缓存跳过工具链；`false` = 强制重编工具链
3. 跑完后在 **Releases** 里下载 `sysupgrade.itb` / `-recovery.itb`，或在本轮 Actions 页面底部下载 Artifacts

### 想单独先把工具链编好

1. Actions 页面左侧选 **Toolchain Builder**
2. 点 **Run workflow**（在默认分支 `main` 上运行，缓存可被全仓库所有分支共享）：
   - **source / branch**：与固件构建保持一致（`branch` 保持 `auto` 即可按 `source` 自动匹配）
   - **soc**：`rtl9617c`
   - **force_rebuild**：`false`（默认）= 已有缓存则跳过；`true` = 强制重编
3. 编完缓存就存好了，之后跑 **RTL9617C OpenWrt Builder** 会自动命中

---

## 支持机型表

均采用 `taurus/generic` + `PER_DEVICE_ROOTFS=y`，构建系统会按机型自动合入 `target/linux/taurus/image/Makefile` 中定义的专属驱动包：

| `profile` | 型号 | 硬件与专属包说明 |
|---|---|---|
| `youhua_pt1500_h10_2p5g` | 友华 Youhua PT1500-H10 (2.5G) | 10G PON + 2.5G 口 + **原生 ARM64 FXS 电话口**（自动并入 `kmod-rtl9617c-fxs`、`rtl9617c-fxs-tools`、`luci-app-rtl9617c-fxs` 及中文包） |
| `youhua_pt1500_h01_2p5g` | 友华 Youhua PT1500-H01 (2.5G) | 10G PON + 2.5G 口，无电话口精简版 |
| `youhua_pt1570_h10_cu_2p5g` | 友华 Youhua PT1570-H10-CU (2.5G) | 10G PON + 2.5G 口 + **Wi-Fi 6 WFO 硬件加速**（自动并入 `wpad-mbedtls`、`kmod-rtw89-8852ce`、`kmod-rtw89-8192xbe`、`kmod-rtl9617c-wfo`） |
| `youhua_pt1570_h10_ct_2p5g` | 友华 Youhua PT1570-H10-CT (2.5G) | 10G PON + 2.5G 口 + **Wi-Fi 6 WFO 硬件加速**（电信版，与 CU 版同配置） |
| `tianyi_tyfza1_2p5g` | 天邑 Tianyi TYFZA1 (2.5G) | 10G PON + 2.5G 口 + **Wi-Fi 6 WFO 硬件加速** + **原生 ARM64 FXS 电话口与 H.248 语音网关**（通用配置启用 `kmod-rtl9617c-fxs`、`rtl9617c-fxs-tools`、`luci-app-rtl9617c-fxs`、`rtl9617c-fxs-h248` 及中文包；与复古 56k 拨号包互斥） |
| `tianyi_tyfca1_2p5g` | 天邑 Tianyi TYFCA1 (2.5G) | 2026-12 新增机型，RTL9607DM GPON ONT + 2.5G 口 + Wi-Fi 6；SPI-NAND 仅 IO0/IO1 接线、PON 激光使能走 switch GPIO 139 |
| `youhua_pt1570_r10_4ge` | 友华 Youhua PT1570-R10 (4GE) | 10G PON + 4 个千兆网口 + **Wi-Fi 6 WFO 硬件加速**，无电话口 |
| `tianyi_tyfza1_4ge` | 天邑 Tianyi TYFZA1 (4GE FPGA) | 4GE 版 TYFZA1，Wi-Fi 6 WFO + FXS/H.248 |
| `tianyi_tyfza1_2p5g_asic` | 天邑 Tianyi TYFZA1 (2.5G ASIC) | ASIC / UMM1001M 版 TYFZA1，Wi-Fi 6 WFO + FXS/H.248 |
| `tianyi_tyfza1_4ge_asic` | 天邑 Tianyi TYFZA1 (4GE ASIC) | 4GE ASIC / UMM1001M 版 TYFZA1，Wi-Fi 6 WFO + FXS/H.248 |
| `youhua_pt1500_h10_2p5g+tianyi_tyfca1_2p5g` | **默认组合**：PT1500-H10-CT + TYFCA1 | 一次构建里同时勾中两台（`MULTI_PROFILE=y`），各生成一份带自己专属驱动包的固件，放进同一个 Release；Update Checker 自动构建用这个组合 |
| `all` | 以上全部机型 | 一次编译所选源码支持的全部 RTL9617C 机型（仅手动使用，耗时长；Update Checker 不再使用） |

> 注：2026-12 上游两边机型表已对齐，以上 10 款在 `lyq1996/rtl9617c-openwrt` 与 `crysister/rtl9617c-immortalwrt` 均有定义，不再区分源码限制。`fork` 源码不做机型限制，请自行确认设备表。

---

## 内置能力与插件

### 1. RTL9617C 原生硬件栈（来自主仓与 `feeds/rtl9617c`）

- **10G-PON 原生协议栈**：`rtl9617c-pon-control`（C11 + Rust OMCI/OAM）+ `luci-app-rtl9617c-pon`（光功率 DDMI 遥测、LOID/SN 认证、CPU 调频、IPTV & 组播页）
- **双核 800 MHz PE0/PE1 协处理器卸载**：`rtl9617c-pe-offload` + `luci-app-rtl9617c-pe`（FQ-CoDel / IPSec ESP / SRv6 / IPTV 组播硬件直发 / 闲时自动关钟省电）
- **智能硬件流控与首包 DPI（v2）**：`luci-app-rtl9617c-qos-v2`（TLS/QUIC SNI 首包识别、8-VoQ 硬件队列、POL2 硬件限速与流量审计；与 v1 `luci-app-rtl9617c-qos` 互斥）
- **硬件转发与网络基础**：L2/L3 FE 流表卸载（`kmod-nf-flow`、`kmod-nft-offload`、`kmod-nf-conntrack-bridge`、`kmod-nft-tproxy`）、`kmod-wireguard`、`kmod-tcp-bbr`、`kmod-sched-cake`
- **状态页温度挂件**：`luci-app-rtl9617c-status-temp`（来自 `rtl9617c_toys` feed），在 LuCI「状态 → 总览」插入 SoC 温度行；若 `autocore` / `tempinfo` 已显示温度会自动去重，无需给 `feeds/luci` 打补丁。上游已弃用旧的 `apply-luci-patches.sh` 方案。

### 2. 附加插件组合

> 2026-12-17 已移除 frpc / zerotier / homeproxy / gecoosac / FTTR / squishybird；下表为当前实际编进固件的组合。

| 插件 | 本体 / 关键依赖 | 来源说明 |
|---|---|---|
| `luci-app-honk` | `honk`、`kmod-sched-core`、`kmod-sched-bpf`、`kmod-veth`、`kmod-nft-queue`、`v2ray-geoip`、`v2ray-geosite` | `kenzok8/openwrt-honk` feed（`diy-part1.sh` 追加 `src-git honk`）；内核需 BTF / CGROUP_BPF / KPROBES 等 |
| `luci-app-oxidns` | `oxidns`（核心运行时由设备端在线安装，LuCI 只做管理） | `svenshi/luci-app-oxidns`，`diy-part1.sh` 克隆到 `package/custom`（默认开机不自启） |
| `luci-app-easytier` | `easytier`、`easytier-cli` | `EasyTier/luci-app-easytier`，`diy-part1.sh` 克隆到 `package/custom`；构建时自动把其 `version.mk` 覆盖为 EasyTier 最新正式版（当前 `2.7.2`；上游 `version.mk` 更新滞后，仍写 `2.7.0`），失败保留上游值，并同步 LuCI 的回退默认版本 |
| `luci-app-pkg-installer` | `pkg-installer`、`pkg-installer-apk` | `dhxdltx/IPK-installer` feed（`diy-part1.sh` 追加 `src-git ipk_installer`） |
| `luci-app-rtl9617c-multiwan` | `rtl9617c-mwan-tcn`、`kmod-macvlan` | 上游 `rtl9617c` feed（自带）；与 pon-bridge 运行期互斥 |
| `luci-app-rtl9617c-client-stats` | – | 上游 `rtl9617c_toys` feed（自带）；概览页增加 IPv6 / 速率 / 流量列 |
| `luci-app-rtl9617c-pon-bridge` | – | 上游 `rtl9617c_toys` feed（自带）；PON L2 硬件桥接助手 |
| `luci-app-rtl9617c-iptv-v2` | `rtl9617c-iptv-m2u-joiner`、`rtl9617c-iptv-msd` | 上游 `rtl9617c` feed（`WITH_RTP2HTTPD` 显式关闭） |
| `luci-app-upnp` | `miniupnpd` | `configs/release.config` 叠加 |
| `luci-app-rtl9617c-status-temp` | – | 上游 `rtl9617c_toys` feed；状态页温度行 |
| `luci-theme-vantage` + `luci-app-vantage` | 中文包 `luci-i18n-vantage-theme-zh-cn` / `luci-i18n-vantage-zh-cn` | `anothaDev/luci-theme-vantage` feed（`diy-part1.sh` 追加 `src-git vantage`，构建时自动取最新 tag，检测失败回退 `v1.4.0`）；可选主题：预置 `files/etc/config/luci` 已注册 Vantage，`30_luci-theme-vantage` 不会覆盖默认主题 |
| MaoFan（猫饭）主题 + 仪表盘 | `maofan-data`、`maofan-stun` | `diy-part1.sh` 构建时自动检测 `huladabang/luci-theme-maofan` 最新 Release（当前 `v1.3.6` / `1.3.6-r1`，检测失败回退 `v1.3.6-r1`），下载三件套 ipk 解包进 `files/`（SHA256 校验，aarch64 STUN）；**默认主题**（`files/etc/config/luci` + `files/etc/uci-defaults/99-luci-theme-maofan`）；Argon 主题已移除 |
| `luci-app-lumen` | `libopenssl`、`libuci`、`libjson-c`、`nftables-json`、`rpcd`、`ucode` 等 | `xxosdev/luci-app-lumen`（`diy-part1.sh` 克隆到 `package/custom`，构建时自动取最新 tag，当前 `v1.2.1-r9`）；纯 C 边缘网关：DDNS / ACME 证书 / 反向代理 / 端口转发 / IPv6 relay |

> `diy-part1.sh` 会自动检测两套源码树差异：`crysister/rtl9617c-immortalwrt` 的 feeds 是 `immortalwrt/packages` 与 `immortalwrt/luci`，`lyq1996/rtl9617c-openwrt` 是官方 `openwrt` feeds，两套都能正常编译本组合。

### 3. Vantage / MaoFan 主题与 Lumen 边缘网关

- **Vantage 主题 + 仪表盘**：`luci-theme-vantage` / `luci-app-vantage` 从 `anothaDev/luci-theme-vantage` 仓库源码编译进固件（不再依赖设备端 `apk add --allow-untrusted`），作为可选主题保留。`/etc/uci-defaults/30_luci-theme-vantage` 只在 `luci.themes.Vantage` 不存在且 `PKG_UPGRADE != 1` 时才会把默认主题设为 Vantage；预置的 `files/etc/config/luci` 已包含 Vantage 注册项，因此默认主题仍为 MaoFan。页面菜单的 **Dashboard**（`admin/dashboard`）保留。
- **MaoFan（猫饭）主题 + 仪表盘（默认主题）**：`diy-part1.sh` 的 `add_maofan` 在构建时自动检测最新 Release（优先 mao.fan `latest.json`，其次 `git ls-remote` 最新稳定 tag，再次 GitHub API；失败回退 `v1.3.6-r1`），从 GitHub Release（备用 mao.fan CDN）下载 `maofan-data` / `luci-app-maofan` / `luci-theme-maofan` 三件套 ipk 与 `maofan-stun-linux-arm64`（包版本以 Release 的 `SHA256SUMS.txt` 为准），SHA256 校验后按官方解包模式释放到 `files/`。默认主题由 `files/etc/config/luci` 指定 `/luci-static/maofan`，`files/etc/uci-defaults/99-luci-theme-maofan` 负责注册主题、兜底切换与启用 `maofan-collector` 服务。**Argon 主题已从 `configs/rtl9617c.config` 与 `.config` 移除**（`.github/required-packages.txt` 里改为 `!luci-theme-argon` 校验）。
- **Lumen 边缘网关**：`luci-app-lumen` 由 `diy-part1.sh` 克隆 `xxosdev/luci-app-lumen` 到 `package/custom` 参与编译，菜单在 **服务 → Lumen**（动态域名 / SSL 证书 / 反向代理 / 端口转发 / 服务与维护）。默认英文界面（该包没有独立中文包）。
- 版本自动跟随上游（`diy-part1.sh` 默认 `auto`）：Vantage / Lumen / EasyTier 用 `git ls-remote` 取最新稳定 tag，MaoFan 取最新 Release；检测失败才回退内置版本（Vantage `v1.4.0`、Lumen `v1.2.1-r9`、MaoFan `v1.3.6-r1`；EasyTier 回退到上游 `version.mk` 原值，当前 `2.7.0`）。其中 EasyTier 特殊一点：上游 `luci-app-easytier` 的 `version.mk` 不随内核 Release 及时更新（内核已发 `v2.7.2` 时仍写 `2.7.0`，而 `easytier/Makefile` 按 `PKG_VERSION` 下载官方预编译 zip），所以脚本会检测 EasyTier 仓库最新正式 tag（并确认 aarch64 预编译包已上传）后直接覆盖 `version.mk` 的 `EASYTIER_VERSION`，同时把 LuCI 里下载/回退用的写死 `v2.7.0` 默认值改成同一版本。想临时固定：运行 `diy-part1.sh` 前设置环境变量 `VANTAGE_TAG` / `LUMEN_TAG` / `MAOFAN_TAG`（MaoFan 可同时设 `MAOFAN_VER`）/ `EASYTIER_VERSION`，或直接改脚本里的默认值。
- 两包已写入 `configs/rtl9617c.config` 第 16 节与 `.github/required-packages.txt`，若 feed/克隆失效或依赖缺失导致被 `defconfig` 静默剔除，构建会在「校验关键包」步骤直接失败。

### 4. IPTV 与组播说明

- **已自带**：内核 `rtl9617c-fe` 硬件组播转发、PE 协处理器 IPTV 组播直发、`luci-app-rtl9617c-pon` 内置「IPTV & 组播」页面（查看 OLT 组播通道、开关网桥 IGMP snooping / querier），以及随 `files/` 打入固件的 `/www/iptv.m3u8`（访问 `http://192.168.1.1/iptv.m3u8`）。
- **IPTV v2 融合套件**：`luci-app-rtl9617c-iptv-v2`（上游 2026-12-10 新增）集成 PE 0-CPU M2U 多播保活 + `rtl9617c-iptv-msd`（FCC 快速换台 / RTSP 转 HTTP 单播）。默认的 `WITH_RTP2HTTPD` 可选依赖已显式关闭——`rtp2httpd` 只在 ImmortalWrt packages feed 存在，默认源码 lyq1996 的官方 feed 没有，开启会让整包被 defconfig 剔除。
- **未默认预装**：不包含 `udpxy` / `luci-app-udpxy` 和 `igmpproxy`；如有需要可在 `configs/rtl9617c.config` 中追加对应包（官方 OpenWrt feeds 均有提供）。

---

## 目录说明

| 路径 | 作用 |
|---|---|
| `.github/workflows/openwrt-builder.yml` | **固件构建**（拉源码 → `diy-part1.sh` → feeds 与 submodule → 配置 → 校验关键包 → 工具链/下载缓存 → 编译 → 发布 Release） |
| `.github/workflows/toolchain-builder.yml` | **工具链构建**（只编 `tools/` + 工具链并存缓存） |
| `.github/workflows/update-checker.yml` | 上游巡检 + **自动构建（PT1500-H10-CT + TYFCA1）**：每 6 小时算一次上游指纹，若还没有对应的 `机型: youhua_pt1500_h10_2p5g+tianyi_tyfca1_2p5g` Release 且没有构建在跑，自动 `gh workflow run openwrt-builder.yml -f profile=youhua_pt1500_h10_2p5g+tianyi_tyfca1_2p5g` |
| `.github/actions/build-env/action.yml` | 宿主机编译环境准备（apt 依赖 + `clang`/`lld`/`llvm` + Rust `aarch64-unknown-linux-musl` + 时区 + `/workdir`） |
| `.github/scripts/toolchain-fingerprint.sh` | **工具链指纹算法**，两个构建 workflow 共用 |
| `.github/scripts/9617-upstream-fingerprint.sh` | **上游指纹算法**（主树 HEAD + `rtl9617c` / `rtl9617c_toys` feed 提交），固件构建写入 Release、Update Checker 用来判断是否需要重编 |
| `.github/required-packages.txt` | `defconfig` 后的必选包与禁装包（`!` 前缀）硬校验清单 |
| `configs/rtl9617c.config` | RTL9617C 基准配置（公共套件 + 中文 LuCI + 附加插件组合） |
| `configs/release.config` | 额外网络增强包（BBR / CAKE / flow offload / WireGuard / tproxy / UPnP 等），自动叠加 |
| `diy-part1.sh` | feeds update 前：追加 `ipk_installer` / `honk` / `vantage`（自动取最新 tag）feed；克隆 `oxidns` / `easytier`（自动取 EasyTier 最新正式版并覆盖 `version.mk`） / `luci-app-lumen`（自动取最新 tag）到 `package/custom`；修正上游 `image/Makefile` 的 `conntrack-tools`；自动检测最新 MaoFan Release 并下载解包三件套 + STUN 到 `files/` |
| `diy-part2.sh` | 配置加载后设置默认时区 `Asia/Shanghai`、校验 `files/www/iptv.m3u8` 与 MaoFan 主题文件并补可执行位 |
| `files/etc/config/luci` | 默认 LuCI 配置：`mediaurlbase=/luci-static/maofan`，themes 只注册 MaoFan / Vantage / Bootstrap*（不含 Argon） |
| `files/etc/uci-defaults/99-luci-theme-maofan` | 首启兜底：注册 MaoFan、清理 Argon 注册、把空/argon/bootstrap* 主题切到 MaoFan、启用 `maofan-collector` |
| `files/www/iptv.m3u8` | 自定义 IPTV 直播列表，打包至固件 `/www/iptv.m3u8` |
| `.config` | 与 `configs/rtl9617c.config` 同步的兜底配置 |

---

## 客制化与编译依赖注意点

### 1. 默认值策略（`diy-part2.sh`）

| 项目 | 行为 |
|---|---|
| 时区 | 修改为 **Asia/Shanghai (`CST-8`)** |
| IPTV 列表 | 校验并带入 `/www/iptv.m3u8` |
| 默认 LAN / 主机名 / 版本号 | 保持上游默认（`192.168.1.1` / `OpenWrt`） |
| 默认主题 | **MaoFan（猫饭）**：由 `files/etc/config/luci` 指定 `/luci-static/maofan`；Argon 主题已移除，Vantage / Bootstrap 保留为可选主题 |
| 上游自动构建 | `update-checker.yml` 发现上游指纹变化时自动 `profile=youhua_pt1500_h10_2p5g+tianyi_tyfca1_2p5g`，一次编出 PT1500-H10-CT 与 TYFCA1 两款固件放进同一个 Release；已存在同指纹同机型组合的 Release 或已有构建在排队/运行时跳过 |
| CPU 默认频率 | 遵循上游首启脚本默认锁定 **1000 MHz**（稳定性优先，可在 LuCI 中按需调整 OPP 档位） |

### 2. RTL9617C 专属宿主机工具链依赖（已在 `build-env` 自动配置）

- **Rust `cargo` + `aarch64-unknown-linux-musl`**：`rtl9617c-pon-control` 编译原生 Rust OMCI 库所需。
- **`clang` + `lld` + `llvm`**：`rtl9617c-wfo-firmware` 每次构建从源码实时编译 Taroko MIPS32 无线卸载固件 `pe-radio.bin` 所需。

### 3. 缓存机制

- **工具链缓存（`toolchain-v3-<fingerprint>`）**：缓存 `staging_dir/host`、`staging_dir/toolchain-*`、`build_dir/toolchain-*`、`build_dir/host` 四块目录，并在恢复后将戳记统一推进到未来 6 小时，确保命中后真正跳过 tools 与工具链编译（省 20~40 分钟）。
- **下载缓存（`dl-<hash>`）**：只对 `.config` 中非注释生效行做 `LC_ALL=C sort | md5sum` 计算 key，避免 feeds 包增删导致缓存频繁失效；清理残缺文件限定在 `dl/` 顶层，避免误删 `dl/go-mod-cache/`。

---

## 关联仓库

- [jsntit/Actions-OpenWrt-Pon](https://github.com/jsntit/Actions-OpenWrt-Pon) —— Airoha AN7581 / AN7583（`pbs05/ponwrt`）独立编译仓库

## 致谢

- [lyq1996/rtl9617c-openwrt](https://github.com/lyq1996/rtl9617c-openwrt) —— RTL9617C 原生 Linux 6.18 OpenWrt 主树
- [crysister/rtl9617c-packages](https://github.com/crysister/rtl9617c-packages) —— RTL9617C 全栈硬件卸载、PON/PE/QoS-v2/FXS（含 H.248 语音网关）/WFO/FTTR 软件包源
- [LazuliKao/openwrt-fttr](https://github.com/LazuliKao/openwrt-fttr/tree/main) —— TYFZA1 Rust FTTR 后端 + Cane 2.5G FPGA 驱动（`main`，TYFZA1 优化已合入）
- [crysister/luci-app-rtl9617c-fttr](https://github.com/crysister/luci-app-rtl9617c-fttr/tree/package) —— 配套 FTTR LuCI 控制中心
- [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt) —— GitHub Actions workflow 模板
- [immortalwrt/homeproxy](https://github.com/immortalwrt/homeproxy) / [laipeng668/luci-app-gecoosac](https://github.com/laipeng668/luci-app-gecoosac) —— 附加插件
- [dhxdltx/IPK-installer](https://github.com/dhxdltx/IPK-installer) —— 设备端 IPK/APK 安装器（含 LuCI 页面，支持 apk 系统上 IPK→APK 转换安装）
- [dhxdltx/luci-app-squishybird](https://github.com/dhxdltx/luci-app-squishybird) —— LuCI 内置的 Flappy Bird 风格小游戏

## License

[MIT](./LICENSE)
