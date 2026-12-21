# 「发现您的手机被ROOT」这条红杠：谁画的、查什么、怎么关

> 机型：OPPO A57 / CPH1701（MSM8940），ColorOS 3.0（Android 6.0.1），Magisk 27
> 结论：**红杠由 SystemUI 自己画；判据不是 `su`、不是 build tag，而是「`/system` 文件清单的 md5」与
> `/system/etc/security/ck.fs` 里那份基准的比较结果。把基准换成当前值，红杠立刻消失，不用 Xposed。**
> 本机已实测关闭并做成了开机生效的 Magisk 模块（见仓库 `magisk/ckfs_fix/` 与 `scripts/ckfs_patch.sh`）。

---

## 1. 为什么值得单独写一份

网上对 ColorOS 红杠的说法基本是三种猜测，全都不准：

| 流传的说法 | 实测结论 |
|---|---|
| 手机管家（`com.coloros.safecenter`）弹的，冻掉就好 | 文案和逻辑都在 **SystemUI** 里，管家 apk 里一个字都没有；冻掉只是白丢功能 |
| 检测的是 `su` 路径 / build tags | 判据是 **/system 清单 md5**，隐藏 su（Zygisk / DenyList / Shamiko）完全无效 |
| 只能上 Xposed hook | **不用**。改一个 33 字节的基准文件即可，成本低到可以随手做 |

而真正的原因在三个地方各藏一段：SystemUI 的 `OppoHighlightUtil`（画条）、框架的
`com.oppo.rutils.RUtils`（判定）、`/system/lib64/librutils.so`（真正的比对命令）。
把三段拼起来，这事就彻底透明了。

---

## 2. 文案归属：只在 SystemUI 里

```console
$ adb pull /system/priv-app/SystemUI/SystemUI.apk      SystemUI.apk
$ adb pull /system/app/SafeCenter/SafeCenter.apk       SafeCenter.apk
$ adb pull /system/app/OppoGuardElf/OppoGuardElf.apk   OppoGuardElf.apk
$ python evidence/scan_string.py "发现您的手机被ROOT" SystemUI.apk SafeCenter.apk OppoGuardElf.apk
```

| apk | 大小 (B) | `resources.arsc` | dex |
|---|---|---|---|
| `SystemUI.apk` | 1,625,827 | **命中** | — |
| `SafeCenter.apk`（手机管家） | 22,207,190 | 未命中 | 未命中 |
| `OppoGuardElf.apk`（安全守护） | 414,283 | 未命中 | 未命中 |

`dumpsys window windows` 一共 10 个窗口，没有任何 `safecenter` 窗口；红杠挂在
`StatusBar`（`com.android.systemui`）这条窗口内。SystemUI 里对管家的唯一引用是
`goToSafeCenterVirusScanActivity`（跳病毒查杀页），与红杠无关。

---

## 3. 画条的人：`OppoHighlightUtil`

`SystemUI.apk/classes.dex` → `Lcom/android/systemui/statusbar/policy/OppoHighlightUtil;`
（这是 ColorOS 的「高亮条」组件，录音中 / 勿扰 / 省电 / root 都用它，各占一个 bit）：

```text
checkRooted()V:
    new-instance  v0, Lcom/android/systemui/statusbar/policy/OppoHighlightUtil$16;   # 一个 Thread
    invoke-virtual  v0, ...$16;->start()V

initRootMode()V:
    ... IntentFilter "android.hardware.usb.action.USB_STATE" ... registerReceiver
    const-string " ROOT mode init: checkRooted() "
    invoke-direct checkRooted()V

OppoHighlightUtil$16.run()V:
    invoke-static Lcom/oppo/rutils/RUtils;->OppoRUtilsCompareSystemMD5()I
    if-eqz v1, ...                       # 返回 0 → 什么都不做
    const-string " ROOT mode status: RUtils.OppoRUtilsCompareSystemMD5() = "
    invoke-virtual mRootStatusHandler->sendMessage(v0)Z

setRootStatus(I)V:
    值 -1 → setRootMode(true)            # 亮红条
    值  0 → setRootMode(false)

setRootMode(Z)V / isRootMode()Z:
    addHighlightMode / removeHighlightMode 128     # 128 = HIGHLIGHT_MODE_ROOT
```

也就是说：**插一次 USB 都会重跑一次检测**（`USB_STATE` 广播），返回非 0 就点亮 mode 128。

---

## 4. 判定的人：`RUtils.OppoRUtilsCompareSystemMD5()`

`/system/framework/arm64/boot.oat`（73,090,496 B；M 版 `framework.jar` 只有 **205 字节**的壳，
真实实现是 oat 里内嵌的 dex）→ `classes8.dex` → `Lcom/oppo/rutils/RUtils;`：

```text
OppoRUtilsCompareSystemMD5()I:
    increaseRutilsUsedCount()
    if (!waitForRUtilsEnable()) { decreaseRutilsUsedCount(); return 0; }
    Log "RUtils CompareSystemMD5 enter!!!"
    for (i = 0; i < 2; i++) {
        r = NativeOppoRUtilsCompareSystemMD5();     # 落到 librutils.so
        if (r != -1) { decreaseRutilsUsedCount(); return r; }
    }
    # 两次都 -1（守护进程没起来/读文件失败）→ 最终返回 -1 → 照样亮条

isRUtilsEnable()Z:
    SystemProperties.get("oppo.service.rutils.enable", "0").equals("1")
```

`init.rc` 里：

```
service rutilsdaemon /system/bin/rutilsdaemon
on property:oppo.service.rutils.enable=1  → start rutilsdaemon
on property:oppo.service.rutils.enable=0  → stop  rutilsdaemon
```

本机出厂就是 `oppo.service.rutils.enable=0`、`init.svc.rutilsdaemon=stopped`。
**所以「把守护进程停掉」不是解法**：停了之后 native 拿不到结果返回 -1，红杠反而更稳。

---

## 5. 真正的比对：`librutils.so` 里那条 shell 命令

`/system/lib64/librutils.so`（47,048 B）里直接躺着一整条命令（`$XKIT` 是占位符，指向工具箱）：

```text
$XKIT chattr -i /cache/ckfs
$XKIT find /system -type f -o -type l | $XKIT xargs $XKIT ls -l --color=never \
  | $XKIT grep -Ev 'sysmd5.zip|sd_after|ck.fs|install-recovery.sh|install_recovery.sh|recovery-from-boot.p|com.google.android.maps' \
  | $XKIT awk '{print $5,$9}' | $XKIT sort | $XKIT md5sum | $XKIT cut -b 1-32 > /cache/ckfs
chmod 777 /cache/ckfs
```

配套的日志串：

```
current system MD5 file create failed!
preCompiled system MD5 file miss or broken!
current system MD5 file dismatch preCompiled system MD5 file
System partition has't been modified          ← 命中这条 = 判定通过
```

关键点：

1. 清单里只有 **文件大小 + 路径**（`awk '{print $5,$9}'`），**不含内容、不含 mtime**；
2. **`ck.fs` 自己在排除名单里**（`grep -Ev ...|ck.fs|...`），所以改它不会改变算出来的 md5——这是整件事能解的前提；
3. 基准文件是 `/system/etc/security/ck.fs`，33 字节；
4. 它是 **32 位 hex 文本逐字符 XOR 0x9D**，不是打包的二进制。本机实测：

```console
$ adb shell su -c 'od -An -tu1 /system/etc/security/ck.fs'
 248 249 174 255 254 168 251 169 248 249 174 164 251 252 171 169
 168 168 169 175 248 165 165 169 174 164 164 165 252 169 255 174
 151
# 每字节 ^ 0x9D  →
ed3bc5f4ed39fa645542e8843998a40c\n
```

---

## 6. 本机的实际数字

| 项 | 值 |
|---|---|
| 当前清单 md5（算出来的） | `314b4f733c9e9ac05c2d13e68f302cf2` |
| 出厂基准（`ck.fs` 解码） | `ed3bc5f4ed39fa645542e8843998a40c` |
| 日志 | `W/RUtils (16259): current system MD5 file dismatch preCompiled system MD5 file` |

触发原因不必猜：`ro.build.tags=dev-keys`、`ro.build.user=root`、
`ro.build.description=msm8937_64-user 6.0.1 MMB29M eng.root.20200730.221416 dev-keys`，
`/system` 被改过（刷过 boot/recovery），清单自然对不上。
`settings list system|secure|global` 里没有任何 root 开关，所以没有「把某个开关关掉」这条捷径。

---

## 7. 关法：把基准换成当前值

`scripts/ckfs_patch.sh`（纯 sh，只用设备自带的 `find/xargs/ls/grep/sed/od/stat/printf`）：

```bash
adb push scripts/ckfs_patch.sh /data/local/tmp/
adb shell su -c 'sh /data/local/tmp/ckfs_patch.sh'                 # 用内置实测值
adb shell su -c 'sh /data/local/tmp/ckfs_patch.sh --recompute'     # 或者现场重算（换过系统后用）
adb shell su -c 'pkill -f com.android.systemui'                    # 让检测重跑
adb shell su -c 'sh /data/local/tmp/ckfs_patch.sh --restore'       # 秒级回滚
```

实现方式：生成 33 字节补丁文件 → `mount -o bind` 盖在 `ck.fs` 上。
之所以不用 `remount /system rw`：本机 `mount -o rw,remount` 直接 `Operation not permitted`
（SELinux/magisk 域限制），而且 bind 挂载可 `umount` 秒回滚，源文件从头到尾没被写过。

**持久化**：Magisk 模块 `magisk/ckfs_fix/`（`module.prop` + `system/etc/security/ck.fs`）。
Magisk 在 post-fs-data 阶段就把文件镜像过去，早于 SystemUI 起来，所以开机就是干净状态；
比 `service.d` 脚本可靠（后者在 late_start 才跑，可能在检测之后）。
脚本会检 `module.prop` 判断当前走哪条路：模块在 → 补齐丁直接写进模块目录，不叠 bind；模块不在 → 才做 bind。

本机重启后实测：

```
$ adb shell su -c 'od -An -tu1 /system/etc/security/ck.fs'   → 已是补丁内容（248… 变 174…）
$ adb shell su -c 'mount | grep ck.fs'                       → 只有 dm-0 的 ro 挂载，没有 bind
$ adb shell su -c 'sh …/ckfs_patch.sh --status'              → 方式：Magisk 模块 / 解码值 314b4f73…
$ adb logcat -d | grep RUtils                                → W/RUtils: System partition has't been modified
截图                                                          → 状态栏正常，无红条
```

**回滚**：`rm -rf /data/adb/modules/ckfs_fix` 再重启，立刻回到原厂红杠状态。

**一个真踩过的坑（写脚本的人会犯）**：模块装好后，`mount | grep ck.fs` **照样命中**——Magisk 的 magic mount
就挂在同一个挂载点上，只是源设备显示为 `/dev/block/dm-0 … ro`。所以「有没有 bind」不能靠 `mount` 判断，
否则 `--restore` 的 `umount` 会把模块的镜像一起卸掉：本机实测卸完 `ck.fs` 立刻退回
`ed3bc5f4ed39fa645542e8843998a40c`，红杠在下一次 USB 广播/重启时回来。
现在脚本的判据是 `/data/adb/modules/ckfs_fix/module.prop` 是否存在；被误卸也不用慌，
模块文件完好，重启一次就重新镜像回去（已实测）。

**注意**：以后每次改 `/system`（EDL 刷机、OTA、换 ROM），清单 md5 都会变，
需要用 `--recompute` 重算一次模块里的 `ck.fs`，否则红杠会回来。

---

## 8. 九种做法的实测结果

| 做法 | 对红杠 | 备注 |
|---|---|---|
| **改 `ck.fs` 基准（本文做法）** | **有效，已持久化** | 只动一个 33 字节文件；绑定挂载，秒级回滚 |
| Xposed + ColorOS 3.0 模块，hook `OppoRUtilsCompareSystemMD5` | 有效 | Android 6.0.1 必须 **sdk23 / arm64 / v89**，先刷 zip 再装 apk，顺序反了 bootloop |
| 冻结 `com.coloros.safecenter`（手机管家） | **无效** | 不是绘制者也不是判定者；白丢权限管理、清理、流量、拦截 |
| 冻结 `com.coloros.oppoguardelf` | **无效** | 更容易出现权限弹窗、自启失控 |
| 删 `/system/app/SafeCenter` | **无效** | 同上，且动 system |
| Zygisk / DenyList / 把 SystemUI 加进 DenyList | **无效** | 判据不看 su |
| `resetprop ro.build.tags=release-keys` | **无效** | 判据是清单 md5，不是 tag |
| `setprop oppo.service.rutils.enable 0` 停守护进程 | **无效（更糟）** | native 拿不到结果返回 -1，照样亮条 |
| 反编译改 `SystemUI.apk` 重打包 | 理论有效 | 丢 platform 签名，SystemUI 崩，不建议 |

---

## 9. 复验清单（照着做能一分钟推翻本文）

1. `adb shell pm path com.android.systemui com.coloros.safecenter` 确认包路径；
2. `scan_string.py` 搜文案 → 只有 SystemUI 命中；
3. `dumpsys window windows | grep package=` → 看不见 safecenter；
4. 拉 `boot.oat`，`scan_string.py --keys "OppoRUtils"` → 命中 `NativeOppoRUtilsCompareSystemMD5`；
5. 拉 `librutils.so`，搜 `sysmd5.zip` → 整条 shell 命令就在那儿；
6. `od -An -tu1 /system/etc/security/ck.fs`，每字节 `^ 0x9D` → 得到 32 位 hex；
7. `logcat | grep RUtils` → 能看到 `dismatch` / `has't been modified` 两种结果。

任何一步与本文不符，说明系统版本不同，结论要按你的镜像重测。

---

## 10. 拆的过程中踩到的坑（免得别人重踩）

1. **M 版 `framework.jar` 只有 205 字节**，真实字节码在 `/system/framework/arm64/boot.oat`；
2. 从 oat 里抠出来的 dex **校验和被抹掉了**，要按顺序重写：先 `sha1(data[32:])` 写 12..32，
   再 `adler32(data[12:])` 写 8 号位——顺序反了校验和一定不对；
3. oat 里的方法被 **quickened**，含 ART 私有 opcode（`0x73`），整体反编译会中断；
   只按类/方法按需取字节码就行，不要跑全量 `AnalyzeDex`；
4. 本机 **没有 awk**（Android 6 的 toybox 没带），所以脚本里全靠 `cut/sed/tr` + 查表；
5. Android 的 `mount` 是 toybox，**不支持 `--bind` 长参数**，要写 `mount -o bind src dst`；
6. `ls -l` 的输出字段与 GNU 不同（没有 link count 列），拿文件大小要用 `stat -c %s`；
7. `/cache/ckfs` 在守护进程的流水线失败时不会生成（缺 `$XKIT` 对应的工具箱），
   但比对时**基准文件本身仍会被读**，所以日志里照样能看到两个 md5。
