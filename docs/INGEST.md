# INGEST: showing a real robot's survey

**What it is:** Home → **Robot survey**. A real robot's readings (University of Manchester, LUNL dataset, CC BY 4.0) in a 3D room made from its own map, with a replay of the drive.

It has its own screen and files. It isn't in My rooms, because rooms there say SIMULATED and show a dose. These readings are real, and there is no dose: we don't have the calibration of the robot's detector. Everything is in **counts per second**.

## What goes in
| Input | Real robot file | What we do |
|---|---|---|
| Readings + path | `LUNL_radiation_data.txt`: time, x, y, z, counts, once a second | Time starts at 0. Robots use z for up, the app uses y: `(x, y, z)` → `(x, z, -y)`. Without the minus the room is mirrored. (The line "map its y → z" in ARCHITECTURE.md leaves the minus out.) |
| Map | `LUNL_SLAM_map.pgm` + `.yaml`: a flat picture, 5 cm per pixel | Walls, doorway and big objects are traced into `room.json` |
| Photos | none in this dataset | Tap to see a photo needs photos **and** where the camera was for each one |

`python3 tools/robot/robot_survey_convert.py` makes `RobotSurveys/LUNL/`. Another survey = another entry in `SURVEYS` at the top. We tell it where the room ends (`room_top`), because the map runs on past the doorway.

**Real:** readings, path, wall and object outlines. **Assumed:** every height. Marks on the map thinner than about 20 cm are left out.

## Accuracy: how good is the heat map on real readings?
Hide some readings, build the map from the rest, compare (`tools/robot/run_robot_accuracy.sh`). A "flat guess" says the average everywhere; the map only helps if it beats that.

| What was hidden | Map misses by | Flat guess misses by | Better by |
|---|---|---|---|
| Random 20% (easy: neighbors 1 s away are left) | 0.94 | 1.77 | 47% |
| Every 20 s stretch (still easy at the hot spot: the robot stood there for over 20 s) | 1.14 | 1.83 | 38% |
| **Everything within 0.5 m of a place (fair)** | **1.58** | **1.61** | **2%** |

Counts per second. Luck alone (a detector's count jumps around by itself) is about 0.7 of each miss.

**What it means:** the map is good where the robot drove and close to useless half a meter away from any reading. So this screen leaves floor farther than 0.5 m from a reading empty. With the hot spot's readings hidden, the map still pointed 0.70 m from it, but that is one try in one room.

**Don't quote 47% alone.** It's the easy version.

## Next drone
After the first scan: what don't we know, and what should the next drone do about it on one battery? (`NextFlight.swift`)

**What we don't know (real, from where the robot drove and how long it measured):**
| | Rule | LUNL |
|---|---|---|
| Never measured | no reading within 0.5 m | 20% |
| Quick look only | under 10 s of readings that close, so the count could be luck | 22% |
| Enough readings (the screen says "covered") | 10 s or more | 58% |
| Unidentified | a big object with no photo | 1, beside the hottest floor |

**The flight (SIMULATED):** it finds the places worth a hover, tries every combination of the 12 best, keeps the one with the highest score that gets home with 20% of the battery left, then fits in more places if there's room. Simple rules, not AI. The score counts floor fixed at the stops, not on the way. It shows what *would* be measured, never what the reading would be.

| Battery | Stops | Enough readings |
|---|---|---|
| 3 min | 3 of 18 | 58% → 69% |
| 5 min | 7 of 18 | 58% → 82% |
| 6:43 (the robot's time) | 11 of 18 | 58% → 92% |
| 10 min | all 18 | 58% → 98% |

**Assumed:** 0.09 m/s (the robot's own middle speed when moving), 10 s per hover, 20 s per photo, 25 cm of room around the drone, flying at the detector's height, objects can't be flown over. Never measured counts double a quick look. Unknown floor beside hot floor counts double.

**It doesn't check:** dose, contamination, other heights, inside objects. It can't clear a room. The 0.5 m rule comes from our accuracy test, not from physics: a strong source shows up from farther away, a small patch can be missed closer. A drone's wind can stir up loose contamination.

Say: "This floor was never measured, so we don't know." Don't say "it's safe" or "it's hot", and don't say "92% measured": it *would be*.

## Checks
`tools/tests/run_robot_selftest.sh`: numbers match the original file, the drive never crosses a wall or the object, the map is hottest where the robot read the most, the replay is right, what's unknown matches the readings, and the flight gets home in time without going through a wall.
