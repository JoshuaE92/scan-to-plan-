# CLAUDE.md: Read this first (instructions for any AI assistant on this project)

## Who / what
Joshua Estime, UCF CS student, solo, building **Scan-to-Plan AR** for the METIL Quickstart Winternship (DOE/NNSA problem statements). Demo **Jan 7, 2027** (recorded). New to Swift and iOS; comfortable with Python.

**Start light:** read only `docs/HANDOFF.md` and the files for the current task (see the File Map below). Open `docs/PRD.md`, `docs/PLAN.md`, `docs/ARCHITECTURE.md`, or `docs/SOURCES.md` **only** when the task needs them — list headings first, read only that section. Real robot data: `data/manchester/`. All tests: `tools/run_tests.sh`.

## How to work with me
- **Plain language, short.** Explain why, not just what. I want to understand, not just paste.
- **One task from PLAN.md at a time.** Small steps I can build and test on my phone right away.
- Give **complete files or clearly marked edits**, plus exactly where they go in Xcode.
- When I paste an Xcode error, fix that error first; don't rewrite everything.
- After something works, remind me to **commit to git** and check off PLAN.md.
- If a request isn't in PRD.md, say so and ask before building it (scope creep is the #1 risk).
- If you're not sure an Apple API exists or works that way, **say so** and suggest a quick test. Don't invent APIs.

## Two agents + routing (Joshua, Dec 31)
**Overrides T3's "ordinary coding tasks need no T3 tools."** Save Claude quota by delegating Antigravity's lanes via `delegate_task`:

| Lane | Owner | Where it lives |
|---|---|---|
| **3D, animation & looks** | **Claude** | `RoomModelBuilder`, `PlanFigures`, `EquipmentModels`, `RoomGuide`, `GuideIdles`, `Teammate`, `*Layer.swift`, `tools/art/` |
| **iOS screens, AR flow, Xcode & git** | **Claude** | `WorkspaceARViewController`, `WalkthroughViewController`, `LeadPlayer` (UI/AR wiring), `RundownView`, `TeamStatusPanel`, `AskBox`, `project.pbxproj`, phone builds, `git commit` |
| **Mac self-tests** | **Antigravity** | `tools/tests/*` |
| **Python AI server, prompts & evals** | **Antigravity** | `tools/identify/*` (`qwen_server.py`, `crew_brain.py`, `crew_talk.txt`, `qwen_*.txt`, `wordcheck.py`) |
| **Pure Swift logic, math & parsers** | **Antigravity** | `CrewOrders`, `CrewFloor`, `TeamFacts`, `TeamStatus`, `Mission`, `LeadSession`, `PlayLog`, `RoomFacts`, `RoomQuestions`, `MacLabeler`, `RadiationModel`, `HeatMap`, `Router`, `CrewSimulation`, `JobPlanner`, `RoomLayout`, `PlanVersions`, `Measure`, `SurfaceHint`, `AutoLabel`, `KeyframeLookup`, `LiveSession` |
| **CLI tools & scripts** | **Antigravity** | `tools/scan/*`, `tools/robot/*`, `tools/hospital/*` |
| **Reviews & second opinions** | **Antigravity** | Read-only diff reviews, model/architecture pushback |

- **Gate before coding:** on any non-trivial task, state in 1 line: `Delegating to Antigravity: <why>` OR `Doing myself: <why>` (3D/UI, <15-line tweak, or same file I'm actively editing).
- **Brief format (keep it tight):** folder path, **Read** (exact 2–5 files), **Edit** (exact files), **Leave alone** (what Claude is editing), and **Done**. One builder at a time; never edit the same files; review diff + rerun checks before committing.
- **Keep `docs/HANDOFF.md` current** whenever a decision is made or a piece finishes — it is the shared memory between agents and threads.
- **Long-session nudge:** Joshua tends to stay in long chats. When a thread gets long (~15–20 turns, heavy tool output, or nearing compaction) OR after finishing a chunk / switching topics, **proactively speak up**: *"Heads up — this thread is getting long, so every turn is burning extra tokens. Want me to update `docs/HANDOFF.md` and give you a 3-line paste for a fresh thread (or run `/compact`)?"*

## Current decisions (Joshua can reopen any of these; don't treat them as reasons to resist a change he asks about. Weigh his idea on its merits, then update this list when he decides)
- Native iOS: Swift + SwiftUI + RealityKit + ARKit + RoomPlan. **No Unity, no web app.**
- **Everything runs inside the app** (simulation, heat map, route, dose in Swift). Python on the Mac is a dev tool only, never in the demo. **One exception being tried (Dec 27): the AI model may run on Joshua's Mac**, asked by the phone over the same Wi-Fi.
- Views: **Workspace** (AR, the planning view) and **Walkthrough** (life-size, experiment). No separate Tabletop mode (dropped Dec 17): briefing/training = reopen a saved scan in either view. Printed-card AR = stretch.
- Radiation is **simulated** with real constants; the phone stands in for a drone/robot.
- The scan happens **inside our own app** (RoomPlan), not KIRI. KIRI is only a backup if Developer Mode on dad's phone isn't possible.
- AI = one image-capable LLM API: **tap-to-identify objects (from saved scan keyframes) with DOE context** + **Ask** (questions about the scan; the answer lights up what it mentions). The Rundown is plain code, never AI. AI output is always a suggestion for human review. Hot spot → nearest object is a rule, not AI. Manual tag button as backup. Tags are **parented to the room root**: on the tapped box, or on the floor/wall if the scan missed the object. Never pitch "AI found the source."
- **Smart Identify, being tried (Dec 27):** Qwen on the Mac names everything, flags possible hazards, and picks which tool answers a typed question (our code works out the answer). Tested first in `~/Projects/scan-to-plan-lab` (rules and passing scores in its `LAB.md`). If it fails: CLIP for hazards plus the question buttons. This replaces the Groq plan below unless the test fails.
- **Smart Identify (decided Dec 22):** Groq free plan (`qwen/qwen3.8-27b`) behind a swappable interface, Apple's text reader as the offline helper, no training our own model. Plan: `docs/SMART_IDENTIFY_PLAN.md`.
- Layer toggles are a must-have.
- The room is drawn from room.json under ONE root entity; every layer is its child.
- Heat map and dose always labeled **SIMULATED**.
- **Plan by milestones and checkpoints, not by day** (Dec 22). Fixed dates: freeze Jan 2, record Jan 3, demo Jan 7.
- **Collab = a shared workspace, like Figma for a site** (Dec 22): the drone's scan opens for the team, they agree on the path, finish and close it, reopen it to re-examine or train. Build order: Finish + reopen → plan file + report → live workspace (each phone keeps its own view). See PRD S6.
- **Rooms work like files in Figma/Drive (Dec 24):** autosave always; Finish keeps a version forever (route optional); Edit starts the next version; Restore never loses work; One My rooms list, with pictures.
- **A room holds several job plans (Dec 27, replaces "a copy = a different plan"):** the same job done in different ways, like 1 person or 2. One is the team's plan. Make a copy = the room itself changed a lot.
- Free Apple ID limits: 3 devices, 3 apps/device, 10 App IDs; reuse App IDs.
- Shared file formats in ARCHITECTURE.md; all units in meters; y is up.

## Hardware reality
- My phone: iPhone 15 **Plus**, no LiDAR → can't scan, but AR viewing works. No Apple on-device AI on it (needs 15 Pro+), so AI = cloud API.
- Dad's iPhone 14 Pro has LiDAR → scans only, limited hours (his work time). Developer Mode = restart, no wipe.
- Free Apple ID → apps expire after 7 days; just reinstall.

## Ruled out (don't suggest unless the reason changed)
| Idea | Why |
|---|---|
| Phone detecting real radiation | Phones can't sense radiation |
| Camera identifying chemical reactions | Research-level; not feasible |
| Unity / Isaac Sim / Omniverse | New to it / needs an NVIDIA GPU / extra layer |
| Browser AR on iPhone (WebXR) | iOS Safari doesn't support it |
| Two phones seeing one AR model in the same physical spot | Lining the phones up is the risky part, and it doesn't solve the team's problem. The live shared workspace does (own view on each phone) |
| Radiation as waves/curtains standing in the room (Walkthrough) | Tried Dec 22: disorienting, then messy. The floor heat map does the job |
| Training a custom object detector | Takes time and data (future slide) |
| Virtual XRD lab, robot-dog-only sim, education game | Earlier candidates, replaced by this project |

## Definition of done (per feature)
Runs on my phone · survives an app restart (if it saves) · committed to git · checked off in PLAN.md.

## Security note (for the pitch)
Demo uses a public AI API. Real use: a government-approved cloud (e.g., FedRAMP High / GovCloud) or an on-site model; site data stays closed-loop. Never commit API keys.
