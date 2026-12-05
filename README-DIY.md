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
| TurboACC | `luci-app-turboacc`（`--no-sfe`：BBR + flow offload + fullcone） | `chenmozhijin/turboacc` `add_turboacc.sh` | 脚本头 |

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

- **只有 `tianyi_tyfza1_2p5g` 能编**，4GE 版此树无 device
- 产物只有 `sysupgrade.itb`（FIT + 强制 metadata）。**不能**从旧 PonWRT 在线 `sysupgrade` 升级，必须进 U-Boot Web Failsafe **`192.168.0.1`**、网线插 **1GE 口**重刷
- 原厂 `mtd4 ubi_device` 整片备份必须有（factory.bin 8 MiB：Wi-Fi/BOSA 校准 + FPGA 镜像，丢了不可再生）；TTL 可用
- 刷完按 `192.168.2.1` 找管理页，不是 `.1.1`

---

## 六、未核实 / 风险（不拿推测当结论）

1. **TurboACC 装载脚本**：旧 DIY 在 PonWRT 树里跑，`add_turboacc.sh` 会替换 `firewall4/nftables/libnftnl`；新树是 6.18 主树，路径可能不匹配。脚本失败只 warn，但后面包复核会明确报错（不会静默出个没装 TurboACC 的固件）。真挂了把 `V=s` 日志贴来，我改成整包 clone 到 `package/turboacc`
2. **smartdns-ui**：改 git 源码源 + ImmortalWrt Makefile + rust-bindgen 的组合在沙盒**没有工具链验证过**，只做了静态校验。第一次云编译当验证跑
3. **Vantage 包目录**：仓库 `v1.3.1` 顶层有 `luci-theme-vantage/` 与 `luci-app-vantage/`（含 Makefile），脚本 cp 到 `package/` 并把 `include ../../luci.mk` 改成绝对路径；若该 tag 结构变了会 warn
4. **DDNS / TurboACC 的 INCLUDE_* 符号**随 feeds 版本可能改名，只硬卡主包，INCLUDE_* 不硬卡
5. 512M + rootfs 容量：加了 smartdns-ui（Rust 后端 + 前端）、Vantage 仪表盘、TurboACC，第一次重点看打包日志有没有超上限

**沙盒没工具链，没编过固件。** 第一次云编译看三处：打印的 HEAD sha / 包复核有没有 MISSING / `out/SHA256SUMS`。

---

## 七、边界

BL2 / 颗粒 / 1G 不受上层换系统影响：原厂 BL2 原生支持 8Gb、ZQ 是硬件闭环零补救，装回 W634GU6QB-11 就是 512M 正常机。第一次刷这套当验证跑。
