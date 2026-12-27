# PRD: Scan-to-Plan AR (working name)
Owner: Joshua Estime · METIL Quickstart Winternship (UCF IST) · v0.4 · Dec 15, 2026
Demo: **Thu Jan 7, 2027 (recorded video + slides)**

---

## 1. One-liner
One iPhone app: scan a hazardous room, paint the radiation onto it, let AI flag what matters, plan the safest path with a dose budget, and save it so the team can reopen it (AR on a table, or walked through life-size) for briefings and training.

## 2. Problem (what DOE presenters said)
- Old facilities and removal sites are dangerous to enter. DOE wants recon **before** people go in (Y-12; ORETTC is building drone programs and digital twins of old facilities).
- Scan data stays on the remote controller instead of reaching dispatchers and the team.
- Removals are hard to plan remotely. In Brazil, a source sat in a building whose opening was built after the device, so they had to work out what could fit through the space.
- Tabletop exercises have few tools built for their **actual sites**.
- High turnover (border and customs officers, trainers), so training has to be fast and reusable.
- Security matters: encrypted, closed-loop systems.

## 3. Users
| User | Needs |
|---|---|
| Planner / team lead | See hazards, plan the entry, check that equipment fits |
| Field team | Get briefed: where the danger is, which path, how long |
| Trainer | Reuse a saved site as a training scene |

## 4. Demo story
"An abandoned radioactive source in an old building has to be removed."
1. The scan is captured (an iPhone stands in for a drone or robot).
2. Simulated detector readings along the scan path become a heat map.
3. The app marks the object nearest each hot spot; the planner taps objects and the AI identifies them with DOE context ("this looks like a blood irradiator, typically Cs-137, removal candidate").
4. The planner reviews the tags: keeps, fixes or deletes them, and adds notes.
5. The planner gets the safest route plus a dose budget.
6. (Stretch X7) The replay slider shows the scan path and readings over time.
7. The plan is saved; the crew reopens it in Workspace or Walkthrough for the briefing, and trainers reuse it.

## 5. Features

### Must-have (the demo works with only these; the replay slider, formerly M7, moved to stretch X7 to protect the core)
| # | Feature | Done when |
|---|---|---|
| M1 | **In-app scan** (RoomPlan) + save | A room is scanned on a LiDAR iPhone and saved as USDZ + labeled data (JSON) |
| M2 | **Workspace mode** | A saved scan is placed in front of you (scale up/down) on the iPhone 15 Plus; you can walk around it. Later features (tags, layers) live here |
| M3 | **Simulated readings → heat map** | The app computes detector **counts** along the scan path from hidden sources, in the same format real survey robots log (`timestamp,x,y,z,counts`, ~1 Hz), and shows the heat map on the floor. A real file (Manchester) loads through the same code |
| M4 | **Tags** (manual first, then AI) | You can drop a pin on an object; it stays attached when you move or rotate the model |
| M5 | **Review** | Tags can be kept, edited (label/note) or deleted; AI vs human tags look different |
| M6 | **Safest path + dose budget** | **Plan → Route** (Dec 27, replaces Suggest route): tap where you start, tap where you want to go, and the app draws the path with the least dose. Nothing is calculated before the second tap. Exit = the start. The route draws itself as a trail and pulses where it crosses the hottest zone, then continues to the exit. Label: "dose X µSv (in + time at objective + out), ~Y min, stay limit Z min". Pick again to change either one. Dragging the path = stretch (IDEAS.md) |
| M8 | **Layer toggles** | Separate on/off for room, heat map, readings, tags, path |
| M9 | **Save + reopen** (was: tabletop mode) | A saved scan reopens exactly as left: tags, route (incl. custom start/objective), layers. **Changed Dec 17:** no separate tabletop/briefing mode. Saved scans already keep tags, route and readings; opening one in **Workspace** (AR on a table, people around one phone) or **Walkthrough** (life-size, inside the room) does the same job, and better. Briefing and training = open a saved scan from the list. Shared understanding across phones = S6 (share plan). |

### Should-have
- S1 **AI identify + context** (the AI's real job, because LiDAR can't tell a barrel from a box):
  - **Tap to identify:** tap an object → the app sends the matching photo (saved during the scan) to an image-capable LLM → it names it (drum, irradiator, gauge, glovebox…) and adds **DOE context** ("devices like this often hold Cs-137; a removal candidate under ORS priorities"; handling notes). Shown as a *suggestion* for human review.
  - Grounded with a small reference sheet (ORS isotopes, common source devices) to reduce made-up answers.
  - **Auto-identify:** after the scan, the same identify call runs in a loop over every object RoomPlan detected and lists the results as pending suggestions to keep, edit or delete. Objects the scan missed get an "add box" button (X6), then the same identify step.
  - **What the AI sees:** (1) to name an object: a cropped keyframe photo + the DOE reference sheet → label, confidence, context, handling note; (2) to answer an Ask question (S2): numbers and text only (the facts, tagged objects, route dose and time). It never sees raw LiDAR, never picks the route, and never reads radiation. "Which object is near the hot spot" stays a simple rule (not AI).
- S2 **Ask** (decided Dec 22; replaces "AI written overview", which the Rundown covers with plain code): ask a question about the scan and the answer lights up what it mentions on the model.
  - Ready-made questions + a text box first. Talking to it = only if there's time.
  - The AI gets `facts.json`, the object list and the question. It returns an answer + the ids to point at. The app checks that each id exists and lights it up with the Rundown's glow.
  - The app does the math; numbers in an answer must appear in the facts. Not in the facts = "The scan doesn't tell us." Never "safe", never names the source, radiation stays SIMULATED.
  - The Rundown never depends on it: same facts for the same saved scan, no internet needed.
  - **Built without AI first (Joshua, Dec 25):** a fixed list of 8 questions (`RoomQuestions.swift`), answered by plain code, acted out by the robot (S10). Tap the robot to ask. Later the AI's job here is only to match typed or spoken words to a question on the list; it never writes the answer or works out a number.
  - The list follows DOE's planning checklist (DOE-STD-1098, Appendix 3A: expected radiation levels, the way in and out, working where levels are lowest) and the pre-entry points already in METRICS.md. Real crews haven't reviewed it yet.
- S3 Flags on **unmeasured suspicious objects**
- S4 **Equipment fit** (expanded Dec 18): pick real equipment from a catalog (first: Genie GS-1932 scissor lift, Brokk 200+ demolition robot), place / move / turn it in Workspace, see it at life size and in Walkthrough; footprint turns red on overlaps with scanned walls, objects or other equipment; doorway width × height check per pose. Sizes from manufacturer sheets, verified vs estimated listed (`docs/equipment/`). Visual aid only, never a safety claim.
- S5 Show **map uncertainty** (where the map is guessing)
- S6 **Shared workspace** (rewritten Dec 22; was: share plan round trip). Why: the drone's scan stays on the controller, so people see it one at a time and each builds a different picture of the site. The team opens the same plan, looks at it together before planning in detail, agrees on it, and finishes it. Steps: (1) **Finish + reopen**: a finished plan is closed (a route is optional: marking the room can be the whole job); reopen to re-examine or train; changes make version 2. (2) **Plan file + report**. (3) **Live**: like Figma, each phone has its own view, you see who is where and what they look at, "look here", live tags with names. Demo: two nearby phones, connected directly. Teams in different places need a secure server: say in the pitch that this part isn't built

- S7 **Training mode** (Joshua, Dec 24; wanted, not designed yet): any finished room becomes a lesson without extra setup. The trainee opens it, the app talks them through the environment part by part (what's here, what to watch out for, what the scan can't tell), asks them questions along the way, and they can ask questions back. **Part 1 (built Dec 25, not on the phone yet): Present** in Walkthrough. The talk is the Rundown plus a stop at every tag with a note, so you build a presentation by tagging the room.
  - **Decided Dec 26: a short practice job, not a quiz.** Get a job done in this room and get out with a low dose, using what the briefing taught you. The robot is the trainer. The heat map is hidden during the job (nobody can see radiation), the review compares your path and dose with the app's way. The practice source is made stronger than the scan's so routes differ, and is always labeled SIMULATED. It is practice, never a qualification: no work permits, protective clothing or contamination checks.
  - **Decided Dec 26 (later): make the plan yourself.** Remembering where it was hottest is too easy; planning the job is the skill. Someone plans "Get the source out" in Workspace and finishes it; that version can be turned into a training, which is its own thing on the home screen, apart from the rooms, and says what it's based on. The trainee makes their own plan and only then sees the saved one. The saved plan is something to compare with, not the answer key: a plan can beat it. The app works out which choice mattered most by swapping one choice at a time and playing it again.
  - Builds on what exists: the Rundown (walk-through + voice), facts.json (the right answers) and Ask (S2, questions back). The new part is the app asking and checking the answer.
  - Answers are checked against the facts by code, not judged by AI. Radiation stays SIMULATED; passing is never a clearance to enter.
  - Voice: the iPhone's own voice works today, offline. ElevenLabs is an idea for a better one; check its cost, key handling and internet need first.
  - Open: made-up scenarios on top of a real room, or only what was marked? One trainee, or a group?
- S8 **Play the plan** (Joshua, Dec 24): choose the crew size, press Play, and watch simulated workers carry out the plan. It pauses where the plan breaks and says why in plain words; fix it and play again.
  - Shows: each person's dose, leaving in time to walk out, swapping with the next person, whether the waiting spot is a bad one, whether the equipment can drive in from the entrance to its spot and back out.
  - **What if...? (Joshua, Dec 25; replaces the random "surprise reading"):** pick one change (source twice as strong, picking it up takes twice as long, walking half as fast, one person more or fewer, a longer pole) and see it next to your own plan, then watch it. Never random: the same question gives the same answer (`WhatIf.swift`).
  - Planning (watch the plan) is separate from Training (S7: do it yourself), but both can use the same engine. Seen in Workspace and in Walkthrough.
  - Workers follow simple rules, not AI. Everything is SIMULATED; "no problems found" is never a clearance to enter.
  - **Ways to do the job** (Joshua, Dec 25): say what the job is, how long it takes and what you have (a lead sheet, a long tool); the app tries each way with math, plays them side by side, and shows the one with the lowest dose of the ways it tried. Every number is listed as a fact with a source, from the plan, or an estimate. The team decides.
  - **Get the source into the container** (Joshua, Dec 25), the first version to show: mark the source, the lead container and the door, press Play. One worker picks the source up with a pole, carries it to the container and leaves; the radiation moves with them. If the plan goes over the limit it pauses at the last moment to turn back and says why, then lists single changes that fit: distance and time first, more people last, because more people raise the crew's total dose. It uses the fewest people who fit and shows how much stronger the source could be before the plan breaks; move the container, change the step times or add people, and play again. With more people they take turns: one sets the source down, the next takes over; each gets less, the crew together gets more.
- S9 **Tell the crew the plan** (Joshua, Dec 25): one of the crew waits at the way in; say what you want in your own words ("two people, container by the door, long pole") and they do it. **Typing first, then the microphone.**
  - The words only fill in the plan. The app shows the steps it understood, you fix them, you press Play. The dose always comes from the app's own math, never from AI.
  - Anything it didn't understand is said out loud on the card, never guessed. SIMULATED, never a clearance.

- S10 **The robot gives the briefing** (Joshua, Dec 25): the little robot stands on the menu, out of the room's way. For the Rundown they fly into the room and act it out: near the hottest spot they point at it, then hold up a hand; for "what the scan can't tell you" they look around and shrug. For a plan they fly to the way in and stay until you close it. One trip in, one trip out. Their words are the Rundown's (plain code from the scan, never AI). Left alone on the menu they pass the time (knock on the glass, peek, sneeze, dance, juggle, stretch), less and less often, then fall asleep; never while you're busy. They stay out of the hot area, keep up when you skip ahead, and don't fly with Reduce Motion on. At a known hazard they point, shake their head and wag a finger; at an unidentified object they look it over, hand on the chin, then look at you; they walk your route, but stop before the orange floor.

### Stretch
- X1 Manchester real robot data replay (proof on real readings)
- X2 Life-size alignment in the real room
- X3 Multi-user viewing
- X4 Day 1 vs day 7 comparison
- X6 "Add object" button: drop and size a box for things the scan missed
- X5 Printed-card AR: only useful with physical props (blocks representing the site, or a printed floor plan)
- X7 Replay slider (moved from M7: the slider moves a marker along the scan path and reveals readings up to that time)
- X8 Photoreal backdrop: a textured scan (KIRI, Polycam or similar) lined up behind the boxes, for looks only. Not needed for the planning goal; alignment with the RoomPlan frame is the risk

### Collaboration (future slide, with a clear path)
- **Same room, many people:** Apple supports shared AR sessions between nearby iPhones (I believe ARKit collaborative sessions over Multipeer Connectivity; verify), so everyone sees the same scene in the same spot.
- **Different places (the big one):** planning an event nobody can be at together. Because a plan is just files (plan.json, tags.json, scan), syncing = sending those files to a shared server. Real use: an on-site/approved server (closed-loop); everyone's app pulls the latest plan and pushes their tags/notes.
- **Why not built:** time only. The file-based design already supports it; S6 Share plan is the proof.

### Parked ideas
See `docs/IDEAS.md` (movement planning as a research topic, route playback, height-coded readings, absolute dose bands, wall shielding).

### Future slide (not built)
Real detector on a drone/robot · VR training export · custom on-device object detector · government-approved AI cloud (e.g., Claude/GPT in AWS GovCloud, FedRAMP High) · offline/on-site server.

### Not doing
Unity · real radiation detection · drone flight · AI threat actors · alarm/onboarding trainer · transport routes · fence/sensor testing.

## 6. Tech stack
- **iPhone app:** Swift, SwiftUI + RealityKit + ARKit + RoomPlan. Built in Xcode; free Apple ID (reinstall every 7 days). AI writes most of the code.
- **Scanner:** Apple's RoomPlan, started from the open-source RoomPlanSimple sample app (github.com/holg/RoomPlanExampleApp; credit it and keep its license) and extended: an "Export ALL formats" button writes parametric/mesh/model USDZ + room.json + sizes.txt per scan. Findings from the first scan: mesh and model USDZ are identical, and RoomPlan's "mesh" is its boxes as triangles, not a LiDAR surface. Source of truth for the app = room.json; USDZ optional.
- **Everything runs inside the app:** readings simulation, heat map, route (A*) and dose budget are written in Swift. The demo never leaves the app.
- **Python (Mac) = dev tools only:** prototype and check the math, accuracy vs hidden sources, Manchester converter, optional USDZ export.
- **AI:** one image-capable LLM API (Claude or OpenAI) for tagging + overview. Manual tag button as backup.
- **3D assets:** Tripo3D / Meshy only if needed (e.g., a drone marker).
- **Why not Unity:** new to it; its AI plugin is beta/paid; adds a layer on top of Xcode anyway.

## 7. Hardware
| Device | Used for |
|---|---|
| Dad's iPhone (14 Pro, LiDAR) | Capturing scans; testing the scan screen. Needs Developer Mode (restart only, no wipe) |
| My iPhone 15 Plus (no LiDAR) | Everything else: AR viewing, layers, tags, path, replay, save |
| MacBook Pro | Xcode, Python |

## 8. Data & validation
- Room = real LiDAR scan. Radiation = **simulated** with real constants (ORNL dose constants, NIST shielding), inverse-square falloff, detector noise.
- **Accuracy:** I hid the sources, so I measure map error and whether the hot spot lands on the right object.
- **Usefulness (optional):** time someone finding the safe path in 2D vs the AR view.
- **Real-data proof (stretch):** Manchester JSI reactor hall, 5,502 real readings, 92 min, 454 m robot path.

## 9. Competition
- **UT Austin** digital-twin AR radiation work (sites.utexas.edu/nrg/digital-twin-ar-radiation/), and McGee et al. 2024 on AR radiation visualization styles (users preferred "banded"; arxiv.org/abs/2403.05403)
- **INL RadSource MR:** headset tool for sealed-source removal planning (walkthroughs, measuring, hazard zones, placing containers, saved sessions). Controlled access; no training/tabletop mentioned.
- **LLNL TARANTULA** (AR/VR emergency training), **RaFTS** (simulated radiation on real detectors).
- **Our angle:** phone/drone scan · radiation heat map · AI tagging + human review · every saved plan is a reusable training scene (on a table in AR, or walked through) · cheap, closed-loop.

## 10. Risks
| Risk | Plan |
|---|---|
| Swift is new | Start day 1; AI writes the code; small steps |
| Limited access to the LiDAR phone | Scan screen first, one batch session, then build from saved scans |
| AI tag placement off | Human review step; manual tags first |
| Scope creep | No should-haves until all musts work end to end |
| Demo day failure | Record the video by Jan 5 |

## 11. Assumptions slide
Heat map and dose label say **SIMULATED** on screen; numbers are illustrative, not operational · the phone/AI never detects radiation · the accuracy metric measures map interpolation only · walking speed is a setting (default 0.5 m/s, in protective gear) · dose budget framed as ALARA under 10 CFR 835 (5 rem/yr limit; per-task budget set by the planner) · no real DOE/lab spaces scanned · only photo crops from my own demo scans (never real DOE or lab spaces) plus object lists and summary numbers go to the public AI API; real use points the same calls at a government-approved or on-site model · Radiation is simulated with real constants · an iPhone stands in for a drone/robot · AI uses a public API for the demo (government cloud in real use) · a saved plan is a snapshot · door sizes depend on scan quality.
