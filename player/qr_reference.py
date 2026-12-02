# Reference port of the C# encoder (byte mode, ECC M, versions 1-10) to verify algorithm.
EC_PER_BLOCK=[0,10,16,26,18,24,16,18,22,22,26]   # level M
NUM_BLOCKS=[0,1,1,1,2,2,4,4,4,5,5]
def raw_modules(v):
    r=(16*v+128)*v+64
    if v>=2:
        n=v//7+2; r-=(25*n-10)*n-55
        if v>=7: r-=36
    return r
def data_cw(v): return raw_modules(v)//8-EC_PER_BLOCK[v]*NUM_BLOCKS[v]
def gf_mul(x,y):
    z=0
    for i in range(7,-1,-1):
        z=((z<<1)^((z>>7)*0x11D))&0xFF
        z^=((y>>i)&1)*x
    return z
def rs_div(deg):
    res=[0]*(deg-1)+[1]; root=1
    for _ in range(deg):
        for j in range(deg):
            res[j]=gf_mul(res[j],root)
            if j+1<deg: res[j]^=res[j+1]
        root=gf_mul(root,2)
    return res
def rs_rem(data,div):
    res=[0]*len(div)
    for b in data:
        f=b^res[0]; res=res[1:]+[0]
        for i in range(len(res)): res[i]^=gf_mul(div[i],f)
    return res
def encode(text):
    data=text.encode('utf-8')
    for v in range(1,11):
        cc=8 if v<10 else 16
        if 4+cc+8*len(data)<=data_cw(v)*8: break
    else: raise Exception('too long')
    bits=[]
    def put(val,n):
        for i in range(n-1,-1,-1): bits.append((val>>i)&1)
    put(4,4); put(len(data),cc)
    for b in data: put(b,8)
    cap=data_cw(v)*8
    put(0,min(4,cap-len(bits)))
    put(0,(8-len(bits)%8)%8)
    pad=0xEC
    while len(bits)<cap: put(pad,8); pad^=0xEC^0x11
    dcw=[int(''.join(map(str,bits[i:i+8])),2) for i in range(0,len(bits),8)]
    # interleave
    nb=NUM_BLOCKS[v]; ecl=EC_PER_BLOCK[v]; raw=raw_modules(v)//8
    nshort=nb-raw%nb; shortlen=raw//nb
    div=rs_div(ecl); blocks=[]; k=0
    for i in range(nb):
        dl=shortlen-ecl+(0 if i<nshort else 1)
        d=dcw[k:k+dl]; k+=dl
        ec=rs_rem(d,div)
        if i<nshort: d=d+[0]
        blocks.append(d+ec)
    out=[]
    for i in range(len(blocks[0])):
        for j,b in enumerate(blocks):
            if i!=shortlen-ecl or j>=nshort: out.append(b[i])
    size=v*4+17
    M=[[False]*size for _ in range(size)]; F=[[False]*size for _ in range(size)]
    def setf(x,y,on): M[y][x]=on; F[y][x]=True
    for i in range(size):
        setf(6,i,i%2==0); setf(i,6,i%2==0)
    def finder(cx,cy):
        for dy in range(-4,5):
            for dx in range(-4,5):
                x,y=cx+dx,cy+dy
                if 0<=x<size and 0<=y<size:
                    d=max(abs(dx),abs(dy)); setf(x,y,d!=2 and d!=4)
    finder(3,3); finder(size-4,3); finder(3,size-4)
    if v>=2:
        n=v//7+2; step=(v*4+n*2+1)//(n*2-2)*2
        pos=[6]+[size-7-i*step for i in range(n-1)][::-1]
        for i in range(n):
            for j in range(n):
                if (i==0 and j==0) or (i==0 and j==n-1) or (i==n-1 and j==0): continue
                for dy in range(-2,3):
                    for dx in range(-2,3):
                        setf(pos[i]+dx,pos[j]+dy,max(abs(dx),abs(dy))!=1)
    def fmt(mask):
        d=(0<<3)|mask   # M = 00
        r=d
        for _ in range(10): r=(r<<1)^((r>>9)*0x537)
        b=((d<<10)|r)^0x5412
        for i in range(6): setf(8,i,(b>>i)&1)
        setf(8,7,(b>>6)&1); setf(8,8,(b>>7)&1); setf(7,8,(b>>8)&1)
        for i in range(9,15): setf(14-i,8,(b>>i)&1)
        for i in range(8): setf(size-1-i,8,(b>>i)&1)
        for i in range(8,15): setf(8,size-15+i,(b>>i)&1)
        setf(8,size-8,True)
    fmt(0)
    if v>=7:
        r=v
        for _ in range(12): r=(r<<1)^((r>>11)*0x1F25)
        b=(v<<12)|r
        for i in range(18):
            bit=(b>>i)&1; a=size-11+i%3; c=i//3
            setf(a,c,bit); setf(c,a,bit)
    i=0; right=size-1
    while right>=1:
        if right==6: right=5
        for vert in range(size):
            for j in range(2):
                x=right-j; up=((right+1)&2)==0
                y=size-1-vert if up else vert
                if not F[y][x] and i<len(out)*8:
                    M[y][x]=((out[i>>3]>>(7-(i&7)))&1)==1; i+=1
        right-=2
    def applymask(m):
        for y in range(size):
            for x in range(size):
                inv=[(x+y)%2==0,y%2==0,x%3==0,(x+y)%3==0,(x//3+y//2)%2==0,x*y%2+x*y%3==0,(x*y%2+x*y%3)%2==0,((x+y)%2+x*y%3)%2==0][m]
                if inv and not F[y][x]: M[y][x]=not M[y][x]
    def penalty():
        p=0
        for rows in (M,[list(c) for c in zip(*M)]):
            for row in rows:
                run=1
                for k2 in range(1,size):
                    if row[k2]==row[k2-1]:
                        run+=1
                        if run==5: p+=3
                        elif run>5: p+=1
                    else: run=1
                s=''.join('1' if c else '0' for c in row)
                for pat in ('10111010000','00001011101'):
                    st=s.find(pat)
                    while st!=-1: p+=40; st=s.find(pat,st+1)
        for y in range(size-1):
            for x in range(size-1):
                c=M[y][x]
                if c==M[y][x+1]==M[y+1][x]==M[y+1][x+1]: p+=3
        dark=sum(sum(r) for r in M); tot=size*size
        k3=(abs(dark*20-tot*10)+tot-1)//tot-1
        p+=k3*10
        return p
    best=None;bp=None
    for m in range(8):
        applymask(m); fmt(m); p=penalty()
        if bp is None or p<bp: bp=p;best=m
        applymask(m)
    applymask(best); fmt(best)
    return M
if __name__=='__main__':
    import sys, zxingcpp
    from PIL import Image
    for t in sys.argv[1:]:
        M=encode(t); n=len(M); s=8; q=4
        img=Image.new('L',((n+2*q)*s,)*2,255)
        for y in range(n):
            for x in range(n):
                if M[y][x]:
                    for yy in range(s):
                        for xx in range(s): img.putpixel(((x+q)*s+xx,(y+q)*s+yy),0)
        r=zxingcpp.read_barcodes(img)
        print(n, 'OK' if r and r[0].text==t else 'FAIL', r[0].text if r else None)
