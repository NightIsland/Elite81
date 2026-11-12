import sys
d=open(sys.argv[1],'rb').read(); base=0x4009
def ch(b):
    b&=0x7f
    if b==0: return ' '
    if 0x1c<=b<=0x25: return chr(b-0x1c+48)
    if 0x26<=b<=0x3f: return chr(b-0x26+65)
    t={0x0b:'"',0x0c:'£',0x0d:'$',0x0e:':',0x0f:'?',0x10:'(',0x11:')',0x12:'>',0x13:'<',0x14:'=',0x15:'+',0x16:'-',0x17:'*',0x18:'/',0x19:';',0x1a:',',0x1b:'.'}
    return t.get(b)
i=0; out=[]
while i<len(d):
    j=i; s=''
    while j<len(d) and ch(d[j]) is not None: s+=ch(d[j]); j+=1
    if len(s.strip())>=4 and sum(c.isalpha() for c in s)>=3: out.append("%04X %r"%(base+i,s))
    i=j+1 if j>i else i+1
print('\n'.join(out[:80]))
