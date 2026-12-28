# ARCHITECTURE: How the pieces fit

## Big picture: everything happens INSIDE the app
```
 ONE iPhone app
 ┌─────────────────────────────────────────────────────────────┐
 │ 1. Scan (RoomPlan, LiDAR phone) → room + labels + path      │
 │ 2. Simulate detector readings along the path (Swift)        │
 │ 3. Heat map from readings (Swift)                           │
 │ 4. Safest path + dose budget (Swift A*)                     │
 │ 5. AI tags + overview (LLM API) → human review              │
 │ 6. WORKSPACE MODE: big view, walk around, tap to add, toggles│
 │ 7. Save plan → reopen in Workspace or Walkthrough to brief   │
 └─────────────────────────────────────────────────────────────┘
 💻 Python on the Mac = dev tools only (never in the demo):
    prototype/check the math, accuracy vs hidden sources,
    Manchester converter, optional USDZ export for AR Quick Look
```
Scans captured on dad's phone are moved to my phone **only during development** (AirDrop / Files). In the real product the same device scans and plans.

## View modes
- **Workspace mode** (built first): the scan placed in front of you, scaled up or down; walk around it, tap to add tags/notes, all layers + toggles, replay. The planning view.
- **Walkthrough mode** (experiment, Dec 17): the same room at life size from a person's eye; joystick, wall collision, tap a spot to see the scan photo of it. Same scan coordinates, nothing copied. Placed equipment shows here too and blocks walking.
- **Life size in AR** (Dec 18): a Workspace button switches the same model from 1:10 to 1:1 around the selected machine. It is NOT aligned to the real room (that is stretch X2); you place it on the floor and drag.
- **Changed Dec 17:** no separate tabletop/briefing mode. Saved scans already keep tags, route and readings; opening one in **Workspace** (AR on a table, people around one phone) or **Walkthrough** (life-size, inside the room) does the same job, and better. Briefing and training = open a saved scan from the list. Shared understanding across phones = S6 (shared workspace).
- **Printed-card AR** (stretch): only if using physical props (blocks or a printed floor plan); ARKit image tracking.

## Collaboration path (PRD S6: a shared workspace)
1. **Finish + reopen** (built Dec 22 to 24): the team agrees on what's marked and taps Finish. The plan is closed: it opens exactly as agreed, for a second look or training. Edit opens the working copy again and the next Finish makes version 2; version 1 stays as it was. Going back to an older version first keeps unfinished work as a draft. Files: see "Finished plans" below.
2. **Plan file + report:** send a finished plan to another phone. A version folder is already complete by itself, so this is packing that folder.
3. **Live workspace:** two nearby phones in the same plan, each with its own view (you see who is where, "look here", live tags with names). Tags already have `id`, `author` and `updatedAt` for this. Teams in different places need a secure server (on-site or approved): not built.
The **app never cares where data came from** (my scan, a drone, Manchester). Everything goes through the shared formats below. Each new source just needs a converter.

## Coordinates (important)
- Units: **meters**. Up axis: **y** (ARKit/RoomPlan convention). The floor is the **x–z** plane.
- Python works on the floor grid as (x, z). Manchester data is (x, y) on the floor, so map its y → z.
- The scan's origin = RoomPlan's origin; all files use the same frame.

## Shared file formats
**room.json**: the RoomPlan `CapturedRoom`, encoded as JSON (walls, doors, windows, objects with category, dimensions, transform)

**scan_path.csv**
```
t,x,y,z            # seconds, meters
```

**sources.json** (hidden answer key, never shown in the app)
```json
[{"id":"s1","isotope":"Cs-137","activity_Ci":0.5,"pos":[1.2,0.4,-2.0]}]
```

**readings.csv** — same columns and meaning as the real Manchester robot data, so a real survey drops in unchanged
```
"timestamp","x","y","z","counts"     # one row per 1 s detector dwell; counts = integer detector counts
```
- `counts` is what a real detector outputs (not a dose). The app turns counts into dose rate with a **detector calibration**, the same step a real survey needs.
- `timestamp`: seconds from scan start in the sim; real data uses ROS nanosecond timestamps. The importer accepts either and rebases to start = 0.
- `x,y,z`: in the app, meters, y up (the scan frame). Real robot files are ROS frame (z up); the **importer converts** (see "Robot compatibility").

**detector.json** (how counts map to dose; the sim writes it, a real survey needs its own)
```json
{"dwell_s":1.0,"background_cps":0.5,"cps_per_uSv_h":3.0,"detector":"simulated CsI(Tl)"}
```
If a real file has no calibration, the heat map is shown in **counts per second** (honest, no invented dose).

**heatmap.json**
```json
{"origin":[x0,z0],"resolution":0.1,"width":W,"height":H,"unit":"uSv/h",
 "values":[...W*H...],"uncertainty":[...optional...]}
```

**route.json** (starts at the door closest to where the scan began that a person fits through, unless someone set a start; goes around red areas and placed equipment; a file with missing or impossible points counts as no route)
```json
{"points":[[x,y,z],...],"total_dose_uSv":12.3,"walk_time_min":3.5,
 "dose_limit_uSv":100,"stay_limit_min":28}
```

**tags.json** (`notes`: a list of `{id, author, text, at}`; `note` is all of them as one text, for reading the file)
Tags are read one by one. If some can't be read, the whole old file is kept once as **tags_damaged.json** and the readable ones stay in use.
```json
[{"id":"t1","label":"Drum","note":"likely source","pos":[x,y,z],
  "anchorObjectId":"roomplan-object-uuid-or-null","source":"ai|human",
  "status":"pending|kept|edited|rejected","author":"Josh","updatedAt":"ISO-8601",
  "blocksRoute":true,"avoidSize":1.6,"avoidSetBy":"app|person (optional)","avoidCenter":[x,z],"flaggedAs":"gas cylinder (optional)","isUnsure":true (optional)}]
```
`flaggedAs` = the AI thinks the photo may show this hazard, whatever it named it. A new name clears it.
`isUnsure` = the AI couldn't see what it is, so the name (if any) is only the scanner's guess. A new name clears it.
`blocksRoute` = a red area the route avoids, `avoidSize` m wide around `avoidCenter` (or `pos` without one). `avoidSetBy: "app"` = marked because of its name; the app never changes one a person set.

**plan.json** (a saved plan; written when a layer toggle changes. The route's start/objective/shape live in route.json and come back on reopen)
```json
{"scan":"scan_20261215_210354","layers":{"room":true,"heatmap":true,"readings":false,"walk_path":false,"route":true,"tags":true,"equipment":true},
 "tags":"tags.json","route":"route.json","heatmap":"heatmap.json","equipment":"equipment.json","created":"ISO-8601","updated":"ISO-8601"}
```

**Where scans come from:** saving a scan writes it to `Documents/Scans/scan_<time>/` (`ScanLibrary.save`: room.json, keyframes, scan_path.csv), where the Workspace lists it. Import scan copies a folder to the same place. The original app's Saved Rooms screen is a separate store without room.json, so rooms saved there before Dec 24 can't open in the Workspace.

**Finished plans: `versions/v1/` + finished.json** (`PlanVersions.swift`)
```
scan_2026.../            the working copy (what you edit)
    room.json, route.json, tags.json, plan.json, ...
    info.json            the room's name, and which room it was copied from (never part of a version)
    editing              empty file: Edit was tapped since the last Finish, so the room opens in the working copy
    versions/v1/         what was agreed: a complete copy, photos too, plus finished.json
    drafts/d1/           unfinished work kept by Restore; same shape, finished.json has "draft": true
```
```json
{"scan":"scan_20261215_210354","version":1,"finished":"ISO-8601"}
```
- A route is optional. Without one there's no route.json in the version, and nothing offers to plan one. A saved route can also be left out when finishing.
- Finish copies everything except `versions/` and `facts.json` (worked out again each time). It builds the copy under a hidden name and renames it at the end, so a crash can't leave half a version.
- **A folder with a finished.json is closed.** Every save function (`SurveyFiles`, `TagStore`, `EquipmentStore`) calls `PlanVersions.checkOpen` first and refuses. A new save function has to do the same.
- When a finished plan opens, nothing is worked out again: the heat map, readings and route are drawn from the saved files, no labels load, no hazards get marked. So a later app version can't change what was agreed.
- My rooms opens the working copy if the room is being edited (or was never finished), else the newest version. `ScanFolder.url` = the folder that's open, `ScanFolder.home` = the room's own folder.
- Make a copy = a new folder in `Documents/Scans` without versions or drafts.
- The list pictures (`RoomPicture.swift`, SceneKit) are drawn from each version's own files and kept only in memory.

**facts.json** (the fact sheet behind the Rundown, rewritten each time either opens, except on a finished plan; the input for the AI summary. Why each fact is there: `METRICS.md`)
```json
{"note":"...","facts":[{"id":"radiation","question":"...","answer":"...","why":"...","source":"..."}],
 "checks":[{"text":"...","why":"...","objectId":"roomplan-uuid (optional)","position":[x,y,z]}],"cannotTell":["..."]}
```

**job.json** (Get the source out: the plans you saved with **Save plan**; `RetrievalFile` and `SavedPlans` in SourceRetrieval.swift). The file is the **team's plan**, the one Finish and trainings use; the room's other plans are in its optional `others` list, in the same format. Optional per plan: `id`, `name`, `most` (µSv, the most anyone gets, also whoever places the container). A file without them (saved before Dec 27) still opens. A plan over the limit can be saved, but gives up its place as team's plan to one that works. Each plan holds what goes in (way in, source, container, crew, waiting spot if you chose one, pole, times, limit) plus the people and highest dose the simulation gave then. Opening it plays it through the engine again; if the answer is different, the app says the room changed. SIMULATED, made-up source. Optional: `useEveryone` (use this many people even if fewer would do) and `thinWalls` (count the walls as stopping nothing). Doses and the limit are in µSv.

**Documents/Trainings/<id>.json** (a training; `Training` in TrainingLibrary.swift): `{"id", "scan": "scan_2026...", "version": 1, "title", "by" (optional: who planned it), "made": "ISO-8601"}`. It only points at one finished version that has a job.json. That version never changes, so neither does the training. Nothing is written into the room; deleting a training leaves the room alone; one whose room is gone isn't listed.

**equipment.json** (placed equipment, Dec 18; separate from the scan: room.json is never changed. Written on every add / move / turn / pose / delete)
```json
{"note":"...","items":[{"id":"UUID","spec_id":"genie-gs1932","manufacturer":"Genie","model":"GS-1932","configuration":"stowed",
  "x":1.20,"z":-0.40,"yaw_radians":1.5708,"scale":1,"created":"ISO-8601","updated":"ISO-8601"}]}
```
- `x, z` = floor spot of the machine's origin (center of its base) in the scan frame; `yaw_radians` turns it around +y. `scale` is always 1 (never resized to fit).
- `spec_id` points into the catalog in `Equipment.swift`, which holds every size with its source and says which are **verified** (published) vs **estimated**. Full notes: `docs/equipment/`.
- Model frame: origin on the floor at the base center, +x = front, +z = width, +y = up.
- One editor (`EquipmentUI.swift`) and one builder (`EquipmentModels.swift`) serve Workspace (1:10 table or 1:1 life size) and Walkthrough. The layer is a child of the room content, so it shares the scan frame and scales with the room.
- Fit warnings (red footprint outline + card) are **geometric only**: footprint vs wall segments, scanned object boxes, other equipment, the scanned floor rectangle, wall height; door width × height per pose. Not a clearance, load or safety check.

## Physics (simulation)
Dose rate from one source at distance r with shield thickness x:

dose_rate = Γ · A · e^(−μ·x) / r²

- Γ = dose-rate constant: **Cs-137 ≈ 0.29 rem/h per Ci at 1 m** (Peplow 2020: Ba-137m 8.228e-5 mSv/h/MBq × 0.946; osti.gov/servlets/purl/1607209), A = activity (Ci), μ = attenuation coefficient (NIST XCOM), r in meters.
- Convert: 1 rem = 10 mSv = 10,000 µSv.
- Sum over all sources; add counting noise (Poisson) + a small background.
- Keep r ≥ 0.3 m to avoid infinity.

**Detector model (what makes the simulated data look like real data):**
1. expected_cps = background_cps + cps_per_uSv_h × dose_rate(µSv/h) at the detector position
2. counts = Poisson(expected_cps × dwell_s), an integer, one reading per 1 s dwell
3. dose estimate used by the heat map = (counts/dwell_s − background_cps) / cps_per_uSv_h

So the app only ever sees `counts` at positions, exactly like a real survey. The hidden `sources.json` is used only to generate counts and to grade the result.

## Robot compatibility (plug and play with real surveys)
Real survey robots (ROS-based, e.g. the Manchester JSI/LUNL data) log a position + detector counts about once a second and a 2D SLAM map. I mirror those conventions at the edges and keep the app's own frame inside:
| Item | Real robot / ROS convention | In the app |
|---|---|---|
| Readings | `timestamp,x,y,z,counts`, 1 Hz (measured: JSI median gap 1.003 s, integer counts 0–51) | same columns, same rate |
| Axes | x forward, y left, **z up**, meters (ROS REP 103); sensor ~0.39 m high in the Manchester data | **y up** (ARKit/RoomPlan) |
| Frame conversion | ROS → app: `(x, y, z)ros → (x, z, −y)` ; app → ROS: `(x, y, z)app → (x, −z, y)` (a proper rotation, no mirroring) | done once in the importer/exporter, never inside the math |
| Map | ROS map_server: `.pgm` image + `.yaml` (`resolution` m/cell, `origin` of the lower-left cell, `occupied_thresh`, `free_thresh`) | the room is exported to the same pgm+yaml (0.05 m cells) so a robot planner or the real map can be swapped in |
| Grid | row-major cells, `origin` = lower-left corner, `resolution` in meters (ROS OccupancyGrid) | heatmap.json and the A* grid use the same layout |
| Path | sequence of timestamped poses | scan_path.csv (same idea) |
Test of the claim: load `data/manchester/lunl/LUNL_radiation_data.txt` through the importer and get a heat map with no code changes to the heat map or router.

## Heat map
- v1: inverse-distance interpolation on a 0.1 m grid (fast, simple).
- v2 (**Python dev tool only**, not in-app): scikit-learn `GaussianProcessRegressor` for checking/uncertainty. In-app uncertainty (S5) = distance to nearest reading.
- Use **banded colors** (clear steps, not a smooth rainbow).
- Mask cells outside the room (from room.json walls).

## Route + dose budget
- Grid A*; walls = blocked **but cut each door out of its wall**; object footprints = obstacles; cost per step = distance + k · dose_rate(cell).
- Total dose = Σ dose_rate · time per step (walking speed = setting, default 0.5 m/s).
- Stay limit = (dose_limit − route_dose) / dose_rate at the target.

## iPhone app modules (Swift)
| Module | Job | Key APIs |
|---|---|---|
| ScanView | Capture + save; check `RoomCaptureSession.isSupported` | RoomPlan `RoomCaptureView`, `CapturedRoom.export(to:exportOptions:)` (USDZ), `JSONEncoder` (CapturedRoom is Codable ✅); path = poll `currentFrame.camera.transform` |
| ViewerView | AR placement | RealityKit `RealityView`/`ARView`, `AnchorEntity(plane: .horizontal)`, `Entity(contentsOf:)` |
| Layers | Room, heat map plane (texture), reading dots, path line, labels | `ModelEntity`, `MeshResource.generatePlane/Box/Text` |
| Tags | Tap → hit the model → pin as child of the room root | `generateCollisionShapes` + `entity(at:)` (verify); boxes carry their RoomPlan objectId |
| Replay | Slider moves a marker along the path | SwiftUI `Slider` → interpolate path |
| AI | Calls the LLM API; parses JSON tags + overview | `URLSession` |
| Simulation | Hidden sources → readings along the path (formula below) | Swift math |
| HeatMap | Readings → grid + texture image | Swift (inverse-distance first) |
| Router | A* on the grid, dose + stay limit | Swift |
| Storage | Save/load plan.json, tags.json; reopen exactly as left | Files app / Documents |

## AI calls
**Keyframes (captured during the scan, needed because scanning only happens on dad's phone):** every ~1 s save a camera photo + camera transform + intrinsics → `keyframes/NNN.jpg` + `keyframes.json`. Later, to identify an object: pick the keyframe where the object's box center is most centered/visible (project with the saved camera) → crop → send to the LLM.
**Identify request:** image crop + small DOE reference sheet → JSON `{"label","confidence","context","handling_note"}` → shown as a suggested tag for review.
**Hot spot → object:** a simple rule (nearest RoomPlan object to each heat-map peak), not AI.
**Old note, tag request (object list version):** send `room.json` objects (id, category, size, position) + hot spots → ask for JSON: `[{"objectId":..., "label":..., "reason":...}]`, **only** drums, containers, gloveboxes, doors relevant to the route.
**Overview request:** send hot spots, tagged objects, route dose → 3–5 sentence briefing.
Store the API key in a local config file **not committed to git**.
In real use: point the same calls at a government-approved endpoint or an on-site model.

## Moving files (development only)
Scans from dad's phone → my phone via AirDrop/Files. Python is used to check the Swift math gives the same answers (same inputs → same heat map/route).

## Live workspace
`LiveShare.swift` = what's sent and how tag changes combine. `LiveSession.swift` = the connection. `LiveUI.swift` = teammates in the room, the Join screen, your name. Test: `tools/tests/run_live_selftest.sh` (a real host and two real guests on the Mac).
- One host, others join. Apple's Network framework: same Wi-Fi or device to device, no server. The host accepts each person. Every guest has one line, to the host, encrypted with a fresh key per connection (CryptoKit: X25519, then ChaCha20-Poly1305). What it doesn't do: prove who someone is beyond the name they typed. A real site would need that. **Join code:** six digits made from both keys of that one connection. Both screens show the same code only if nobody is in between, so the host compares it before tapping Let in. The host signs every change with the name of the line it came in on.
- The first version used Multipeer Connectivity. Apple is phasing it out, and on Dec 24 it locked up inside itself on the Mac and froze the whole app, so it was replaced.
- Only LiveSession.swift knows how the connection works.
- **If the first call gets stuck:** seen on the Mac: the line opens, but what the guest sends isn't handed to the host until the line closes (cause not proven; maybe the Mac's firewall when two connections start at once). No word from the host in 4 s = hang up and call again, up to 5 times.
- **If the line breaks:** both sides send a heartbeat every 2 s; 7 s of silence = dead. The guest's device then calls again by itself (40 tries). The first time you let someone in, they get a random key; coming back, both sides prove they have it (HMAC over this connection's public keys, the key itself isn't sent again), so nobody has to tap Let in. The guest keeps every change until the host sends it back, and the host says how many it got, so nothing is lost or counted twice. Two people changed the same thing during the break: the one that reaches the host last wins. If the host's app is closed, the session is over.
- **What's live:** tags, notes, equipment, the route (also while someone drags it), measuring, a line being drawn, and what each person is doing. **On purpose not live:** layers, model size, photos, which version is open. Those are your own view.
- **Who wins:** the host's order. Tags and machines are changed one by one. The route is one line, so the last one wins. Notes only add up: each has its own id and author, so two people writing at once both keep theirs.
- **Who did it:** the host signs every change with the sender's name. Tags and equipment keep `author` (made it) and `changedBy` / `changed_by` (changed it last), the route keeps `by` and `at`. A second Josh becomes "Josh 2".
- **team.json** (in the room, not in a version): `colors` (name -> color number, everyone different, same next time) and `activity` (the last 200 things people did). Pins: the ball has the color of whoever made it, a red stem and area mean "route avoids this". A name always stands next to a color.
- When a tag's red area changes, only the person who changed it plans the new route. The others get that route, so nobody ends up with a different one.
- A guest gets the plan first (so it opens at once), then the photos one by one. It's saved as its own room, `<scan>_live`, never on top of theirs. `sources.json` (the simulation's answer key) is never sent.
- Tag changes go to the host, which sends them to everyone, also back to the sender. So the host's order counts and all lists end up the same.
- Positions go through the host too. They're in the room's own frame, 20 times a second, so they're right at any model size and in Walkthrough.
- Teammates are shown 0.15 s late, gliding between two known positions (LiveTrack, in LiveShare.swift), so uneven Wi-Fi doesn't look choppy.
- Each teammate is a small floating robot (LiveFigure, in LiveUI.swift; same shape as the crew and Poppy, `PebbleShape` in PlanFigures.swift): the head turns the way they look, a faint beam runs to a dot on the first object, wall or floor in the middle of their screen (`MeasureSurfaces.lookedAt`). From outside the model, near walls don't count.
- The host finishes the plan; that ends the live room, and the others are told which version it became.
