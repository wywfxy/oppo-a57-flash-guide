#!/system/bin/sh
# ckfs_patch.sh —— 关掉 ColorOS 顶部那条「发现您的手机被ROOT」红杠
# 在 OPPO A57 / CPH1701 / ColorOS 3.0（Android 6.0.1）+ Magisk 27 上实测通过。
#
# 原理（从 /system/lib64/librutils.so 里还原的字符串和命令行，不是猜的）：
#   1) RUtils 守护进程把 /system 下全部文件+软链的「大小 路径」清单做一次 md5，
#      写到 /cache/ckfs，再和 /system/etc/security/ck.fs 里的出厂基准比对；
#      不一致就返回非 0，SystemUI 的 OppoHighlightUtil 收到后点亮 mode 128 的红色高亮条。
#   2) ck.fs 自身在清单里被 grep -Ev 排除，所以改它不影响算出来的 md5。
#   3) ck.fs 是「32 位 hex 文本」逐字符 XOR 0x9D（33 字节，末位换行），不是打包的二进制。
#   所以：把当前算出来的 md5 按同样方式异或后绑到 ck.fs 上，比对相等 → 红杠消失。
#
# 用法（root）：
#   sh ckfs_patch.sh              # 用脚本内置的本机实测值打补丁
#   sh ckfs_patch.sh --recompute  # 让守护进程重算一次、从 logcat 抓当前值再打补丁
#   sh ckfs_patch.sh --restore    # 没装模块：卸载 bind mount，恢复原样（源文件从来没被改）
#                                 # 装了模块：不动挂载，只打印删模块的命令
#   sh ckfs_patch.sh --status     # 看当前是模块/bind/原厂，以及 ck.fs 解码后的值
#
# 装了 Magisk 模块（/data/adb/modules/ckfs_fix）之后，apply 会直接写模块文件、重启生效，
# 不再叠 bind；因为 magic mount 和 bind 在 mount 表里长得一样，早期版本靠 mount 判断，
# 导致 --restore 会把模块镜像一起卸掉（实测过），现在一律以 module.prop 是否存在为准。
#
# 打完要重启一次 SystemUI 才会重跑检测：
#   su -c 'pkill -f com.android.systemui'
# 持久化（开机自动生效）见仓库 README 第 11 章。

CKFS=/system/etc/security/ck.fs
BAK=/data/local/tmp/ck.fs.orig
PATCH=/data/local/tmp/ck.fs.patched
KEY=157                 # 0x9D

# 本机实测（2026-12-21，CPH1701EX_11_A.05，打过 Magisk boot 之后的 /system 状态）
BUILTIN=314b4f733c9e9ac05c2d13e68f302cf2

die() { echo "错误: $*" >&2; exit 1; }
MODDIR=/data/adb/modules/ckfs_fix
mod_installed() { [ -f "$MODDIR/module.prop" ]; }
# Magisk 模块生效时，mount 表里也会出现同一个挂载点，所以「有没有 bind」要排除模块的情况
bind_active() { mount | grep -q " $CKFS " && ! mod_installed; }

# 生成 33 字节补丁（逐字符查表，不用 awk、不用 awk 的位运算，Android 6 上没有 awk）
build_patch() {
    v="$1"
    [ ${#v} -eq 32 ] || die "md5 长度不是 32：$v"
    case "$v" in
        *[!0-9a-f]*) die "不是纯小写 hex：$v" ;;
    esac
    : > "$PATCH" || die "写不了 $PATCH"
    i=1
    while [ "$i" -le 32 ]; do
        ch=$(printf '%s' "$v" | cut -c "$i")
        case "$ch" in
            0) d=173 ;; 1) d=172 ;; 2) d=175 ;; 3) d=174 ;; 4) d=169 ;;
            5) d=168 ;; 6) d=171 ;; 7) d=170 ;; 8) d=165 ;; 9) d=164 ;;
            a) d=252 ;; b) d=255 ;; c) d=254 ;; d) d=249 ;; e) d=248 ;; f) d=251 ;;
            *) die "非法字符：$ch" ;;
        esac
        printf "\\$(printf '%03o' "$d")" >> "$PATCH"
        i=$((i + 1))
    done
    printf '\227' >> "$PATCH"              # 换行 0x0A ^ 0x9D
    sz=$(stat -c %s "$PATCH" 2>/dev/null || wc -c < "$PATCH" | tr -d ' ')
    [ "$sz" = "33" ] || die "补丁文件大小异常：$sz（应为 33：32 位 hex + 换行）"
    echo "已生成 $PATCH（33 字节）"
}

recompute() {
    logcat -c 2>/dev/null
    pkill -f com.android.systemui 2>/dev/null
    sleep 8
    v=$(logcat -d 2>/dev/null | grep 'Read 33 char is:' | tail -2 | head -1 | sed 's/.*is: //' | tr -d '\r' | tr 'A-F' 'a-f')
    [ ${#v} -eq 32 ] || die "没抓到当前 md5（先确认 rutilsdaemon 在跑：getprop init.svc.rutilsdaemon）"
    echo "当前清单 md5 = $v"
    printf '%s' "$v"
}

apply() {
    val="$1"
    build_patch "$val"
    # 已经用模块的方式装过：直接把补丁写进模块目录，重启后由 Magisk 镜像，不要再叠 bind
    if mod_installed; then
        cp -f "$PATCH" "$MODDIR/system/etc/security/ck.fs" || die "写入模块目录失败"
        echo "已更新 Magisk 模块：$MODDIR/system/etc/security/ck.fs"
        echo "重启后生效（Magisk 在 post-fs-data 阶段镜像，早于 SystemUI）"
        return 0
    fi
    if bind_active; then
        echo "已经用 bind 打过了，跳过（要换值先 --restore）"
        return 0
    fi
    [ -f "$BAK" ] || cp -f "$CKFS" "$BAK" || die "备份 ck.fs 失败"
    mount -o bind "$PATCH" "$CKFS" || die "bind mount 失败"
    echo "已绑定：$PATCH -> $CKFS"
    echo "接着执行： su -c 'pkill -f com.android.systemui'"
}

restore() {
    if mod_installed; then
        echo "当前是 Magisk 模块在提供 ck.fs，卸载方式："
        echo "  su -c 'rm -rf $MODDIR' && reboot"
        return 0
    fi
    if bind_active; then
        umount "$CKFS" || die "umount 失败"
        echo "bind mount 已卸载"
    else
        echo "当前没有 bind mount"
    fi
    echo "源文件一直是只读的、没被改过；/data/local/tmp/ck.fs.orig 只是备份"
}

status() {
    echo "ck.fs：$CKFS"
    echo "大小：$(stat -c %s "$CKFS" 2>/dev/null || echo '?') 字节"
    if mod_installed; then
        echo "方式：Magisk 模块（$MODDIR）"
    elif bind_active; then
        echo "方式：bind mount（临时，重启失效）"
    else
        echo "方式：无（原厂基准）"
    fi
    dec=$(od -An -tu1 "$CKFS" 2>/dev/null | tr -s ' ' '\n' | grep -E '^[0-9]+$' | while read -r b; do
        printf "\\$(printf '%03o' $((b ^ KEY)))"
    done)
    echo "解码值：$dec"
}

[ "$(id -u)" = "0" ] || die "需要 root：su -c 'sh $0 ...'"

case "$1" in
    --restore)   restore ;;
    --status)    status ;;
    --recompute) apply "$(recompute | tail -1)" ;;
    ""|--apply)  apply "$BUILTIN" ;;
    *)           sed -n '2,24p' "$0"; exit 2 ;;
esac
