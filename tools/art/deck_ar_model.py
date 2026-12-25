import json,csv,math,numpy as np
from PIL import Image,ImageDraw,ImageFilter
from matplotlib.colors import LinearSegmentedColormap,PowerNorm
D='/Users/joshuaestime/Projects/scan-to-plan/data/scans/house_test/'
room=json.load(open(D+'room.json'));h=json.load(open(D+'heatmap.json'))
W,Hh=h['width'],h['height'];vals=np.array(h['values']).reshape(Hh,W);ins=np.array(h['inside']).reshape(Hh,W)
ox,oz=h['origin'];res=h['resolution']
cm=LinearSegmentedColormap.from_list('h',['#1d4e89','#2bb3a3','#ffd23f','#ff7a2f','#d7263d']);nm=PowerNorm(.5,0,vals.max())
AZ=math.radians(-28);EL=math.radians(52);S=118;CX,CY=800,720
def P(x,y,z):  # x,z floor; y up
    x-=-0.3;z-=-0.3
    a=x*math.cos(AZ)-z*math.sin(AZ); b=x*math.sin(AZ)+z*math.cos(AZ)
    sx=CX+a*S; sy=CY+b*S*math.sin(EL)-y*S*math.cos(EL)
    return (sx,sy),b
im=Image.new('RGBA',(1600,1300),(0,0,0,0));d=ImageDraw.Draw(im,'RGBA')
# floor
for j in range(Hh):
    for i in range(W):
        if not ins[j,i]: continue
        x0,z0=ox+i*res,oz+j*res
        pts=[P(x0,0,z0)[0],P(x0+res,0,z0)[0],P(x0+res,0,z0+res)[0],P(x0,0,z0+res)[0]]
        c=tuple(int(255*v) for v in cm(nm(vals[j,i]))[:3])
        d.polygon(pts,fill=c+(255,),outline=c+(255,))
# route
pts=[(float(r['x']),float(r['z'])) for r in csv.DictReader(open(D+'route.csv'))]
rp=[P(x,0.02,z)[0] for x,z in pts]
d.line(rp,fill=(255,255,255,255),width=14,joint='curve');d.line(rp,fill=(11,42,74,255),width=7,joint='curve')
sx,sy=P(.71,0.02,-3.16)[0]
polys=[]
def seg(it):
    t=it['transform'];hw=it['dimensions'][0]/2
    return (t[12]-t[0]*hw,t[14]-t[2]*hw),(t[12]+t[0]*hw,t[14]+t[2]*hw)
for w in room['walls']:
    a,b=seg(w);hh=0.45
    q=[P(a[0],0,a[1]),P(b[0],0,b[1]),P(b[0],hh,b[1]),P(a[0],hh,a[1])]
    polys.append((np.mean([k[1] for k in q]),[k[0] for k in q],(170,205,255,150),(255,255,255,230),3))
for o in room['objects']:
    t=o['transform'];w,hh,dd=o['dimensions'];c=[]
    for sx_,sz_ in((-1,-1),(1,-1),(1,1),(-1,1)):
        c.append((t[12]+sx_*t[0]*w/2+sz_*t[8]*dd/2,t[14]+sx_*t[2]*w/2+sz_*t[10]*dd/2))
    hz=min(hh,0.6)
    for k in range(4):
        a,b=c[k],c[(k+1)%4];q=[P(a[0],0,a[1]),P(b[0],0,b[1]),P(b[0],hz,b[1]),P(a[0],hz,a[1])]
        polys.append((np.mean([m[1] for m in q]),[m[0] for m in q],(205,215,230,235),(120,140,165,255),2))
    q=[P(x,hz,z) for x,z in c];polys.append((np.mean([m[1] for m in q])-.01,[m[0] for m in q],(244,247,251,245),(120,140,165,255),2))
for dep,pg,fc,oc,lw in sorted(polys,key=lambda t:t[0]):
    d.polygon(pg,fill=fc);d.line(pg+[pg[0]],fill=oc,width=lw)
# star + pin
def star(cx,cy,r,fill,out):
    pts=[]
    for k in range(10):
        rr=r if k%2==0 else r*.42;ang=-math.pi/2+k*math.pi/5;pts.append((cx+rr*math.cos(ang),cy+rr*math.sin(ang)))
    d.polygon(pts,fill=fill,outline=out)
star(sx,sy-5,26,(255,255,255,255),(215,38,61,255))
(px,py),_=P(-1.9,0.6,-3.7);(px2,py2),_=P(-1.9,1.8,-3.7)
d.line([(px,py),(px2,py2)],fill=(123,63,160,255),width=5);d.ellipse([px2-22,py2-22,px2+22,py2+22],fill=(123,63,160,255),outline=(255,255,255,255),width=5)
bb=im.getbbox();im=im.crop(bb);im.save('ar_model.png');print(im.size)
