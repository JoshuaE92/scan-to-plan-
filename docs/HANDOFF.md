# Handoff: where the build stands (refreshed Dec 17)

Read CLAUDE.md first, then this. Refresh or delete this file as things move on.

## Done and working on Joshua's phone (iPhone 15 Plus, iOS 17.1)
- **Checkpoint A:** saved scan opens in AR (Workspace → Import scan → tap a scan → tap a floor to place; pinch / twist / drag; Re-place).
- **Checkpoint B (by eye on the phone):** simulated survey readings, floor heat map with **wall shielding**, Key tab, **Suggest route** (animated violet trail, white pulse in the hottest zone, objective sphere, round-trip dose label), **layer toggles** (Room / Heat map / Readings / Walk path / Route / Tags), **Set start / Set objective** (tap the model floor).
- **Manual tags** (no AI): `+ Tag`, tap an object or the floor, edit label and notes, saved as `tags.json`. Labels turn to face the camera. A tag can say **Route avoids this** (small 0.8 / medium 1.6 / large 3 m, plus 0.4 m clearance; red pin + red floor zone) for things the scan missed.
- **route.json** is saved every time a route is planned (ARCHITECTURE format + anchors, objective_anchor, edited, follows_drawing, avoided_tags).
- **Reshape the route:** press-and-hold a white handle, drag. Dragging onto a blocked spot = "I can pass here" (cut through). Edits save and come back ("Show saved route").
- **Draw route:** `✎ Draw route`, drag a finger on the floor. The stroke is simplified (drops wobble), points on boxes snap to free floor, and the route **follows the drawn line** (A* only where the line hits a wall/box). First point = entry, last = objective, and the way back **retraces the drawn path in reverse** (Dec 17: the old "find the cheapest way back" crossed the drawing and confused).

## Not yet confirmed by eye on the phone
Drag handles, Draw route and its retrace (built Dec 16–17, Mac-tested only). The model slowly **drifts** in AR after re-placing a lot (likely ARKit plane tracking; idea: pin to a fully detected plane, add a "hold still" message). Ask Joshua whether it drifts while walking or after Re-place.

## Next (in this order; PRD M6 + PLAN)
1. Check the drawing/retrace/handles on the phone; fix what he reports.
2. Draw route, part 2 (docs/IDEAS.md): entry and exit can differ (the way in may not be the way out); objective set somewhere ALONG a drawn path, not only at the end.
3. AR drift fix (above).
4. Record the fallback video of everything working (PLAN Dec 27).
5. Checkpoint C (Jan 3): AI identify (tap an object → keyframe crop + DOE context → image LLM → suggestion to accept/reject). Tags already have `source` / `status` fields for it; needs an API key kept out of git.

## Where things are (one repo now)
- The app lives in `app/` **inside this repo** (it was a nested clone of holg/RoomPlanExampleApp; its old git history is saved at `~/Projects/scan-to-plan-app-history.git`, outside the repo). Keep `app/LICENSE/`. Push goes to `JoshuaE92/scan-to-plan-` only.
- App files we wrote (app/RoomPlanSimple/): RadiationModel, SurveySimulator, HeatMap, **RoomLayout** (room.json → walls/doors/objects, shielding), **Router** (A*, planThrough, sketch clean-up, RouteFile), SurveyLayer, HeatMapLayer, RouteLayer (trail, handles), **Tags**, TagLayer, RoomModelBuilder, WorkspaceARViewController.
- Names we can't use: `FloorPlan*` (the sample has them), `RoomGeometry` (RealityKit).
- Mac tests: `tools/tests/run_radiation_selftest.sh` (all pass). All tests at once: `tools/run_tests.sh`. Mac tools, in `tools/scan/`: `run_survey.sh`, `run_heatmap.sh`, `run_route.sh <scan> [x z]` (reads tags.json too), `plot_topdown.py`.
- Wall shielding = assumed 10 cm concrete (NIST), labeled in the Key and docs/SOURCES.md.

## Run it on the phone (works even when Xcode's Run button is stale)
Xcode MCP's RunProject kept building old file contents. This works every time (phone unlocked, UDID from `xcrun devicectl list devices`):
```
xcodebuild -project RoomPlanSimple.xcodeproj -scheme RoomPlanSimple -destination 'id=<UDID>' -derivedDataPath <dir> build
xcrun devicectl device install app --device <UDID> <dir>/Build/Products/Debug-iphoneos/RoomPlanSimple.app
xcrun devicectl device process launch --device <UDID> com.josh.RoomPlanSimple
```
See what Joshua saved (read-only copy of the app's files): `xcrun devicectl device copy from --device <UDID> --domain-type appDataContainer --domain-identifier com.josh.RoomPlanSimple --source Documents --destination <dir>` (tags.json, route.json, heatmap.json per scan).

## Gotchas learned
- **iOS 17.1 phone:** ModelSortGroup and material.faceCulling are iOS 18+, so they are guarded; meshes carry both windings instead. No BillboardComponent (iOS 18), so tag labels are turned toward the camera by hand every frame.
- **New Swift files must be added to `project.pbxproj` by hand** (IDs `CC00000{1,2}DEADBEEF000000NN`, last used 54).
- **Never commit Joshua's signing edits** (DEVELOPMENT_TEAM, PRODUCT_BUNDLE_IDENTIFIER, `RoomPlanSimple.entitlements`, and the deployment target 17.1). They show as modified in git; stage only our hunks / files by name, never `git add .` or `-A` on RoomPlanExampleApp. (Committed values are holg's originals.)
- **Do not chain build + commit with `;`**: a failed build once got pushed. Use `&&`.
- zsh does not word-split unquoted variables (`$e`), so pass arguments explicitly.
- Translucent surfaces need a fixed draw order (iOS 18); coplanar boxes need different thicknesses.
- Weekly usage is limited: keep sessions short. No Claude co-author trailers in commits (Joshua's rule).
