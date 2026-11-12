import sys
sys.path.insert(0, sys.argv[2])
import z80
d=open(sys.argv[1],'rb').read(); base=0x4009
mem=bytearray(65536); mem[base:base+len(d)]=d
start=int(sys.argv[3],16); end=int(sys.argv[4],16)
a=start
while a<end:
    try:
        txt,n=z80.Z80Machine._disasm(bytes(mem[a:a+4]))
    except Exception as e:
        txt,n='db %02X'%mem[a],1
    print("%04X  %-12s %s"%(a, mem[a:a+n].hex(), txt)); a+=n
