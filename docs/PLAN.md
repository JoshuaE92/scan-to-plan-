# PLAN: Day by day (Dec 16 → Jan 7)
Rule: **don't start a new feature until the current one runs on the phone.** Check off items and add a one-line log at the bottom each day.
📱 = needs dad's LiDAR phone · 💻 = Mac only · 🍏 = my iPhone 15 Plus

---

## Week 1 (Dec 16–20): Foundation + scans (more free time this week; front-load here)
**Goal by Sunday: real scans saved, and a scan showing up in AR on my own phone.**

### Wed Dec 16: Setup
- [ ] 💻 Install Xcode, Python 3.11+, git; make a GitHub repo `scan-to-plan` with these docs in `/docs`
- [ ] 💻 Python env (dev tools only): `numpy pandas scikit-learn matplotlib pillow`
- [ ] 🍏 Hello-world app on my phone (free Apple ID, Developer Mode on my phone)
- [ ] 💻 Get Apple's RoomPlan sample code to **build for a device** (ARKit/RoomPlan don't run in the simulator)
- [ ] 📱 **Tonight/tomorrow: check dad's phone** isn't work-managed (MDM can block Developer Mode). Developer Mode only appears after the phone connects to Xcode.

### Thu Dec 17: Scan screen
- [ ] 💻 Scan screen: RoomPlan capture → **save USDZ + CapturedRoom JSON** to the app's Documents (visible in the Files app). Head start: the "Export ALL formats" button already does this (built Dec 15 on branch `scan-to-plan-export-all`)
- [ ] 📱 Enable Developer Mode on dad's phone (restart only), install the app, test 1 quick scan
- [ ] 📱 Check: do the files appear in Files? Does the JSON include doors with sizes and objects?

### Fri Dec 18: Scan session (📱 while dad is at work)
- [ ] 📱 Scan 3–4 rooms (one "hero" room with lots of objects: boxes as "drums", a doorway, clutter)
- [ ] 📱 **Save keyframes** during the scan: a photo + camera pose every ~1 s (the AI needs these later and I can only scan on dad's phone)
- [ ] 📱 Also record a walk path: poll `arSession.currentFrame?.camera.transform` on a timer (don't replace RoomPlan's session delegate) → `scan_path.csv` (if hard, fake the path later)
- [ ] AirDrop all files to the Mac → `/data/scans/<room>/`
- [ ] 💻 Python: load the CapturedRoom JSON, print walls/doors/objects with sizes

### Sat–Sun Dec 19–20: Workspace mode, step 1 (🍏)
- [ ] 🍏 Workspace screen: **draw the room from room.json** (boxes from each wall/door/object transform + size) under ONE root entity; all later layers are children of it (alignment is correct by construction). Use the USDZ only if a sphere-on-object test lines up.
- [ ] 🍏 Place the root in front of me on a detected surface, walk around it
- [ ] 🍏 Pinch to scale up/down, twist to rotate
- ✅ **Checkpoint A:** my own scan is placed in front of me in AR and I can walk around it (no tagging yet)

---

## Week 2 (Dec 21–27): WORK WEEK, small blocks only
I work 5–7 hr shifts every day. **One small task per day, about 2 hours** (2 in the morning or 2 at night). Each task is small enough to finish tired. If I miss a day, Sunday is catch-up.

| Day | The ONE task (~2h) | Done when |
|---|---|---|
| Mon Dec 21 | Swift `Simulation`: hidden sources + scan path → **detector counts** (`timestamp,x,y,z,counts`, 1 Hz, Poisson, same format as the Manchester robot data; see ARCHITECTURE "Robot compatibility"); show them as colored dots | Dots appear along the path, brighter near a source; the same code reads `LUNL_radiation_data.txt` after the ROS→app frame conversion |
| Tue Dec 22 | Swift `HeatMap`: readings → grid → texture on the floor | Floor shows green→red |
| Wed Dec 23 | **Layer toggles** (room / heat map / readings) | Each switch hides/shows its layer |
| Thu Dec 24 | **First wall shielding** (heat currently leaks through walls). Then Swift `Router`: A* with cost = dose per step (cut doors out of walls, objects = obstacles). **Suggest route** button draws the trail; pulse at the hottest zone | Nothing drawn until the button is tapped; path goes through the door, around the hot spot, trail pulses at the hot zone |
| Fri Dec 25 | 🎄 OFF | — |
| Sat Dec 26 | Dose label on the route: round trip = in + time at objective + out; walk time; stay limit. Tap to change entry/objective | Floating label shows numbers; changing the objective updates them |
| Sun Dec 27 | **Catch-up only** (no new features) + **record a fallback video** of what works | Everything above works; backup clip saved |

✅ **Checkpoint B (Dec 27):** heat map + safe path with dose + toggles work on the hero room.
Optional if energized: 💻 Python check of the math (accuracy number vs hidden sources).

---

## Week 3 (Dec 28–Jan 3): AI, tags, sharing
Still one main task per day; bigger days if I have time.

| Day | Main task | Done when |
|---|---|---|
| Mon Dec 28 | **AI identify, one object:** tap a box → keyframe crop + DOE reference sheet → LLM → suggested label + context | Tapping a box shows a suggestion I can accept or reject |
| Tue Dec 29 | Manual tags: tap → pin attached to the model | Pin stays on the object when I move/rotate the model |
| Wed Dec 30 | Review: keep / edit / delete tags; save + load `tags.json` | Tags survive an app restart |
| Thu Dec 31 | Hot spot → nearest object rule + **auto-identify every detected object** (loop the Dec 28 call) + AI briefing text | After a scan, each detected object has a pending suggestion to keep/edit/delete; the briefing text appears |
| Fri Jan 1 | 🎆 OFF / catch-up · record a 2nd fallback clip | — |
| Sat Jan 2 | ~~Briefing (tabletop) mode~~ dropped Dec 17 (see PRD M9). Instead: **reopen check**: a saved scan comes back exactly as left (tags, route, custom start/objective) | Close the app, reopen the scan: everything is where I left it |
| Sun Jan 3 | **Catch-up first.** If Checkpoint C already passed: Share plan round trip (S6), else it's a slide | Phone B adds a tag, sends it back, Phone A merges it |

✅ **Checkpoint C (Jan 3):** full demo story runs end to end.

---

## Week 4 (Jan 4–7): Ship (recording moved up)
| Day | Task |
|---|---|
| **Mon Jan 4** | **Record the demo video** (follow PRD §4 demo story; include the 2-phone share round trip only if S6 got built; line up the 2nd phone ahead of time) |
| Tue Jan 5 | Slides + retakes if needed |
| Wed Jan 6 | Buffer: dry run twice, small fixes only |
| Thu Jan 7 | Demo 🎉 |

---

## If behind schedule, cut in this order
1. Stretch (X1–X8, including the replay slider X7)
2. S5 uncertainty, S3 unmeasured flags
3. AI image→pixel tagging (keep object-list tagging)
4. Doorway fit check
5. AI overview
6. Share plan (keep it as a slide instead)
**Never cut:** scan → workspace → heat map → path/dose → toggles → tags → save + reopen.

## Rules that make this hard to fail
- Each day has ONE task with a clear "done when." Finish it, then stop.
- Missed a day? Don't double up. Sunday is catch-up; if Sunday's full, drop the next item on the cut list.
- Start each session with: "read docs/CLAUDE.md, today is <date>, find my task in PLAN.md."

## Daily log
- Dec 15: Idea locked, data checked (Manchester OK), docs written.
- Dec 15 (evening): PRD v0.4 (replay slider → stretch X7, auto-identify, photoreal stretch X8). First RoomPlan scan exported in all formats: mesh = model, parametric = boxes, room.json is the source of truth. PLAN Dec 28 and Dec 31 updated to match.
