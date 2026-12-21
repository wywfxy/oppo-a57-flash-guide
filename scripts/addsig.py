import struct, hashlib, sys, os

src = r'C:\Users\HWT\Desktop\oppo_tools\fw\diag_boot.bin'
orig = r'D:\A57备份\edl_2026-12-20\boot.bin'
dst = r'C:\Users\HWT\Desktop\oppo_tools\fw\boot_magisk_sig.img'

def hdr(d):
    assert d[:8] == b'ANDROID!'
    f = struct.unpack('<10I', d[8:48])
    return dict(kernel=f[0], kaddr=f[1], ramdisk=f[2], raddr=f[3], second=f[4], saddr=f[5],
                tags=f[6], pagesize=f[7], dtb=f[9])

def align(x, p):
    return (x + p - 1) // p * p

def sigoff(h):
    p = h['pagesize']
    return p + align(h['kernel'], p) + align(h['ramdisk'], p) + align(h['second'], p)

d = open(src, 'rb').read()
h = hdr(d)
print('size', len(d))
print('header', h)
print('id', d[0x2C:0x34].hex())
off = sigoff(h)
print('sig_offset', hex(off), off)
blk = d[off:off+1276]
print('current bytes at off all zero:', set(blk) == {0})
print('first 16:', blk[:16].hex())
print('tail area nonzero bytes after off+1276 up to off+4096:', sum(1 for b in d[off+1276:off+4096] if b))

# 取原厂签名块
o = open(orig, 'rb').read()
oh = hdr(o)
ooff = sigoff(oh)
sig = o[ooff:ooff+1276]
print('orig sig_offset', hex(ooff), 'sig head', sig[:16].hex(), 'sig tail', sig[-16:].hex())

out = bytearray(d)
out[off:off+1276] = sig
# 同时按 AOSP 规则重算 id（kernel+ramdisk+second）
hp = bytearray(out)
sh = hashlib.sha1()
sh.update(out[h['pagesize']:h['pagesize']+h['kernel']])
sh.update(struct.pack('<I', h['kernel']))
sh.update(out[h['pagesize']+align(h['kernel'],h['pagesize']):h['pagesize']+align(h['kernel'],h['pagesize'])+h['ramdisk']])
sh.update(struct.pack('<I', h['ramdisk']))
sec_start = h['pagesize']+align(h['kernel'],h['pagesize'])+align(h['ramdisk'],h['pagesize'])
sh.update(out[sec_start:sec_start+h['second']])
sh.update(struct.pack('<I', h['second']))
out[0x2C:0x34] = sh.digest()[:8]
open(dst, 'wb').write(bytes(out))
print('written', dst, len(out))
print('sha256', hashlib.sha256(bytes(out)).hexdigest().upper())
print('verify block:', open(dst,'rb').read()[off:off+1276] == sig)
