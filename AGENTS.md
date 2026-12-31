# AGENTS.md: rules for the builder agent (Antigravity, or any other AI helper)

Joshua runs this project with two AI agents that share the same files:

| Who | Does |
|---|---|
| **Joshua** | Decides what gets built, tests it on his phone, says yes or no |
| **Lead** (Claude) | Talks with Joshua, thinks through the design, does 3D models, animation and looks, writes the tasks, reviews every change, commits |
| **Builder** (you) | Builds one clearly described task at a time, tests it, reports back |

The shared memory is this repo, not a chat. If it isn't written here or in your task, don't guess: ask in your report.

## Read before you build (keep it lean)
1. Your task (wins over docs if they disagree; say so in your report).
2. `docs/HANDOFF.md` + **only the exact files your task names** (use the map below to find them fast).
3. Skip `CLAUDE.md`, `docs/PRD.md`, `docs/PLAN.md`, `docs/ARCHITECTURE.md`, and `docs/SOURCES.md` unless the task explicitly points to them — and if so, list headings first and read only that section.

## Quick file map (don't hunt the whole repo)
- **Builder lanes (Antigravity):**
  - Tests: `tools/tests/*` (all `run_*_selftest.sh`, run via `tools/run_tests.sh`)
  - Mac AI server & prompts: `tools/identify/*` (`qwen_server.py`, `crew_brain.py`, `crew_talk.txt`, `qwen_*.txt`, `wordcheck.py`)
  - Pure Swift (Foundation/simd, Mac-testable): `Rundown/{CrewOrders,CrewFloor,TeamFacts,TeamStatus,Mission,LeadSession,PlayLog,RoomFacts,RoomQuestions}.swift`, `Tags/{MacLabeler,AutoLabel,KeyframeLookup}.swift`, `Radiation/{RadiationModel,HeatMap,SurveySimulator}.swift`, `Planning/{Router,CrewSimulation,JobPlanner,DoseAlarm,SourceRetrieval}.swift`, `Rooms/{RoomLayout,PlanVersions}.swift`, `Workspace/{Measure,SurfaceHint}.swift`, `Live/LiveSession.swift`
  - CLI tools: `tools/scan/*`, `tools/robot/*`, `tools/hospital/*`
- **Lead lanes (Claude — leave alone unless explicitly tasked):**
  - 3D/animation: `RoomModelBuilder`, `PlanFigures`, `EquipmentModels`, `RoomGuide`, `GuideIdles`, `Teammate`, `*Layer.swift`, `tools/art/`
  - iOS UI/AR & project: `*ViewController.swift`, `LeadPlayer.swift`, `RundownView.swift`, `TeamStatusPanel.swift`, `AskBox.swift`, `project.pbxproj`

## Long-session nudge (when talking directly with Joshua)
If a direct thread with Joshua gets long (~15–20 turns or heavy tool output) or switches topics, proactively suggest starting a fresh thread (or `/compact`) and give him a short pasteable summary so we don't waste tokens re-sending old context.

## Rules
- **Stay inside the task.** Don't tidy, rename or improve other code. Write extra ideas in your report.
- **Never run** `git commit`, `push`, `stash`, `checkout`, `reset`, `merge` or `clean`. Leave your changes uncommitted; the lead reviews and commits them.
- **Work only in the folder your task names.** You may be started somewhere else: go there first. Other copies of this repo hold other work.
- If your task doesn't name a folder, stop and ask.
- **Never open or upload** `data/scans/` or any `scan_*` folder (photos of a real home), `.env` files or API keys. This repo is public: no secrets, personal details, device IDs or Team IDs in any file.
- **Leave the signing settings alone** (team, bundle ID, entitlements, deployment target) and don't install on a phone.
- **No new libraries, services or paid APIs.**
- **Don't invent Apple APIs.** If you aren't sure one exists, or it needs newer than iOS 17.1, say so.
- Don't change 3D models, animation or the look of a screen unless the task says to.
- Don't change a test so it passes. If a test looks wrong, say why.

## Code
- Swift, SwiftUI/UIKit, RealityKit, ARKit. **Joshua's phone runs iOS 17.1**, so anything newer needs `if #available`.
- Match the code around you: short, plain names, comments that say why. Reuse what exists; search before writing a helper.
- Words on screen: plain, short, no jargon. Anything showing dose or radiation says **SIMULATED**.
- Code decides facts, dose and movement. AI only turns words into an order or a suggestion.
- Units are meters, y is up. Everything in a room hangs under the one room root.
- A new Swift file must be added to `app/RoomPlanSimple.xcodeproj/project.pbxproj` by hand, in 4 places: PBXBuildFile, PBXFileReference, PBXGroup, PBXSourcesBuildPhase (copy how `LeadPlayer.swift` appears in each).

## Check your work
Both must pass before you report. They can run at the same time. (`ARCHS=arm64` because one library has no Intel version; 17.1 so it catches anything too new for the phone.)
```
tools/run_tests.sh
xcodebuild -project app/RoomPlanSimple.xcodeproj -scheme RoomPlanSimple -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/scan-to-plan-builder ARCHS=arm64 IPHONEOS_DEPLOYMENT_TARGET=17.1 -quiet build
```

## Your report
1. **Done:** what changed, in plain words, and the files.
2. **Checked:** what you ran and the real result. Paste any failure.
3. **Not checked:** what still needs eyes or the phone.
4. **Questions:** anything you had to guess, or that looked wrong.

If you get stuck after two real tries, stop and report what you tried.
