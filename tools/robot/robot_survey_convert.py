#!/usr/bin/env python3
"""Turns a real robot survey (readings + flat SLAM map) into files the app can show. Mac dev tool.

    python3 tools/robot/robot_survey_convert.py            # LUNL -> app/RoomPlanSimple/Resources/RobotSurveys/LUNL

Writes:
  readings.csv   the robot's own numbers, only turned into the app's directions and with time starting at 0
  room.json      walls, floor and big objects traced from the map, in the same shape as our phone scans
  survey.json    where it came from, and what is assumed

Directions: robots (ROS) use z for up, the app uses y. (x, y, z) in the robot's file -> (x, z, -y) in the app.
The minus sign matters: without it the room would come out mirrored.

REAL: readings, path, wall and object outlines. ASSUMED: every height (a flat map has none).
"""
import csv, json, math, sys, uuid
from pathlib import Path
import contourpy
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent.parent
WALL_HEIGHT = 2.5      # ASSUMED, meters
DOOR_HEIGHT = 2.0      # ASSUMED, meters
OBJECT_HEIGHT = 1.0    # ASSUMED, meters
SIMPLIFY = 0.13        # meters: bumps smaller than this are straightened
THIN = 2               # map cells: marks thinner than about 4 cells (20 cm) are left out
MIN_OBJECT = 0.5       # square meters: smaller clutter on the map is left out

SURVEYS = {
    "LUNL": dict(
        folder="data/manchester/lunl", prefix="LUNL", title="LUNL (robot survey)",
        # The map runs on past the doorway, so we say where this room ends: keep what's below this y (robot frame).
        room_top=-1.72,
        source="University of Manchester, LUNL Gamma Radiation Dataset and SLAM Map, CC BY 4.0",
        url="https://figshare.manchester.ac.uk/articles/dataset/LUNL_Gamma_Radiation_Dataset_and_SLAM_Map/14152268"),
}


def to_app(x, y, z):
    return (x, z, -y)


def load_readings(path):
    rows = []
    for r in list(csv.reader(open(path)))[1:]:
        if len(r) >= 5:
            rows.append((float(r[0]), float(r[1]), float(r[2]), float(r[3]), int(float(r[4]))))
    # ROS time is in nanoseconds; real clocks are in the billions of seconds, so anything this big is nanoseconds
    scale = 1e-9 if rows[0][0] > 1e14 else 1.0
    return [((t - rows[0][0]) * scale, x, y, z, c) for t, x, y, z, c in rows]


def load_map(folder, prefix):
    meta = {}
    for line in open(folder / f"{prefix}_SLAM_map.yaml"):
        if ":" in line:
            k, v = line.split(":", 1)
            meta[k.strip()] = v.strip()
    res = float(meta["resolution"])
    ox, oy = json.loads(meta["origin"])[:2]
    img = np.array(Image.open(folder / f"{prefix}_SLAM_map.pgm").convert("L")).astype(float)
    img = img[::-1]                                       # image row 0 is the TOP; the map's origin is the BOTTOM left
    blocked = (255 - img) / 255                           # the ROS rule for "how likely is something there"
    free = blocked < float(meta["free_thresh"])
    return free, res, ox, oy


def flood(mask, starts):
    seen = np.zeros_like(mask)
    stack = [s for s in starts if mask[s]]
    while stack:
        r, c = stack.pop()
        if seen[r, c]:
            continue
        seen[r, c] = True
        for r2, c2 in ((r + 1, c), (r - 1, c), (r, c + 1), (r, c - 1)):
            if 0 <= r2 < mask.shape[0] and 0 <= c2 < mask.shape[1] and mask[r2, c2] and not seen[r2, c2]:
                stack.append((r2, c2))
    return seen


def fill_thin(mask, cells):
    """Closes gaps and marks thinner than about 2 x cells (grow, then shrink back)"""
    def grow(m):
        p = np.pad(m, 1)
        return p[1:-1, 1:-1] | p[:-2, 1:-1] | p[2:, 1:-1] | p[1:-1, :-2] | p[1:-1, 2:]
    for _ in range(cells):
        mask = grow(mask)
    for _ in range(cells):
        mask = ~grow(~mask)
    return mask


def simplify(p, eps):
    """Douglas-Peucker: keeps only the corners that matter"""
    if len(p) < 3:
        return p
    a, b = p[0], p[-1]
    d = b - a
    n = np.hypot(*d)
    off = np.abs((p[:, 0] - a[0]) * d[1] - (p[:, 1] - a[1]) * d[0]) / n if n > 1e-9 else np.hypot(*(p - a).T)
    i = int(off.argmax())
    if off[i] <= eps:
        return np.array([a, b])
    return np.vstack([simplify(p[: i + 1], eps)[:-1], simplify(p[i:], eps)])


def simplify_ring(p, eps):
    p = p[:-1]
    far = int(np.hypot(*(p - p[0]).T).argmax())           # start at a real corner: the point farthest from any other
    p = np.roll(p, -far, axis=0)
    mid = int(np.hypot(*(p - p[0]).T).argmax())
    return np.vstack([simplify(p[: mid + 1], eps)[:-1], simplify(np.vstack([p[mid:], p[:1]]), eps)[:-1]])


def area(p):
    x, y = p[:, 0], p[:, 1]
    return 0.5 * float(np.sum(x * np.roll(y, -1) - np.roll(x, -1) * y))


def tight_box(p):
    """Smallest rectangle around the points: (center, angle, width, depth)"""
    best = None
    for deg in np.arange(0, 90, 0.5):
        a = math.radians(deg)
        rot = np.array([[math.cos(a), math.sin(a)], [-math.sin(a), math.cos(a)]])
        q = p @ rot.T
        lo, hi = q.min(0), q.max(0)
        size = hi - lo
        if best is None or size.prod() < best[0]:
            best = (size.prod(), rot.T @ ((lo + hi) / 2), a, *size)
    return best[1:]


def trace(survey, readings):
    free, res, ox, oy = load_map(ROOT / survey["folder"], survey["prefix"])
    rows = np.arange(free.shape[0])
    room = free.copy()
    room[oy + (rows + 0.5) * res > survey["room_top"], :] = False
    on_path = [(int((y - oy) / res), int((x - ox) / res)) for _, x, y, _, _ in readings]
    room = flood(room, on_path)                           # only floor connected to where the robot drove
    room = fill_thin(room, THIN) & (oy + (rows + 0.5) * res <= survey["room_top"])[:, None]
    pad = np.pad(room, 1).astype(float)
    xs = ox + (np.arange(pad.shape[1]) - 0.5) * res
    ys = oy + (np.arange(pad.shape[0]) - 0.5) * res
    rings = [np.array(l) for l in contourpy.contour_generator(xs, ys, pad).lines(0.5)]
    rings.sort(key=lambda r: -abs(area(r)))
    outline = simplify_ring(rings[0], SIMPLIFY)
    holes = [r for r in rings[1:] if abs(area(r)) >= MIN_OBJECT]

    # Object boxes: first shave off the thin things sticking out, so the box fits the object itself
    boxes = []
    for h in holes:
        lo, hi = h.min(0), h.max(0)
        inside = np.zeros_like(room)
        c0, c1 = int((lo[0] - ox) / res), int((hi[0] - ox) / res) + 1
        r0, r1 = int((lo[1] - oy) / res), int((hi[1] - oy) / res) + 1
        inside[r0:r1, c0:c1] = ~room[r0:r1, c0:c1]
        solid = ~fill_thin(~inside, 4)
        r, c = np.nonzero(solid if solid.any() else inside)
        boxes.append(tight_box(np.column_stack([ox + (c + 0.5) * res, oy + (r + 0.5) * res])))

    # The doorway: the stretch of the cut line with open floor just past it (a wall there isn't a doorway)
    top = int((survey["room_top"] - oy) / res)
    open_cols = np.nonzero(room[top - 1] & free[top - 1 : top + 5].all(axis=0))[0]
    door = (ox + open_cols.min() * res, ox + (open_cols.max() + 1) * res) if len(open_cols) else None
    return outline, boxes, door, len(rings) - 1 - len(holes)


def flat(cols):
    return [float(v) for c in cols for v in c]


def item(kind, name, dims, transform, corners=None, parent=None):
    key = f"{name}{[round(v, 4) for v in transform]}"     # same input = same ids
    out = dict(category={kind: {}}, confidence={"medium": {}}, dimensions=[float(d) for d in dims],
               identifier=str(uuid.uuid5(uuid.NAMESPACE_URL, key)).upper(), parentIdentifier=parent, story=0, transform=transform)
    if kind not in ("storage",):
        out.update(completedEdges=[], curve=None, polygonCorners=corners or [])
    else:
        out.update(attributes={})
    return out


def upright(center, direction, height):
    """An upright thing (wall, doorway) standing on the floor. `center`, `direction` in the robot's x, y."""
    x, _, z = to_app(center[0], center[1], 0)
    ux, _, uz = to_app(direction[0], direction[1], 0)
    return flat([(ux, 0, uz, 0), (0, 1, 0, 0), (-uz, 0, ux, 0), (x, height / 2, z, 1)])


def build_room(outline, boxes, door, room_top):
    walls, openings = [], []
    for a, b in zip(outline, np.roll(outline, -1, axis=0)):
        length = float(np.hypot(*(b - a)))
        t = upright((a + b) / 2, (b - a) / length, WALL_HEIGHT)
        w = item("wall", "wall", (length, WALL_HEIGHT, 0), t)
        walls.append(w)
        # The edge we cut the map along: only the open part of it is a doorway
        if door and abs(a[1] - room_top) < 0.12 and abs(b[1] - room_top) < 0.12:
            y = (a[1] + b[1]) / 2
            t = upright(((door[0] + door[1]) / 2, y), (b - a) / length, DOOR_HEIGHT)
            openings.append(item("opening", "opening", (door[1] - door[0], DOOR_HEIGHT, 0), t, parent=w["identifier"]))
    lo, hi = outline.min(0), outline.max(0)
    mid = (lo + hi) / 2
    x, _, z = to_app(mid[0], mid[1], 0)
    # The floor's own x, y are the robot's x, y, so its corners need no other change
    floor = item("floor", "floor", (*(hi - lo), 0), flat([(1, 0, 0, 0), (0, 0, -1, 0), (0, 1, 0, 0), (x, 0, z, 1)]),
                 [[float(p[0] - mid[0]), float(p[1] - mid[1]), 0.0] for p in outline])
    objects = [item("storage", "object", (w, OBJECT_HEIGHT, d), upright(c, (math.cos(a), math.sin(a)), OBJECT_HEIGHT)) for c, a, w, d in boxes]
    return dict(version=2, story=0, walls=walls, floors=[floor], doors=[], windows=[], openings=openings, objects=objects, sections=[])


def main():
    name = sys.argv[1] if len(sys.argv) > 1 else "LUNL"
    survey = SURVEYS[name]
    readings = load_readings(ROOT / survey["folder"] / f"{survey['prefix']}_radiation_data.txt")
    outline, boxes, door, dropped = trace(survey, readings)
    out = Path(sys.argv[2]) if len(sys.argv) > 2 else ROOT / "app/RoomPlanSimple/Resources/RobotSurveys" / name
    out.mkdir(parents=True, exist_ok=True)

    with open(out / "readings.csv", "w") as f:
        f.write('"timestamp","x","y","z","counts"\n')
        for t, x, y, z, c in readings:
            ax, ay, az = to_app(x, y, z)
            f.write(f"{t:.3f},{ax:.4f},{ay:.4f},{az:.4f},{c}\n")
    room = build_room(outline, boxes, door, survey["room_top"])
    json.dump(room, open(out / "room.json", "w"), indent=1, sort_keys=True)
    json.dump(dict(title=survey["title"], source=survey["source"], url=survey["url"], unit="counts per second",
                   wall_height_assumed_m=WALL_HEIGHT, object_height_assumed_m=OBJECT_HEIGHT),
              open(out / "survey.json", "w"), indent=1, sort_keys=True)
    size = outline.max(0) - outline.min(0)
    print(f"{name}: {len(readings)} readings over {readings[-1][0] / 60:.1f} min, hottest {max(r[4] for r in readings)} counts/s")
    print(f"room {size[0]:.2f} x {size[1]:.2f} m, {len(room['walls'])} wall pieces, {len(room['openings'])} doorway{f' {door[1] - door[0]:.2f} m wide' if door else ''}, {len(boxes)} object(s), {dropped} small marks left out")
    for c, a, w, d in boxes:
        print(f"  object {w:.2f} x {d:.2f} m at robot ({c[0]:.2f}, {c[1]:.2f})")


if __name__ == "__main__":
    main()
