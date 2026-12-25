#!/usr/bin/env python3
"""Mac dev tool: writes data/mini_hospital/room.json, a made-up 18 x 12 m hospital floor in the same layout as a RoomPlan
scan, so the simulations can be tested without a phone. MADE UP: not a real building.
scenario.json holds the story: where the source, the container and the door are."""
import json, pathlib, uuid
OUT = pathlib.Path(__file__).resolve().parent.parent.parent / "data/mini_hospital"
H = 2.8
def ident(n): return str(uuid.uuid5(uuid.NAMESPACE_URL, "mini-hospital/" + n)).upper()
def item(name, cat, cx, cy, cz, dims, alongZ=False, parent=None, surface=True, value=None):
    # columns: local x, local y (up), local z, position
    t = ([0,0,1,0, 0,1,0,0, -1,0,0,0] if alongZ else [1,0,0,0, 0,1,0,0, 0,0,1,0]) + [cx, cy, cz, 1]
    d = dict(identifier=ident(name), category={cat: value or {}}, confidence={"high": {}}, dimensions=dims,
             transform=[float(v) for v in t], parentIdentifier=parent, story=0)
    d.update(dict(completedEdges=[], curve=None, polygonCorners=[]) if surface else dict(attributes={}))
    return d
walls = {}
def wall(name, x0, z0, x1, z1):
    alongZ = x0 == x1
    walls[name] = item(name, "wall", (x0+x1)/2, H/2, (z0+z1)/2, [abs(x1-x0)+abs(z1-z0), H, 0.0], alongZ)
wall("north",0,0,18,0); wall("east",18,0,18,12); wall("south",0,12,18,12); wall("west",0,0,0,12)
wall("hallN",0,5,18,5); wall("hallS",0,7.2,18,7.2)
for i, x in enumerate([5,10,14]): wall(f"n{i}",x,0,x,5)
for i, x in enumerate([6,12]): wall(f"s{i}",x,7.2,x,12)
def door(name, x, z, w, parent, alongZ=False):
    return item("door "+name, "door", x, 1.05, z, [w, 2.1, 0.0], alongZ, ident(parent), value={"isOpen": True})
doors = [door("main",0,6.1,1.6,"west",True), door("reception",2.5,5,1.0,"hallN"), door("exam",7.5,5,1.0,"hallN"), door("supplies",12,5,1.0,"hallN"),
         door("office",16,5,1.0,"hallN"), door("ward A",3,7.2,1.2,"hallS"), door("ward B",9,7.2,1.2,"hallS"), door("treatment",13.2,7.2,1.2,"hallS")]
def obj(name, cat, cx, cz, w, h, d): return item(name, cat, cx, h/2, cz, [w,h,d], surface=False)
objects = [obj("reception desk","table",2.5,2.2,2.4,1.1,0.7), obj("chair 1","chair",0.6,4.2,0.5,0.9,0.5), obj("chair 2","chair",4.4,4.2,0.5,0.9,0.5),
           obj("exam bed","bed",9.2,1.6,0.9,0.8,2.0), obj("exam desk","table",5.8,0.6,1.2,0.75,0.6),
           obj("shelf 1","storage",10.4,1.8,0.5,1.9,2.6), obj("shelf 2","storage",13.6,1.8,0.5,1.9,2.6), obj("office desk","table",16.4,1.2,1.6,0.75,0.8),
           obj("treatment bed","bed",15.2,9.4,0.9,0.8,2.0), obj("cabinet","storage",12.4,10.6,0.5,1.8,1.6), obj("sink","sink",17.7,8.2,0.5,0.9,0.6)]
objects += [obj(f"bed A{i}","bed",x,10.9,0.9,0.8,2.0) for i, x in enumerate([0.9,3,5.1])] + [obj(f"bed B{i}","bed",x,10.9,0.9,0.8,2.0) for i, x in enumerate([6.9,9,11.1])]
floor = item("floor","floor",9,0,6,[18.0,12.0,0.0]); floor["transform"] = [1.,0.,0.,0., 0.,0.,1.,0., 0.,-1.,0.,0., 9.,0.,6.,1.]
names = [("Reception",2.5,2.5),("Exam room",7.5,2.5),("Supplies",12,2.5),("Office",16,2.5),("Ward A",3,9.6),("Ward B",9,9.6),("Treatment room",15,9.6),("Hallway",9,6.1)]
room = dict(version=2, story=0, coreModel="", referenceOriginTransform=[1.,0.,0.,0., 0.,1.,0.,0., 0.,0.,1.,0., 0.,0.,0.,1.], walls=list(walls.values()),
            doors=doors, windows=[], openings=[], objects=objects, floors=[floor], sections=[dict(center=[x,0.,z], label="unidentified", story=0) for _,x,z in names])
scenario = dict(note="MADE UP for testing", door=[0.5,6.1], source=[16.9,11.2], container=[1.6,5.6],
                source_isotope="Cs-137", source_activity_Ci=120, rooms=[dict(name=n, at=[x,z]) for n,x,z in names])
OUT.mkdir(parents=True, exist_ok=True)
(OUT/"room.json").write_text(json.dumps(room, indent=1)); (OUT/"scenario.json").write_text(json.dumps(scenario, indent=1))
print("wrote", OUT)
