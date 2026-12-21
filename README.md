# OPPO A57（CPH1701）EDL 刷机与 root

[![code license](https://img.shields.io/badge/code-MIT-blue)](LICENSE)
[![docs license](https://img.shields.io/badge/docs-CC%20BY--SA%204.0-lightgrey)](LICENSE-docs)
[![stars](https://img.shields.io/github/stars/wywfxy/oppo-a57-flash-guide?style=social)](https://github.com/wywfxy/oppo-a57-flash-guide/stargazers)

适用于 OPPO A57 / CPH1701 / CPH1701EX（MSM8940，Android 6.0.1，ColorOS 3.0）。
官方不给解锁码，fastboot 也没放开，所以全部操作走 **9008（EDL）** 底层刷写，不需要等 OPPO 的签名校验放过。

刷完的状态：Magisk root + TWRP 可救援 + 面板方向正确 + 顶栏的 root 红条关掉。

| 项目 | 状态 |
|---|---|
| 进 9008、Sahara 握手 | 已实测 |
| Magisk 修补 boot 并刷入 | 已实测 |
| TWRP 写入与启动 | 已实测（触摸、解密未验证） |
| 屏幕 180° 修正 | 已实测（换过屏的机器） |
| 回官方固件 / 救砖 | 已实测 |
| 顶栏「发现您的手机被ROOT」红条 | 已实测，做成 Magisk 模块开机生效 |
| Android 7+ 第三方 ROM | 未做，见第 12 节 |

**适用**：自己持有的 A57，想 root、想留一条救砖的路、或者换屏之后倒过来了。
**不适用**：别的机型（分区表和签名块都不一样）；想升 Android 7 以上的（走 LineageOS，别用本文第 5、6 节）。

> **免责声明**：EDL 是售后级操作，写错分区或刷进别的机型固件，恢复成本很高；操作会失去保修，
> 也可能清空全部数据。以下内容只针对自己持有的设备。每一步都标了「已实测」还是「未验证」，
> 照做之前先读完。

## 仓库结构

| 路径 | 内容 |
|---|---|
| `README.md` | 本文：从进 9008 到回官方，十二章 |
| `evidence/root-banner.md` | root 红条的完整分析：谁画的、查什么、怎么关，附九种做法的实测结果 |
| `evidence/scan_string.py` | 在 apk / jar / oat 里搜字符串，用来定位某个提示属于哪个组件（只用标准库） |
| `scripts/` | 补签名块、改 DTB 面板方向、补 recovery 大小、9008 掉线重试、关红条 |
| `magisk/ckfs_fix/` | 关红条用的 Magisk 模块 |
| `LICENSE` / `LICENSE-docs` | 代码 MIT，文档 CC BY-SA 4.0，见「授权」一节 |

## 本机档案（`adb shell getprop` + Sahara 握手信息实测）

| 项 | 值 |
|---|---|
| 型号 | OPPO A57 / `CPH1701` / `CPH1701EX` |
| 平台 | Qualcomm MSM8940（msm8937 家族），Sahara HWID `0x0006b0e1` |
| Android | 6.0.1（官方最后一版，之后无 OTA） |
| 内核 | 3.18.24 aarch64 |
| 分区页大小 | 2048 |
| boot / recovery 分区 | 各 64 MB（`0x20000` 扇区） |
| aboot（含 abootbak 备份） | 各 1 MB（`0x800` 扇区） |
| 官方固件 | `CPH1701EX_11_A.05_170120`（OFP 打包，约 1.67 GB） |

---

## 0. 为什么要走 EDL，而不是 fastboot

- OPPO 当年的解锁通道早已关闭，`fastboot flashing unlock` 回的是空；
- 但只要机器能进 **9008**，Sahara 会接受**未签名 loader**，剩下的读写完全由 firehose 决定——
  这是唯一不依赖厂商授权的入口。

代价是：EDL 里没有「确认」这一步，写哪个扇区就是哪个扇区。

---

## 1. 工具与驱动

| 用途 | 工具 | 说明 |
|---|---|---|
| Sahara / Firehose 客户端 | [bkerler/edl](https://github.com/bkerler/edl)（实测 V3.62） | 主用，命令行可控，能按扇区读写 |
| 备用官方写法 | `QSaharaServer.exe` + `fh_loader.exe`（QFIL 组件） | bkerler 版握手失败时的退路 |
| 9008 驱动 | Zadig → WinUSB（或 Qualcomm HS-USB QDLoader 9008 驱动） | 不装会在握手时报 `Please first install libusb_win32 driver from Zadig` |
| OFP 解包 | [oppo_decrypt](https://github.com/odhcpd/oppo_decrypt)（`ofp_qc_decrypt.py`） | 解官方 `.ofp`，取出 `prog_emmc_firehose_8937_ddr.mbn` 与各分区 img |
| root | Magisk v27.0 | 修补 boot.img |
| 救援 | TWRP（`twrp-3.7.1_12-4-A57` / `3.6.0_9-2-A57`） | 需补齐到 64 MB 才能写 |
| 平台工具 | Android platform-tools | `adb` / `fastboot` |

**确认驱动是否就位**（PowerShell，插上 9008 后）：

```powershell
Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match 'VID_05C6&PID_9008' }
```

有输出才叫进了 9008。没有输出，先查线、查口、查驱动，别急着跑刷写命令。

所有命令里的 `.\tools\` 换成你自己的工具目录；loader 用**你自己 dump 出来或从本机 OFP 里解出的那份**，
不要拿别的机型的 loader 硬套——不同 PK_HASH 的 loader 会被拒。

---

## 2. 进 9008 的三种方式（按成功率排序）

1. **系统内直跳**（已实测）：`adb reboot edl`。root 后在手机上执行 `su -c reboot edl` 同样有效。
2. **按键组合**：关机状态下**同时按住音量上 + 音量下**，插 USB。屏幕保持黑屏即成功。
3. **掉线重进**：EDL 会话中途掉线（USB 抖动、休眠）后不会自己回来，必须**拔线、长按电源 10 秒、重新按键组合**。
   本项目里的 `scripts/flash_watch.ps1` 就是为这个过程写的：轮询 9008 出现 → 自动拉起 QSaharaServer →
   失败就等下一次上电，最多重试 6 次。

---

## 3. 第一件事：备份（别跳）

**没备份就别写任何分区。** 官方 OFP 里没有你的 `persist`、`modemst`、`fsg`，这些丢了就是无信号、无 IMEI。

```bash
# 看分区表，先知道自己有什么
python edl.py printgpt --loader=.\loaders\a57_8940_fhprg.bin

# 关键分区逐个 dump（文件名随意，别覆盖）
python edl.py r aboot      .\bak\aboot.bin      --loader=.\loaders\a57_8940_fhprg.bin
python edl.py r abootbak   .\bak\abootbak.bin   --loader=.\loaders\a57_8940_fhprg.bin
python edl.py r boot       .\bak\boot.bin       --loader=.\loaders\a57_8940_fhprg.bin
python edl.py r recovery   .\bak\recovery.bin   --loader=.\loaders\a57_8940_fhprg.bin
python edl.py r persist    .\bak\persist.bin    --loader=.\loaders\a57_8940_fhprg.bin
python edl.py r modem      .\bak\modem.bin      --loader=.\loaders\a57_8940_fhprg.bin
```

实测落点（同一台机器每次一致，可直接用来校验 dump 对不对）：

| 分区 | 起始 LBA | 扇区数 | 大小 |
|---|---|---|---|
| aboot | 458752（`0x70000`） | 2048（`0x800`） | 1 MB |
| boot | 462848（`0x71000`） | 131072（`0x20000`） | 64 MB |
| recovery | 593920（`0x91000`） | 131072（`0x20000`） | 64 MB |

> `firehose - [LIB]: Sector size in XML 4096 does not match disk sector size 512` 这句是**正常提示**，
> 不是错误：loader 的 XML 按 4096 扇区描述，实际介质是 512。读写都照常，忽略即可。

备份完，先把 `bak\` 整个复制到另一块盘。**这一步不做，后面任何一步都不该开始。**

---

## 4. 关于 OPPO 的启动校验（这是整件事的核心难点）

OPPO 的 aboot 会对 boot/recovery 做签名校验。直接在 EDL 里写一个改过的 boot，开机就是黑屏或直接回 recovery。
这台机器上实际采用的是**两条路，二选一**：

- **路线 A：改 aboot，关掉校验**（`oppo_fake_signature` / `sigfake` / 打补丁的 `aboot`）。
  一次搞定，之后随便刷；代价是 aboot 一旦写坏，机器只剩 EDL 能救（好在 EDL 本身不依赖 aboot）。
  改完务必**同时写 aboot 和 abootbak**，只写一个会在下次 OTA/恢复时被另一份覆盖回去。
- **路线 B：保留原 aboot，给镜像补签名**（本项目实际用的 `scripts/addsig.py`）。
  解析 `ANDROID!` 头 → 按 pagesize 对齐 kernel/ramdisk/second → 把 1276 字节（`0x4F8 + 4`）的签名块
  放到 ramdisk 之后 → 再写回。优点是不动 bootloader，缺点是**每次换 boot 都要重新补签**。

两条路的取舍：只 root 一次 → 走 B；要长期折腾（换 ROM、反复刷）→ 走 A。

---

## 5. 刷入 Magisk root 的 boot

```bash
# 1) 从备份里拿原版 boot
# 2) 在手机上用 Magisk 修补：Magisk → 安装 → 选择并修补一个文件 → 选 boot.bin
#    产物通常是 magisk_patched-xxxxx.img，拉回电脑
# 3) 补 OPPO 签名（路线 B）
python .\scripts\addsig.py            # 按脚本内变量改源/目标路径
# 4) 写回
python edl.py w boot .\boot_magisk_sig.img --loader=.\loaders\a57_8940_fhprg.bin
```

实测写入日志尾部（可作为「到底写没写进去」的判据）：

```
Progress: |██████████| 100.0% Write (Sector 0x20000 of 0x20000, ) 16.27 MB/s
Wrote ...\boot_magisk_sig.img to sector 462848.
```

开机后 Magisk 显示已安装即成功。若卡在开机 logo：签名没补对，或镜像没补齐到 64 MB——**回第 3 步用备份的
`boot.bin` 写回去，机器立刻恢复**，这就是为什么备份必须做在最前面。

---

## 6. 刷入 TWRP

TWRP 的 recovery.img 一般比分区小（本例 34.8 MB vs 分区 64 MB）。**必须补齐到分区大小再写**：

```bash
python .\scripts\mkrec.py     # 不足 64 MB 用 0x00 补齐，输出 *_64m.img
python edl.py w recovery .\twrp371_recovery_64m.img --loader=.\loaders\a57_8940_fhprg.bin
```

实测：`Wrote ...\twrp371_recovery_64m.img to sector 593920.`

补齐的原因不是玄学：firehose 按分区写，长度不足时不同版本行为不一致（有的只写实际长度、残留旧数据
导致 recovery 分区尾部还是旧镜像的签名块），补齐到整分区最稳。

---

## 7. 屏幕 180° 翻转的修正（本机特有）

这台机器换屏后画面整体倒置——不是系统设置问题，是**面板 DTB 里的方向属性**被设成了 180°。
属性名：`qcom,mdss-dsi-panel-orientation`。

两种修法：

- **改 boot 里的 DTB**（`scripts/patchrot.py`，已实测）：在 boot 镜像里搜 FDT 魔数 `d0 0d fe ed`，
  遍历 structure block 找该 property，把值改成 `"0"`（长度不变，只覆盖首字节 + 补 `\0`），
  再按第 5 步补签名写回。脚本会打印 `dtb@… prop@… old=… len=…`，`old` 是原值，能验证是否命中。
- **系统层运行时修正**（不动 boot）：向 `/sys/kernel/debug/mdp/panel_reg` 写 `36 C0`，
  用守护脚本开机自启。好处是不碰镜像，坏处是依赖 debugfs 可写、重启后必须重新执行。

两者可以并存：先跑运行时脚本确认方向对不对，再用 patchrot 固化进 boot。

---

## 8. 回官方 / 救砖

官方 OFP 用 `ofp_qc_decrypt.py` 解包（实测可解）：

```
Extracting prog_emmc_firehose_8937_ddr.mbn
Extracting sbl1.mbn / rpm.mbn / tz.mbn / NON-HLOS.bin ...
```

解出来的 `rawprogram*.xml` + `patch*.xml` 可以直接喂 QFIL，或用 bkerler edl 逐分区写：

```bash
python edl.py wl .\ofp_extracted --loader=.\loaders\a57_8940_fhprg.bin
```

注意：解包日志里部分分区会出现 `Decrypt: success! (md5: verified | sha256: bad)`。
这是 OPPO 打包时 sha256 字段没填对，**md5 通过即可用**，不影响刷写结果（实测刷完能开机）。

---

## 9. 实测踩过的坑（按出现频率）

| 现象 | 原因 | 处理 |
|---|---|---|
| `Please first install libusb_win32 driver from Zadig` | 没装 WinUSB/libusb 驱动 | Zadig 里给 `QUSB_BULK` / `9008` 装 WinUSB |
| Sahara 上传成功，firehose 立刻断开 | USB 供电/线材问题，或进了 USB3 口 | 换 USB2 口、换短线、别过 hub，重新进 9008 |
| `read:0x0` + 一长串 Python traceback | 握手阶段读不到 response | 同上；另外确认没有别的程序（QFIL）占着端口 |
| 写完 boot 开机黑屏 | 签名没补，或镜像没补齐 64 MB | 用备份 `boot.bin` 写回 |
| recovery 进不去但系统正常 | recovery 分区尾部残留旧签名 | 用补齐到 64 MB 的镜像重写 |
| 刷完无信号 / 无 IMEI | 动了 `modem` / `persist` / `modemst` | 用第 3 步的备份写回，不要刷别的机器的 |
| 屏幕倒置 | 面板 DTB 方向属性 | 见第 7 节 |
| `--memory` 相关报错 | 默认按 ufs 试 | 显式加 `--memory=emmc` |

---

## 10. 完整顺序（照抄版）

```
备份 → 补签名 → 刷 boot → 开机验证 Magisk → 补齐 recovery → 刷 recovery
     → （需要时）patchrot 修方向 → 再刷 boot → 每次改动前重新备份
```

每一步之后都开机验证一次。**不要连着刷两个分区再一起试**——出问题时你会不知道是哪一步坏的。

---

## 11. root 之后顶上那条红杠（ColorOS 3.0 的 root 检测）

root 成功、开机进桌面，顶部会多一条红底白字：**「发现您的手机被ROOT」**。
这不是报错，也不是刷坏了——ColorOS 3.0 在系统层检测到 root 就画这条横幅，OPPO 官方口径也是
「root 后会有提示，刷回官方固件才消失」。它只是难看，不影响用。

**先把三个常见误解排除掉**（本机拆镜像 + 实测，完整证据见 [`evidence/root-banner.md`](evidence/root-banner.md)）：

- **不是手机管家弹的，冻结它也没用。** 文案 `发现您的手机被ROOT` 只存在于 `SystemUI.apk` 的
  `resources.arsc`，`SafeCenter.apk`（手机管家，22 MB）和 `OppoGuardElf.apk` 里搜不到一个字；
  `dumpsys window windows` 全部 10 个窗口里没有任何 `safecenter` 窗口，横幅挂在 `StatusBar`
  （`com.android.systemui`）这条窗口内。冻掉管家只会丢权限管理、清理加速、流量统计、骚扰拦截。
- **不是查 `su` 路径。** Magisk 的 Zygisk / DenyList 对它无效，因为它根本不看 `su`。
- **不是跟「内置基准」比，而是跟 `/system/etc/security/ck.fs` 这个文件比。** 这一点决定了它其实
  **十分钟就能关掉，不需要 Xposed**（见下面的做法）。

### 它到底在查什么（从 `librutils.so` 里还原的）

```text
$XKIT chattr -i /cache/ckfs
$XKIT find /system -type f -o -type l | $XKIT xargs $XKIT ls -l --color=never \
  | $XKIT grep -Ev 'sysmd5.zip|sd_after|ck.fs|install-recovery.sh|install_recovery.sh|recovery-from-boot.p|com.google.android.maps' \
  | $XKIT awk '{print $5,$9}' | $XKIT sort | $XKIT md5sum | $XKIT cut -b 1-32 > /cache/ckfs
chmod 777 /cache/ckfs
```

- 清单里只出现 **文件大小 + 路径**（不含内容、不含时间），`ck.fs` 自己也在排除名单里；
- 算出来的 32 位 md5 存 `/cache/ckfs`，再和 `/system/etc/security/ck.fs` 比；
- `ck.fs` 的内容是 **32 位 hex 文本逐字符 XOR 0x9D**（33 字节，末位换行）；
- 调用链：`RUtils.OppoRUtilsCompareSystemMD5()` → 非 0 → `SystemUI` 的
  `OppoHighlightUtil.setRootStatus()` → 点亮 mode `128`（`HIGHLIGHT_MODE_ROOT`）的红色高亮条。
  同一条机制还负责「录音中 / 勿扰 / 省电」那些提示条。
- 所以红杠的真实含义是「**/system 跟出厂那份清单不一样**」，不是「发现了 Magisk」：哪怕完全不用
  root，只要刷了东西、文件大小或路径变了，它一样亮。

### 本机的实际数字（可对照验证）

| 项 | 值 |
|---|---|
| 当前清单 md5 | `314b4f733c9e9ac05c2d13e68f302cf2` |
| 出厂基准（`ck.fs` 解码后） | `ed3bc5f4ed39fa645542e8843998a40c` |
| 日志原文 | `W/RUtils: current system MD5 file dismatch preCompiled system MD5 file` |

### 关法：把基准换成当前值（实测有效，已持久化）

```bash
# 1) 推脚本进去
adb push scripts/ckfs_patch.sh /data/local/tmp/
# 2) 打补丁（用内置的本机实测值）
adb shell su -c 'sh /data/local/tmp/ckfs_patch.sh'
# 3) 让 SystemUI 重跑一次检测
adb shell su -c 'pkill -f com.android.systemui'
```

原理是用 `mount -o bind` 把一个 33 字节的补丁文件盖在 `ck.fs` 上（`/system` 只读，而且 bind 比
remount 更安全、可秒级回滚）：

- `--recompute`：让守护进程自己重算、从 logcat 抓当前值再打补丁（换过系统/刷过东西之后用）；
- `--restore`：`umount` 掉，立刻恢复原样，**源文件从头到尾没被写过**。装了模块的情况下它不会去 `umount`
  （见下面的坑），只告诉你删模块的命令；
- `--status`：显示当前是「模块 / bind / 原厂」哪种状态，以及 `ck.fs` 解码后的值。

一个实测踩到的坑：**模块装上之后，`mount | grep ck.fs` 一样能命中**（Magisk 的 magic mount 就挂在同一路径上），
所以脚本早期版本里 `--restore` 会连模块的挂载一起卸掉，`ck.fs` 当场退回原厂值、红杠下次检查就回来。
现在的判据是「`/data/adb/modules/ckfs_fix/module.prop` 在不在」，装了模块就不再走 `umount` 那条路。
真被误卸了也不用慌：模块文件还在，重启一次 Magisk 就重新镜像回去（本机实测过）。

**持久化（开机自动生效）**：用仓库里的 `magisk/ckfs_fix/` 做一个 Magisk 模块——Magisk 在
post-fs-data 阶段就把 `ck.fs` 镜像过去，比任何 `service.d` 脚本都早，SystemUI 开机检测时已经是补过的状态。
脚本会认这个目录，一旦发现模块在，`apply` 就直接把补丁写进模块里，不再叠一层 bind：

```bash
adb push scripts/ckfs_patch.sh /data/local/tmp/ && adb shell su -c 'sh /data/local/tmp/ckfs_patch.sh'
# 生成 33 字节补丁到 /data/local/tmp/ck.fs.patched 后：
adb shell su -c 'mkdir -p /data/adb/modules/ckfs_fix/system/etc/security'
adb shell su -c 'cp /data/local/tmp/ck.fs.patched /data/adb/modules/ckfs_fix/system/etc/security/ck.fs'
adb push magisk/ckfs_fix/module.prop /sdcard/ && adb shell su -c 'cp /sdcard/module.prop /data/adb/modules/ckfs_fix/'
# 重启
```

本机重启后实测：`ck.fs` 已是补丁内容、`bind mount` 消失（改由模块镜像）、日志变成
`W/RUtils: System partition has't been modified`，红杠不再出现。
卸载就 `rm -rf /data/adb/modules/ckfs_fix` 再重启，回到原厂状态。

### 其它几条路，以及为什么不建议

| 做法 | 结果 | 说明 |
|---|---|---|
| **改 `ck.fs`（本文档做法）** | **有效，已持久化** | 只动一个 33 字节文件，可秒级回滚，不装框架 |
| Xposed + ColorOS 3.0 模块 | 有效 | 要装 Xposed（A57 必须 **sdk23 / arm64 / v89**，先刷 zip 再装 apk，顺序反了 bootloop），每次开机多一层，老机更慢 |
| 冻结 `com.coloros.safecenter`（手机管家） | **无效** | 白丢权限管理、清理、流量、拦截，红杠照旧 |
| 冻结 `com.coloros.oppoguardelf`（安全守护） | **无效** | 更容易出现权限弹窗、自启管不住之类的怪现象 |
| `resetprop ro.build.tags=release-keys` | **无效** | 判据是清单 md5，不是 tag（本机 `/system` 已被改，换 tag 也补不上） |
| `oppo.service.rutils.enable=0` 停掉守护进程 | **无效** | 本机出厂就是 0；停掉后 native 拿不到结果，返回 -1，反而照样点亮 |

**要不要关**：一条命令的事，不想看到这条红条就关掉，成本已经很低。
有一点要记着：**以后再走 EDL 刷机、或者 OTA 改动了 `/system`，清单 md5 会变**，
用 `--recompute` 重算一次模块里的 `ck.fs` 即可，否则红杠会自己回来。

## 12. 参考资料与出处

这套流程的骨架来自下面这些公开资料，能对应上的环节逐条列出来：

| 环节 | 出处 | 借用情况 |
|---|---|---|
| 9008/EDL 进法、Sahara 握手、MiFlash + TWRP 工具包 | XDA《Oppo a57 root [working!!]》（2017） | 9008 这部分以它为基础；原帖用现成工具包，不讲原理，配的 TWRP 是 3.1.1 |
| 线刷 recovery + SuperSU 的降级路线 | 奇兔 / 7to 教程（2019） | 同样是工具包路线，依赖特定版本 |
| 救砖包 → 降级 → 刷改过的 boot + aboot | 酷安《平替 MiFlash 线刷 TWRP 获取 ROOT》（2024） | 降级和刷 boot 的顺序照它的；该文提到「刷完可能倒屏/花屏」但没有修法，第 7 节补的就是这一段 |
| 视频版整体步骤 | B 站 A57 刷机教程（2024） | 用来核对步骤顺序，没有分区和扇区层面的信息 |
| 同机型 HWID `0x0006b0e1`、PK_HASH `77a22b92…` | Hydra 工具运行日志（2023） | 交叉确认机器身份，工具本身闭源 |
| 改 LK 让启动校验放行 | [affggh/oppo_fake_signature](https://github.com/affggh/oppo_fake_signature) | 它改的是验签方，本文补签名块改的是被验方，两条路互不冲突，可以互相参考 |
| Android 7+ 的第三方 ROM | XDA LineageOS 21/22 for A57（2026-11） | 要升级系统走这条，不要用本文第 5、6 节 |
| EDL 协议实现、OFP 解包 | bkerler/edl、odhcpd/oppo_decrypt | 见文末链接 |
| boot 打补丁 | Magisk（topjohnwu） | 第 5 节的 img 修补直接用 Magisk 自带功能 |

### 上面这些资料里没有的部分

以下几处是照着自己的机器一步步量出来的，公开教程里没写到这一层，做法和验证过程都留在仓库里：

1. **签名块长度**。`ANDROID!` 头按 pagesize 对齐后，OPPO 的签名块固定 `0x4F8 + 4` = 1276 字节。
   社区通行做法是刷 fake-sign zip 改 LK；直接补签名块的做法是本文自己算的，代价是每次换 boot 都要重算新值。
2. **180° 倒置的修法**。根因是面板 DTB 里的 `qcom,mdss-dsi-panel-orientation`，两条修法分别是改 DTB 和改 debugfs。
   换过屏的 A57 最容易碰上这个问题，社区资料一般停在「可能会倒屏」这句提醒。
3. **分区 LBA 表**：aboot `0x70000`、boot `0x71000`、recovery `0x91000`。现成工具包都是点按钮，
   写进去之后要确认落点，只能靠这张表。
4. **9008 掉线自动重试**（`flash_watch.ps1`）：轮询 9008 出现并自动拉起 QSaharaServer，失败等下一次上电，最多 6 次。
5. **「发现您的手机被ROOT」红杠**：判定链是 SystemUI `OppoHighlightUtil` → `RUtils.OppoRUtilsCompareSystemMD5` →
   `librutils.so` 里那条 `find /system | … | md5sum → /cache/ckfs`；基准文件 `/system/etc/security/ck.fs` 是
   32 位 hex 逐字符 XOR 0x9D，并且把自己排除在清单之外。依据这条链，改一个 33 字节文件就能关掉红杠，
   不用装 Xposed（第 11 章，完整过程在 `evidence/root-banner.md`）。

也有不如现成工具包的地方：MiFlash 加 A57 TWRP 工具包对新手快得多，本文要自己补签名、自己进 9008，
前置步骤更长；想上 Android 7+ 直接看第 12 节的 LineageOS 那条线，Android 6.0.1 是这台机器的上限。

## 附：仓库里的脚本

| 文件 | 作用 |
|---|---|
| `scripts/addsig.py` | 给 Magisk 修补后的 boot 补 OPPO 签名块（路线 B） |
| `scripts/patchrot.py` | 改 boot 内 DTB 的 `qcom,mdss-dsi-panel-orientation` 为 0，修 180° 倒置 |
| `scripts/mkrec.py` | 把 recovery 镜像补齐到 64 MB 分区大小 |
| `scripts/flash_watch.ps1` | 轮询 9008 出现并自动拉起 QSaharaServer，失败等待下次上电（重试 6 次） |
| `scripts/ckfs_patch.sh` | 关掉 root 红杠：生成 33 字节基准补丁并 bind 挂到 `ck.fs`，支持 `--recompute` / `--restore` / `--status`（第 11 章） |
| `magisk/ckfs_fix/module.prop` | 配套 Magisk 模块描述，让它开机自动生效 |
| `evidence/scan_string.py` | 在 apk/jar/oat 里搜文案或符号，用来定位某个提示/检测属于哪个组件（第 11 章的复验工具，只用标准库） |
| `evidence/root-banner.md` | 「发现您的手机被ROOT」红杠的完整证据链：谁画的、查什么、三种误传为什么错、怎么关 |

脚本里的路径都是作者本机的绝对路径，用之前**先把变量改成你自己的**。它们不长，建议读完再跑。

## 附：未验证 / 没做的

- **未验证**：TWRP 3.7.1 在该机型上的触摸与解密（只验证了写入与启动）；
- **未验证**：路线 A（改 aboot）在本机的长期稳定性——本机最终走的是路线 B；
- **没做**：Android 7+ 的自制 ROM（本机停在 6.0.1；社区有 LineageOS 21/22 for A57，那是另一条路线，见第 12 节）；
- **没做**：绕过 OPPO 的 AVB 做「无 Magisk 的 systemless」——这台机器 Android 6，没有 AVB2。

## 授权

- **代码**（`scripts/`、`evidence/scan_string.py`、`magisk/` 下的脚本）：[MIT](LICENSE)；
- **文档**（本 README、`evidence/root-banner.md`）：[CC BY-SA 4.0](LICENSE-docs)。

转载、搬运、翻译、转成视频都可以。CC BY-SA 4.0 是两条义务，两条都做到就随便用：

1. **署名（BY）**：写明作者 wywfxy、带上仓库链接，并说明有没有改动、改了什么。
   转成视频或图文，在简介、片尾或正文里放仓库链接也算署名；
2. **相同方式共享（SA）**：改动之后再发布（翻译、摘编、转视频都属于改动），
   你发布的那一版必须继续使用 CC BY-SA 4.0，不能换成更严格或更宽松的许可。

这两条是 CC BY-SA 4.0 本身的要求。展开写是因为「署名」在实际操作里容易被理解成
「提一句就行」，而 SA 这一半经常被漏掉——只标出处、把衍生内容改成别的授权，属于违反协议。

照抄格式也可以，示例：

> 本文转载自 wywfxy 的 OPPO A57 刷机记录（<https://github.com/wywfxy/oppo-a57-flash-guide>），内容未做改动。

## 关于

这是我自己那台 A57 从救砖一路做到关红条的过程，顺序、扇区、字节值都按实测写，
写完才发现同机型能对着一步一步抄的资料基本只有零散的帖子。

- 有对不上的地方、或者你的机器是另一个版本（`CPH1701EX` / 换过屏 / 已经 root 坏了），
  直接开 [Issues](https://github.com/wywfxy/oppo-a57-flash-guide/issues) 说，能复现的我补进正文；
- 如果这套流程帮你救回了一台机器，点个 **Star** 比什么都实在——它能让人搜
  「A57 root」「CPH1701 9008」「OPPO 红条」的时候更容易翻到这个仓库；
- 同类折腾记录都发在 <https://github.com/wywfxy>，后面换机型会另开仓库，不会堆在这里。

## 参考

- bkerler/edl — <https://github.com/bkerler/edl>
- oppo_decrypt — <https://github.com/odhcpd/oppo_decrypt>
- Magisk — <https://github.com/topjohnwu/Magisk>
- TWRP for A57 — 官方设备页（版本号见本文第 6 节）
