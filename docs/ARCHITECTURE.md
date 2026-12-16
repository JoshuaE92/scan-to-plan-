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
 │ 7. Save plan → TABLETOP MODE: smaller, finished, for briefing│
 └─────────────────────────────────────────────────────────────┘
 💻 Python on the Mac = dev tools only (never in the demo):
    prototype/check the math, accuracy vs hidden sources,
    Manchester converter, optional USDZ export for AR Quick Look
```
Scans captured on dad's phone are moved to my phone **only during development** (AirDrop / Files). In the real product the same device scans and plans.

## Two view modes
- **Workspace mode** (built first): the scan placed in front of you, scaled up or down; walk around it, tap to add tags/notes, all layers + toggles, replay. The planning view.
- **Tabletop mode** (built Jan 2): a saved plan reopened smaller and finished, for briefings/training. Mostly viewing.
- **Briefing (tabletop) mode** details: read-only, slow auto-spin, pinch to zoom, all saved layers.
- **Printed-card AR** (stretch): only if using physical props (blocks or a printed floor plan); ARKit image tracking.

## Collaboration path (not built; shows room to grow)
1. **Now (S6):** Share plan round trip. Send plan.json + tags.json + scan to another phone → they edit → send back → **merge**: tags matched by `id`; if both changed, newest `updatedAt` wins; new ids are added; each tag stores `author`. (Add `author` and `updatedAt` fields to tags.json.)
2. **Next:** a sync server (on-site/approved for security). Apps upload changes (new tag, note) and download others'. Files already have ids + timestamps, so merging is simple.
3. **Same room:** ARKit collaborative sessions (`isCollaborationEnabled`, confirmed; Apple has a sample).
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

**readings.csv**
```
t,x,y,z,value,unit      # unit = uSv/h (sim) or cps (Manchester)
```

**heatmap.json**
```json
{"origin":[x0,z0],"resolution":0.1,"width":W,"height":H,"unit":"uSv/h",
 "values":[...W*H...],"uncertainty":[...optional...]}
```

**route.json**
```json
{"points":[[x,y,z],...],"total_dose_uSv":12.3,"walk_time_min":3.5,
 "dose_limit_uSv":100,"stay_limit_min":28}
```

**tags.json**
```json
[{"id":"t1","label":"Drum","note":"likely source","pos":[x,y,z],
  "anchorObjectId":"roomplan-object-uuid-or-null","source":"ai|human",
  "status":"pending|kept|edited","author":"Josh","updatedAt":"ISO-8601"}]
```

**plan.json** (a saved plan = tabletop scene)
```json
{"scan":"scan.usdz","layers":{"room":true,"heatmap":true,"readings":false,"tags":true,"path":true},
 "tags":"tags.json","route":"route.json","heatmap":"heatmap.json","created":"ISO-8601"}
```

## Physics (simulation)
Dose rate from one source at distance r with shield thickness x:

dose_rate = Γ · A · e^(−μ·x) / r²

- Γ = dose-rate constant: **Cs-137 ≈ 0.29 rem/h per Ci at 1 m** (Peplow 2020: Ba-137m 8.228e-5 mSv/h/MBq × 0.946; osti.gov/servlets/purl/1607209), A = activity (Ci), μ = attenuation coefficient (NIST XCOM), r in meters.
- Convert: 1 rem = 10 mSv = 10,000 µSv.
- Sum over all sources; add counting noise (Poisson) + a small background.
- Keep r ≥ 0.3 m to avoid infinity.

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
| Storage | Save/load plan.json, tags.json; open as tabletop | Files app / Documents |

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
