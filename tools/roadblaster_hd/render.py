"""Rebuild the HD Road Blaster picture on the original disc's frame numbers. render.py A B out.m2v (disc frames A..B-1, 0-based)"""
import subprocess,sys,numpy as np
A,B,dst=int(sys.argv[1]),int(sys.argv[2]),sys.argv[3]; W,H=720,480; FS=W*H*3//2
ro=np.load('orig.npy').astype(float); rh=np.load('hd.npy').astype(float); use=np.load('use2.npy'); dash=np.load('dash.npy')
class Rd:
    def __init__(s,src,a,b):
        s.n=a; s.p=subprocess.Popen(['ffmpeg','-v','error','-threads','4','-i',src,'-map','0:v:0','-vf',"select='between(n\\,%d\\,%d)',scale=%d:%d:flags=lanczos,format=yuv420p"%(a,b,W,H),'-fps_mode','passthrough','-f','rawvideo','-'],stdout=subprocess.PIPE,bufsize=FS*4); s.f=None; s.i=a-1
    def get(s,i):
        assert i>=s.i,(i,s.i)
        while s.i<i:
            d=s.p.stdout.read(FS); assert len(d)==FS,(s.i,i,len(d)); s.f=np.frombuffer(d,np.uint8); s.i+=1
        return s.f
R=[]  # HD runs, each read in order
u=use[A:B]; v=np.flatnonzero(u>=0); 
cut=np.r_[0,np.flatnonzero(np.diff(u[v])<-2)+1,len(v)] if len(v) else []
# forward-only readers: start a new one where the HD index goes back
rid=np.full(B-A,-1); 
for k in range(len(cut)-1): idx=v[cut[k]:cut[k+1]]; R.append((int(u[idx].min()),int(u[idx].max()))); rid[idx]=k
orig=Rd('o/roadblaster.m2v',A,B-1); rd={}
enc=subprocess.Popen(['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','yuv420p','-s','720x480','-r','30000/1001','-i','-','-aspect','4:3','-c:v','mpeg2video','-profile:v','4','-level:v','8','-pix_fmt','yuv420p','-b:v','6M','-maxrate','8M','-bufsize','1835008','-g','15','-bf','2','-sc_threshold','1000000000','-flags','+cgop+ildct','-top','1','-dc','10','-non_linear_quant','1','-qmax','28','-alternate_scan','1','-intra_vlc','1','-f','mpeg2video',dst],stdin=subprocess.PIPE)
def ramp(h,a,b): w=np.clip((np.arange(h)-a)/(b-a),0,1); return (w*256).astype(np.uint16)[:,None]
ry=ramp(480,284,300); rc=ramp(240,142,150); Y=W*H; C=Y//4
for f in range(A,B):
    o=orig.get(f); j=use[f]
    if j<0: out=o
    else:
        k=rid[f-A]
        if k not in rd:
            for q in list(rd): rd.pop(q).p.kill()
            rd[k]=Rd('h/roadblaster.m2v',*R[k])
        h=rd[k].get(max(j,rd[k].i))
        if dash[f]:
            out=h.copy()
            for a,hh,ww,r in ((0,480,720,ry),(Y,240,360,rc),(Y+C,240,360,rc)):
                s=slice(a,a+hh*ww); p=h[s].reshape(hh,ww).astype(np.uint16); q=o[s].reshape(hh,ww).astype(np.uint16); out[s]=((p*(256-r)+q*r+128)>>8).astype(np.uint8).ravel()
        else: out=h
    enc.stdin.write(out.tobytes())
enc.stdin.close(); print(dst,'rc',enc.wait())
