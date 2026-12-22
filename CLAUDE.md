# CLAUDE.md: Read this first (instructions for any AI assistant on this project)

## Who / what
Joshua Estime, UCF CS student, solo, building **Scan-to-Plan AR** for the METIL Quickstart Winternship (DOE/NNSA problem statements). Demo **Jan 7, 2027** (recorded). New to Swift and iOS; comfortable with Python.

Read in this order: `docs/PRD.md` (what) → `docs/PLAN.md` (when; find today's tasks) → `docs/ARCHITECTURE.md` (how, file formats). Sources: `docs/SOURCES.md`. Review: `docs/REVIEW.md`. Real robot data: `data/manchester/`.

## How to work with me
- **Plain language, short.** Explain why, not just what. I want to understand, not just paste.
- **One task from PLAN.md at a time.** Small steps I can build and test on my phone right away.
- Give **complete files or clearly marked edits**, plus exactly where they go in Xcode.
- When I paste an Xcode error, fix that error first; don't rewrite everything.
- After something works, remind me to **commit to git** and check off PLAN.md.
- If a request isn't in PRD.md, say so and ask before building it (scope creep is the #1 risk).
- If you're not sure an Apple API exists or works that way, **say so** and suggest a quick test. Don't invent APIs.

## Current decisions (Joshua can reopen any of these; don't treat them as reasons to resist a change he asks about. Weigh his idea on its merits, then update this list when he decides)
- Native iOS: Swift + SwiftUI + RealityKit + ARKit + RoomPlan. **No Unity, no web app.**
- **Everything runs inside the app** (simulation, heat map, route, dose in Swift). Python on the Mac is a dev tool only, never in the demo.
- Views: **Workspace** (AR, the planning view) and **Walkthrough** (life-size, experiment). No separate Tabletop mode (dropped Dec 17): briefing/training = reopen a saved scan in either view. Printed-card AR = stretch.
- Radiation is **simulated** with real constants; the phone stands in for a drone/robot.
- The scan happens **inside our own app** (RoomPlan), not KIRI. KIRI is only a backup if Developer Mode on dad's phone isn't possible.
- AI = one image-capable LLM API: **tap-to-identify objects (from saved scan keyframes) with DOE context** + **Ask** (questions about the scan; the answer lights up what it mentions). The Rundown is plain code, never AI. AI output is always a suggestion for human review. Hot spot → nearest object is a rule, not AI. Manual tag button as backup. Tags are **parented to the room root**: on the tapped box, or on the floor/wall if the scan missed the object. Never pitch "AI found the source." Share round trip (S6) only after Checkpoint C.
- **Smart Identify (decided Dec 22):** Groq free plan (`qwen/qwen3.8-27b`) behind a swappable interface, Apple's text reader as the offline helper, no training our own model. Plan: `docs/SMART_IDENTIFY_PLAN.md`.
- Layer toggles are a must-have.
- The room is drawn from room.json under ONE root entity; every layer is its child.
- Heat map and dose always labeled **SIMULATED**.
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
| Live multi-user AR | Too much for the timeline (future slide) |
| Training a custom object detector | Takes time and data (future slide) |
| Virtual XRD lab, robot-dog-only sim, education game | Earlier candidates, replaced by this project |

## Definition of done (per feature)
Runs on my phone · survives an app restart (if it saves) · committed to git · checked off in PLAN.md.

## Security note (for the pitch)
Demo uses a public AI API. Real use: a government-approved cloud (e.g., FedRAMP High / GovCloud) or an on-site model; site data stays closed-loop. Never commit API keys.
