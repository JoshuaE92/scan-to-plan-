"""
Draw a scan folder as a flat top-down map (no AR), to check that the numbers line up.

Usage:
    python3 tools/scan/plot_topdown.py <scan_folder> [--out topdown.png]

Reads room.json (walls, doors, windows, objects), scan_path.csv and keyframes.json.

Coordinates: meters, y is up, the floor is the x-z plane. We draw x to the right and z downward
(so "forward" at the start of the scan points up the page). The transform in each element is a
4x4 matrix stored column-major as 16 numbers:
    numbers 0-2   = the element's local x axis (its "width" direction)
    numbers 8-10  = the element's local z axis (its "depth" direction)
    numbers 12-14 = its center position
"""
import argparse
import csv
import json
import math
from pathlib import Path

import matplotlib
matplotlib.use("Agg")  # draw to a file, no window needed
import matplotlib.pyplot as plt
from matplotlib.patches import Polygon


def axes_and_pos(t):
    return t[0:3], t[8:11], t[12:15]


def segment(item):
    """Left and right end of a wall/door/window as (x, z) points, along its local x axis."""
    ax, _, p = axes_and_pos(item["transform"])
    half = item["dimensions"][0] / 2
    return (p[0] - ax[0] * half, p[2] - ax[2] * half), (p[0] + ax[0] * half, p[2] + ax[2] * half)


def footprint(item):
    """Four floor corners of an object: width along local x, depth along local z."""
    ax, az, p = axes_and_pos(item["transform"])
    w, _, d = item["dimensions"]
    corners = []
    for sx, sz in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
        corners.append((p[0] + sx * ax[0] * w / 2 + sz * az[0] * d / 2,
                        p[2] + sx * ax[2] * w / 2 + sz * az[2] * d / 2))
    return corners


def print_summary(room):
    """Text summary of what the scan found, with sizes in meters (compare these against a tape measure)."""
    def label(item):
        return next(iter(item["category"]))

    def pos(item):
        p = item["transform"][12:15]
        return f"at x={p[0]:+.2f} z={p[2]:+.2f}"

    print(f"walls: {len(room['walls'])}   doors: {len(room['doors'])}   openings: {len(room['openings'])}   "
          f"windows: {len(room['windows'])}   objects: {len(room['objects'])}")
    print("rooms:", ", ".join(s["label"] for s in room["sections"]))

    print("\nDOORS / OPENINGS / WINDOWS (width x height)")
    for kind in ("doors", "openings", "windows"):
        for it in room[kind]:
            w, h = it["dimensions"][0], it["dimensions"][1]
            print(f"  {label(it):<9} {w:.2f} x {h:.2f} m   {pos(it)}")

    print("\nOBJECTS (width x height x depth)")
    for o in sorted(room["objects"], key=lambda o: label(o)):
        w, h, d = o["dimensions"]
        conf = next(iter(o["confidence"]))
        print(f"  {label(o):<13} {w:.2f} x {h:.2f} x {d:.2f} m   {conf:<6} {pos(o)}")

    slivers = [w for w in room["walls"] if w["dimensions"][0] < 0.3]
    print(f"\nwall pieces narrower than 0.3 m (likely scan fragments): {len(slivers)}")
    low = sum(1 for o in room["objects"] if "low" in o["confidence"])
    print(f"low-confidence objects (check these by eye): {low} of {len(room['objects'])}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("scan_dir")
    ap.add_argument("--out", default=None)
    args = ap.parse_args()

    scan = Path(args.scan_dir)
    room = json.loads((scan / "room.json").read_text())
    print_summary(room)
    rows = list(csv.DictReader((scan / "scan_path.csv").open()))
    path_x = [float(r["x"]) for r in rows]
    path_z = [float(r["z"]) for r in rows]
    path_t = [float(r["t"]) for r in rows]

    fig, ax = plt.subplots(figsize=(10, 10), dpi=160)

    # objects first (filled boxes, labeled)
    for o in room["objects"]:
        name = next(iter(o["category"]))
        conf = next(iter(o["confidence"]))
        pts = footprint(o)
        ax.add_patch(Polygon(pts, closed=True, facecolor="#f4a261", edgecolor="#8a4b12",
                             alpha=0.5 if conf == "low" else 0.85, lw=1))
        cx = sum(p[0] for p in pts) / 4
        cz = sum(p[1] for p in pts) / 4
        ax.text(cx, cz, name, fontsize=6, ha="center", va="center")

    # walls: thick dark lines
    for w in room["walls"]:
        (x1, z1), (x2, z2) = segment(w)
        ax.plot([x1, x2], [z1, z2], color="#222222", lw=3, solid_capstyle="butt")

    # doors / openings: green, windows: blue
    for kind, color in (("doors", "#2a9d8f"), ("openings", "#2a9d8f"), ("windows", "#4a6fa5")):
        for it in room[kind]:
            (x1, z1), (x2, z2) = segment(it)
            ax.plot([x1, x2], [z1, z2], color=color, lw=6, solid_capstyle="butt")

    # the walking path, colored by time (dark = start, bright = end)
    sc = ax.scatter(path_x, path_z, c=path_t, cmap="plasma", s=4, zorder=5)
    ax.plot(path_x, path_z, color="#999999", lw=0.5, zorder=4)
    ax.scatter([path_x[0]], [path_z[0]], marker="o", s=90, color="white", edgecolor="black", zorder=6)
    ax.annotate("start", (path_x[0], path_z[0]), xytext=(6, 6), textcoords="offset points", fontsize=9)
    ax.scatter([path_x[-1]], [path_z[-1]], marker="s", s=90, color="white", edgecolor="black", zorder=6)
    ax.annotate("end", (path_x[-1], path_z[-1]), xytext=(6, 6), textcoords="offset points", fontsize=9)

    # keyframe photo positions, one per second (small black dots)
    kf_file = scan / "keyframes.json"
    n_kf = 0
    if kf_file.exists():
        frames = json.loads(kf_file.read_text())["frames"]
        n_kf = len(frames)
        ax.scatter([f["transform"][12] for f in frames], [f["transform"][14] for f in frames],
                   s=5, color="black", zorder=7)

    ax.set_aspect("equal")
    ax.invert_yaxis()  # z increases downward on the page
    ax.set_xlabel("x (meters)")
    ax.set_ylabel("z (meters)")
    ax.grid(True, alpha=0.2)
    ax.set_title(f"{scan.name}: {len(room['walls'])} walls, {len(room['doors']) + len(room['openings'])} doors/openings, "
                 f"{len(room['objects'])} objects, path {len(rows)} points, {n_kf} photos\n"
                 "dark lines = walls, green = doors/openings, blue = windows, orange = objects, colored dots = walking path")
    fig.colorbar(sc, ax=ax, shrink=0.6, label="seconds since scan start")

    out = Path(args.out) if args.out else scan / "topdown.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, bbox_inches="tight")
    print("wrote", out)


if __name__ == "__main__":
    main()
