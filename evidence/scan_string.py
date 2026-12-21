#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""在 apk / jar / oat / dex 里找字符串，用来定位某句文案或某个符号属于哪个组件。

用法：
    # 找一句 UTF-8 文案（apk 会拆开 resources.arsc 与 classes*.dex 搜）
    python scan_string.py "发现您的手机被ROOT" SystemUI.apk SafeCenter.apk

    # 按关键词列出所有可打印字符串（用于看某个前缀的符号集合）
    python scan_string.py --keys "OppoRUtils,CompareSystemMD5" boot.oat

    # 只看前 N 条
    python scan_string.py --keys root --limit 50 SystemUI.apk

说明：
    * .apk/.jar/.zip 按 zip 处理，只搜 .arsc/.dex/.xml 成员（其它是压缩过的二进制）；
    * 其它（.oat/.dex/.elf）按裸二进制搜；
    * 文案是 UTF-8 存放的，所以中文能直接命中；若目标被压缩过（如部分 xml），搜不到不代表不存在。
"""
import os
import re
import sys
import zipfile

PRINTABLE = re.compile(rb"[\x20-\x7e]{3,120}")


def iter_payloads(path):
    """产出 (成员名, 字节)。"""
    if zipfile.is_zipfile(path):
        with zipfile.ZipFile(path) as zf:
            for name in zf.namelist():
                if name.endswith((".arsc", ".dex", ".xml", ".json")):
                    try:
                        yield name, zf.read(name)
                    except Exception:
                        continue
        return
    with open(path, "rb") as fh:
        yield "(raw)", fh.read()


def search_needle(paths, needle):
    raw = needle.encode("utf-8")
    hit = False
    for path in paths:
        print("== %s" % os.path.basename(path))
        if not os.path.exists(path):
            print("   文件不存在")
            continue
        for name, data in iter_payloads(path):
            if raw in data:
                print("   命中: %s" % name)
                hit = True
    return hit


def list_keys(paths, keys, limit):
    total = 0
    for path in paths:
        print("== %s" % os.path.basename(path))
        seen = set()
        for name, data in iter_payloads(path):
            for m in PRINTABLE.finditer(data):
                s = m.group(0).decode("latin-1")
                if s in seen:
                    continue
                seen.add(s)
                if any(k.lower() in s.lower() for k in keys):
                    total += 1
                    if total <= limit:
                        print("   [%s] %s" % (name, s))
        print("   该文件命中 %d 条（去重）" % sum(
            1 for s in seen if any(k.lower() in s.lower() for k in keys)))
    return total


def main(argv):
    args = list(argv[1:])
    if not args:
        print(__doc__)
        return 2
    keys = None
    limit = 60
    while args and args[0].startswith("--"):
        flag = args.pop(0)
        if flag == "--keys":
            keys = [k for k in args.pop(0).split(",") if k]
        elif flag == "--limit":
            limit = int(args.pop(0))
        else:
            print("未知参数: %s" % flag)
            return 2
    if not args:
        print(__doc__)
        return 2

    if keys:
        total = list_keys(args, keys, limit)
        print("\n合计 %d 条（已按 --limit 截断显示）" % total)
        return 0

    needle = args.pop(0)
    hit = search_needle(args, needle)
    print("\n结果: %s" % ("命中" if hit else "未命中"))
    return 0 if hit else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
