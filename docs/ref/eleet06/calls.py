import sys, collections
sys.path.insert(0, sys.argv[2]); import z80
d=open(sys.argv[1],'rb').read(); base=0x4009
mem=bytearray(65536); mem[base:base+len(d)]=d
# code region 4082..5578 (data after)
a=0x4126+25+0; a=0x413F; calls=collections.Counter(); ops=collections.Counter()
while a<0x5578:
    try: txt,n=z80.Z80Machine._disasm(bytes(mem[a:a+4]))
    except Exception: txt,n='db',1
    if txt.startswith('call'):
        calls[txt.split('W0x')[-1]]+=1
    ops[txt.split()[0]]+=1
    a+=n
print("calls:", ', '.join(f"{k}:{v}" for k,v in calls.most_common(40)))
print("op mix:", ', '.join(f"{k}:{v}" for k,v in ops.most_common(25)))
