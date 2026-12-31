// Fast twin of rtl/sound/sc02/sc02_core.v, one step per XCK cycle (docs/thayers_quest_voice.md).
// args: writes.txt out.raw [table folder] [output shift] [1 = one sample per filter clock, and the first number is the XCK cycle]; writes: <1 = wait for A/R> <register> <hex value>
// out: 48 kHz, 16 bit, mono, as the core's mixer sees it
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <vector>
#include <algorithm>
typedef long long L; typedef unsigned U;
std::vector<U> rd(std::string f){std::vector<U>r;FILE*h=fopen(f.c_str(),"r");char b[99];while(fgets(b,99,h))r.push_back(strtoul(b,0,2));fclose(h);return r;}
int slew(int c,int t,int n){int d=t-c;return d<0?(-d<=n?t:c-n):(d<=n?t:c+n);}
int SH=7;
FILE*tk=0;
struct Chip{ std::vector<U> pr,cr,mr; int dr=3,ph=0,r1=0,r2=0xa0,ff=0xd3,art=5,amp=0,ctl=1,mode=3; U pq=0; int rdiv=0,pt=0,ar=1,q=0,shut=0,sil=1,b02=1,acnt=0,aph=0,f1=0,f2=0,f3=0,va=0,fa=0,nas=0,nos=1,vol=0,vc=0,cd=0,fast=0,tr=0,gd=0,fc=0,pc=0,w0=0,w1=0,lf=1,now=0,out=0; L sr[16][4]={};
 void load(){ int hf=pq>>4&15,hb=pq&1; pq=pr[ph]; int cl=!(pq>>2&1),rfa=pq>>4&15; int os=shut; rdiv=pt=q=0;ar=1; nas=pq>>3&1;nos=!amp; sil=!(vol>>4)||(!(va>>6)&&!(fa>>6)); if(rfa&&!cl)b02=pq&1; if(!amp)va=fa=0; if(os&&!cl&&hf&&amp){fa=hf<<6;b02=hb;} if(!cl)shut=0; }
 void wr(int a,int v){ if(a==0){dr=v>>6;ph=v&63;load();} else if(a==1)r1=v; else if(a==2)r2=v; else if(a==3){int o=ctl;ctl=v>>7;art=v>>4&7;amp=v&15;if(o&&!ctl)mode=dr;} else ff=v; }
 void step(){ static const int AD[8]={45,35,27,21,18,15,13,12}; int rate=r2>>4,lfm=mode==1?0:3-dr; int cl=!(pq>>2&1),stop=pq>>1&1; bool rt=false; if(rdiv==15-rate){rdiv=0;rt=true;}else rdiv=(rdiv+1)&15;
  if(cl&&(!stop||sil||q))shut=1;
  if(shut||ctl)fast=1;else if(vol==amp*16)fast=0;
  int vt=(shut||ctl)?0:amp*16; bool vs; cd=(cd+1)&63; if(fast)vs=cd==0;else vs=rt&&vc==0;
  if(rt){ if((pt&4095)==(lfm<<10|1023))q=1; if(pt==(lfm<<12|4095)){pt=0;if(mode)ar=0;}else pt=(pt+1)&16383;
   vc=vc>=17*(lfm+1)-1?0:vc+1;
   if(acnt>=AD[art]){acnt=0;aph=(aph+1)&3; f1=slew(f1,(pq>>20&15)*64+32,aph==3?3:2);f2=slew(f2,(pq>>16&15)*64+32,1);f3=slew(f3,(pq>>12&15)*64+32,1);va=slew(va,nos?0:(pq>>8&15)*64+32,6);fa=slew(fa,nos||cl?0:(pq>>4&15)*64,6);}else acnt++;
   if(mode==3){ if(gd>=((7-(r1&7))<<4|15)){gd=0;int t=(r1>>3)<<6;tr+=tr<t?1:tr>t?-1:0;}else gd++; } }
  if(mode!=3)tr=r1<<3;
  if(vs){int d=vt-vol;int n=fast&&abs(d)>4?4:1;vol+=d>0?n:d<0?-n:0;}
  int I=((r2>>3&1)<<11|tr)+(r2&7); I&=4095; int fd=(255-ff)*2+1; bool pul=pc>=((4095-I)<<3|7); 
  if(pul){int fr=fd-fc;w0=fr>63?63:fr;w1=fc>63?63:fc;} pc=pul?0:pc+1;
  if(fc>=fd){fc=0;tick();}else fc++; }
 void tick(){ now=(now+1)&3; L no=(L)fa<<5,n5=b02?(no>>1)+(no>>4)+(no>>5):no; if(!(lf&1)){no=-no;n5=-n5;} if(!b02)no=0; sr[0][now]=(L)(w0*(va>>6))<<14; sr[6][now]=no; sr[10][now]=n5;
  w0=w1;w1=0; lf=(lf<<1|((lf>>14^lf>>13)&1))&32767; L acc=0;
  for(int p=0;;p++){U m=mr[p];int s=m>>13,c=s==0?f1>>6:s==1?f2>>6:s==5?(m>>10&7):f3>>6; if(s==1&&nas)s=2; L k=cr[s<<6|c<<2|(m>>8&3)]; if(k&0x800000)k-=1<<24; acc+=k*sr[m>>4&15][(now-(m>>2&3))&3];
   if(m&2){L r=acc>>22; sr[m>>4&15][now]=r; acc=0; if(m&1){L v=(r*((L)vol<<14))>>(22+SH); out=v>32767?32767:v<-32768?-32768:v; if(tk){short z=out;fwrite(&z,2,1,tk);} break;}}}} };
int main(int c,char**v){ std::string D=c>3?v[3]:"."; if(c>4)SH=atoi(v[4]); Chip x; x.pr=rd(D+"/sc02_phoneme_rom.bin");x.cr=rd(D+"/sc02_coef.bin");x.mr=rd(D+"/sc02_prog.bin"); FILE*f=fopen(v[1],"r"),*o=fopen(v[2],"wb"); if(c>5)tk=o; int w,a,b; L xt=0,sm=0; auto run=[&](){x.step();xt++; while(!tk&&sm*1000000<xt*48000){short s=x.out;fwrite(&s,2,1,o);sm++;}};
 while(fscanf(f,"%d %d %x",&w,&a,&b)==3){ if(tk){while(xt<w)run(); x.wr(a,b); continue;} if(w){int k=0;while(x.ar&&k++<200000)run();} x.wr(a,b); run();run(); }
 for(int k=0;k<330000;k++)run(); }
