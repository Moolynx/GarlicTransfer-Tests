import sys
from PIL import Image
out,cols,*fs=sys.argv[1:];cols=int(cols)
ims=[(lambda i:i.rotate(90,expand=True) if i.height>i.width and '-p' not in sys.argv else i)(Image.open(f).convert('RGB')) for f in fs];w=1900//cols
hs=[]
for im in ims: im.thumbnail((w-10,2000))
rows=[ims[i:i+cols] for i in range(0,len(ims),cols)]
H=sum(max(i.height for i in r)+10 for r in rows);W=Image.new('RGB',(1900,H),'#c33');y=0
for r in rows:
    for k,im in enumerate(r): W.paste(im,(k*w,y))
    y+=max(i.height for i in r)+10
W.save(out,quality=88)
