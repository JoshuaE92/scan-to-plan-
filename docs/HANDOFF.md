# Handoff: where the build stands (written Dec 15, night)

Read CLAUDE.md first, then this. Delete or refresh this file as things move on.

## Done and working on a phone
- **Checkpoint A:** a saved scan opens in AR (Workspace button on Home → Import scan → tap a scan → tap a floor to place; pinch / twist / drag; Re-place).
- **Export ALL** button writes parametric/mesh/model USDZ + `room.json` + `keyframes/` + `keyframes.json` + `scan_path.csv` (KeyframeRecorder).
- Code is in `RoomPlanExampleApp/` (a clone of holg/RoomPlanExampleApp; its own git repo, branch `scan-to-plan-export-all`; credit + keep its LICENSE).

## Built, Mac-tested, confirmed by eye in AR (Checkpoint B steps 1–3; heat map and Key tab verified on the phone)
| File (RoomPlanExampleApp/RoomPlanSimple/) | What |
|---|---|
| RadiationModel.swift | Cs-137 dose rate (inverse square, shielding hook), detector model (background + calibration + Poisson counts), seeded RNG |
| SurveySimulator.swift | scan_path.csv → readings (`"timestamp","x","y","z","counts"`, 1 Hz, Manchester format); readings/sources/detector JSON |
| HeatMap.swift | inverse-distance heat map on a 0.1 m grid, masked to the floor outline, per-cell uncertainty; heatmap.json |
| SurveyLayer.swift | hidden source on best storage object, dots, cyan walk trail, legend data |
| HeatMapLayer.swift | floor tiles in AR (faded = far from any reading) |
| RoomModelBuilder.swift, WorkspaceARViewController.swift | boxes under ONE root, fixed draw order, SIMULATED label, **Key tab** |
Mac tests: `tools/run_radiation_selftest.sh` (all pass). Mac tools: `tools/run_survey.sh`, `tools/run_heatmap.sh`, `tools/plot_topdown.py`. Test scan data is in `data/scans/house_test/` (git-ignored; shows a real home, never commit or send to an AI API).

## Built Dec 15 (night), Mac-tested, NOT yet confirmed by eye on the phone
- **Wall shielding:** `RoomLayout.swift` (room.json -> walls/doors/objects) + `transmission:` hook. Walls = assumed 10 cm concrete, NIST mu (docs/SOURCES.md, "Wall shielding"); doors/windows/openings are gaps. Old saved readings are redone automatically (`survey_version.txt`).
- **Router:** `Router.swift` (RouteGrid, A* on dose per step, uncertainty penalty, `planMission`). Mac: `tools/run_route.sh <scan_folder>`.
- **Suggest route:** `RouteLayer.swift` + button in WorkspaceARViewController: violet trail draws itself, white pulses + haptic in the hottest zone (>= 50% of peak), objective sphere, dose label. Tap again = replay.
- Name clashes: the sample app already has `FloorPlan*` types and RealityKit has `RoomGeometry`, so ours is `RoomLayout`.

## Next (in this order)
1. Look at it on the phone: heat map, shielding (heat should stop at walls), Suggest route. Tell me what looks wrong.
2. Layer toggles (room / heat map / readings / route), then tap to change entry or objective. Dragging the path = stretch (docs/IDEAS.md).
3. Dose limit (100 uSv) and 60 s at objective are planner settings (RouterSettings); the demo source is weak (5 mCi), so doses are tiny and the stay limit is hundreds of minutes. Consider a stronger source for the demo.

## Gotchas learned
- **Xcode Run enables Metal API validation**, which aborted inside RealityKit (`MeshShadowGenerateMipmapNode`) and looked like a freeze. Fixed by `enableGPUValidationMode = "1"` in the shared scheme. If the app "freezes" again from Xcode, read the console (Xcode MCP: GetConsoleOutput) first.
- **New Swift files must be added to `project.pbxproj` by hand** (the project lists files explicitly; IDs `CC00000{1,2}DEADBEEF000000NN`, last used 49). `xcodebuild -project RoomPlanSimple.xcodeproj -scheme RoomPlanSimple -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` compiles it.
- **Never commit Joshua's signing edits** in `project.pbxproj` (CODE_SIGN_*, DEVELOPMENT_TEAM, PRODUCT_BUNDLE_IDENTIFIER) or `RoomPlanSimple.entitlements`. Commit only the hunks for our files (`git diff -U0`, filter hunks, `git apply --cached --unidiff-zero`).
- Translucent surfaces need a fixed draw order (ModelSortGroup) or colors shift as you walk; coplanar boxes (doors in walls) need different thicknesses or they flicker.
- Weekly usage is limited: keep sessions short, start fresh sessions for new milestones.
- No Claude co-author trailers in commit messages (Joshua's rule).
