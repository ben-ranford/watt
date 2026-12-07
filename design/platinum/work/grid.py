import sys,subprocess
from PIL import Image
out=sys.argv[1]; cols=int(sys.argv[2]); urls=sys.argv[3:]; ims=[]
for i,u in enumerate(urls):
    f=f'/tmp/g{i}.png'; subprocess.run(['curl','-sf','-L','-o',f,u],check=True); ims.append(Image.open(f).convert('RGB'))
rows=[ims[i:i+cols] for i in range(0,len(ims),cols)]
cw=max(i.width for i in ims); 
H=sum(max(i.height for i in r)+8 for r in rows); W=cw*cols+8*(cols-1)
m=Image.new('RGB',(W,H),(255,0,255)); y=0
for r in rows:
    x=0
    for i in r: m.paste(i,(x,y)); x+=cw+8
    y+=max(i.height for i in r)+8
m.save(out); print(m.size)
