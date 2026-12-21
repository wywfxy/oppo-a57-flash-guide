import hashlib
src=r"C:\Users\HWT\Desktop\oppo_tools\twrp\twrp_371_recovery.img"
d=open(src,"rb").read()
out=r"C:\Users\HWT\Desktop\oppo_tools\twrp\twrp371_recovery_64m.img"
part=67108864
if len(d)>part: print("TOO BIG",len(d)); raise SystemExit
b=d+b"\x00"*(part-len(d))
open(out,"wb").write(b)
print("ok",out,len(b),hashlib.sha256(b).hexdigest())
