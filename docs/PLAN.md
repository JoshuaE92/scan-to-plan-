# PLAN: Day by day (rewritten Dec 18 → Jan 7)
Rule: **don't start a new feature until the current one runs on the phone.** Check off items and add a one-line log at the bottom each day.
📱 = needs dad's LiDAR phone · 💻 = Mac only · 🍏 = my iPhone 15 Plus

**Why rewritten (Dec 18):** Checkpoints A and B were done by Dec 17, about 10 days early. The old day-by-day plan is in git history (commit 9adc70b). Tabletop mode was dropped (PRD M9 is now "save + reopen"). New planner features (measuring, equipment fit) and the team features (sharing) moved up.

---

## Done (Dec 15–17)
- ✅ **Checkpoint A:** scan screen, keyframes + walk path, saved scan placed in AR (Workspace).
- ✅ **Checkpoint B:** simulated readings (real-robot format), heat map, wall shielding, layer toggles, Suggest route with round-trip dose label, tap to change entry/objective.
- ✅ Early from week 3: manual tags (edit, notes, saved in tags.json), "route avoids this" tags.
- ✅ Extra: drag the route, draw the route, Walkthrough experiment (walk with collision, solid look, tap a spot → the scan photo that saw it, ghost camera).

---

## Free days (Dec 18–20)
| Day | Task | Done when |
|---|---|---|
| Fri Dec 18 | 🍏 **Reopen check** (M9): close the app, reopen the scan; fix what doesn't come back | Tags, route (incl. custom start/objective) and layers are exactly as left |
| Fri Dec 18 | 🍏 Check drawing / drag handles / retrace on the phone (built Dec 16–17, Mac-tested only) | They work by eye on the phone |
| Dec 18–19 | ✅ **Measure tool**: tap two points → distance (wall, floor, ceiling, objects, equipment), in Workspace and Walkthrough. Built Dec 18 | Matches a tape measure within a few cm (check on the phone) |
| Dec 18–20 | 🍏 **Equipment fit (S4)**: catalog (Genie GS-1932, Brokk 200+) → place / move / turn / pose / delete in Workspace, life size 1:1, Walkthrough with collision, red footprint on overlaps, door fit; saved in equipment.json. Built Dec 18 (Mac-tested) | Phone: add both, reopen, they come back; a too-narrow door fails, a wide one passes |
| Dec 20 | ✅ **Walkthrough layers (W3, built Dec 18)**: heat map on the floor, route line, tag pins, small running dose number | Walking the route shows the colors under your feet |
| any day Dec 18–23 | 📱 **Props scan** on dad's phone: printed radiation symbol on a bin, a few "drums", a placard, a narrow doorway | New hero scan with keyframes; the props show up in tap-to-photo |

## Work week (Dec 21–27): one ~2 h block a day
| Day | Task | Done when |
|---|---|---|
| Mon Dec 21 | 💻 Hot spot → nearest object rule + "fact sheet" in code (Mac test) | The fact sheet lists hot spot, nearby objects, route dose, areas with no photos |
| Tue Dec 22 | 🍏 **Rundown split**: "The room" (what to watch out for, what nobody has identified, what the scan can't see), then "Your plan" (only with a route). Hazards mark themselves red and the route goes around them. Plain code, no AI | On the phone: name an object "Steel drum": it turns red, the route moves around it, and the rundown says to watch out for it |
| Wed Dec 23 | 🍏 Tap an object from the Rundown → jump there in Walkthrough with the photo and ghost camera | Every object mentioned can be checked against its evidence |
| Thu Dec 24 | 💻🍏 **Manchester real-robot data** through the same screens + `docs/INGEST.md` (map, path, readings, photos) | Real readings show as a heat map; INGEST.md written |
| Fri Dec 25 | 🎄 OFF | — |
| Sat Dec 26 | Catch-up + **record fallback video #1** | Backup clip saved |
| Sun Dec 27 | ✅ **Checkpoint C** (moved up from Jan 3): the full story runs end to end | Scan → heat map → route + dose → measure/fit → Rundown → check in Walkthrough |

## Make it a team tool (Dec 28–Jan 2)
| Day | Task | Done when |
|---|---|---|
| Mon Dec 28 | 🍏 **First AI call**: identify one object from its best photo; keep / rename / reject. API key kept out of git | Tapping a box shows a real suggestion |
| Tue Dec 29 | 🍏 **Ask** (PRD S2): type a question or tap a ready-made one, the AI answers from the scan's facts, and what it mentions lights up on the model | "What should we check first?" lights up the right object; a question the scan can't answer gets "The scan doesn't tell us" |
| Wed Dec 30–Thu Dec 31 | 🍏📱 **Share plan round trip (S6)**: 2nd phone adds notes/tags, sends back, merge; each note shows who wrote it | Phone B adds a tag, Phone A merges it |
| Fri Jan 1 | 🎆 OFF | — |
| Sat Jan 2 | Buffer (detector or map uncertainty only if everything else is done). **Feature freeze** in the evening + fallback video #2 | — |

## Ship (Jan 3–7)
| Day | Task |
|---|---|
| **Sun Jan 3** | **Record the demo video** (PRD §4 story; 2-phone share only if S6 works) |
| Mon Jan 4 | Slides |
| Tue Jan 5–Wed Jan 6 | Buffer: retakes, dry runs, small fixes only |
| Thu Jan 7 | Demo 🎉 |

---

## If behind schedule, cut in this order
1. Stretch (detector, X1–X8, replay slider X7)
2. S5 uncertainty, S3 unmeasured flags
3. Walkthrough layers (keep Walkthrough as is)
4. Share plan (keep it as a slide instead)
5. Equipment fit (keep the measure tool)
6. Ask (keep the Rundown and one-object identify). Talking to it is cut before typing
**Never cut:** scan → workspace → heat map → path/dose → toggles → tags → save + reopen.

## Test later (when we focus on testing)
- **Routes, every way they can go wrong** (Joshua, Dec 22: hard to judge by eye, since there are many ways around things). List each case and what the right answer is: hazard on the route, in a doorway, on the start, on the objective, no way around, two hazards side by side, a drawn route, a dragged route, Suggest new route, reopening a scan. Check as many as possible with a Mac test on small made-up rooms where the right answer is obvious, then a short phone list for the rest.

## Rules that make this hard to fail
- Each day has ONE task with a clear "done when." Finish it, then stop.
- Missed a day? Don't double up. Use the catch-up day; if it's full, drop the next item on the cut list.
- Start each session with: "read CLAUDE.md, today is <date>, find my task in PLAN.md."

## Daily log
- Dec 15: Idea locked, data checked (Manchester OK), docs written.
- Dec 15 (evening): PRD v0.4 (replay slider → stretch X7, auto-identify, photoreal stretch X8). First RoomPlan scan exported in all formats: mesh = model, parametric = boxes, room.json is the source of truth. PLAN Dec 28 and Dec 31 updated to match.
- Dec 15–16: Readings, heat map, shielding, router, Suggest route, tags, avoid zones, drag + draw route (Checkpoint B by eye).
- Dec 17: Walkthrough experiment (walk, collision, solid look, tap-to-photo, ghost camera). Tabletop mode dropped. Research: splats/point clouds (later), real-robot data inputs, detector vs LLM (IDEAS.md).
- Dec 18: Plan rewritten (C moved to Dec 27; measure, equipment fit, sharing moved up).
- Dec 22: Dec 23's Review scan swapped for **Ask** (PRD S2). The Rundown stays plain code, no AI. AI moved to Dec 28–29, after Checkpoint C: get the app's own flow right first, then add AI where it helps. Manchester data moved up, sharing moved back. Rundown split into "The room" and "Your plan", with watch-outs (needs the phone test).
