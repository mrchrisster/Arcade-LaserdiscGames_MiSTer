"""Stripe filter for Dragon's Lair: one rule for every picture.

The stripe is 3.58 MHz brightness ripple with the same phase on neighbouring lines of a field, only where brightness + colour is very high.
Its strength and phase are measured from those bright samples alone (about 33 samples x 7 lines) and the ripple is taken away from them alone. Specks and anything too strong to be the stripe stay as they are.
"""
import numpy as np
LO,HI=95.,110.                 # brightness + colour amplitude, IRE: filter starts / is fully on
A0,A1=11.,14.                  # a stripe is never stronger than this (amplitude, IRE): above it nothing is taken away
S0,S1=.06,.16                  # share of the measuring window that must be bright: leaves specks of a line or two alone
def conv(a,k,ax):
    n=len(k)//2;p=[(0,0),(0,0)];p[ax]=(n,n);b=np.pad(a,p);o=np.zeros_like(a);L=a.shape[ax]
    for i,v in enumerate(k):o+=v*(b[i:i+L] if ax==0 else b[:,i:i+L])
    return o
class Filter:
    def __init__(s,width,mhz):  # samples a line, sampling rate
        f=3.579545/mhz;r=mhz/13.5;n=int(33*r/2)*2+1;s.H=np.hanning(n+2)[1:-1].astype('f4');s.V=np.array([1,2,3,4,3,2,1],'f4')
        h=int(1/f);h=2*h//2+0
        m=int(np.floor(1/f*2)) ;m-=1-m%2                      # odd number of full weights below two periods
        j=(m-1)//2;S=sum(np.cos(2*np.pi*f*i) for i in range(-j,j+1));e=-S/(2*np.cos(2*np.pi*f*(j+1)));assert 0<=e<=1.01,(m,e)
        s.B=np.array([e]+[1]*m+[e],'f4');t=2*np.pi*f*np.arange(width);s.c=np.cos(t).astype('f4');s.s=np.sin(t).astype('f4');s.one=conv(np.ones((1,width),'f4'),s.B,1)
    def ripple(s,y,c):          # one field: brightness and colour amplitude in IRE -> what to take away, IRE
        w=y+c
        if w.max()<LO:return None
        L=conv(w,s.B,1)/s.one
        t=np.clip((L-LO)/(HI-LO),0,1);m=(t*t*(3-2*t)).astype('f4')
        if m.max()<.02:return None
        r=np.flatnonzero(m.max(1)>.02);a,b=max(0,r[0]-3),min(len(y),r[-1]+4);m=m[a:b];y=y[a:b];k=np.where(m>.02,m,0)
        q=conv(k,s.B,1);ok=q>s.B.sum()/2;mu=conv(k*y,s.B,1)/np.maximum(q,1e-3);k=k*ok;h=(y-mu)*k
        D=conv(conv(k,s.H,1),s.V,0);g=np.maximum(D,1e-3);p=conv(conv(h*s.c,s.H,1),s.V,0)/g*2;u=conv(conv(h*s.s,s.H,1),s.V,0)/g*2
        o=np.zeros((a+len(m)+0,len(s.c)),'f4');e=np.clip((A1-np.hypot(p,u))/(A1-A0),0,1)*np.clip((D/(s.H.sum()*s.V.sum())-S0)/(S1-S0),0,1);o[a:]=(p*s.c+u*s.s)*m*e;return o,b
    def field(s,y,c):
        R=s.ripple(y,c);o=np.zeros_like(y)
        if R is not None:o[:R[1]]=R[0]
        return o
def chroma(u,v):return np.hypot(u-128.,v-128.).astype('f4')*(125/224)
