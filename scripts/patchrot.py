import struct, sys

src = r'C:\Users\HWT\Desktop\oppo_tools\fw\boot_magisk_sig.img'
dst = r'C:\Users\HWT\Desktop\oppo_tools\fw\boot_fixed_rot.img'
d = bytearray(open(src, 'rb').read())
f = struct.unpack('<10I', d[8:48])
ksize, pgsz = f[0], f[7]
base = pgsz

def cstr(buf, off):
    end = buf.index(b'\0', off)
    return buf[off:end].decode('ascii', 'ignore')

patched = 0
i = 0
while True:
    i = d.find(b'\xd0\x0d\xfe\xed', base + i)
    if i < 0: break
    i0 = i
    tot = struct.unpack('>I', d[i+4:i+8])[0]
    if not (0 < tot <= len(d) - i):
        i += 4
        continue
    hdr = struct.unpack('>10I', d[i:i+40])
    off_struct, off_strings, size_strings, size_struct = hdr[2], hdr[3], hdr[8], hdr[9]
    sb_start = i + off_struct
    sb = bytes(d[sb_start:sb_start+size_struct])
    st = bytes(d[i+off_strings:i+off_strings+size_strings])
    pos = 0
    while pos < len(sb):
        tok = struct.unpack('>I', sb[pos:pos+4])[0]
        pos += 4
        if tok == 1:
            name = cstr(sb, pos); pos += (len(name)+4) & ~3
        elif tok == 2 or tok == 4:
            pass
        elif tok == 3:
            ln = struct.unpack('>I', sb[pos:pos+4])[0]; pos += 4
            noff = struct.unpack('>I', sb[pos:pos+4])[0]; pos += 4
            nm = cstr(st, noff)
            vpos = pos
            val = sb[pos:pos+ln]; pos += (ln+3) & ~3
            if nm == 'qcom,mdss-dsi-panel-orientation':
                abs_ = sb_start + vpos
                print('dtb@%d prop@%d old=%r len=%d' % (i0, abs_, bytes(d[abs_:abs_+ln]), ln))
                new = b'0' + b'\0' * (ln - 1)
                d[abs_:abs_+ln] = new
                patched += 1
        elif tok == 9:
            break
        else:
            break
    i = i0 + tot

print('patched props:', patched)
open(dst, 'wb').write(bytes(d))
import hashlib
print('sha256', hashlib.sha256(bytes(d)).hexdigest().upper())
