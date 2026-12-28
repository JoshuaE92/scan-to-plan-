# PLAN: Milestones (rewritten Dec 22 → Jan 7)
Rule: **don't start a new feature until the current one runs on the phone.** Check off items and add a line to the log when something is finished.
📱 = needs dad's LiDAR phone · 💻 = Mac only · 🍏 = my iPhone 15 Plus

**Why milestones (Joshua, Dec 22):** the daily plan kept going out of date, because work goes faster than planned or the idea changes. So: features in order, a checkpoint at the end of each milestone, and only a few fixed dates. Finish early = start the next one.

**Fixed dates:** Jan 2 evening = feature freeze · Jan 3 = record the demo video · Jan 7 = demo. Off: Dec 25, Jan 1.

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

## Milestone 1: the full story works (Checkpoint C, aim for Dec 27)
In order:
- [x] 💻 Hot spot → nearest object rule + fact sheet in code
- [x] 🍏 **Rundown split**: "The room", then "Your plan". Hazards mark themselves red and the route goes around them. Plain code, no AI
- [x] 🍏 **Finish + reopen** (S6 step 1, Joshua Dec 22: do this first): the team agrees on what's marked, taps Finish (top left; a route is optional, Dec 24), and the plan is closed. Reopen it to re-examine or train; changing it makes version 2 and never touches the original. *Done when:* a finished plan reopens exactly as agreed after an app restart, and a change becomes version 2. **Works on the phone (Joshua, Dec 24):** Edit, Versions, Restore, Make a copy, Rename, one My rooms list with 3D pictures
- [ ] 📱🍏 **New scan → Workspace** (Dec 24): saving a scan also puts it in the Workspace, with an Open in Workspace button. No export and import on the same phone. *Done when:* a fresh scan on dad's phone opens with its photos and heat map
- [ ] 🍏 Tap an object from the Rundown → jump there in Walkthrough with the photo and ghost camera. *Done when:* every object mentioned can be checked against its evidence
- [ ] 💻🍏 **Manchester real-robot data** through the same screens + `docs/INGEST.md` (map, path, readings, photos). *Done when:* real readings show as a heat map

✅ **Checkpoint C:** scan → heat map → route + dose → measure/fit → Rundown → check in Walkthrough, start to end without a problem. Then **record fallback video #1**.

## Milestone 2: AI and teamwork (aim for Jan 2)
In order:
- [ ] 🍏💻 **Live shared workspace** (S6 step 3, like Figma for a site; moved first, Joshua Dec 24: it's the main collaboration feature): two devices in the same room, each with its own view. One starts it, the other joins and gets the room by itself. First see who is where and live tags with names, then "look here", then routes. Second device = the Mac (the iPhone app runs there), so it doesn't need dad's phone. *Done when:* both people see each other move, and a tag added on one appears on the other **Built Dec 24. The Mac joined a test host and showed the room, the person and their tag; then the old connection tool froze, so the connection was rewritten. Joshua tried it on two devices after that: works. Teammates are now floating robots with a beam and a dot where they look (Joshua: looks good). Everything in the plan is live now, with who did what (not tried on two devices yet):** Work together (host), Join (guest, the host has to say yes), the room and photos arrive by themselves, names and positions, live tags. equipment, route, notes with their author, measuring, what everyone is doing, Who did what (history)
- [x] 🍏 **First AI call**: identify one object from its best photo; keep / rename / reject. API key kept out of git. *Done when:* tapping a box shows a real suggestion. **Done Dec 28, differently:** Qwen on the Mac names every object by itself and flags possible hazards, so there is no API key.
- [x] 🍏 **Ask** (PRD S2): type a question or tap a ready-made one, the AI answers from the scan's facts, and what it mentions lights up. *Done when:* "What should we check first?" lights up the right object, and a question the scan can't answer gets "The scan doesn't tell us". **Done Dec 28:** typed and spoken questions, tried on the iPhone.
  - [x] 💻 **Any room, not just ours** (Dec 25): `tools/tests/run_rooms_selftest.sh` makes random rooms (empty, closet, L-shape, corridor, apartment, hall...), asks every question in each and checks the answers with separate math. 3 questions that need no radiation: what the scan found, nearest way out, how big. Seven of the rooms opened in the iPhone simulator. **Not checked: a fresh scan of a new room on the LiDAR phone**
  - [x] 🍏 Part 1, no AI: tap the robot, pick one of 8 questions, they act out the answer. (iPhone simulator only: **not on the phone yet**)
  - [ ] 🍏 Part 2: type or say it in your own words; the AI only picks the question from the list
- [ ] 🍏 **Training mode** (PRD S7, Joshua Dec 24): a finished room talks you through itself, asks you questions, and you can ask back. Needs Ask first. **Place in the order not decided**: the milestone was already full. *Done when:* a finished room asks at least 3 questions from its own facts and says whether each answer is right
  - [ ] 🍏 **Trainings made from a finished plan** (Joshua, Dec 26): keep a "Get the source out" plan, Finish, **Turn into a training**. It gets its own card under **Training** on the home screen and a page that says what it's based on. You make your own plan, play it, then compare it with the saved one. Works in the simulator, look approved by Joshua. *Done when:* the whole story works on the phone. Next ideas: a twist (stronger source, one person short), then walk your own plan with "Practice a job"
  - [x] 🍏 Part 1, **Practice a job** (Dec 26): in Walk inside, the robot gives a job and a survey map, the map goes away and a clicking meter is all you have, then it asks where the radiation was highest and reviews your path and dose. (iPhone simulator only: **not on the phone yet**, so clicks, buzzing and smoothness are unchecked)
  - [ ] 🍏 Part 2, ideas to pick from: a surprise alarm during the job, turning the phone to look around, the review on the table in Workspace
- [ ] 🍏 **Plan file + report** (S6 step 2): share a finished plan as a file that opens in the app (model + all edits), and a report (path, SIMULATED dose, hazards, tags and who added them). *Done when:* a second phone opens the file and sees the same plan
- [ ] 💻🍏 **Play the plan** (PRD S8, Joshua Dec 24), built in parallel on its own branch, piece by piece. **Place in the order not decided.** *Done when:* on the phone, a crew too small for the job turns red with a reason, and adding a person fixes it
  - [x] 💻 Engine: plan in → timeline out (who is where, dose, swaps, what failed). `tools/tests/run_crew_selftest.sh`, 25 checks
  - [x] 💻 Job planner: tries the ways to do a job with the materials you have (lead sheet, long tool), one worker. `tools/tests/run_job_selftest.sh`, 18 checks. Not in the app yet
  - [x] 💻 Get the source into the container: one person or a crew that hands over, the radiation moves with them, says where it breaks and the fewest people needed. Made-up test hospital in `data/mini_hospital/` (same layout as a scan). `tools/tests/run_retrieval_selftest.sh`, 109 checks, including what an outside critic found (Dec 25). Try it on the Mac: `tools/hospital/hospital_preview.py`. Not in the app yet
  - [x] 💻 Make it look good in 3D on the Mac: the hospital, people who walk, the pole, the radiation moving on the floor, seen from above, following, or standing inside. `tools/hospital/run_plan_viewer.sh`. Reviewed Dec 25 by an engineer agent and a DOE-expert agent (AI, not real experts). Joshua checked it Dec 25: good, but the pole went through the bed. Fixed: they lift it over low furniture and go around tall
  - [x] 💻 "Will the equipment fit?" engine: the Genie and the Brokk drive from the entrance to a spot, or it says why not (door, thing in the way, turn). `tools/tests/run_trip_selftest.sh`, 44 checks
  - [ ] 💻 A team that goes in together; people swap only when someone runs out of time
  - [ ] 🍏 In Workspace: Plan, then **Source** (Get the source out). Tap where the container goes, press Play; one card at a time; pauses where the plan breaks, says why and offers up to 3 fixes (1 to 4 people). The crew looks like the live workspace's little robots but stands for people. Uses its own made-up strong source, labeled SIMULATED. Built and checked in the iPhone simulator Dec 25; **Use this plan** saves it with the room (job.json), it survives a restart, and it says when the room changed since. They go around placed equipment. Reviewed Dec 25 by an engineer agent and a DOE-expert agent (AI, not real experts); their must-fix list is done. For filming: Release build, upright, way in far from the source. **Not on the phone or in AR yet**
  - [ ] 🍏 **Plan menu in two parts** (Joshua, Dec 27): **Route** = a quick dose check of one path, **Source** = plan the whole job (Get the source out, saved plans, training). Built and checked in the iPhone simulator; not on the phone yet
  - [ ] 🍏 **A route is two taps** (Joshua, Dec 27): start, then end, then the dose. Replaces Suggest route, New route, Set start and Set work spot. Job plans no longer take their door from the last route. Built and checked in the iPhone simulator; not on the phone yet
  - [ ] 🍏 **Saved plans** (Joshua, Dec 27): a room holds several job plans, to save, list and play again. Built and checked in the iPhone simulator; not on the phone yet. Next: draw the whole plan on the model, then compare two side by side
  - [ ] 🍏 One of the crew waits at the way in, looks at you, opens the plan when tapped, and gets "Ready!" before a plan plays. Built and checked in the iPhone simulator Dec 25; not on the phone yet
  - [ ] 🍏 **Tell the crew the plan** (PRD S9): typing first, then the microphone
  - [x] 🍏 Choose where the crew waits (with 2 or more people): tap the floor or **Suggest a spot**. Shows how much of their dose comes from waiting; the walk to the spot counts too; "Wait in a better spot" is offered as a fix. (iPhone simulator only: **not on the phone yet**)
  - [x] 🍏 **What if...?** in Get the source out: one change next to your own plan, then watch it. (iPhone simulator only: **not on the phone yet**)
  - [ ] 🍏 **The robot gives the briefing** (PRD S10). Done in the simulator: all six briefing moves, flying in and out, the idles on the menu. Next: check it in AR on the phone
  - [x] 🍏 "Can it get in?" on a placed machine in Workspace: it drives from a door to its spot and back out, or waits outside and the card says why and offers a door that works. Tap a ring to pick another door. (iPhone simulator only: **not on the phone yet**)
  - [x] 🍏 Less on screen: unconfirmed names are gray dots, a machine shows its name and one line (sizes under More), the route is three numbers, small print is one tap away. SIMULATED and "not a clearance" always stay. (iPhone simulator only: **not on the phone yet**)
  - [x] 🍏 The same playback in Walkthrough (**Watch the plan**): you stand in the room, your view follows the worker until you look around, and you take dose from the carried source too. (iPhone simulator only: **not on the phone yet**)
  - [ ] 🍏 **Present** in Walkthrough (PRD S7, part 1): the room shows itself, every tag note is a stop. Works in the simulator, look still to be judged. Next: questions to the trainee
  - [x] 🍏 Walkthrough: alarm (buzz + red edge) on too hot floor and at the dose limit, and how long until the limit if you stay. (Simulator only: **the buzz itself can only be felt on the phone**)
  - [x] 🍏 The first time a room opens, Poppy turns into a drone and flies the way the scan went; the room builds up where the scan camera looked. Again from the ••• menu. (iPhone simulator only: **not on the phone yet**)
- [ ] 🍏 **Stress test and fixes** (Dec 25): three testers (one breaks it, one questions it, one has never seen it) went through the app, and everything they found was fixed. Done in the simulator and in the self-tests. *Done when:* the same tour works on the phone in AR
- [ ] Only if everything above is done: detector or map uncertainty

✅ **Checkpoint D:** the whole demo works on the phone with these in it. **Feature freeze Jan 2 in the evening**, then fallback video #2.

## Milestone 3: ship (Jan 3–7)
- [ ] **Jan 3: record the demo video** (PRD §4 story; 2-phone part only if the live workspace works)
- [ ] Slides
- [ ] Retakes, dry runs, small fixes only
- [ ] **Jan 7: demo** 🎉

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
- ONE feature at a time, each with a clear "done when." Finish it, then take the next one in the milestone.
- Milestone running late? Don't move the fixed dates. Drop the next item on the cut list.
- Start each session with: "read CLAUDE.md, today is <date>, find the next open item in PLAN.md."

## Log
- Dec 15: Idea locked, data checked (Manchester OK), docs written.
- Dec 15 (evening): PRD v0.4 (replay slider → stretch X7, auto-identify, photoreal stretch X8). First RoomPlan scan exported in all formats: mesh = model, parametric = boxes, room.json is the source of truth. PLAN Dec 28 and Dec 31 updated to match.
- Dec 15–16: Readings, heat map, shielding, router, Suggest route, tags, avoid zones, drag + draw route (Checkpoint B by eye).
- Dec 17: Walkthrough experiment (walk, collision, solid look, tap-to-photo, ghost camera). Tabletop mode dropped. Research: splats/point clouds (later), real-robot data inputs, detector vs LLM (IDEAS.md).
- Dec 18: Plan rewritten (C moved to Dec 27; measure, equipment fit, sharing moved up).
- Dec 22: Dec 23's Review scan swapped for **Ask** (PRD S2). The Rundown stays plain code, no AI. AI moved to Dec 28–29, after Checkpoint C: get the app's own flow right first, then add AI where it helps. Manchester data moved up, sharing moved back. Rundown split into "The room" and "Your plan", with watch-outs (needs the phone test).
- Dec 22 (evening): Plan changed from days to milestones. Tried radiation you walk through in Walkthrough (see-through curtain, rolling sheets, solid wavy lines) and dropped it: disorienting, then messy. The floor heat map stays.
- Dec 22 (night): Collab decided. Not two phones on one model in the same spot, but a shared workspace: the drone's scan opens for the team, they look together, agree on the path, finish and close it, reopen it later to re-examine or train. "Share plan round trip" became Finish + reopen → plan file + report → live workspace.
- Dec 24: Finish no longer needs a route and moved from the Route panel to the top left. The Workspace list is split into In progress and Finished. Saving a scan now also saves it for the Workspace. Training mode written down (PRD S7). None of it tried on the phone yet.
- Dec 24 (night): One way to work with rooms, after looking at Figma and Google Drive. Autosave keeps your work, Finish keeps a version forever, Edit starts the next one, Restore goes back (unfinished work is kept first), Make a copy is for a different plan. Home has one My rooms list; the original app's Saved Rooms moved to Settings.
- Dec 24 (late): Live workspace built: device to device, encrypted, no server. The host's order decides when two people change the same tag. On a device without AR (the Mac) the model stands in an empty space you turn with the mouse. A self-test connects one host and two guests for real on the Mac. The app itself hasn't been tried on two devices yet.
- Dec 24 (night): Mac registered; the app runs on it from Xcode. Joining showed the house, the teammate and their tag, then the app froze inside Apple's old connection tool (Multipeer). Rewrote the connection with the Network framework. The Mac's firewall asks once before the Mac can host.
- Dec 24 (late night): Live workspace works on two devices (Joshua). Movement was choppy, so teammates are now shown 0.15 s late and glide. The ball became a small floating robot; a faint beam, always on, ends in a dot on what they look at. "Look here" (making the beam stand out on purpose) is still only an idea.
- Dec 24 (late night): Went through everything a person can do in a room. Equipment, the route and measuring weren't live, notes overwrote each other, two people could get the same color or name. All fixed. Borrowed from Google Docs (who edited this, notes one under the other, history) and Figma (names and colors on what people do). A color always comes with a name (W3C: color alone isn't enough).
- Dec 24 (midnight): Tapping a tag kept opening the photo of the chair next to it: every pin had an 80 cm invisible ball and the closest one won. Now a tap picks the pin whose label or ball is under your finger, asks if several overlap, and always opens the tag's card (the photo is a button there). Works in Walkthrough too. Not tried on the phone yet.
- Dec 25: Live workspace: automatic reconnect. A guest whose connection drops is back by itself without Let in, and what they did just before or during the break still arrives. Self-test cuts and silences real connections on the Mac. Not tried on two devices yet.
- Dec 25 (night): Fixed what the three testers found. **Numbers:** whoever places the container is counted, walk included. Everything is in µSv with one example limit (1,000 µSv = 100 mrem) and the words low, raised or high. The alarm goes off at a fixed level (1,000 µSv/h), not at a floor color. Routes and plans start at a door a person can get through, and go around placed machines. New what-if: the walls stop nothing. **Damaged files:** Home opens anyway, the room says what couldn't be read, and a damaged tags file is kept as tags_damaged.json. **Live workspace:** both screens show a join code, nobody can sign as someone else. **Screens:** own Help page, floor colors shown in Layers, upright only, readable with the largest text. In Walkthrough the plan was a blank wall from some spots: now you're put where you can see the crew. Known: on an overloaded Mac the live self-test can lose the line for a while (also before these changes), so run_tests.sh runs it last, by itself. Not tried on the phone yet.
