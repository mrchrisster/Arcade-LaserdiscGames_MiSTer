import subprocess,sys,numpy as np
# 32x24 grey thumbnails of every picture
src,out,crop=sys.argv[1:4]
p=subprocess.Popen(['ffmpeg','-v','error','-threads','8','-i',src,'-map','0:v:0','-fps_mode','passthrough','-vf',(crop+',' if crop!='-' else '')+'scale=32:24:flags=area,format=gray','-f','rawvideo','-'],stdout=subprocess.PIPE)
d=p.stdout.read(); a=np.frombuffer(d,np.uint8).reshape(-1,24,32); np.save(out,a); print(out,a.shape)
