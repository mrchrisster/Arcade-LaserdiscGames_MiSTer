"""Time Gal (Singe, Karis): skip the keyboard/Xbox controls card in the attract mode.

python timegal_skip_controls.py check|apply|undo ["Time Gal.tar"]

The card is a still in the disc video (frame 54503). This changes only main.singe inside the .tar, in place
and at the same size, so the video is not re-encoded and the 1.2 GB file is not rewritten.
"""
import hashlib, sys, tarfile
if len(sys.argv) < 2 or sys.argv[1] not in ('check', 'apply', 'undo'):
    sys.exit(__doc__)
mode = sys.argv[1]
p = sys.argv[2] if len(sys.argv) > 2 else '/media/fat/games/LaserdiscGames/Time Gal.tar'
old=(b'\t\t\tdiscSkipToFrame(frameControls)\r\n\t\t\tdiscPause()\r\n\t\t\tbShowLCD = false\r\n\t\t\tbShowCredits = false\t\t\t\r\n\t\t\ttimerON(10)\r\n\r\n'
     b'\t\t\tif frameSpecial ~= frameControls then\r\n\r\n\t\t\t\tlvlState = branch02\r\n\r\n\t\t\telse\r\n\r\n\t\t\t\tlvlState = branch03\r\n\r\n\t\t\tend\r\n')
new=(b'\t\t\t-- controls card skipped (MiSTer)\r\n\t\t\tinitLCD()\r\n\t\t\tbShowLCD = true\r\n\t\t\tbShowCredits = true\r\n'
     b'\t\t\tsetupClip(offsetIntro02, offsetIntro02end)\r\n\t\t\tlvlState = branch04\r\n')
assert len(new)<=len(old)-2; new=new+b' '*(len(old)-len(new)-2)+b'\r\n'
if mode=='undo': old,new=new,old
t=tarfile.open(p); m=next(x for x in t if x.name=='singe/lua/main.singe'); t.close()
with open(p,'rb') as f: f.seek(m.offset_data); b=f.read(m.size)
assert b.count(old)==1, b.count(old)
c=b.replace(old,new); assert len(c)==len(b)
print('main.singe at',m.offset_data,m.size,hashlib.md5(b).hexdigest(),'->',hashlib.md5(c).hexdigest())
if mode in('apply','undo'):
    i=b.index(old)
    with open(p,'r+b') as f: f.seek(m.offset_data+i); f.write(new)
    t=tarfile.open(p); print('members',len(t.getnames()),'read back ok',t.extractfile('singe/lua/main.singe').read()==c)
