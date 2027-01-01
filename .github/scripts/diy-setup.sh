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
# P 适配：ImmortalWrt packages 的 net/smartdns/Makefile 结构会随 master 漂移，
# 运行时用 ls-remote 取 HEAD sha 锁死；拿不到才退回 master。
IMM_PKGS_SHA=""
IMM_LUCI_SHA="17f97c0bec190e18d4884ab8204f63c64981edd7"

# ---------------- 网络口径（用户指定） ----------------
DIY_LAN_IP="${DIY_LAN_IP:-192.168.2.1}"
DIY_DHCP_PORTS="${DIY_DHCP_PORTS:-lan1 lan2}"      # 这两个口做 DHCP 客户端
DIY_DEFAULT_THEME="${DIY_DEFAULT_THEME:-carbon}"     # carbon / vantage
# lite = 只装 LuCI 包，不注入任何内核补丁（6.18 树唯一能编通的方式）
# full = 跑 add_turboacc.sh（会塞 hack-6.18/952，必挂 kernel-headers，仅留作以后适配）
DIY_TURBOACC_MODE="${DIY_TURBOACC_MODE:-lite}"
DIY_SMARTDNS_UI="${DIY_SMARTDNS_UI:-1}"             # 0 = 不编 Web 仪表盘（先编通其余）

info() { printf '\033[1;32m[DIY]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[WARN]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[FAIL]\033[0m %s\n' "$*" >&2; exit 1; }

[ -f feeds.conf.default ] && [ -d target/linux ] || \
    die "请在 rtl9617c-openwrt 源码树根目录运行"

info "源码 HEAD : $(git rev-parse HEAD 2>/dev/null || echo '非 git 树')"
info "机型      : tianyi_tyfza1_2p5g（新上游已支持 4GE / 2p5g-asic / 4ge-asic，本配置仍锁 2p5g）"
info "LAN       : ${DIY_LAN_IP}；${DIY_DHCP_PORTS} = DHCP 客户端 + wan 区"
info "默认主题  : ${DIY_DEFAULT_THEME}（carbon 与 vantage 都编进去）"
info "TurboACC  : ${DIY_TURBOACC_MODE} 模式"
info "smartdns  : ${SMARTDNS_REPO}@${SMARTDNS_REF} = ${SMARTDNS_SHA}（Web UI=${DIY_SMARTDNS_UI}）"
info "carbon    : ${CARBON_REPO}@${CARBON_REF} = ${CARBON_SHA}"

# ============================================================ 0. 清掉树自带的失效内核补丁（必须最先做）
# P 适配（上游 merge 78 提交后）：
#   * 952-net-conntrack-...patch 被 merge 带回来了，blob 与旧基线逐字节相同
#     (1fc92b7...)，对 linux-6.18.64 仍是 Hunk FAILED → kernel-headers Error 1。
#   * 【结论修正】旧注释说 CONFIG_NF_CONNTRACK_CHAIN_EVENTS 是 "is not set"，
#     错了：新旧 config-6.18 都是 =y，这个补丁是【活代码】。删它是为了编过
#     kernel-headers，代价是丢掉 conntrack chain events 多注册者支持；
#     上游新增的 ni_te_flow audit lock/drain、fe invalidate Wi-Fi L3 flows
#     可能用到它。已在原固件上跑过无异常，但重编仍属验证项。
#   * 若上游哪天把 952 刷新到能 apply，设 DIY_KEEP_952=1 即可保留本段不删。
#   * 日志里 671-..._POLICY_FAILED 那行只是文件名含 FAILED 被 grep 抓到，
#     它改 uapi 三个头文件，是通过的；真正崩的是 952。
# 两个都清：树自带的 952-net-*，以及 TurboACC full 模式会注入的 952-add-*。
DIY_KEEP_952="${DIY_KEEP_952:-0}"
if [ "$DRY" != 1 ]; then
    P952_DIR="target/linux/generic/hack-6.18"
    if [ "$DIY_KEEP_952" = 1 ]; then
        warn "DIY_KEEP_952=1：保留 952 补丁，若上游未刷新仍会挂 kernel-headers"
    elif [ -d "$P952_DIR" ]; then
        if find "$P952_DIR" -maxdepth 1 -name '952-*conntrack*' -type f -print -quit 2>/dev/null | grep -q .; then
            info "上游 merge 带回 952 conntrack 补丁，运行时移除（本地 git status 会显示 D，CI 无影响）"
        fi
        for f in \
            "$P952_DIR/952-net-conntrack-events-support-multiple-registrant.patch" \
            "$P952_DIR/952-add-net-conntrack-events-support-multiple-registrant.patch"
        do
            if [ -f "$f" ]; then
                rm -f "$f"
                info "已移除失效内核补丁: $f"
            fi
        done
        # 兜底：任何 952 conntrack 前缀都清掉，避免 fork 里换过文件名
        while IFS= read -r p; do
            [ -z "$p" ] && continue
            warn "额外移除 952 系列补丁: $p"
            rm -f "$p"
        done < <(find "$P952_DIR" -maxdepth 1 -name '952-*conntrack*' -type f -print 2>/dev/null || true)
        if find "$P952_DIR" -maxdepth 1 -name '952-*conntrack*' -type f -print -quit 2>/dev/null | grep -q .; then
            die "hack-6.18 里仍有 952 conntrack 补丁，kernel-headers 必挂"
        fi
        info "kernel-headers 前置检查通过：hack-6.18 无 952 conntrack 补丁"
    else
        warn "未找到 $P952_DIR（树结构变了？）；跳过清理，但请确认没有 952 conntrack 补丁"
    fi
else
    info "DRY-RUN：跳过 952 补丁清理"
fi

# ============================================================ 1. feeds
# P 适配：上游 17242f7 "drop kenzok8 feed" 把 kenzok8/openwrt-packages 删了；
# 旧基线的 ruby / ruby-yaml / luci-compat 等部分依赖曾由它兜底，补回并锁原 sha。
if ! grep -q '^src-git kenzok8 ' feeds.conf.default; then
    printf '\n# P 适配：上游已移除，补回并锁旧基线 sha\nsrc-git kenzok8 https://github.com/kenzok8/openwrt-packages.git^17d58810c2a827c51a97e5858d1b1e0559bae63d\n' >> feeds.conf.default
    info "补回 kenzok8/openwrt-packages（上游 drop kenzok8 feed）"
fi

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
# P 适配：新上游用 ";main" 不锁 sha，FTTR 的两个 submodule 会随 feed 漂移。
# 运行时取 HEAD 锁死（拿不到才保留 ;main 并 warn）。
if grep -qE '^src-git rtl9617c .*;main' feeds.conf.default; then
    RTL_SHA="$(timeout 30 git ls-remote https://github.com/crysister/rtl9617c-packages.git HEAD 2>/dev/null | cut -f1 || true)"
    if [ -n "$RTL_SHA" ]; then
        sed -i -E "s|^(src-git rtl9617c [^ ;]+);main$|\1^${RTL_SHA}|" feeds.conf.default
        info "rtl9617c feed 已 pin 到 $RTL_SHA（原 ;main 会漂移 FTTR submodule）"
    else
        warn "rtl9617c feed 的 HEAD sha 取不到，保留 ;main；FTTR 可能随上游漂移"
    fi
else
    info "rtl9617c feed 已锁 sha，跳过 pin"
fi

if [ -z "$IMM_PKGS_SHA" ]; then
    IMM_PKGS_SHA="$(timeout 30 git ls-remote "https://github.com/${IMM_PKGS}.git" HEAD 2>/dev/null | cut -f1 || true)"
    [ -n "$IMM_PKGS_SHA" ] && info "ImmortalWrt packages 已 pin 到 $IMM_PKGS_SHA" \
        || warn "ImmortalWrt packages sha 取不到，用 master（smartdns Makefile 结构可能漂移）"
fi
IMM_REF="${IMM_PKGS_SHA:-$IMM_PKGS_REF}"

if [ "$DRY" != 1 ]; then
    ok=0
    for i in 1 2 3; do ./scripts/feeds update -a && { ok=1; break; }; warn "feeds update 第 $i 次失败"; sleep 15; done
    [ "$ok" = 1 ] || die "feeds update 三次失败"
    if [ -f feeds/rtl9617c/.gitmodules ]; then
        git -C feeds/rtl9617c submodule update --init --recursive || die "rtl9617c feed submodule 拉取失败：luci-app-fttr / openwrt-fttr 不会被 feeds 看到"
    fi
    # luci-app-fttr 换 papatuoni fork @ package（radio 缺 rmempty 的源码修复）
    LUCI_FTTR_DIR="feeds/rtl9617c/luci-app-fttr"
    LUCI_FTTR_REPO="https://github.com/papatuoni/luci-app-rtl9617c-fttr.git"
    [ -d "$LUCI_FTTR_DIR" ] || die "$LUCI_FTTR_DIR 不存在（submodule 没 init）"
    git -C "$LUCI_FTTR_DIR" remote set-url origin "$LUCI_FTTR_REPO" || die "luci-app-fttr remote 改不了"
    for i in 1 2 3; do git -C "$LUCI_FTTR_DIR" fetch --depth 1 origin package && break; sleep 5; done
    git -C "$LUCI_FTTR_DIR" cat-file -e FETCH_HEAD 2>/dev/null || die "luci-app-fttr fetch 失败"
    git -C "$LUCI_FTTR_DIR" checkout --detach FETCH_HEAD || die "luci-app-fttr checkout 失败"
    grep -qF "o.default = '2g'; o.rmempty = false;" \
        "$LUCI_FTTR_DIR/htdocs/luci-static/resources/view/fttr/config.js" \
        || die "luci-app-fttr fork 缺 radio rmempty 修复"
    info "luci-app-fttr 已切 papatuoni fork @ package（radio rmempty 修复就位）"
    # openwrt-fttr 换成 papatuoni/openwrt-fttr @ feat/k662d-tianyi-adaptation
    FTTR_REPO="https://github.com/papatuoni/openwrt-fttr.git"
    FTTR_BRANCH="feat/k662d-tianyi-adaptation"
    FTTR_DIR="feeds/rtl9617c/openwrt-fttr"
    [ -d "$FTTR_DIR" ] || die "$FTTR_DIR 不存在（submodule 没 init）"
    git -C "$FTTR_DIR" remote set-url origin "$FTTR_REPO" || die "openwrt-fttr remote 改不了"
    for i in 1 2 3; do git -C "$FTTR_DIR" fetch --depth 1 origin "$FTTR_BRANCH" && break; sleep 5; done
    git -C "$FTTR_DIR" cat-file -e FETCH_HEAD 2>/dev/null || die "openwrt-fttr fetch 失败"
    git -C "$FTTR_DIR" checkout --detach FETCH_HEAD || die "openwrt-fttr checkout 失败"
    [ -f "$FTTR_DIR/fttr/Makefile" ] || die "fork 里没有 fttr/Makefile（目录结构变了）"
    info "openwrt-fttr 已切 papatuoni fork @ $FTTR_BRANCH ($(git -C "$FTTR_DIR" rev-parse --short HEAD))"
    # 主树 taurus 头 / mac80211 patch 是 WFO ABI 0x00010001，feed main 已升 0x00010002；
    # -idirafter 优先级低于内核 -I，wfo.c 命中主树旧头 → has no member + -Werror。
    # 锁回与主树头逐字节一致的 e15ee03，其余 submodule 不动。
    WFO_DIR="feeds/rtl9617c/rtl9617c-wfo"
    WFO_ABI_SHA="e15ee039ce667903a014fb9c1608f4317dcb9198"
    git -C "$WFO_DIR" rev-parse --git-dir >/dev/null 2>&1 || die "$WFO_DIR 不是 git 仓库"
    git -C "$WFO_DIR" cat-file -e "$WFO_ABI_SHA^{commit}" 2>/dev/null \
        || git -C "$WFO_DIR" fetch --depth 1 origin "$WFO_ABI_SHA" \
        || die "wfo submodule 取不到 $WFO_ABI_SHA"
    git -C "$WFO_DIR" checkout --detach "$WFO_ABI_SHA" || die "wfo checkout 失败"
    grep -q '0x00010001U' "$WFO_DIR/include/linux/rtl9617c-wfo.h" \
        || die "wfo ABI 不是 0x00010001（与主树不匹配）"
    info "rtl9617c-wfo 已锁 ABI 0x00010001（e15ee03），与主树 mac80211 patch 匹配"
    ok=0
    for i in 1 2 3; do ./scripts/feeds install -a && { ok=1; break; }; warn "feeds install 第 $i 次失败"; sleep 10; done
    [ "$ok" = 1 ] || die "feeds install 三次失败"
    # feeds 阶段只判 submodule 目录落地；包名交给 defconfig 后 .config 复核
    for d in rtl9617c-pon-control rtl9617c-wfo luci-app-fttr openwrt-fttr; do
        [ -d "feeds/rtl9617c/$d" ] || die "feeds/rtl9617c/$d 目录不存在"
        [ -n "$(find "feeds/rtl9617c/$d" -maxdepth 2 -name Makefile -print -quit)" ] \
            || die "feeds/rtl9617c/$d 内没有 Makefile"
    done
    info "feeds submodule 目录复核通过（4/4）"
else
    info "DRY-RUN：跳过 feeds"
fi

# ============================================================ 1.5 rtl9617c-pon-control 的 Rust 工具链
# 原始日志（230020-230072 未过滤）已坐实，唯一 error：
#   RUSTC="/home/runner/.cargo/bin/rustc" RUSTFLAGS="-C target-cpu=cortex-a53" \
#     /home/runner/.cargo/bin/cargo build --release --locked --target aarch64-unknown-linux-musl
#   error[E0463]: can't find crate for `core`
#   = note: the `aarch64-unknown-linux-musl` target may not be installed
#   = help: consider downloading the target with `rustup target add aarch64-unknown-linux-musl`
#   → could not compile `subtle` / `typenum`（都是 target artifact，同一个 core 缺失）
# 用的是 GitHub runner 预装的系统 rustup，缺目标三元组 rust-std。
# `version_check`（有 build.rs）编过了，所以【全局 RUSTFLAGS 不是本次失败原因】；
# 上一版 J 把 subtle/typenum 同时报错挂钩到 RUSTFLAGS 是过度解读，收回；
# 但把 RUSTFLAGS 改成 target-scoped 仍是无害加固，保留。
#
# ★ J 的 (a)「删掉 rustup fallback」必须撤销，理由（沙盒实读）：
#   tools/Makefile:90  →  tools-$(CONFIG_USE_RUST_TOOLCHAIN) += rust
#   本 DIY 的 diffconfig 里一条 rust 配置都没有 → OpenWrt 自己的
#   tools/rust（RUST_VERSION=1.99.1）根本不会构建，staging 两个路径下没有 cargo。
#   J 删掉 fallback 后 RTL9617C_CARGO 为空，包会直接
#     "ERROR: Rust cargo not found" 更早失败，比 E0463 还糟。
#   而且 Cargo.lock 是 version 4，系统 cargo 已成功 Updating/Downloading，版本够。
# → 正解：保留系统 rustup，按 rustup 自己的提示补一个 target std。
#   不改 .config、不编 tools/rust、不动 Cargo.lock，改动面最小。
if [ "$DRY" != 1 ]; then
    # (1) 给当前 active toolchain 装 aarch64-unknown-linux-musl 的 std（幂等）
    if command -v rustup >/dev/null 2>&1; then
        info "rustup: $(rustup show active-toolchain 2>/dev/null || echo unknown)"
        rustup target add aarch64-unknown-linux-musl \
            || warn "rustup target add 失败；pon-control 仍会报 E0463"
        if rustup target list --installed 2>/dev/null | grep -qx 'aarch64-unknown-linux-musl'; then
            info "rustup: aarch64-unknown-linux-musl std 已就位"
        else
            warn "rustup 未列出 aarch64-unknown-linux-musl；pon-control 可能仍缺 core"
        fi
    else
        warn "PATH 里没有 rustup；pon-control 用系统 cargo 但可能缺 target std"
    fi

    # (2) P 适配：feed 改为 ;main 后 pon-control 的 Makefile 可能已被上游改过。
    #     三种状态分别处理，不再假设固定字符串一定存在。
    PON_MK="package/feeds/rtl9617c/rtl9617c-pon-control/Makefile"
    if [ -f "$PON_MK" ]; then
        if grep -q 'CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_RUSTFLAGS' "$PON_MK"; then
            info "pon-control: 上游已改为 target-scoped RUSTFLAGS，跳过改写"
        elif grep -q 'RUSTFLAGS="-C target-cpu=' "$PON_MK"; then
            sed -i 's|RUSTFLAGS="-C target-cpu=$(RTL9617C_RUST_CPU)"|CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_RUSTFLAGS="-C target-cpu=$(RTL9617C_RUST_CPU)"|' "$PON_MK"
            grep -q 'CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_RUSTFLAGS' "$PON_MK" \
                || die "pon-control RUSTFLAGS 改写失败（Makefile 结构变了）"
            info "pon-control: RUSTFLAGS 已限定 target（rustup fallback 保留）"
        else
            warn "pon-control Makefile 里既无 RUSTFLAGS 也无 target-scoped 版本；上游可能已换工具链，留意 E0463"
        fi
        if grep -qE 'STAGING_DIR_HOST(PKG)?.*cargo' "$PON_MK"; then
            info "pon-control 已切 OpenWrt 自带 cargo（rustup 段变为冗余但无害）"
        fi

        # taurus 新上游第 8 行优先 staging_dir cargo，但主树 rust 工具链未启用，
        # 其 sysroot 无 aarch64-unknown-linux-musl std → E0463。强制走 rustup。
        sed -i 's|^RTL9617C_CARGO?=.*|RTL9617C_CARGO?=$(firstword $(wildcard $(HOME)/.cargo/bin/cargo) $(shell command -v cargo 2>/dev/null))|' "$PON_MK"
        grep -qF 'RTL9617C_CARGO?=$(firstword $(wildcard $(HOME)/.cargo/bin/cargo)' "$PON_MK" \
            || die "pon-control cargo 改写失败（Makefile 结构变了）"
        RS="$("$HOME/.cargo/bin/rustc" --print sysroot 2>/dev/null || true)"
        [ -d "$RS/lib/rustlib/aarch64-unknown-linux-musl" ] \
            || die "rustup rustc 缺 aarch64-unknown-linux-musl std（E0463 会复现）"
        info "pon-control: cargo 已强制 rustup（目标 std 已就位）"
    else
        warn "未找到 $PON_MK（feeds install 结构变了？）"
    fi
else
    info "DRY-RUN：跳过 rustup target 与 pon-control RUSTFLAGS 修正"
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
             "https://codeload.github.com/${IMM_PKGS}/tar.gz/${IMM_REF}" \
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
        # P 适配：ImmortalWrt Makefile 的 PKG_LICENSE_FILES 行可能消失/改名，
        # 且变量必须在第一个 include $(INCLUDE_DIR)/... 之前定义，否则追加到
        # 文件末尾会太晚（package.mk 已解析过）。统一注入到首个 include 之前。
        python3 - "$SD_MK" "$SMARTDNS_REPO" "$SMARTDNS_SHA" <<'PYEOF'
import sys, re
p, repo, sha = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(p, encoding='utf-8').read()
block = ("\n# papatuoni fork，锁 commit；避免 dl/ git mirror 复用旧源码\n"
         "PKG_SOURCE_PROTO:=git\n"
         "PKG_SOURCE_URL:=https://github.com/%s.git\n"
         "PKG_SOURCE_VERSION:=%s\n"
         "PKG_MIRROR_HASH:=skip\n" % (repo, sha))
s = re.sub(r'\nPKG_SOURCE_PROTO:=.*\n', '\n', s)
s = re.sub(r'\nPKG_SOURCE_URL:=.*\n', '\n', s)
s = re.sub(r'\nPKG_SOURCE_VERSION:=.*\n', '\n', s)
s = re.sub(r'\nPKG_MIRROR_HASH:=.*\n', '\n', s)
if 'PKG_SOURCE_PROTO:=git' not in s:
    m = re.search(r'^include\s', s, re.M)
    if m:
        s = s[:m.start()] + block + "\n" + s[m.start():]
    else:
        s = s + block
open(p, 'w', encoding='utf-8').write(s)
PYEOF
        grep -q "$SMARTDNS_SHA" "$SD_MK" || die "smartdns 源码源替换失败"
        rm -rf ./dl/smartdns*.git ./dl/smartdns-*.tar* 2>/dev/null || true
        info "smartdns 源码 -> ${SMARTDNS_REPO}@${SMARTDNS_SHA}"

        # smartdns-webui 的 Download 段带固定 MIRROR_HASH，CI 上会先试 OpenWrt 镜像，
        # 镜像常回 404/403 然后 curl 下载到一半断掉（0_build.txt 7135 行那个 tar.zst）。
        # 改成 skip：不再走镜像校验，直接按 PROTO:=git 从 GitHub clone 后本地打包。
        # 注意只匹配行首缩进的 MIRROR_HASH，不会误伤主源码的 PKG_MIRROR_HASH:=skip。
        sed -i -E 's|^([[:space:]]*)MIRROR_HASH:=.*|\1MIRROR_HASH:=skip|' "$SD_MK"
        # P 适配：新版 ImmortalWrt Makefile 可能改了字段名，sed 静默失配会让
        # smartdns-webui 又走 OpenWrt 镜像回 404/403。改成显式复核。
        if grep -qE '^[[:space:]]*MIRROR_HASH:=' "$SD_MK"; then
            grep -qE '^[[:space:]]*MIRROR_HASH:=skip' "$SD_MK" \
                || die "smartdns-webui MIRROR_HASH 改写失败（字段名变了？）"
            info "smartdns-webui MIRROR_HASH 已置 skip"
        else
            warn "smartdns Makefile 里没有 MIRROR_HASH 字段（上游已去掉？）"
        fi

        # smartdns-ui 需要 rust-bindgen（官方 feeds 没有，从 ImmortalWrt 取）
        rm -rf /tmp/imm-bg && mkdir -p /tmp/imm-bg
        if curl -fsSL --retry 2 --max-time 180 \
             "https://codeload.github.com/${IMM_PKGS}/tar.gz/${IMM_REF}" \
             | tar -xz -C /tmp/imm-bg --strip-components=1 \
                   --wildcards "*/devel/rust-bindgen/*" 2>/dev/null \
           && [ -f /tmp/imm-bg/devel/rust-bindgen/Makefile ]; then
            mkdir -p package/tyfza1-extra/devel
            rm -rf package/tyfza1-extra/devel/rust-bindgen
            cp -r /tmp/imm-bg/devel/rust-bindgen package/tyfza1-extra/devel/
            sed -i 's|include ../../lang/rust/rust-host-build.mk|include $(TOPDIR)/feeds/packages/lang/rust/rust-host-build.mk|' \
                package/tyfza1-extra/devel/rust-bindgen/Makefile
            # 主树 cargo-vendor-github 会 fallback 本地生成 vendor 包，
            # 但 ImmortalWrt 的 PKG_HASH 只对它自己工具链产物成立，置 skip 让生成通过
            sed -i 's|^PKG_HASH:=.*|PKG_HASH:=skip|' package/tyfza1-extra/devel/rust-bindgen/Makefile
            grep -q '^PKG_HASH:=skip' package/tyfza1-extra/devel/rust-bindgen/Makefile \
                || die "rust-bindgen PKG_HASH 改写失败"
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

# ============================================================ 4. TurboACC
# 更正归因：kernel-headers 崩掉的主因是【树自带】的
#   hack-6.18/952-net-conntrack-events-support-multiple-registrant.patch
# （见第 0 节，已在最前面清掉），不是 add_turboacc.sh，也不是 671。
# add_turboacc.sh 会额外塞一个 952-add-* 并覆盖 firewall4/libnftnl/nftables，
# 在 6.18 主树上同样不适配，所以 full 模式仍会挂；lite 模式不跑它。
#
# lite 模式：只把 luci-app-turboacc 包放进源码树，不跑脚本、不注入任何内核
# 补丁、不替换防火墙栈。关掉 INCLUDE_NFT_FULLCONE 与三个 SHORTCUT_FE（它们
# 才依赖 952/953/nft-fullcone），保留 BBR_CCA + OFFLOADING（kmod-tcp-bbr /
# kmod-nft-offload 都是内核自带，不需要补丁）。TurboACC 界面与加速都在。
if [ "$DIY_TURBOACC_MODE" = "full" ]; then
    warn "full 模式会跑 add_turboacc.sh，在 linux-6.18.64 上已知必挂 kernel-headers；仅留作以后适配"
    if [ "$DRY" != 1 ]; then
        rm -rf package/turboacc
        if curl -fsSL --retry 2 --max-time 120 "$TURBOACC_SCRIPT" -o /tmp/add_turboacc.sh 2>/dev/null \
           && [ -s /tmp/add_turboacc.sh ]; then
            bash /tmp/add_turboacc.sh --no-sfe || warn "add_turboacc.sh 执行有报错"
            rm -f /tmp/add_turboacc.sh
        fi
        # 脚本会重新注入 952-add-*；再清一次，否则 kernel-headers 照样挂
        find target/linux/generic/hack-6.18 -maxdepth 1 -name '952-*conntrack*' -type f -delete 2>/dev/null || true
        warn "full 模式已清除注入的 952，但 firewall4/libnftnl/nftables 仍被覆盖，后续可能另有报错"
    fi
else
    if [ "$DRY" != 1 ]; then
        rm -rf /tmp/turboacc-lite package/turboacc
        git clone --depth 1 https://github.com/chenmozhijin/turboacc.git /tmp/turboacc-lite
        [ -f /tmp/turboacc-lite/luci-app-turboacc/Makefile ] || \
            die "turboacc 仓库里没有 luci-app-turboacc/Makefile"
        cp -r /tmp/turboacc-lite/luci-app-turboacc package/turboacc
        rm -rf /tmp/turboacc-lite
        # 确认没有把任何 952 conntrack 补丁带进树（树自带的已在第 0 节清掉）
        if find target/linux/generic/hack-6.18 -name '952-*conntrack*' -print -quit 2>/dev/null | grep -q .; then
            die "hack-6.18 里仍有 952 conntrack 补丁，kernel-headers 必挂"
        fi
        info "TurboACC lite 就位：LuCI + BBR + flow offload（无内核补丁、无 fullcone、无 SFE）"
    else
        info "DRY-RUN：跳过 TurboACC（lite）"
    fi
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
        # P 适配：上游 6740631 改过 base-files，确认字面量还在、sed 真生效
        grep -qF "$DIY_LAN_IP" "$CFG_GEN" \
            && info "config_generate 默认 LAN IP -> ${DIY_LAN_IP}" \
            || warn "config_generate 里没找到 ${DIY_LAN_IP}（上游换了写法？）；靠 uci-defaults 兜底"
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
CONFIG_TARGET_taurus=y
CONFIG_TARGET_taurus_generic=y
CONFIG_TARGET_taurus_generic_DEVICE_tianyi_tyfza1_2p5g=y
CONFIG_CCACHE=y

# P 适配：新上游 image/Makefile 的 COMMON_PACKAGES 只剩 3 个，ip-full 不再内置，必须显式选中
CONFIG_PACKAGE_dnsmasq-full=y
# CONFIG_PACKAGE_dnsmasq is not set
# P 适配：旧树 ip-full 由 COMMON_PACKAGES 带入；新树已移除，OpenClash / FTTR 仍依赖它
CONFIG_PACKAGE_ip-full=y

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
# CONFIG_PACKAGE_luci-app-turboacc_INCLUDE_NFT_FULLCONE is not set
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

# ---- FTTR 驾驶舱（TYFZA1 2.5G）----
# 依赖自动带入：openwrt-fttr(Rust fttrd/fttrctl) + kmod-tyfza1-cane-fpga
# 在 TARGET_rtl9617c 下 FTTR_PLATFORM_TIANYI_TYFZA1 默认 y，无需手写平台开关
CONFIG_PACKAGE_luci-app-fttr=y

DIYCONFIG
fi

# 两个来源（config 副本 / 内联）统一按开关处理 Web 仪表盘
if [ "$DIY_SMARTDNS_UI" = 0 ]; then
    sed -i -e '/^CONFIG_PACKAGE_smartdns-ui=/d' .config
    printf '# CONFIG_PACKAGE_smartdns-ui is not set\n' >> .config
    warn "DIY_SMARTDNS_UI=0：不编 Web 仪表盘（先编通其余 5 类插件）"
fi
# fullcone 无论哪个来源都强制关（它依赖 952 内核补丁）
sed -i -e '/^CONFIG_PACKAGE_luci-app-turboacc_INCLUDE_NFT_FULLCONE=/d' \
       -e '/^# CONFIG_PACKAGE_luci-app-turboacc_INCLUDE_NFT_FULLCONE is not set$/d' .config
printf '# CONFIG_PACKAGE_luci-app-turboacc_INCLUDE_NFT_FULLCONE is not set\n' >> .config

if [ "$DRY" != 1 ]; then
    # taurus 改名后：index 生成时 submodule 还没 init，FTTR 两包没进 index
    ./scripts/feeds update -i rtl9617c || ./scripts/feeds update -a || die "rtl9617c index 重建失败"
    ./scripts/feeds install -a || die "重建 index 后 feeds install 失败"
    FTTR_MK="$(find feeds/rtl9617c/openwrt-fttr -maxdepth 2 -path '*/fttr/Makefile' -print -quit)"
    # fork 分支基于 LazuliKao 主线，没有 taurus 改名适配，逐项补回（与旧 feed 版一致）
    if [ -n "$FTTR_MK" ]; then
        sed -i \
          -e 's#^\([[:space:]]*depends on \)TARGET_rtl9617c$#\1TARGET_taurus || TARGET_rtl9617c#' \
          -e 's#^\([[:space:]]*if \)TARGET_rtl9617c$#\1TARGET_taurus || TARGET_rtl9617c#' \
          -e 's#^\([[:space:]]*DEPENDS:=\)\$(RUST_PKG_DEPENDS) #\1#' \
          -e 's#^ifneq ($(wildcard $(INCLUDE_DIR)/rust-package.mk),)#ifeq (1,0)#' \
          "$FTTR_MK"
        grep -q 'TARGET_taurus || TARGET_rtl9617c' "$FTTR_MK" || die "fork fttr/Makefile taurus 适配失败"
        grep -q '^ifeq (1,0)' "$FTTR_MK" || die "fork fttr/Makefile rust 路径适配失败"
        [ -f feeds/packages/lang/rust/rust-package.mk ] || die "feeds/packages/lang/rust/rust-package.mk 不存在（packages feed 没装全）"
    fi
    FPGA_MK="feeds/rtl9617c/openwrt-fttr/tyfza1-cane-fpga/Makefile"
    if [ -f "$FPGA_MK" ]; then
        sed -i 's#^\([[:space:]]*\)DEPENDS:=@TARGET_rtl9617c$#\1DEPENDS:=@(TARGET_taurus||TARGET_rtl9617c)#' "$FPGA_MK"
        grep -q '@(TARGET_taurus||TARGET_rtl9617c)' "$FPGA_MK" || die "tyfza1-cane-fpga taurus 适配失败"
        info "fork FTTR 已补回 taurus 改名适配（平台 choice / rust 路径 / FPGA kmod）"
    fi
    if [ -n "$FTTR_MK" ] && grep -q '^[[:space:]]*choice$' "$FTTR_MK"; then
        sed -i \
          -e '/^[[:space:]]*choice$/,/^[[:space:]]*config FTTR_PLATFORM_H3C_HM2004_DU$/{/^[[:space:]]*depends on PACKAGE_openwrt-fttr$/d;}' \
          -e '/^[[:space:]]*choice$/d' \
          -e '/^[[:space:]]*endchoice$/d' \
          -e '/^[[:space:]]*prompt "FTTR platform backend"$/d' \
          -e '/^[[:space:]]*default FTTR_PLATFORM_/{N;d;}' \
          "$FTTR_MK"
        sed -i '/^[[:space:]]*depends on TARGET_taurus || TARGET_rtl9617c$/a\    default y' "$FTTR_MK"
        info "openwrt-fttr config: 已拆 choice 环（TIANYI 平台 default y）"
    fi
    # FTTR 三件套显式挂进 package/：feeds install -a 对聚合目录链接名不稳定
    mkdir -p package/tyfza1-fttr
    for pair in "luci-app-fttr:feeds/rtl9617c/luci-app-fttr" \
                "openwrt-fttr:feeds/rtl9617c/openwrt-fttr/fttr" \
                "tyfza1-cane-fpga:feeds/rtl9617c/openwrt-fttr/tyfza1-cane-fpga"; do
        n="${pair%%:*}"; d="${pair#*:}"
        [ -f "$d/Makefile" ] || die "$d/Makefile 不存在"
        rm -rf "package/tyfza1-fttr/$n"
        ln -s "$(pwd)/$d" "package/tyfza1-fttr/$n"
    done
    rm -f package/feeds/rtl9617c/luci-app-fttr \
          package/feeds/rtl9617c/fttr \
          package/feeds/rtl9617c/tyfza1-cane-fpga
    if [ -n "$FTTR_MK" ]; then
        sed -i 's/^\([[:space:]]*DEPENDS:=\)\$(RUST_ARCH_DEPENDS) /\1/' "$FTTR_MK"
        if grep -qE '^[[:space:]]*DEPENDS:=.*\$\((RUST_PKG_DEPENDS|RUST_ARCH_DEPENDS)\)' "$FTTR_MK"; then
            die "openwrt-fttr DEPENDS 仍含 rust gate（@USE_RUST_TOOLCHAIN 会让包被 defconfig 丢掉）"
        fi
        info "openwrt-fttr DEPENDS 无 rust gate（taurus 下不触发 @USE_RUST_TOOLCHAIN）"
    fi
    info "FTTR 三件套已挂进 package/（绕开 feeds index 链接名）"
    info "FTTR 包索引已重建 / choice 环已处理"
    info "make defconfig"
    make defconfig
    if ! grep -q '^CONFIG_PACKAGE_luci-app-fttr=y' .config; then
        warn "defconfig 未选中 luci-app-fttr，自动诊断："
        ./scripts/feeds list 2>/dev/null | grep -i fttr || warn "feeds list 里没有 fttr 包"
        grep -n 'PACKAGE_luci-app-fttr\|PACKAGE_openwrt-fttr' tmp/.config-package.in | head -10 \
            || warn "tmp/.config-package.in 里没有 fttr 符号"
    fi
    grep -q '^CONFIG_TARGET_taurus_generic_DEVICE_tianyi_tyfza1_2p5g=y' .config || \
        die "device 没选中（写错机型 / 4GE 版？）"
    MISS=0
    # 用户点名的 6 类插件 + P 适配显式补的 ip-full，缺一个就明确报错
    for s in dnsmasq-full ip-full luci-app-fttr \
             luci-app-openclash ruby ruby-yaml bash curl unzip luci-compat \
             smartdns luci-app-smartdns \
             luci-app-turboacc \
             ddns-scripts luci-app-ddns \
             luci-theme-carbon \
             luci-theme-vantage luci-app-vantage; do
        grep -q "^CONFIG_PACKAGE_${s}=y" .config || { warn "MISSING: $s"; MISS=1; }
    done
    # P 适配：新上游 DEVICE_PACKAGES 新增 WIFI / FXS / unsquashfs；
    # 这些由 image/Makefile 自动带入，只做可见性提醒，不因 feed 漂移误杀编译。
    for s in kmod-rtl9617c-wfo kmod-rtl9617c-fxs rtl9617c-fxs-tools squashfs-tools-unsquashfs openwrt-fttr; do
        grep -q "^CONFIG_PACKAGE_${s}=y" .config || warn "[可选] 新上游 DEVICE_PACKAGES 未见 $s（feeds 漂移？）"
    done
    if [ "$DIY_SMARTDNS_UI" != 0 ]; then
        grep -q '^CONFIG_PACKAGE_smartdns-ui=y' .config || { warn "MISSING: smartdns-ui"; MISS=1; }
    fi
    [ "$MISS" = 0 ] || die "有包被 defconfig 静默丢弃；先 ./scripts/feeds list | grep <包名>"
    info "包复核通过"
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
#  - LAN 管理地址 192.168.2.1/24（netmask 必须显式写，否则 /32 会废掉 DHCP）
#  - lan1 / lan2 从 br-lan 摘出，作为 DHCP 客户端，归入 wan 防火墙区
#  - carbon / vantage 都装了，这里明确默认主题
# 本文件不含任何 smartdns 运行时配置（bind / server / domain-rules / group）。
LAN_IP="__DIY_LAN_IP__"
DHCP_PORTS="__DIY_DHCP_PORTS__"
DEFAULT_THEME="__DIY_DEFAULT_THEME__"

uci -q set network.lan.ipaddr="$LAN_IP"
uci -q set network.lan.netmask="255.255.255.0"
uci -q commit network

# 1) 从 br-lan 的 ports 里摘掉这些物理口
# P 适配：上游新增 11_network-migrate-bridges，桥段可能从匿名 @device
# 变成具名 network.br_lan；两条路径都试，命中即止。
BR_IDX=""
i=0
while uci -q get "network.@device[$i]" >/dev/null 2>&1; do
    [ "$(uci -q get network.@device[$i].name)" = "br-lan" ] && BR_IDX="@device[$i]"
    i=$((i+1))
done
if [ -n "$BR_IDX" ]; then
    for p in $DHCP_PORTS; do uci -q del_list "network.${BR_IDX}.ports=$p"; done
elif [ "$(uci -q get network.br_lan.name)" = "br-lan" ]; then
    for p in $DHCP_PORTS; do uci -q del_list "network.br_lan.ports=$p"; done
else
    logger -t tyfza1-diy "未找到 br-lan device 段，lan1/lan2 可能仍在桥内"
fi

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

# 5) 补无线 iface：rtw89 两个 radio 已探测到，但镜像默认只有 radio 段、没有 SSID
#    刷完首次登录请立刻改 SSID/密码（或编译前改下面两个变量）
WIFI_SSID="TYFZA1"
WIFI_KEY="TYFZA1-ChangeMe"
for r in radio0 radio1; do
    uci -q get "wireless.$r" >/dev/null 2>&1 || continue
    s="default_$r"
    uci -q set "wireless.$s=wifi-iface"
    uci -q set "wireless.$s.device=$r"
    uci -q set "wireless.$s.network=lan"
    uci -q set "wireless.$s.mode=ap"
    case "$r" in
        radio1) SSID="${WIFI_SSID}-5G" ;;
        *)      SSID="$WIFI_SSID" ;;
    esac
    uci -q set "wireless.$s.ssid=$SSID"
    uci -q set "wireless.$s.encryption=psk2"
    uci -q set "wireless.$s.key=$WIFI_KEY"
done
uci -q commit wireless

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
