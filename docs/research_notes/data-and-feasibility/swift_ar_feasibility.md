# Swift/RealityKit AR feasibility (researched 2026-12-15)

## Free Apple ID on own iPhone
- Yes: free "Personal Team" in Xcode installs on your own iPhone. Profile expires after 7 days (rebuild/reinstall), max 3 apps per device, own devices only, no sharing builds. Paid-only: push, iCloud, IAP, Sign in with Apple, NFC, Apple Pay. ARKit/camera not on that list. https://expo.dev/blog/apple-developer-program-explained-free-vs-paid
- Gotchas (general knowledge, UNCONFIRMED here): enable Developer Mode on the iPhone, trust the developer cert in Settings > VPN & Device Management, add NSCameraUsageDescription to Info.plist.

## 1. Load scan + place on table
- Load: `Entity(contentsOf:)` / `Entity.load(named:)` for USDZ. https://developer.apple.com/forums/thread/757590
- Place: `AnchorEntity(plane: .horizontal)` or tap-raycast then `AnchorEntity(world:)`; scale the root entity (e.g. 0.05). https://developer.apple.com/documentation/realitykit/anchorentity.md
- Life-size alignment: RoomPlan can run on your own ARSession (iOS 17); save ARWorldMap, set `initialWorldMap` on next run to relocalize into the same coordinates as the scan. https://developer.apple.com/videos/play/wwdc2023/10192/ , https://developer.apple.com/documentation/roomplan/scanning-the-rooms-of-a-single-structure.md
  - Only works if the SAME app did the scan + saved the world map. A Scaniverse USDZ has no world map, so you need manual alignment (e.g., tap 2 floor corners) — UNCONFIRMED difficulty, my estimate: medium-hard.

## RoomPlan doors
- `CapturedRoom.doors` is an array of `Surface`; each has `dimensions: simd_float3` (bounding box, meters), `transform`, `category` (`.door(isOpen:)`), confidence. So yes, door width/height available. https://developer.apple.com/documentation/roomplan/capturedroom.md , https://developer.apple.com/documentation/roomplan/capturedroom/surface.md
- Export: `CapturedRoom.export(to:exportOptions:)` → USDZ (.mesh default, .model w/ ModelProvider). Also Codable → JSON. Doors are sometimes missed. https://developer.apple.com/forums/thread/730590

## 2. Heatmap / path / label
- Heatmap: plane `ModelEntity` (MeshResource.generatePlane) with UnlitMaterial texture from PNG made in Python. Path: chain of thin boxes/cylinders between points. Label: `MeshResource.generateText`. Easy. https://developer.apple.com/documentation/arkit/visualizing-and-interacting-with-a-reconstructed-scene.md (Apple sample uses generateText + scale by distance)

## 3. Timeline slider
- SwiftUI Slider → set drone entity `.position` = interpolated path point; show readings up to index. `move(to:relativeTo:duration:)` for smooth. Easy-medium (UNCONFIRMED doc link; standard API).

## 4. Tap pins
- `arView.raycast(from: tapPoint, allowing: .estimatedPlane, alignment: .any)` then `AnchorEntity(world: result.worldTransform)`. With LiDAR `sceneReconstruction = .mesh`, raycasts hit walls/featureless surfaces. Apple sample does exactly this. https://developer.apple.com/documentation/arkit/visualizing-and-interacting-with-a-reconstructed-scene.md

## 5. Save / export
- Reload later: save pins as JSON (position relative to the room model's root) — easiest. ARWorldMap (`getCurrentWorldMap` + NSKeyedArchiver) for pinning to the real room. https://developer.apple.com/documentation/roomplan/scanning-the-rooms-of-a-single-structure.md
- Runtime export: `Entity.write(to:)` exists (iOS 18+/visionOS 2) but writes a `.reality` file, NOT USDZ. https://developer.apple.com/documentation/realitykit/entity/write(to:).md . Apple forum: no easy Swift way to save an entity as USD. https://developer.apple.com/forums/thread/757590
- AR Quick Look opening .reality files: believed yes (Reality Composer files) — UNCONFIRMED this pass.
- Workaround: export pins JSON from phone → Python (usd-core) builds final USDZ on Mac (room + heatmap + path + pins + drone animation).

## AR Quick Look animations
- Yes. Baked USDZ animation plays on load unless stage `autoPlay = false`; then Quick Look shows scrubber + Play button. https://developer.apple.com/documentation/usd/autoplay.md
  → A free "timeline replay" for Quick Look: bake drone timeSamples in Python, set autoPlay=false so the viewer gets a scrubber.

## Verdicts (beginner + AI, ~10 days)
1 tabletop load: easy; life-size align: hard (skip/stretch)
2 overlays: easy
3 slider: easy-medium
4 pins: easy-medium
5 JSON reload: easy-medium; runtime USDZ export: hard/not supported → do in Python
