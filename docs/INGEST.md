# INGEST: showing a real robot's survey

**What it is:** Home → **Robot survey**. A real robot's readings (University of Manchester, LUNL dataset, CC BY 4.0) in a 3D room made from its own map, with a replay of the drive.

It has its own screen and files. It isn't in My rooms, because rooms there say SIMULATED and show a dose. These readings are real, and there is no dose: we don't have the calibration of the robot's detector. Everything is in **counts per second**.

## What goes in
| Input | Real robot file | What we do |
|---|---|---|
| Readings + path | `LUNL_radiation_data.txt`: time, x, y, z, counts, once a second | Time starts at 0. Robots use z for up, the app uses y: `(x, y, z)` → `(x, z, -y)`. Without the minus the room is mirrored. (The line "map its y → z" in ARCHITECTURE.md leaves the minus out.) |
| Map | `LUNL_SLAM_map.pgm` + `.yaml`: a flat picture, 5 cm per pixel | Walls, doorway and big objects are traced into `room.json` |
| Photos | none in this dataset | Tap to see a photo needs photos **and** where the camera was for each one |

`python3 tools/robot_survey_convert.py` makes `RobotSurveys/LUNL/`. Another survey = another entry in `SURVEYS` at the top. We tell it where the room ends (`room_top`), because the map runs on past the doorway.

**Real:** readings, path, wall and object outlines. **Assumed:** every height. Marks on the map thinner than about 20 cm are left out.

## Accuracy: how good is the heat map on real readings?
Hide some readings, build the map from the rest, compare (`tools/run_robot_accuracy.sh`). A "flat guess" says the average everywhere; the map only helps if it beats that.

| What was hidden | Map misses by | Flat guess misses by | Better by |
|---|---|---|---|
| Random 20% (easy: neighbors 1 s away are left) | 0.94 | 1.77 | 47% |
| Every 20 s stretch (still easy at the hot spot: the robot stood there for over 20 s) | 1.14 | 1.83 | 38% |
| **Everything within 0.5 m of a place (fair)** | **1.58** | **1.61** | **2%** |

Counts per second. Luck alone (a detector's count jumps around by itself) is about 0.7 of each miss.

**What it means:** the map is good where the robot drove and close to useless half a meter away from any reading. So this screen leaves floor farther than 0.5 m from a reading empty. With the hot spot's readings hidden, the map still pointed 0.70 m from it, but that is one try in one room.

**Don't quote 47% alone.** It's the easy version.

## What we missed
The **What we missed** button on the same screen marks the floor no reading was within 0.5 m of (the same rule as above) and plans where to send the robot back. PRD S5.

- **Real:** the gaps. They come from where the robot drove. In LUNL it checked 80% of the open floor.
- **Simulated:** the trip back. It shows which floor *would* get checked (80% → 96%, 5 stops), never what the reading would be. We have no robot to send.
- **Assumed:** the robot needs 25 cm around its middle. Gaps smaller than 0.25 m² don't get a stop, they just stay marked.
- **Order:** gaps beside hot floor first, then the biggest. In LUNL no gap that gets a stop is beside hot floor, so it's by size.

Say: "This floor was never checked, so we don't know." Don't say "it's safe" or "it's hot".

## Checks
`tools/run_robot_selftest.sh`: numbers match the original file, the drive never crosses a wall or the object, the map is hottest where the robot read the most, the replay is right, the gaps match the readings, and the trip back never goes through a wall.
