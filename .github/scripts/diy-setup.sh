#!/bin/bash
# rtl9617c-openwrt (refactor) × TYFZA1 2.5G · DIY 落地
# 在仓库根目录执行： bash .github/scripts/diy-setup.sh
#
# 以 papatuoni/PonWRT-TYFZA1@diy(5780e39) 的 diy-part.sh 为事实依据重写，
# 适配 lyq1996/rtl9617c-openwrt 的标准 OpenWrt 主树。
#
# ★ 本脚本不写任何 smartdns 运行时配置（custom.conf / bind / domain-rules /
#   上游服务器 / 分组）。旧 PonWRT DIY 里也【没有】这类配置，它只换源码、
#   换 LuCI 界面、开 Web 仪表盘开关。运行时配置刷完自己在 LuCI 里填。
#
# 插件（用户指定 6 类）：
#   smartdns + smartdns-ui(Web 仪表盘) / OpenClash / DDNS /
#   Carbon / Vantage / TurboACC
# 自有源优先 papatuoni：smartdns fork、luci-theme-carbon。
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CFGDIR="$(cd "$HERE/../config" 2>/dev/null && pwd)" || CFGDIR=""
DRY="${DIY_DRY_RUN:-0}"

# ---------------- papatuoni 自有源（锁死） ----------------
SMARTDNS_REPO="papatuoni/smartdns"
SMARTDNS_REF="custom-48.4-dulwandiy"
SMARTDNS_SHA="9e79663f8fedc500723c446e3ad90c0cf1e4350b"
CARBON_REPO="papatuoni/luci-theme-carbon"
CARBON_REF="diy"
CARBON_SHA="3653094ebb5dda327c967c1769a8016fc8de55a4"

# ---------------- 其余插件源 ----------------
OPENCLASH_REPO="vernesong/OpenClash"
TURBOACC_SCRIPT="https://raw.githubusercontent.com/chenmozhijin/turboacc/luci/add_turboacc.sh"
VANTAGE_REPO="anothaDev/luci-theme-vantage"
VANTAGE_REF="v1.3.1"
VANTAGE_SHA="ad03ef833f2b2c9c449d4aee4c108980fd33bed0"
IMM_PKGS="immortalwrt/packages"
IMM_PKGS_REF="master"
IMM_LUCI_SHA="17f97c0bec190e18d4884ab8204f63c64981edd7"

# ---------------- 网络口径（用户指定） ----------------
DIY_LAN_IP="${DIY_LAN_IP:-192.168.2.1}"
DIY_DHCP_PORTS="${DIY_DHCP_PORTS:-lan1 lan2}"      # 这两个口做 DHCP 客户端
DIY_DEFAULT_THEME="${DIY_DEFAULT_THEME:-carbon}"     # carbon / vantage

info() { printf '\033[1;32m[DIY]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[WARN]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[FAIL]\033[0m %s\n' "$*" >&2; exit 1; }

[ -f feeds.conf.default ] && [ -d target/linux ] || \
    die "请在 rtl9617c-openwrt 源码树根目录运行"

info "源码 HEAD : $(git rev-parse HEAD 2>/dev/null || echo '非 git 树')"
info "机型      : tianyi_tyfza1_2p5g（4GE 版此树无 device）"
info "LAN       : ${DIY_LAN_IP}；${DIY_DHCP_PORTS} = DHCP 客户端 + wan 区"
info "默认主题  : ${DIY_DEFAULT_THEME}（carbon 与 vantage 都编进去）"
info "smartdns  : ${SMARTDNS_REPO}@${SMARTDNS_REF} = ${SMARTDNS_SHA}（+ Web 仪表盘）"
info "carbon    : ${CARBON_REPO}@${CARBON_REF} = ${CARBON_SHA}"

# ============================================================ 1. feeds
if ! grep -q '^src-git small ' feeds.conf.default; then
    SMALL_SHA="$(timeout 30 git ls-remote https://github.com/kenzok8/small.git HEAD 2>/dev/null | cut -f1 || true)"
    if [ -n "$SMALL_SHA" ]; then
        printf '\n# TYFZA1 DIY\nsrc-git small https://github.com/kenzok8/small.git^%s\n' "$SMALL_SHA" >> feeds.conf.default
        info "补 small 并 pin 到 $SMALL_SHA"
    else
        printf '\n# TYFZA1 DIY\nsrc-git small https://github.com/kenzok8/small.git\n' >> feeds.conf.default
        warn "small 的 sha 拿不到，用未 pin 行"
    fi
fi
warn "rtl9617c feed 未 pin；要完全可复现请手工给它加 ^<sha>"

if [ "$DRY" != 1 ]; then
    ok=0
    for i in 1 2 3; do ./scripts/feeds update -a && { ok=1; break; }; warn "feeds update 第 $i 次失败"; sleep 15; done
    [ "$ok" = 1 ] || die "feeds update 三次失败"
    if [ -f feeds/rtl9617c/.gitmodules ]; then
        git -C feeds/rtl9617c submodule update --init --recursive || warn "rtl9617c submodule init 有报错"
    fi
    ok=0
    for i in 1 2 3; do ./scripts/feeds install -a && { ok=1; break; }; warn "feeds install 第 $i 次失败"; sleep 10; done
    [ "$ok" = 1 ] || die "feeds install 三次失败"
else
    info "DRY-RUN：跳过 feeds"
fi

# ============================================================ 2. smartdns（papatuoni fork + Web UI）
# 依据旧 diy-part.sh 第 3 步：用 ImmortalWrt 的 net/smartdns/Makefile 作基础
# （把 Web 仪表盘拆成独立子包 smartdns-ui），再把源码源换成 papatuoni fork。
if [ "$DRY" != 1 ]; then
    SD_MK="feeds/packages/net/smartdns/Makefile"
    if [ ! -f "$SD_MK" ]; then
        warn "找不到 $SD_MK，跳过 smartdns 改造（会用 feeds 官方版，且 smartdns-ui 不存在）"
    else
        rm -rf /tmp/imm-sd && mkdir -p /tmp/imm-sd
        if curl -fsSL --retry 2 --max-time 180 \
             "https://codeload.github.com/${IMM_PKGS}/tar.gz/${IMM_PKGS_REF}" \
             | tar -xz -C /tmp/imm-sd --strip-components=1 \
                   --wildcards "*/net/smartdns/*" 2>/dev/null \
           && [ -f /tmp/imm-sd/net/smartdns/Makefile ]; then
            cp /tmp/imm-sd/net/smartdns/Makefile "$SD_MK"
            info "smartdns Makefile 换成 ImmortalWrt 版（含独立 smartdns-ui 子包）"
        else
            warn "ImmortalWrt tarball 取不到，改为就地改官方 Makefile"
        fi
        rm -rf /tmp/imm-sd

        # 去掉 tarball 式源码定义
        sed -i -e '/^PKG_SOURCE:=/d' -e '/^PKG_SOURCE_URL:=/d' \
               -e '/^PKG_HASH:=/d' -e '/^PKG_BUILD_DIR:=/d' \
               -e '/^PKG_SOURCE_PROTO:=/d' -e '/^PKG_SOURCE_VERSION:=/d' \
               -e '/^PKG_MIRROR_HASH:=/d' "$SD_MK"
        # rust include 改绝对路径（放 feeds/packages 下相对路径够不着）
        sed -i 's|include ../../lang/rust/rust-package.mk|include $(TOPDIR)/feeds/packages/lang/rust/rust-package.mk|' "$SD_MK"
        sed -i 's|include ../../lang/rust/rust-host-build.mk|include $(TOPDIR)/feeds/packages/lang/rust/rust-host-build.mk|' "$SD_MK"
        # aarch64 不需要 i386 libatomic
        sed -i 's|^  DEPENDS:=+i386:libatomic +libopenssl|  DEPENDS:=+libopenssl|' "$SD_MK"

        # git 协议 + 锁 sha（不解析分支，避免 dl/ mirror 复用旧源码）
        awk -v repo="$SMARTDNS_REPO" -v sha="$SMARTDNS_SHA" '
          { print }
          /^PKG_LICENSE_FILES:=/ && !done {
            print ""
            print "# papatuoni fork，锁 commit；避免 dl/ git mirror 复用旧源码"
            print "PKG_SOURCE_PROTO:=git"
            print "PKG_SOURCE_URL:=https://github.com/" repo ".git"
            print "PKG_SOURCE_VERSION:=" sha
            print "PKG_MIRROR_HASH:=skip"
            done=1
          }
          END { if (!done) {
            print ""
            print "PKG_SOURCE_PROTO:=git"
            print "PKG_SOURCE_URL:=https://github.com/" repo ".git"
            print "PKG_SOURCE_VERSION:=" sha
            print "PKG_MIRROR_HASH:=skip"
          } }' "$SD_MK" > "$SD_MK.new" && mv "$SD_MK.new" "$SD_MK"
        grep -q "$SMARTDNS_SHA" "$SD_MK" || die "smartdns 源码源替换失败"
        rm -rf ./dl/smartdns*.git ./dl/smartdns-*.tar* 2>/dev/null || true
        info "smartdns 源码 -> ${SMARTDNS_REPO}@${SMARTDNS_SHA}"

        # smartdns-ui 需要 rust-bindgen（官方 feeds 没有，从 ImmortalWrt 取）
        rm -rf /tmp/imm-bg && mkdir -p /tmp/imm-bg
        if curl -fsSL --retry 2 --max-time 180 \
             "https://codeload.github.com/${IMM_PKGS}/tar.gz/${IMM_PKGS_REF}" \
             | tar -xz -C /tmp/imm-bg --strip-components=1 \
                   --wildcards "*/devel/rust-bindgen/*" 2>/dev/null \
           && [ -f /tmp/imm-bg/devel/rust-bindgen/Makefile ]; then
            mkdir -p package/tyfza1-extra/devel
            rm -rf package/tyfza1-extra/devel/rust-bindgen
            cp -r /tmp/imm-bg/devel/rust-bindgen package/tyfza1-extra/devel/
            sed -i 's|include ../../lang/rust/rust-host-build.mk|include $(TOPDIR)/feeds/packages/lang/rust/rust-host-build.mk|' \
                package/tyfza1-extra/devel/rust-bindgen/Makefile
            info "已补 rust-bindgen"
        else
            warn "取 rust-bindgen 失败，smartdns-ui 后端可能编不过"
        fi
        rm -rf /tmp/imm-bg
        ./scripts/feeds install node rust 2>/dev/null || warn "feeds install node/rust 有报错"
        warn "smartdns-ui 会编 node/host + rust/host + npm + cargo，可能额外 30~60 分钟"

        # LuCI 界面同步 ImmortalWrt（含「故障转移/备用服务器」开关 + 中文 po）
        LUCI_JS="$(find feeds -path '*/luci-app-smartdns/htdocs/luci-static/resources/view/smartdns/smartdns.js' -type f 2>/dev/null | head -1 || true)"
        if [ -n "$LUCI_JS" ]; then
            IMM_BASE="https://raw.githubusercontent.com/immortalwrt/luci/${IMM_LUCI_SHA}/applications/luci-app-smartdns"
            rm -rf /tmp/imm-sd-luci && mkdir -p /tmp/imm-sd-luci
            if curl -fsSL --retry 2 --max-time 120 -o /tmp/imm-sd-luci/smartdns.js \
                 "${IMM_BASE}/htdocs/luci-static/resources/view/smartdns/smartdns.js" 2>/dev/null \
               && [ -s /tmp/imm-sd-luci/smartdns.js ]; then
                cp /tmp/imm-sd-luci/smartdns.js "$LUCI_JS"
                info "LuCI 界面已同步 ImmortalWrt（含备用服务器开关）"
            else
                warn "界面 JS 下载失败，沿用 feeds 界面"
            fi
            if curl -fsSL --retry 2 --max-time 120 -o /tmp/imm-sd-luci/smartdns.po \
                 "${IMM_BASE}/po/zh_Hans/smartdns.po" 2>/dev/null \
               && [ -s /tmp/imm-sd-luci/smartdns.po ]; then
                PO_DIR="$(dirname "$LUCI_JS" | sed 's|/htdocs/luci-static/resources/view/smartdns$||')/po"
                [ -d "$PO_DIR/zh_Hans" ] && cp /tmp/imm-sd-luci/smartdns.po "$PO_DIR/zh_Hans/smartdns.po" || true
            fi
            rm -rf /tmp/imm-sd-luci
        else
            warn "没找到 luci-app-smartdns 界面文件，跳过同步"
        fi
    fi
else
    info "DRY-RUN：跳过 smartdns 改造"
fi

# ============================================================ 3. OpenClash
if [ "$DRY" != 1 ]; then
    rm -rf package/OpenClash
    git clone --depth 1 "https://github.com/${OPENCLASH_REPO}.git" package/OpenClash
    test -f package/OpenClash/luci-app-openclash/Makefile || die "OpenClash 目录结构变了"
    info "OpenClash 就位"
else
    info "DRY-RUN：跳过 OpenClash clone"
fi

# ============================================================ 4. TurboACC（用户要求装回）
if [ "$DRY" != 1 ]; then
    rm -rf package/turboacc
    if curl -fsSL --retry 2 --max-time 120 "$TURBOACC_SCRIPT" -o /tmp/add_turboacc.sh 2>/dev/null \
       && [ -s /tmp/add_turboacc.sh ]; then
        bash /tmp/add_turboacc.sh --no-sfe || warn "add_turboacc.sh 执行有报错"
        rm -f /tmp/add_turboacc.sh
    else
        warn "add_turboacc.sh 下载失败"
    fi
    if [ ! -d package/turboacc ]; then
        warn "package/turboacc 未生成 —— 新树 6.18 的 firewall4/nftables 路径可能与脚本不匹配"
        warn "CI 后面的包复核会明确报错；到时候把 V=s 日志贴来改装载方式"
    else
        info "TurboACC 已装载（--no-sfe：BBR + flow offload + fullcone）"
    fi
else
    info "DRY-RUN：跳过 TurboACC"
fi

# ============================================================ 5. Carbon（papatuoni）
if [ "$DRY" != 1 ]; then
    rm -rf package/luci-theme-carbon
    git clone --depth 1 -b "$CARBON_REF" "https://github.com/${CARBON_REPO}.git" package/luci-theme-carbon
    GOT="$(git -C package/luci-theme-carbon rev-parse HEAD)"
    [ "$GOT" = "$CARBON_SHA" ] || warn "Carbon HEAD=$GOT 与 pin 不符（用分支头继续）"
    test -f package/luci-theme-carbon/Makefile || die "Carbon 包缺 Makefile"
    info "Carbon 就位（自带 30_luci-theme-carbon）"
else
    info "DRY-RUN：跳过 Carbon"
fi

# ============================================================ 6. Vantage（主题 + 仪表盘）
if [ "$DRY" != 1 ]; then
    rm -rf /tmp/vantage
    if git clone --depth 1 -b "$VANTAGE_REF" "https://github.com/${VANTAGE_REPO}.git" /tmp/vantage 2>/dev/null; then
        for pkg in luci-theme-vantage luci-app-vantage; do
            if [ -f "/tmp/vantage/$pkg/Makefile" ]; then
                rm -rf "package/$pkg"
                cp -r "/tmp/vantage/$pkg" "package/"
                # 放 package/ 下时 ../../luci.mk 够不着，改成绝对路径
                sed -i 's|include ../../luci.mk|include $(TOPDIR)/feeds/luci/luci.mk|' "package/$pkg/Makefile" || true
                info "$pkg 已放入 package/"
            else
                warn "Vantage 仓库里没有 $pkg/Makefile（tag $VANTAGE_REF 结构变了）"
            fi
        done
    else
        warn "Vantage clone 失败"
    fi
    rm -rf /tmp/vantage
else
    info "DRY-RUN：跳过 Vantage"
fi

# ============================================================ 7. 编译期 LAN IP
if [ "$DRY" != 1 ]; then
    CFG_GEN=package/base-files/files/bin/config_generate
    if [ -f "$CFG_GEN" ]; then
        sed -i "s/192\.168\.1\.1/${DIY_LAN_IP}/g" "$CFG_GEN"
        info "config_generate 默认 LAN IP -> ${DIY_LAN_IP}"
    else
        warn "没找到 config_generate，LAN IP 只靠 uci-defaults 兜底"
    fi
else
    info "DRY-RUN：跳过 config_generate"
fi

# ============================================================ 8. .config
if [ -n "$CFGDIR" ] && [ -f "$CFGDIR/tyfza1.diffconfig" ]; then
    cp "$CFGDIR/tyfza1.diffconfig" .config
    info "用 .github/config/tyfza1.diffconfig"
else
    info "内联生成 .config"
    cat > .config <<'DIYCONFIG'
# TYFZA1 2.5G × rtl9617c-openwrt(refactor) · DIY
# 依据 papatuoni/PonWRT-TYFZA1@diy 的 configs/tyfza1-diy.config 重写
CONFIG_TARGET_rtl9617c=y
CONFIG_TARGET_rtl9617c_generic=y
CONFIG_TARGET_rtl9617c_generic_DEVICE_tianyi_tyfza1_2p5g=y
CONFIG_CCACHE=y

# ip-full 已写死在 image/Makefile 的 RTL9617C_COMMON_PACKAGES，不要补 ip-tiny
CONFIG_PACKAGE_dnsmasq-full=y
# CONFIG_PACKAGE_dnsmasq is not set

# ---- OpenClash ----
CONFIG_PACKAGE_luci-app-openclash=y
CONFIG_PACKAGE_luci-i18n-openclash-zh-cn=y
CONFIG_PACKAGE_ruby=y
CONFIG_PACKAGE_ruby-yaml=y
CONFIG_PACKAGE_bash=y
CONFIG_PACKAGE_curl=y
CONFIG_PACKAGE_unzip=y
CONFIG_PACKAGE_luci-compat=y

# ---- smartdns + Web 仪表盘（papatuoni fork）----
CONFIG_PACKAGE_smartdns=y
CONFIG_PACKAGE_luci-app-smartdns=y
CONFIG_PACKAGE_luci-i18n-smartdns-zh-cn=y
CONFIG_PACKAGE_smartdns-ui=y

# ---- TurboACC（--no-sfe，不叠 SFE）----
CONFIG_PACKAGE_luci-app-turboacc=y
CONFIG_PACKAGE_luci-app-turboacc_INCLUDE_BBR_CCA=y
CONFIG_PACKAGE_luci-app-turboacc_INCLUDE_OFFLOADING=y
CONFIG_PACKAGE_luci-app-turboacc_INCLUDE_NFT_FULLCONE=y
# CONFIG_PACKAGE_luci-app-turboacc_INCLUDE_SHORTCUT_FE is not set
# CONFIG_PACKAGE_luci-app-turboacc_INCLUDE_SHORTCUT_FE_CM is not set
# CONFIG_PACKAGE_luci-app-turboacc_INCLUDE_SHORTCUT_FE_DRV is not set

# ---- DDNS（官方 feeds，不用 ddns-go）----
CONFIG_PACKAGE_ddns-scripts=y
CONFIG_PACKAGE_ddns-scripts-cloudflare=y
CONFIG_PACKAGE_luci-app-ddns=y
CONFIG_PACKAGE_luci-i18n-ddns-zh-cn=y
CONFIG_PACKAGE_ucode-mod-math=y
CONFIG_PACKAGE_resolveip=y

# ---- 主题：两个都编，默认由 99-tyfza1-network 决定 ----
CONFIG_PACKAGE_luci-theme-carbon=y
CONFIG_PACKAGE_luci-theme-vantage=y
CONFIG_PACKAGE_luci-app-vantage=y

# ---- 内存：512M + SPI NAND，不建 swap / 不装 zram ----
# CONFIG_PACKAGE_zram-swap is not set
DIYCONFIG
fi

if [ "$DRY" != 1 ]; then
    info "make defconfig"
    make defconfig
    grep -q '^CONFIG_TARGET_rtl9617c_generic_DEVICE_tianyi_tyfza1_2p5g=y' .config || \
        die "device 没选中（写错机型 / 4GE 版？）"
    MISS=0
    # 用户点名的 6 类插件，缺一个就明确报错，不让 defconfig 静默吞掉
    for s in dnsmasq-full \
             luci-app-openclash ruby ruby-yaml bash curl unzip luci-compat \
             smartdns luci-app-smartdns smartdns-ui \
             luci-app-turboacc \
             ddns-scripts luci-app-ddns \
             luci-theme-carbon \
             luci-theme-vantage luci-app-vantage \
             ip-full; do
        grep -q "^CONFIG_PACKAGE_${s}=y" .config || { warn "MISSING: $s"; MISS=1; }
    done
    [ "$MISS" = 0 ] || die "有包被 defconfig 静默丢弃；先 ./scripts/feeds list | grep <包名>"
    info "包复核通过（18 项）"
    for s in luci-i18n-openclash-zh-cn luci-i18n-smartdns-zh-cn luci-i18n-ddns-zh-cn; do
        grep -q "^CONFIG_PACKAGE_${s}=y" .config || warn "可选 i18n 缺失: $s"
    done
else
    info "DRY-RUN：跳过 defconfig / 复核"
fi

# ============================================================ 9. 首次启动配置
mkdir -p files/etc/uci-defaults
if [ -n "$CFGDIR" ] && [ -f "$CFGDIR/files/etc/uci-defaults/99-tyfza1-network" ]; then
    cp "$CFGDIR/files/etc/uci-defaults/99-tyfza1-network" files/etc/uci-defaults/
else
    cat > files/etc/uci-defaults/99-tyfza1-network <<'DIYUCI'
#!/bin/sh
# TYFZA1 首次启动网络配置
#  - LAN 管理地址 192.168.2.1
#  - lan1 / lan2 从 br-lan 摘出，作为 DHCP 客户端，归入 wan 防火墙区
#  - carbon / vantage 都装了，这里明确默认主题
# 本文件不含任何 smartdns 运行时配置（bind / server / domain-rules / group）。
LAN_IP="__DIY_LAN_IP__"
DHCP_PORTS="__DIY_DHCP_PORTS__"
DEFAULT_THEME="__DIY_DEFAULT_THEME__"

uci -q set network.lan.ipaddr="$LAN_IP"
uci -q commit network

# 1) 从 br-lan 的 ports 里摘掉这些物理口
i=0
while uci -q get "network.@device[$i]" >/dev/null 2>&1; do
    [ "$(uci -q get network.@device[$i].name)" = "br-lan" ] && {
        for p in $DHCP_PORTS; do uci -q del_list "network.@device[$i].ports=$p"; done
    }
    i=$((i+1))
done

# 2) 每个口建一个 DHCP 客户端接口（metric 依次递增）
m=10
for p in $DHCP_PORTS; do
    uci -q set "network.$p=interface"
    uci -q set "network.$p.device=$p"
    uci -q set "network.$p.proto=dhcp"
    uci -q set "network.$p.metric=$m"
    m=$((m+10))
done

# 3) 加入 wan 防火墙区（按 name 找，不写死 zone 下标）
i=0
while uci -q get "firewall.@zone[$i]" >/dev/null 2>&1; do
    [ "$(uci -q get firewall.@zone[$i].name)" = "wan" ] && {
        for p in $DHCP_PORTS; do uci -q add_list "firewall.@zone[$i].network=$p"; done
    }
    i=$((i+1))
done

uci -q commit network
uci -q commit firewall

# 4) 两个主题共存时明确默认（Vantage 自带 30_* 会注册，不覆盖管理员后续选择）
case "$DEFAULT_THEME" in
    carbon)  BASE="/luci-static/carbon" ;;
    vantage) BASE="/luci-static/vantage" ;;
    *)       BASE="/luci-static/carbon" ;;
esac
[ -d "/www$BASE" ] && uci -q set luci.main.mediaurlbase="$BASE" && uci -q commit luci

# 512M / Swap=0 是常态不是故障；不建 swap、不装 zram。
exit 0
DIYUCI
fi
# 把变量物化进 uci-defaults（运行时不读 env）
_TMP="$(mktemp)"
sed -e "s|__DIY_LAN_IP__|${DIY_LAN_IP}|g" \
    -e "s|__DIY_DHCP_PORTS__|${DIY_DHCP_PORTS}|g" \
    -e "s|__DIY_DEFAULT_THEME__|${DIY_DEFAULT_THEME}|g" \
    files/etc/uci-defaults/99-tyfza1-network > "$_TMP"
cat "$_TMP" > files/etc/uci-defaults/99-tyfza1-network
rm -f "$_TMP"
chmod +x files/etc/uci-defaults/99-tyfza1-network
info "files/ 就位：LAN ${DIY_LAN_IP} / ${DIY_DHCP_PORTS} DHCP+wan 区 / 默认主题 ${DIY_DEFAULT_THEME}"

info "完成。产物：*-tianyi_tyfza1_2p5g-squashfs-sysupgrade.itb"
