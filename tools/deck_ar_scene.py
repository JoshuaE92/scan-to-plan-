from PIL import Image,ImageDraw,ImageFilter,ImageFont,ImageEnhance
W,H=1440,990
bg=Image.open('/Users/joshuaestime/Projects/scan-to-plan/docs/images/room-scans/historic_interior.jpg').convert('RGB')
bw,bh=bg.size;nh=int(bw*H/W);bg=bg.crop((0,int((bh-nh)*.55),bw,int((bh-nh)*.55)+nh)).resize((W,H))
bg=bg.filter(ImageFilter.GaussianBlur(7));bg=ImageEnhance.Brightness(bg).enhance(.62)
im=bg.convert('RGBA')
m=Image.open('ar_model.png').convert('RGBA');mh=640;m=m.resize((int(m.width*mh/m.height),mh),Image.LANCZOS)
m=m.rotate(-4,expand=True,resample=Image.BICUBIC)
x=(W-m.width)//2;y=120
# soft shadow on the "floor"
sh=Image.new('RGBA',(W,H),(0,0,0,0));sd=ImageDraw.Draw(sh);sd.ellipse([x+60,y+m.height-60,x+m.width-60,y+m.height+70],fill=(0,0,0,170))
sh=sh.filter(ImageFilter.GaussianBlur(28));im.alpha_composite(sh)
# glow
gl=Image.new('RGBA',(W,H),(0,0,0,0));ImageDraw.Draw(gl).ellipse([x,y,x+m.width,y+m.height],fill=(120,190,255,40));gl=gl.filter(ImageFilter.GaussianBlur(40));im.alpha_composite(gl)
im.alpha_composite(m,(x,y))
d=ImageDraw.Draw(im,'RGBA')
F=lambda s,b=False:ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial Bold.ttf' if b else '/System/Library/Fonts/Supplemental/Arial.ttf',s)
def pill(xy,text,fill,fg,font,pad=26):
    w=d.textlength(text,font=font)+pad*2;x0,y0=xy;d.rounded_rectangle([x0,y0,x0+w,y0+58],radius=29,fill=fill);d.text((x0+pad,y0+29),text,fill=fg,font=font,anchor='lm');return x0+w
pill((40,36),'AR WORKSPACE',(10,25,45,215),(255,255,255,255),F(26,True))
t=d.textlength('SIMULATED',font=F(26,True))+52;pill((W-40-t,36),'SIMULATED',(244,164,32,255),(20,20,20,255),F(26,True))
# bottom toggles
chips=[('Room',(20,38,61),True),('Readings',(244,164,32),True),('Heat map',(215,38,61),True),('Pins',(123,63,160),True),('Route',(43,179,163),True)]
fx=F(26,True);ws=[d.textlength(c[0],font=fx)+90 for c in chips];total=sum(ws)+16*(len(chips)-1);cx=(W-total)/2;by=H-110
d.rounded_rectangle([cx-24,by-18,cx+total+24,by+76],radius=40,fill=(10,25,45,200))
for (n,col,on),w in zip(chips,ws):
    d.rounded_rectangle([cx,by,cx+w,by+58],radius=29,fill=col+(255,))
    d.ellipse([cx+16,by+17,cx+40,by+41],fill=(255,255,255,255));d.text((cx+54,by+29),n,fill=(255,255,255,255) if n!='Readings' and n!='Route' else (20,20,20,255),font=fx,anchor='lm');cx+=w+16
# gesture hint
d.text((40,128),'Walk around it · pinch to scale · tap to pin',fill=(255,255,255,235),font=F(28),anchor='lm')
# rounded mask
mask=Image.new('L',(W,H),0);ImageDraw.Draw(mask).rounded_rectangle([0,0,W,H],radius=46,fill=255)
out=Image.new('RGBA',(W,H),(0,0,0,0));out.paste(im,(0,0),mask);out.save('ar_scene.png');print('ok')
