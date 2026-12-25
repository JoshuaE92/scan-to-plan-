import json,csv,numpy as np,sys
sys.path.insert(0,'/Users/joshuaestime/Projects/scan-to-plan/tools')
import matplotlib; matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.patches import Polygon
from matplotlib.colors import LinearSegmentedColormap
D='/Users/joshuaestime/Projects/scan-to-plan/data/scans/house_test/'
room=json.load(open(D+'room.json')); h=json.load(open(D+'heatmap.json'))
def seg(it):
    t=it['transform'];hw=it['dimensions'][0]/2
    return (t[12]-t[0]*hw,t[14]-t[2]*hw),(t[12]+t[0]*hw,t[14]+t[2]*hw)
def foot(it):
    t=it['transform'];w,_,d=it['dimensions'];c=[]
    for sx,sz in((-1,-1),(1,-1),(1,1),(-1,1)):
        c.append((t[12]+sx*t[0]*w/2+sz*t[8]*d/2,t[14]+sx*t[2]*w/2+sz*t[10]*d/2))
    return c
W,H=h['width'],h['height'];vals=np.array(h['values']).reshape(H,W);ins=np.array(h['inside']).reshape(H,W)
ox,oz=h['origin'];res=h['resolution']
def base(ax,labels=True):
    for o in room['objects']:
        ax.add_patch(Polygon(foot(o),fc='#dfe6ee',ec='#9aa8b8',lw=1))
    for w in room['walls']:
        a,b=seg(w);ax.plot(*zip(a,b),color='#14263d',lw=4,solid_capstyle='round')
    for d in room['doors']+room['openings']:
        a,b=seg(d);ax.plot(*zip(a,b),color='#2bb3a3',lw=5)
    for d in room['windows']:
        a,b=seg(d);ax.plot(*zip(a,b),color='#5b8bd6',lw=5)
    ax.set_aspect('equal');ax.invert_yaxis();ax.axis('off')
def fig(name,fn):
    f,ax=plt.subplots(figsize=(7,6.5),dpi=200);fn(ax);ax.set_xlim(-6.3,5.3);ax.set_ylim(6.6,-6.9)
    f.savefig(name,transparent=True,bbox_inches='tight',pad_inches=0.05);plt.close(f)
cm=LinearSegmentedColormap.from_list('h',['#1d4e89','#2bb3a3','#ffd23f','#ff7a2f','#d7263d'])
def heat(ax,alpha=.8):
    m=np.ma.masked_where(~ins,vals)
    ax.imshow(m,extent=(ox,ox+W*res,oz+H*res,oz),cmap=cm,alpha=alpha,origin='upper',norm=matplotlib.colors.PowerNorm(.5),zorder=1)
def m1(ax): base(ax)
def m2(ax):
    base(ax)
    for (x,z),c in [((-1.9,-3.7),'#e07a1f'),((1.4,-0.4),'#e07a1f'),((-0.1,2.2),'#7b3fa0')]:
        ax.scatter([x],[z],s=260,c=c,ec='white',lw=2,zorder=5)
def m3(ax):
    heat(ax); base(ax)
    pts=[(float(r['x']),float(r['z'])) for r in csv.DictReader(open(D+'route.csv'))]
    xs,zs=zip(*pts);ax.plot(xs,zs,color='white',lw=6,zorder=6);ax.plot(xs,zs,color='#0b2a4a',lw=3,zorder=7)
    ax.scatter(*pts[0],s=260,c='#2bb3a3',ec='white',lw=3,zorder=8)
    sp=[(float(r['x']),float(r['z'])) for r in csv.DictReader(open(D+'scan_path.csv'))][::6] if False else []
    ax.scatter([.71],[-3.16],marker='*',s=500,c='white',ec='#d7263d',lw=2,zorder=9)
fig('fig_model.png',m1);fig('fig_layers.png',m2);fig('fig_route.png',m3)
