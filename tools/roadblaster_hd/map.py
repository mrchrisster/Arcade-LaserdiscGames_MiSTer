import numpy as np
ro=np.load('orig.npy'); rh=np.load('hd.npy')
def norm(a):
    a=a[:,1:14,2:-2].reshape(len(a),-1).astype(np.float32); m=a.mean(1); s=a.std(1); a-=m[:,None]; return a/(np.linalg.norm(a,axis=1,keepdims=True)+1e-3),s,m
o,so,mo=norm(ro); h,sh,mh=norm(rh); n=len(o)
# where is the HD game-over scene?
sc=np.array([(o[np.arange(23905,24025,8)]*h[j+np.arange(0,120,8)]).sum(1).mean() for j in range(47200,48000)]); g=int(sc.argmax())+47200-23905; print('game over offset',g,sc.max())
B=[(4326,-299),(9025,-275),(10631,28196),(13691,-1878),(15135,25102),(18227,-3300),(19261,22012),(22139,-4326),(22951,19134),(23849,25094),(24031,g),(26769,-6202),(27927,15316),(30905,-7248),(31894,12250),(35165,-8208),(35961,8981),(39472,-8983),(40877,5470),(47568,-10361),(48600,-1219)]
mp=np.full(n,-1); a0=0
for end,c in B:
    a,b=a0,end-1; a0=b; ds=np.arange(c-10,c+11); f=np.arange(a,b)
    S=np.full((b-a,len(ds)),-1,np.float32)
    for k,d in enumerate(ds):
        j=f+d; ok=(j>=0)&(j<len(h)); S[ok,k]=(o[f[ok]]*h[j[ok]]).sum(1)
    S[so[f]<4]=0; cost=-0.05*np.abs(ds-c).astype(float); bk=np.zeros(S.shape,int); K=np.arange(len(ds))
    for i in range(b-a):
        u=np.r_[cost[1:],-1e9]-.8; w=np.r_[-1e9,cost[:-1]]-.8; q=np.stack([cost,u,w]); m=q.argmax(0); bk[i]=K+np.array([0,1,-1])[m]; cost=q.max(0)+S[i]
    k=int(cost.argmax())
    for i in range(b-a-1,-1,-1): mp[f[i]]=f[i]+ds[k]; s=S[i,k]; k=bk[i,k]
mp[(mp<0)|(mp>=len(h))]=-1
v=mp>=0; corr=np.zeros(n); corr[v]=(o[v]*h[mp[v]]).sum(1); dm=np.zeros(n); dm[v]=mh[mp[v]]-mo[v]
# HD unusable: missing, blank while the disc is not (or the reverse), or a fade the disc does not have
hs=np.zeros(n); hs[v]=sh[mp[v]]
bad=~v|((hs<0.35*so)&(so>8))|((so<4)&(hs>12))|(mo-(mo+dm)>45)&(corr<.9)|((dm<-0.45*np.maximum(mo,30))&(mo>30))
run=np.convolve(bad,np.ones(5),'same')>=1; use=np.where(run,-1,mp)
np.save('use.npy',use)
br=np.flatnonzero(np.diff(run.astype(int)))+1; st=np.r_[0,br]; en=np.r_[br,n]
print('frames from the disc set:',int(run[:48600].sum())); print(' '.join('%d-%d'%(a+1,b) for a,b in zip(st,en) if run[a]))
a0=0
for end,c in B: q=np.arange(a0,end-1); a0=end-1; t=q[use[q]>=0]; x=corr[t][so[t]>=4]; print('disc %5d-%5d  HD offset %6d..%6d  corr mean %.3f  <0.5: %d'%(q[0]+1,q[-1]+1,(use[t]-t).min() if len(t) else 0,(use[t]-t).max() if len(t) else 0,x.mean() if len(x) else 0,(x<.5).sum()))

# second pass: spots where the HD cut has already moved on to another scene, then the painted dashboard
def upper(x): return norm(x)[0]
v=use>=0; c=np.ones(n); c[v]=(upper(ro)[v]*upper(rh)[use[v]]).sum(1); bad=(c<.45)&((so>8)|(hs>25))&v
br=np.flatnonzero(np.diff(bad.astype(int)))+1; st=np.r_[0,br]; en=np.r_[br,n]
for s,e in zip(st,en):
    if bad[s] and e-s>=3: use[max(0,s-2):e+2]=-1
br=np.flatnonzero(np.diff((use<0).astype(int)))+1               # short HD islands between disc pictures
for s,e in zip(br[:-1],br[1:]):
    if use[s]>=0 and e-s<15: use[s:e]=-1
np.save('use2.npy',use); v=use>=0
f=lambda x: x[:,18:23,3:29].astype(np.float32); ob=f(ro).mean((1,2)); hb=np.zeros(n); hd=np.zeros(n); q=f(rh)[use[v]]; hb[v]=q.mean((1,2)); hd[v]=q.std((1,2))
d=v&(ob<26)&(hd>14)&(hb>ob+12); np.save('dash.npy',(np.convolve(d.astype(int),np.ones(7,int),'same')>3)&v)

# third pass: in the few dissolve frames around a driving scene the disc is not black yet, so the mask misses the
# painted dashboard. Where the lower part does not look like the disc's, take the disc's picture.
dash=np.load('dash.npy'); v=use>=0
lo=lambda x: x[:,17:23,3:29].astype(np.float32).reshape(len(x),-1)
O=lo(ro); H=np.zeros_like(O); H[v]=lo(rh)[use[v]]; so2,sh2=O.std(1),H.std(1)
c=((H-H.mean(1,keepdims=True))*(O-O.mean(1,keepdims=True))).mean(1)/(so2*sh2+1e-3)
near=np.convolve(dash.astype(int),np.ones(25,int),'same')>0
bad=v&~dash&(sh2>8)&((c<.6)|(near&(c<.9)))
bad=np.convolve(bad.astype(int),np.ones(3,int),'same')>0
use[bad]=-1; dash&=use>=0; print('third pass: %d frames from the disc'%bad.sum()); np.save('use2.npy',use); np.save('dash.npy',dash)
