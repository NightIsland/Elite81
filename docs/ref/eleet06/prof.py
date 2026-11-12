import sys, collections, bisect
sys.path.insert(0, sys.argv[2]); import z80
d=open(sys.argv[1],'rb').read()
m=z80.Z80Machine(); m.set_memory_block(0x4009,d)
m.memory[0x413F]=0xC9; m.set_input_callback(lambda p:0xFF); m.set_output_callback(lambda p,v:None)
m.iy=0x4000; m.pc=0x54A1; LOOP=0x4159; m.set_breakpoint(LOOP)
t=0
while m.pc!=LOOP:
    m.ticks_to_stop=200000; m.run()
m.clear_breakpoint(LOOP)
# function starts = call targets in code
import re
starts=set()
a=0x413F
while a<0x5578:
    try: txt,n=z80.Z80Machine._disasm(bytes(m.memory[a:a+4]))
    except Exception: n=1; txt=''
    mm=re.search(r'call.*W0x([0-9a-f]{4})',txt)
    if mm: starts.add(int(mm.group(1),16))
    a+=n
starts=sorted(starts|{0x4159,0x4085,0x40C9})
prof=collections.Counter(); stack=[]
for it in range(4):
    done=False; first=True
    while True:
        pc=m.pc
        if pc==LOOP and not first: break
        first=False
        m.ticks_to_stop=1; m.run(); dt=1-m.ticks_to_stop
        i=bisect.bisect_right(starts,pc)-1
        prof[starts[i] if i>=0 else pc]+=dt
tot=sum(prof.values())
for f,tt in prof.most_common(18): print("%04X %7d  %4.1f%%"%(f,tt//4,100*tt/tot))
print("total per loop", tot//4)
