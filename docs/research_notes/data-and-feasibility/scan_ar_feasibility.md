# Scan -> 3D -> hazard map -> tabletop AR: feasibility (researched 2026-12-15)

## 1. Scanning (iPhone 15 Pro Max LiDAR)
- **RoomPlan (Apple API)**: CapturedRoom has walls, doors, windows, openings, floors, objects; exports USDZ via `export(to:exportOptions:)`; Codable JSON too. https://developer.apple.com/documentation/roomplan/capturedroom.md
  - Each door/opening is a `Surface` with `dimensions` (w x h) + transform -> real doorway widths. (Surface dims from memory, UNCONFIRMED on page.) Detection of doors can be flaky: https://developer.apple.com/forums/thread/730590
  - Needs a small Swift app (Xcode) OR any free RoomPlan-based app; output is clean boxes, not photoreal.
- **Polycam**: Free = GLTF only; Basic = OBJ/FBX/GLTF/STL/USDZ; floorplan/measurement + point cloud exports = Business. https://learn.poly.cam/hc/en-us/articles/27756102599572
- **Scaniverse**: meshes FBX/OBJ/GLB/USDZ/STL, point clouds PLY/LAS; splats (SPZ/PLY). Free status not stated on page (believed free, UNCONFIRMED). https://community.scaniverse.com/t/which-formats-can-scaniverse-export-to/50 ; SPZ format https://scaniverse.com/news/spz-gaussian-splat-open-source-file-format
- **3D Scanner App**: not checked (UNCONFIRMED; believed free with many exports).
- Photo mesh/splat apps don't give semantic doors -> measure manually (click two points).

## 2. Browser loading
- three.js `USDLoader` reads USDZ with USDA or binary USDC; textures load async (use onLoad). https://threejs.org/docs/pages/USDLoader.html  Gotcha: older USDZLoader didn't read USDC; prefer converting to GLB anyway (GLTFLoader is most robust).
- **Spark** (three.js splats): PLY, compressed PLY, SPZ, SPLAT, KSPLAT, SOG; splats + meshes in one scene. https://raw.githubusercontent.com/sparkjsdev/spark/main/README.md
- Gotchas: splats have no clean surfaces for raycast/measure -> keep a mesh (RoomPlan/GLB) as the "collision/measure" layer; check scale/units (RoomPlan = meters) and Y-up.

## 3. Tabletop AR on iPhone
- **WebXR on iOS Safari: NOT supported** (WebKit engineer, Mar 2026; immersive-ar bug on iOS 26). https://bugs.webkit.org/show_bug.cgi?id=309550 ; visionOS-only Safari WebXR. https://vr.org/articles/webxr-interop-2026-cross-browser-standard
- **AR Quick Look**: link a .usdz (`rel="ar"`) -> places on table, scale/rotate; static (no live annotations/route editing; limited Reality Composer behaviors, UNCONFIRMED details). three.js USDZExporter can bake current scene (heatmap+route+pins) to USDZ. https://developer.apple.com/videos/play/wwdc2019/612
- **Needle Engine**: iOS WebXR via "Needle Go" App Clip (ARKit, image tracking, no install); QuickLook fallback. Cost/limits not stated. https://engine.needle.tools/docs/how-to-guides/xr/image-tracking
- **MindAR.js / Zappar**: camera-based image tracking in Safari (works without WebXR; quality lower). https://docs.zap.works/universal-ar/threejs/getting-started/compatibility/ (MindAR iOS not opened, UNCONFIRMED)
- **Unity AR Foundation**: ARTrackedImageManager + reference image library = "AR card" tabletop; needs Xcode build to device. (UNCONFIRMED, from memory)

## 4. Unity + AI
- Official Unity MCP (Unity 6+, AI Assistant package): agents (Claude Code, Cursor...) read hierarchy/components/console, edit scripts. Open beta, needs Unity Cloud project + AI subscription/14-day trial; May 11, 2026. https://unity.com/en/blog/unity-ai-mcp-how-to-get-started
- Community: https://github.com/nantas/mcp-unity
- Verdict: for a Unity beginner, 2 weeks incl. iOS signing/build loop + AR Foundation + UI = high risk. AI helps code, not editor/scene/debugging-on-device friction. Web app iterates instantly.

## 5. Shared annotations
- Simplest: Supabase/Firebase realtime table of pins, or Liveblocks; Colyseus/raw WebSockets if self-hosting.

## 6. Recommendation: three.js (Vite) web app + AR Quick Look export
Day plan (Dec 16 - Jan 6):
- D1: scan room (RoomPlan-based app or Scaniverse GLB); load GLB in three.js, orbit. DOABLE
- D2-3: hazard overlay: readings (x,y,dose) -> GP regression (small JS, RBF kernel) on floor grid -> color texture + uncertainty. DOABLE
- D4: measurement: raycast two points -> distance; container box vs doorway check. DOABLE (RoomPlan door dims = bonus)
- D5: low-dose route: A* on the grid, cost = dose. DOABLE
- D6: shared notes: pins in Supabase realtime. DOABLE WITH CUTS (no auth/permissions)
- D7: save/load scene JSON (scan URL + readings + pins + route). DOABLE
- D8: tabletop AR: USDZExporter -> AR Quick Look (static snapshot). DOABLE WITH CUTS (no live interaction in AR); marker-card tracking via MindAR/Needle = stretch
- D9-10: polish, demo script, buffer.
Not doable in time: full Unity build from zero with live multi-user AR.
