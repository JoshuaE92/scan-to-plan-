# Parked ideas and research topics

Things that came up while building. **Not in scope** (see PRD.md); kept so they aren't lost. Each says why it is parked.

## Research topic: movement / route planning (the strongest one)
Dose-aware path planning on a *sparse, noisy, estimated* radiation field, for training. Possible questions:
- Plan with **cost = dose per step** (rate × distance ÷ speed) instead of a tuned weight k. Does it beat shortest-path and distance + k·dose? By how much dose?
- **Plan under uncertainty:** the heat map is an estimate; far from any reading it is a guess. Treat uncertain cells as costly. How does route quality change with survey coverage?
- **Grade against the hidden truth:** the simulator knows the true field, so planned-route dose can be compared with the true dose along that route. (A real survey can't do this; a simulator can.)
- Compare planners (A* vs Dijkstra vs a sampling planner) on the same maps, including real Manchester data.
Why parked: needs the heat map + router first (Checkpoint B); the research angle is the writeup, not more code.

## Visualization ideas
- **Auto-play / moving marker** along the *planned route* with a live dose counter (shows time, distance, shielding; the training lesson). Better use of movement than replaying the survey. Cousin of X7 (replay slider). Do with the dose-label step.
- **Heat map paints in** as the survey "walks" (one-time effect for the demo video).
- **Height-coded readings:** reading height ∝ dose, so peaks show without relying on color (helps color-blind viewers).
- **Reveal** the true field and sources after an exercise (grading mode). The answer key stays hidden during it.
- No robot/dog 3D model: it implies a real robot; a plain marker labeled "survey point" is more honest (the phone stands in).

## Physics / realism
- **Absolute color bands** from real posting levels (10 CFR 835: radiation area / high radiation area). Verify the numbers in the regulation text before using. Needs a stronger test source, or everything shows as the lowest band. Current bands are *relative to the survey's peak* and the legend says so.
- **Wall shielding:** walls absorb radiation (NIST attenuation); the hook exists in `RadiationPhysics.doseRate`, the wall-crossing math is not written, so readings currently "leak" through walls.
- **Detector height:** real ground robots sit ~0.4 m above the floor; the phone is ~1 m.
- Detector calibration numbers are invented (0.5 background cps, 3 cps per µSv/h); real data needs its own.

## Route drawing (Joshua's idea, Dec 17) - built as "Draw route"
- Instead of only "set start + objective, then generate", **draw the route with a finger** on the model: "go here, here, then here". The app cleans the sketch (drops wobble, snaps points off boxes onto floor, joins the points with the dose-aware A*), so the human intent is kept and the human error is fixed.
- Built: first point = entry, last point = objective, then the route walks back to the entry.
- **Still to do:** the entry and the exit can differ (a case where you know the way you came in cannot be the way you leave): draw the whole path you WILL follow, then set the objective somewhere ALONG it (not only at the end).
- Related: walking the real room and dropping waypoints where you stand (needs the model aligned to the room at 1:1; a separate, bigger step).
- Dragging a white handle on the route also reshapes it; dragging onto a blocked spot means "I can pass here" (cut through).

## Walkthrough + real-robot photos (Joshua, Dec 17) - COME BACK TO THIS
- **Built (experiment, not in PRD):** Walkthrough Mode (Workspace → Walk): life-size room, joystick, wall/object collision, solid look. **Tap a spot → the scan photo that looked at it**, ring on the spot, picked to match the direction you're looking; a yellow **ghost camera** shows where the photo was taken.
- **The pitch:** the box map is clean for planning but loses detail; tap anything to see the real photo of it. Clean map for planning + real photo for checking, without needing a photoreal 3D model (splats / point clouds were judged risky: alignment, renderer, time).
- **Why it's not LiDAR-specific:** it needs only (1) photos, (2) each photo's camera pose, (3) lens numbers, (4) the same coordinates as the map. Our `keyframes.json` is that "photo index". Other sources have it too: COLMAP / Nerfstudio `transforms.json`, ROS images + `camera_info` + pose at the photo's timestamp, Spot image captures (believed to carry pose + intrinsics; verify), drones (GPS + gimbal, needs a conversion; weak indoors), E57 scans with images.
- **To come back to:** a converter from one real robot's photos into the photo index; add "photos with poses" as the 4th input in a `docs/INGEST.md` (map, path, readings, photos). Gotchas: photos in a different coordinate frame than the map, pose/photo time sync, fisheye lens distortion (our math assumes a plain lens).
- Honest line: proven on the phone scan; a real robot needs its own converter (not built).
- Later options: next/previous photos of the same spot; "jump to where the photo was taken"; point cloud as a "what the boxes missed" layer (PRD S5).
