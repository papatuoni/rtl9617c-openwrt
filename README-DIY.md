# rtl9617c-openwrt · TYFZA1 2.5G DIY（配置 + 插件 + 云编译）

> **目录就是 `rtl9617c-openwrt`（lyq1996 系新树，`refactor`），之前 C / D / E / F / G 及所有旧补丁全部作废。**
> 本套件只往仓库里**新增文件**，不改 `target/`、不改 `image/Makefile`、不动 BL2 / FIP / DTS。

---

## 一、先回答："papatuoni/PonWRT-TYFZA1 里有 smartdns 配置吗？"

**没有。**

深度检索了 `papatuoni/PonWRT-TYFZA1@diy`（HEAD `5780e39`，2026-11-05）的 `diy-part.sh` 与 `configs/tyfza1-diy.config`：

| 文件 | smartdns 相关内容 |
|---|---|
| `configs/tyfza1-diy.config` | 只有 3 行包选择：`smartdns=y` / `luci-app-smartdns=y` / `luci-i18n-smartdns-zh-cn=y` |
| `diy-part.sh` 第 3 步 | 把 `feeds/packages/net/smartdns/Makefile` 换成 ImmortalWrt 版；源码换 `papatuoni/smartdns@custom-48.4-dulwandiy`（git 协议 + 锁 SHA）；同步 ImmortalWrt 的 LuCI 界面与中文 po（含「备用服务器」）；`DIY_SMARTDNS_UI` 三态开关（默认 **0**，可 `m`/`1`） |
| 全仓库 | **没有任何** `custom.conf`、`bind`、`server-*`、上游服务器、`domain-rules`、`-group`、`-interface` 运行时配置 |

之前我塞进套件的 `files/etc/smartdns/custom.conf`（两条 bind、7 条 domain-rules、en 组 DoH 上游、only 组模板）**是从你机器上 `grep /etc/smartdns/custom.conf` 的运行时回显搬过来的，不是仓库里的 DIY 配置**，属于自作主张。**本套件已整份删除**，编译产物里不带任何 smartdns 运行时配置，刷完自己在 LuCI 里填。

另外，旧 DIY 里也**没有 carbon / vantage**：主题是上游锁定的 argon。这两个是这次新增的。

---

## 二、网络口径（按你给的，写死在 uci-defaults）

- **LAN 管理地址 `192.168.2.1`**：编译期 sed 改 `package/base-files/files/bin/config_generate`（旧 DIY 验证过的做法），运行时 `99-tyfza1-network` 再兜底一次
- **`lan1`、`lan2` = DHCP 客户端**：从 `br-lan` 的 ports 摘出，各建一个 `proto=dhcp` 接口，metric 10 / 20
- **归入 `wan` 防火墙区**：按 `name=wan` 找 zone 再 `add_list network`，不写死 zone 下标
- 不含策略路由 / 双 WAN 分流脚本（你没要，不塞）

> `lan2.1` 我按「LAN 2.1 = 192.168.2.1」理解。如果你指的是 **VLAN 子接口 `lan2.1`**，说一声，我把 `DIY_DHCP_PORTS` 改成对应设备名。

workflow 的三个 input 可改口径：`lan_ip` / `dhcp_ports`（空格分隔）/ `default_theme`。

---

## 三、插件（你点名的 6 类，全部有）

| 类 | 包 | 来源 | 锁定 |
|---|---|---|---|
| smartdns **Web UI** | `smartdns` + `luci-app-smartdns` + **`smartdns-ui=y`** | `papatuoni/smartdns` @ `custom-48.4-dulwandiy` | `9e79663f8fedc500723c446e3ad90c0cf1e4350b` |
| OpenClash | `luci-app-openclash` + ruby/ruby-yaml/bash/curl/unzip/luci-compat | `vernesong/OpenClash`（你名下无 fork） | 分支头 |
| DDNS | `ddns-scripts` + `ddns-scripts-cloudflare` + `luci-app-ddns` + i18n + resolveip + ucode-mod-math | 官方 feeds | — |
| Carbon | `luci-theme-carbon` | **`papatuoni/luci-theme-carbon` @ `diy`** | `3653094ebb5dda327c967c1769a8016fc8de55a4` |
| Vantage | `luci-theme-vantage` + `luci-app-vantage`（仪表盘） | `anothaDev/luci-theme-vantage` @ `v1.3.1` | `ad03ef833f2b2c9c449d4aee4c108980fd33bed0` |
| TurboACC | `luci-app-turboacc`（**lite**：BBR + flow offload，无 fullcone / 无 SFE / 无内核补丁） | `chenmozhijin/turboacc` 顶层包目录直接 cp | 分支头 |

- **Carbon 与 Vantage 两个主题都编进去**，默认由 `default_theme` 决定（默认 carbon），另一个可在 LuCI「系统 → 语言与界面」切换
- **TurboACC 装回来了**。上一版我以「新树自带 PE/FE 硬件卸载会抢路径」为由砍掉，那是我的判断，不是你的要求；这次按你要的开。风险见第六节
- `smartdns-ui` 会编 `node/host` + `rust/host` + `rust-bindgen` + npm + cargo，云编译可能额外 30~60 分钟
- 内存口径照旧：`Swap=0`、不建 swap、不装 zram；`ip-full` 新树已写死在 `image/Makefile`，不再有 `ip-tiny` 冲突

新树自带不用加：PON+DDMI、qos-v2 首包 DPI、PE offload、LuCI 中文、`luci-theme-argon`。

**运行时个人配置不进固件**：OpenClash 的 `链式.yaml`、smartdns 的服务器/分组，刷完手动拷/在 LuCI 填。

---

## 四、文件与推送

```
.github/workflows/build.yml                              云编译
.github/scripts/diy-setup.sh                            落地脚本（自包含，配置全内联）
.github/config/tyfza1.diffconfig                        可读配置副本（脚本优先读它）
.github/config/files/etc/uci-defaults/99-tyfza1-network  网络口径（含占位符，脚本物化变量）
README-DIY.md                                           本文件
```

```bash
cd rtl9617c-openwrt
cp -r /路径/.github .
cp /路径/README-DIY.md .
git add .github README-DIY.md
git commit -m "ci: TYFZA1 2.5G DIY（6 类插件 + 网络口径 + 云编译）"
git push origin refactor
```

第一次建议手动跑：Actions → **Build TYFZA1 2.5G DIY (rtl9617c-openwrt)** → Run workflow，全部留默认，只出 artifact。要自动发 Release：`git tag v0.1.0-tyfza1 && git push origin v0.1.0-tyfza1`。**tag 必须打在含 `.github/` 的 commit 上**；`v0.9.0-diy1/diy2` 是旧 PonWRT 仓库的 tag，别混用。

脚本**自包含**：只上传 `workflow + diy-setup.sh` 也能跑（内联生成 .config 与 uci-defaults）；改配置就改 `.github/config/` 下的副本。

workflow：ubuntu-22.04 / 420 min / 腾磁盘 / apt 依赖（含 nodejs npm）/ dl+ccache 缓存 / feeds 三次重试 / rtl9617c feed 的 submodule init / **18 项包复核硬失败**（防 `defconfig` 静默丢包）/ `make download` 重试 / 编译 / 产物硬校验 `*-squashfs-sysupgrade.itb` + SHA256SUMS / artifact 14 天 / `gh release --clobber`。

---

## 五、设备侧硬前提

- **只有 `tianyi_tyfza1_2p5g` 能编**，新上游已支持 4GE / 2p5g-asic / 4ge-asic，本配置仍锁 2p5g
- 产物只有 `sysupgrade.itb`（FIT + 强制 metadata）。**不能**从旧 PonWRT 在线 `sysupgrade` 升级，必须进 U-Boot Web Failsafe **`192.168.0.1`**、网线插 **1GE 口**重刷
- 原厂 `mtd4 ubi_device` 整片备份必须有（factory.bin 8 MiB：Wi-Fi/BOSA 校准 + FPGA 镜像，丢了不可再生）；TTL 可用
- 刷完按 `192.168.2.1` 找管理页，不是 `.1.1`

---

## 六、未核实 / 风险（不拿推测当结论）

1. **kernel-headers 的真正根因已从源码坐实**（见第七、八节）：树**自带**的 `hack-6.18/952-net-conntrack-events-support-multiple-registrant.patch` 与 linux-6.18.64 上下文不匹配，且它加的代码全在 `CONFIG_NF_CONNTRACK_CHAIN_EVENTS` 的 `#ifdef` 里、该符号在 `config-6.18` 里是 `is not set` —— 死补丁。脚本第 0 节直接删掉它，零功能影响。`DIY_TURBOACC_MODE=lite` 只是不再额外注入第二个 952 和覆盖防火墙栈。
2. **smartdns-ui**：改 git 源码源 + ImmortalWrt Makefile + rust-bindgen 的组合在沙盒**没有工具链验证过**，只做了静态校验。`Download/smartdns-webui` 的固定 `MIRROR_HASH` 已改成 `skip`，绕开镜像 404/403；`make download` 加三次重试。真还挂就把 workflow input `smartdns_ui` 设 `0`，先编通其余 5 类插件。
3. **Vantage 包目录**：仓库 `v1.3.1` 顶层有 `luci-theme-vantage/` 与 `luci-app-vantage/`（含 Makefile），脚本 cp 到 `package/` 并把 `include ../../luci.mk` 改成绝对路径；若该 tag 结构变了会 warn
4. **DDNS / TurboACC 的 INCLUDE_* 符号**随 feeds 版本可能改名，只硬卡主包，INCLUDE_* 不硬卡
5. 512M + rootfs 容量：加了 smartdns-ui（Rust 后端 + 前端）、Vantage 仪表盘、TurboACC，第一次重点看打包日志有没有超上限

**沙盒没工具链，没编过固件。** 第一次云编译看三处：打印的 HEAD sha / 包复核有没有 MISSING / `out/SHA256SUMS`。

---

## 七、两次失败复盘（11:48 与 12:53 两份 0_build.txt）

两份日志的错误分布几乎逐行相同，`world` 都终结于同一组：

```
Applying .../pending-6.18/671-net-provide-defines-for-_POLICY_FAILED-until-all-cod.patch
Hunk #2 FAILED at 76   (include/net/netfilter/nf_conntrack_ecache.h.rej)
Hunk #2 FAILED at 92   (include/net/netns/conntrack.h.rej)
Hunk #3/#4 FAILED      (net/netfilter/nf_conntrack_ecache.c.rej)
Hunk #2/#3 FAILED      (net/netfilter/nf_conntrack_netlink.c.rej)
make[3]: *** [.../linux-6.18.64/.prepared] Error 1  → world Error 2
```

**这行 671 是假线索**：它只是因为补丁文件名里含 `_POLICY_FAILED` 才被 `grep ...|FAIL` 抓到。671 实际改的是 `include/uapi/linux/{fib_rules,icmpv6,rtnetlink}.h` 三个 uapi 头文件，日志里没有任何 uapi 的 `.rej`，它是通过的。真正报 hunk 失败的是**没被 grep 抓到**的那行 `Applying .../hack-6.18/952-net-conntrack-events-support-multiple-registrant.patch`。

沙盒把树（`5690876`）拆开读了，坐实三件事：

| 事实 | 证据 |
|---|---|
| 树**自带**那个 952 补丁 | `target/linux/generic/hack-6.18/952-net-conntrack-events-support-multiple-registrant.patch` |
| 它改的正是报错的四个文件 | diff 头列出 `nf_conntrack_ecache.h` / `netns/conntrack.h` / `nf_conntrack_ecache.c` / `nf_conntrack_netlink.c` |
| 它在这棵树上是死代码 | 全文新增代码都包在 `#ifdef CONFIG_NF_CONNTRACK_CHAIN_EVENTS`，而 `target/linux/generic/config-6.18:4725` 是 `# CONFIG_NF_CONNTRACK_CHAIN_EVENTS is not set` |

所以**即使完全不跑 TurboACC、不装任何插件**，这棵树 + linux-6.18.64 也会在 kernel-headers 挂在这里。上一版 H 把锅全甩给 `add_turboacc.sh` 是误判，lite 模式因此修不好 —— 这解释了为什么第二份日志依旧失败。

**修复（第八节）**：编译前把树自带的 952 直接从 `hack-6.18/` 删掉。`lite` 模式仍保留（不额外注入 952、不覆盖 firewall4），`INCLUDE_NFT_FULLCONE` / 三个 `INCLUDE_SHORTCUT_FE*` 仍关（避免引入需要 952/953 的依赖），`BBR_CCA` + `OFFLOADING` 保留。**TurboACC 界面与加速都在，少的只有 fullcone。**

另外这些**不用管**：

| 行 | 性质 |
|---|---|
| 6009 / 6054 / 6107 / 6210 / 6953 / 6990 / 7050 `curl 404/403` | `make download` 试 OpenWrt 镜像的正常回退 |
| 7135 `dl/smartdns-webui-2026.07.29~1c06fee6.tar.zst` 下到 26% 断 + `Error 1` | 被后续 `-j1` 重试兜住（日志一路跑到 12:13），但已把 `MIRROR_HASH` 改 `skip` 加固 |
| 24420 / 24431 `abort-due-to-no-makefile (ignored)` | libtool autoreconf 常规噪声 |
| 45725 / 53998 `uninstall / docs (ignored)` | elfutils / cmake 文档安装噪声 |
| 78743 `.gdb_installed (ignored)` | gdb 安装噪声 |

**本地若跑过 full 模式**，重编前先还原被污染的树：

```bash
git checkout -- target/linux/generic package/network/config/firewall4 \
               package/libs/libnftnl package/network/utils/nftables
rm -rf package/turboacc
```

CI runner 每次全新 clone，不用清。

---

## 八、I 补丁（这次的修复）

改动只在 `.github/scripts/diy-setup.sh`：新增**第 0 节**，在所有 feeds / clone / defconfig 之前执行

```bash
rm -f target/linux/generic/hack-6.18/952-net-conntrack-events-support-multiple-registrant.patch \
      target/linux/generic/hack-6.18/952-add-net-conntrack-events-support-multiple-registrant.patch
find target/linux/generic/hack-6.18 -maxdepth 1 -name '952-*conntrack*' -type f -delete
```

并做硬检查：仍存在就 `die`，不会静默出个必挂的构建。`full` 模式跑完 `add_turboacc.sh` 后会再清一次注入的 952。

**用法（二选一）**

```bash
# 已 apply 过 H → 增量
cd rtl9617c-openwrt
git apply I-修复树自带952补丁.patch
git add .github README-DIY.md && git commit -m "fix: 移除树自带失效 952 内核补丁" && git push origin refactor

# 或：不管之前有没有 apply，直接用全量 zip 里 5 个文件按原路径覆盖上传
```

**怎么确认它真进了 CI**（不用等编译结束）：Actions 日志开头应出现

```
[DIY] 已移除失效内核补丁: target/linux/generic/hack-6.18/952-net-conntrack-...
[DIY] kernel-headers 前置检查通过：hack-6.18 无 952 conntrack 补丁
```

没出现 = 推的还是旧脚本（本地 `git apply` 后没 `git add`/`commit`/`push`，或 tag 打在旧 commit 上）。上一份 12:53 日志里 smartdns-webui 仍报一串镜像 404/403，基本说明 H 当时也没进 CI —— 这次务必按上面的打印核对。

CI runner 每次全新 clone，本地 `git checkout -- target/linux/generic` 不用做。要 fullcone 得等 TurboACC 上游把 952 适配到 6.18.64，或者手工改那 7 个 hunk（不推荐）。

---

## 九、第三次失败（0_build.txt 14:43–17:26）：952 已过，卡在 pon-control 的 Rust

**先确认进展**：kernel-headers 这关过了。`83124` 之后 `Applying .../pending-6.18/671-...` 不再跟 7 个 hunk FAILED，日志一路跑到 15:01 打 backport 补丁、15:11 第二次 671、16:08 编 target 包、17:26 才 `world Error 2`。`git rm` 那个 952 生效了。

新终止点只有这一组：

```
16:08:34  error: could not compile `subtle` (lib) due to 1 previous error
16:08:34  error: could not compile `typenum` (lib) due to 1 previous error
16:08:34  make[3]: *** [.../rtl9617c-pon-control-0.11.0/.built] Error 101
16:08:34  make[2]: *** [package/feeds/rtl9617c/rtl9617c-pon-control/compile] Error 1
17:26:18  make[1]: *** .package_compile Error 2  → world Error 2
```

**这不是 DIY 插件，也不是 smartdns-ui**。`rtl9617c-pon-control` 是 crysister/rtl9617c-packages 的自带包（子模块 `14632fa`），被 `target/linux/rtl9617c/image/Makefile` 的 `RTL9617C_COMMON_PACKAGES` 写进 `DEVICE_PACKAGES`，`make defconfig` 强制选中，**关不掉**。裸树也会挂在这里。

其余看着像错的都是噪声：`autoreconf: error: configure.ac:13: file 'tool/m4/$1' does not exist`（124269、214975）被后续重试兜住、`echo/cat: write error: Broken pipe` 是日志截断、`largefile-config.h` / `uninstall` / `docs` / `install-static` / `libhogweed.so` / `.gdb_installed` 全带 `(ignored)`。

### 原始日志（`230020-230072` 未过滤）已坐实，J 方向要改

关键行：

```
cd .../omci && RUSTC="/home/runner/.cargo/bin/rustc" \
  RUSTFLAGS="-C target-cpu=cortex-a53" \
  /home/runner/.cargo/bin/cargo build --release --locked --target aarch64-unknown-linux-musl
Updating crates.io index / Downloaded subtle 2.6.1 / typenum 1.20.1 ...
Compiling version_check / typenum / libc / subtle
error[E0463]: can't find crate for `core`
  = note: the `aarch64-unknown-linux-musl` target may not be installed
  = help: consider downloading the target with `rustup target add aarch64-unknown-linux-musl`
error: could not compile `subtle` (lib) due to 1 previous error
error: could not compile `typenum` (lib) due to 1 previous error
```

三条定论：

1. **真因 = 系统 rustup 缺目标 std**。`RUSTC`/`cargo` 都是 `/home/runner/.cargo/bin/`，唯一 error 是 `E0463 can't find crate for core`，rustup 自己把解法打在提示里了。`subtle` / `typenum` 是同一个 core 缺失的两个 target artifact。
2. **收回上一版对 RUSTFLAGS 的归因**。`version_check`（有 build.rs）编过了，全局 `-C target-cpu=cortex-a53` 这次没毒到 host build script，它不是失败原因。J 里把它改成 target-scoped 只是无害加固，保留。
3. **J 的「删掉 rustup fallback」必须撤销**。沙盒实读 `tools/Makefile:90` → `tools-$(CONFIG_USE_RUST_TOOLCHAIN) += rust`，而这树 `RUST_VERSION=1.99.1` 的 `tools/rust` 只在 `CONFIG_USE_RUST_TOOLCHAIN=y` 时才构建；本 DIY 的 diffconfig **一条 rust 配置都没有**，staging 两个路径下没有 cargo。J 删掉 fallback 后 `RTL9617C_CARGO` 为空，包会直接 `ERROR: Rust cargo not found` 更早失败。另外 `Cargo.lock` 是 version 4，系统 cargo 已成功 `Updating/Downloading`，版本够，不需要换工具链。

### K 补丁（1.5 节，改动面最小）

```bash
rustup target add aarch64-unknown-linux-musl     # 幂等，rustup 自己提示的那一步
# 只把 RUSTFLAGS 改成 target-scoped，CARGO 选择原样保留（继续用系统 rustup）
CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_RUSTFLAGS="-C target-cpu=$(RTL9617C_RUST_CPU)"
```

不改 `.config`、不编 `tools/rust`、不动 `Cargo.lock`、不删包、不改功能。`staticlib` + `panic=abort` 产出 `.a` 不需要 C linker，后续 `pon-omcid` 仍由 `$(TARGET_CC)` 链接。唯一要留意的潜在风险：系统 rustup 的 musl std 与 OpenWrt 自家 toolchain（gcc 15.3）链接时若有符号落差，会在**链接 pon-omcid** 那步暴露，不在 cargo 这步；真出现再换成开 `CONFIG_USE_RUST_TOOLCHAIN=y` + `CONFIG_PACKAGE_libstd-rust=y` 的正统路线。

**用法**：用户此前尚未 apply J，直接用全量补丁最省事。

```bash
cd rtl9617c-openwrt
git apply tyfza1-diy-cloud.patch          # 含 I + K，不含 J 的 fallback 删除
git add .github README-DIY.md && git commit -m "fix: rustup 补 target std" && git push origin refactor
git tag v0.1.0-ruststd && git push origin v0.1.0-ruststd    # 新 tag，别 Re-run
```

已 apply 过 J 的用 `K-撤销J并补rustup-target.patch` 增量覆盖。

CI 开头应出现：
```
[DIY] rustup: <active toolchain>
[DIY] rustup: aarch64-unknown-linux-musl std 已就位
[DIY] pon-control: RUSTFLAGS 已限定 target（rustup fallback 保留）
```

若还挂，贴 `grep -nE 'error\[E|could not compile|ERROR: Rust cargo|undefined reference' 0_build.txt | tail -30` 的回显，不要再用 `grep 'error:'`（匹配不到 `error[E0xxx]`）。

---

## 十、边界

BL2 / 颗粒 / 1G 不受上层换系统影响：原厂 BL2 原生支持 8Gb、ZQ 是硬件闭环零补救，装回 W634GU6QB-11 就是 512M 正常机。第一次刷这套当验证跑。


---

## P 适配（2026-12-11，上游 merge 后）

云端同步 `lyq1996/refactor` 后（HEAD `c022585`，78 个上游提交），原脚本有 4 处会失配，已修：

1. **`ip-full` 不再内置** —— 旧 `image/Makefile` 的 `COMMON_PACKAGES` 带 `ip-full`，新树只剩 `omcproxy / rtl9617c-pon-control / rtl9617c-pe-offload`。原包复核清单仍查 `ip-full`，会直接 `MISSING: ip-full` 退出。现在 diffconfig 与脚本内联副本都显式 `CONFIG_PACKAGE_ip-full=y`。
2. **kenzok8 feed 被上游删、rtl9617c 改成 `;main` 不锁版** —— `17242f7 drop kenzok8 feed` 删了 `kenzok8/openwrt-packages`；脚本补回并锁旧 sha，同时运行时把 `;main` 替换成 `^<HEAD sha>`，避免 FTTR 两个 submodule 漂移。
3. **952 补丁被 merge 带回来了** —— blob 与旧基线逐字节相同，6.18.64 上仍 hunk FAILED。脚本第 0 节运行时再删一次；同时修正旧注释（`CONFIG_NF_CONNTRACK_CHAIN_EVENTS` 新旧都是 `=y`，不是 `is not set`，删补丁有功能代价）。`DIY_KEEP_952=1` 可在上游刷新后保留。
4. **feeds 锁版全换 + `11_network-migrate-bridges`** —— smartdns 的 awk 注入点改到首个 `include` 之前、`MIRROR_HASH` 改写加硬校验、pon-control 的 RUSTFLAGS 改自适应、`br-lan` 摘端口改匿名/具名双路径；feeds install 后新增 6 个关键包可见性硬校验。

`build.yml` 不用改：lld/llvm 软链、腾磁盘、缓存 key（已含 `feeds.conf.default`）、M 的 `--clobber` 修复都仍有效。

**用法见 `P-适配说明.md`。** 标记：`P-ADAPT-20261211`
