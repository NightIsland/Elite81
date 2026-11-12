import sys, collections
sys.path.insert(0, sys.argv[2]); import z80
d=open(sys.argv[1],'rb').read()
m=z80.Z80Machine(); m.set_memory_block(0x4009,d)
m.memory[0x413F]=0xC9            # frame wait -> ret
m.set_input_callback(lambda p: 0xFF)
m.set_output_callback(lambda p,v: None)
m.iy=0x4000; m.pc=0x54A1
LOOP=0x4159
m.set_breakpoint(LOOP)
def run_to_bp(limit=20_000_000):
    t=0
    while True:
        m.ticks_to_stop=200_000; m.run(); t+=200_000-m.ticks_to_stop
        if m.pc==LOOP or t>limit: return t
t0=run_to_bp(); print("init to loop: %d T, pc=%04X"%(t0,m.pc))
ts=[]
for i in range(int(sys.argv[3])):
    m.step_over_breakpoint() if hasattr(m,'step_over_breakpoint') else None
    t=run_to_bp(); ts.append(t)
    if m.pc!=LOOP: print("stuck at %04X after %d"%(m.pc,t)); break
print("loop T:", ts[:12], "...")
print("mean %.0f min %d max %d  = %.2f frames at 22,909 T (144 lines) ; ELEET shows 184 lines"%(sum(ts)/len(ts),min(ts),max(ts),sum(ts)/len(ts)/22909))
from PIL import Image
def shot(path):
    sb=m.memory[0x8F83]|m.memory[0x8F84]<<8
    img=Image.new('1',(256,184))
    px=img.load()
    for y in range(184):
        base = sb + y*32 if y<128 else 0x7900 + (y-128)*32
        for xb in range(32):
            b=m.memory[base+xb]
            for k in range(8): px[xb*8+k,y]=1 if b&(0x80>>k) else 0
    img.resize((512,368)).save(path)
shot(sys.argv[4])
