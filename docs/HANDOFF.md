# Handoff: where the build stands (written Dec 15, night)

Read CLAUDE.md first, then this. Delete or refresh this file as things move on.

## Done and working on a phone
- **Checkpoint A:** a saved scan opens in AR (Workspace button on Home → Import scan → tap a scan → tap a floor to place; pinch / twist / drag; Re-place).
- **Export ALL** button writes parametric/mesh/model USDZ + `room.json` + `keyframes/` + `keyframes.json` + `scan_path.csv` (KeyframeRecorder).
- Code is in `RoomPlanExampleApp/` (a clone of holg/RoomPlanExampleApp; its own git repo, branch `scan-to-plan-export-all`; credit + keep its LICENSE).

## Built, Mac-tested, NOT yet confirmed by eye in AR (Checkpoint B steps 1–3)
| File (RoomPlanExampleApp/RoomPlanSimple/) | What |
|---|---|
| RadiationModel.swift | Cs-137 dose rate (inverse square, shielding hook), detector model (background + calibration + Poisson counts), seeded RNG |
| SurveySimulator.swift | scan_path.csv → readings (`"timestamp","x","y","z","counts"`, 1 Hz, Manchester format); readings/sources/detector JSON |
| HeatMap.swift | inverse-distance heat map on a 0.1 m grid, masked to the floor outline, per-cell uncertainty; heatmap.json |
| SurveyLayer.swift | hidden source on best storage object, dots, cyan walk trail, legend data |
| HeatMapLayer.swift | floor tiles in AR (faded = far from any reading) |
| RoomModelBuilder.swift, WorkspaceARViewController.swift | boxes under ONE root, fixed draw order, SIMULATED label, **Key tab** |
Mac tests: `tools/run_radiation_selftest.sh` (all pass). Mac tools: `tools/run_survey.sh`, `tools/run_heatmap.sh`, `tools/plot_topdown.py`. Test scan data is in `data/scans/house_test/` (git-ignored; shows a real home, never commit or send to an AI API).

## Next (in this order)
1. **Wall shielding.** Heat leaks through walls (visible in `data/scans/house_test/heatmap_check.png`). Use `RadiationPhysics.doseRate(... transmission:)`: count the walls the line source→point crosses, transmission = e^(−μx). RoomPlan walls have zero thickness, so material + thickness must be an explicit labeled assumption; get μ from NIST (do not invent it; SOURCES.md has no wall value yet).
2. **Router:** grid A* on 0.1 m cells built from room.json (walls blocked, door gaps cut open, object footprints blocked). **Step cost = dose for that step** (rate × distance ÷ speed, rate from heatmap.json) plus a tiny distance term; treat high-uncertainty cells as costly. Same grid layout as heatmap.json / ROS OccupancyGrid.
3. **Suggest route UX (Joshua's spec):** nothing drawn until a **Suggest route** button is tapped. Default mission: entry = where the survey started, objective = nearest free floor to the hottest cell (rule, not AI; the source sits inside an object box you can't stand in), exit = entry. The route **draws itself as a trail**; where it crosses the hottest zone it **pulses/highlights** ("bing bing bing"), then continues to the exit. Dose label = in + time at objective + out; stay limit. Colors must differ from the cyan survey trail. Rename legend "start/end" to "survey start/end".
4. Layer toggles (room / heat map / readings / route), then tap to change entry or objective. Dragging the path = stretch (docs/IDEAS.md).

## Gotchas learned
- **Xcode Run enables Metal API validation**, which aborted inside RealityKit (`MeshShadowGenerateMipmapNode`) and looked like a freeze. Fixed by `enableGPUValidationMode = "1"` in the shared scheme. If the app "freezes" again from Xcode, read the console (Xcode MCP: GetConsoleOutput) first.
- **New Swift files must be added to `project.pbxproj` by hand** (the project lists files explicitly; IDs `CC00000{1,2}DEADBEEF000000NN`, last used 49). `xcodebuild -project RoomPlanSimple.xcodeproj -scheme RoomPlanSimple -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` compiles it.
- **Never commit Joshua's signing edits** in `project.pbxproj` (CODE_SIGN_*, DEVELOPMENT_TEAM, PRODUCT_BUNDLE_IDENTIFIER) or `RoomPlanSimple.entitlements`. Commit only the hunks for our files (`git diff -U0`, filter hunks, `git apply --cached --unidiff-zero`).
- Translucent surfaces need a fixed draw order (ModelSortGroup) or colors shift as you walk; coplanar boxes (doors in walls) need different thicknesses or they flicker.
- Weekly usage is limited: keep sessions short, start fresh sessions for new milestones.
- No Claude co-author trailers in commit messages (Joshua's rule).
