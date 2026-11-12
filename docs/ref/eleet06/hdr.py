import sys
d=open(sys.argv[1],'rb').read(); base=0x4009
w=lambda a: d[a-base]|d[a-base+1]<<8
print("size",len(d),"ends at %04X"%(base+len(d)))
for name,a in [('D_FILE',0x400C),('DF_CC',0x400E),('VARS',0x4010),('E_LINE',0x4014),('NXTLIN',0x4029),('CDFLAG?',0x403B)]:
    print(name,"%04X"%w(a))
print("MARGIN",d[0x4028-base],"CDFLAG",hex(d[0x403B-base]))
# BASIC lines
a=0x407D; ve=w(0x4010)
while a<w(0x400C) and a<base+len(d):
    n=d[a-base]<<8|d[a-base+1]; l=w(a+2); print("line",n,"len",l,"at %04X"%a, d[a-base+4:a-base+4+min(l,24)].hex())
    a+=4+l
