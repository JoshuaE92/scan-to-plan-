# Real robot radiation-mapping datasets (for the robot-dog hazard-map app)

Checked 2026-12-15. "Seen" = I opened the page or its figshare API record. **UNCONFIRMED** = I could not open it.
Note: I could see file names and sizes, but I could NOT download the actual files (the download host was blocked from my sandbox). So the exact column header names, the row counts, and the .yaml values are **UNCONFIRMED**. Open the files on the Mac first thing.

---

## 1. Manchester LUNL Gamma Radiation Dataset + SLAM Map (real, ground robot, 1 source)

- **Files (seen):** `LUNL_radiation_data.txt` (25,948 bytes), `LUNL_SLAM_map.pgm` (347,561 bytes), `LUNL_SLAM_map.yaml` (140 bytes). https://api.figshare.com/v2/articles/14152268
- **License:** CC BY 4.0. DOI 10.48420/14152268.v1. https://api.figshare.com/v2/articles/14152268
- **.txt format:** comma-separated with a header row. It holds a Unix timestamp, the robot's x, y, z in metres (z is about constant, so only x and y matter), and gamma **counts per second** over a window of about 1 s. https://figshare.manchester.ac.uk/articles/dataset/LUNL_Gamma_Radiation_Dataset_and_SLAM_Map/14152268
- **Map:** a 3-value occupancy .pgm (occupied / free / unknown) made by ROS SLAM. The .yaml converts pixels to metres. https://figshare.manchester.ac.uk/articles/dataset/LUNL_Gamma_Radiation_Dataset_and_SLAM_Map/14152268 Resolution is 5 cm (from the paper). https://www.nature.com/articles/s41598-021-93474-4 The actual origin values in the .yaml are **UNCONFIRMED**.
- **Size of data:** about 400 readings at 1 Hz, from a survey under 7 minutes. https://www.ncbi.nlm.nih.gov/pmc/articles/PMC8263731/
- **Robot/detector:** Clearpath Jackal with 2 SICK lidars and a CeBr3 scintillator. The detector was not calibrated, so you get **cps, not dose** (no µSv/h). https://www.nature.com/articles/s41598-021-93474-4
- **Source (answer key):** one 13 MBq Cf-252 source in a 0.93 m water tank with steel walls, set against one wall of the tank. The paper gives **no x,y coordinates** for it. The field falls off within about 0.4–0.6 m of the tank. https://www.ncbi.nlm.nih.gov/pmc/articles/PMC8263731/
- **Extra "answer key" files in the same collection (seen):** https://api.figshare.com/v2/collections/5323571/articles
  - `MCNP_LUNL_gamma_xyplane.txt` (~1.12 MB). This is a **simulated** gamma-flux field: CSV with x, y, z (in **cm**), flux, and error, at robot-sensor height. The page does not say where its origin is relative to the SLAM map. https://api.figshare.com/v2/articles/14152559
  - `LUNL_2DRad_GPR.txt` (~3.75 MB). The authors' finished hazard map: CSV with x, y (m), mean counts, and variance / upper / lower bounds on the SLAM free-space grid. https://api.figshare.com/v2/articles/14152550
  - `GPR_Analysis_LUNL.py` (5,945 bytes). The Python script uses GPy, a Matérn 3/2 kernel, and a Poisson likelihood. https://api.figshare.com/v2/articles/14152058 , https://www.nature.com/articles/s41598-021-93474-4
- **3D scan / photos / video:** none in the dataset. The paper only has photos of the robot. https://www.ncbi.nlm.nih.gov/pmc/articles/PMC8263731/
- **Paper:** West et al., "Use of Gaussian process regression for radiation mapping of a nuclear reactor with a mobile robot," Sci. Rep. 2021. Its data statement points to figshare DOI 10.48420/c.5323571. https://www.ncbi.nlm.nih.gov/pmc/articles/PMC8263731/

## 2. Manchester JSI TRIGA Gamma Radiation Dataset + SLAM Map (real, reactor hall, many sources)

- **Files (seen):** `JSI_radiation_data.txt` (354,384 bytes), `JSI_SLAM_map.pgm` (630,228 bytes), `JSI_SLAM_map.yaml` (140 bytes). CC BY 4.0, DOI 10.48420/14152163.v1. https://api.figshare.com/v2/articles/14152163
- **Format:** same as LUNL: CSV with header, timestamp, x/y/z in m, and cps from CeBr3. Collected 31/01/2020. https://figshare.manchester.ac.uk/articles/dataset/JSI_Gamma_Radiation_Dataset_and_SLAM_Map/14152163
- **Readings:** the paper gives no count. The survey took under 1.5 h at 1 Hz, so my guess is a few thousand rows. Going by file size (~14× LUNL), maybe ~5,000. **UNCONFIRMED.** https://www.nature.com/articles/s41598-021-93474-4
- **Map resolution:** 0.05 m. https://www.nature.com/articles/s41598-021-93474-4
- **Sources (partial answer key):** the hall has many extended sources: an open beam port B (reactor at 1 kW), irradiated port plugs, and a neutron source behind paraffin. The robot also found 2 sources nobody knew about: a radionuclide storage container and an irradiated heavy-water canister. **No activities or isotopes are given.** The paper gives approximate hot spots near beam port B at about (x = −7.5 m, y = 2.5 m) and in the D/E area at about (−8.0, −5.0). https://www.nature.com/articles/s41598-021-93474-4 Whether those coordinates are in the same frame as the SLAM map is probably yes but **UNCONFIRMED**.
- **Reference hazard map (seen):** `JSI_2DRad_GPR.txt` (~15.6 MB), with the same columns as the LUNL GPR file. https://api.figshare.com/v2/articles/14152418 A GPR script for JSI also exists (article 14152061). https://api.figshare.com/v2/collections/5323571/articles
- **Photos:** the paper's Fig. 6 shows photos of the source areas. No 3D scan. https://www.ncbi.nlm.nih.gov/pmc/articles/PMC8263731/

## 3. Manchester "Radiation Exposure Reduction During Autonomous Exploration" (SIMULATED, but about low-dose routes)

- **Files (seen):** `rad_disabled.zip` (2.1 MB), `rad_enabled.zip` (2.3 MB), `slam_map.pgm` (3.9 MB), `slam_map.yaml` (136 B). CC BY 4.0, 2022. https://api.figshare.com/v2/articles/18782165
- 20 exploration runs with radiation avoidance ON and 20 with it OFF, with **5 simulated gamma sources** in Gazebo. The data is CSV dumps of ROS messages (timestamp, pose x/y/z, quaternion). Source positions are **not** given in the record. https://api.figshare.com/v2/articles/18782165
- Useful as a "dose-aware path vs normal path" comparison, but it is not real data.

## 4. TU Darmstadt "Hector EnRicH 2023 Radiation Mapping Dataset" (real, has BOTH 3D point cloud + dose rate)

- One zip, **3.81 GB**, CC BY 4.0. It holds processed onboard data from a Telemax robot: **dose rate, 3D point clouds, camera, localization, map**. It was recorded at the decommissioned Zwentendorf nuclear plant (Austria), in an area of about 30 × 25 m with several rooms. https://tudatalib.ulb.tu-darmstadt.de/items/74a1fc27-49c8-42f1-9b22-dcbfc19b606b/full
- **Sources:** 5 hidden sources, about 0.7 GBq each. The page says "Cobalt-70", which is probably a typo for Co-60. Dose is about 230 µSv/h at 1 m. **Positions are not given** on the dataset page. https://tudatalib.ulb.tu-darmstadt.de/items/74a1fc27-49c8-42f1-9b22-dcbfc19b606b/full Whether the SSRR 2023 paper gives them is **UNCONFIRMED** (I couldn't open the paper).
- **Format:** a ROS1 bag (`telemax_run2_processed_straight_init.bag`), with topics `/dose_rate`, `/map` (OccupancyGrid), and `/pointcloud_accumulated` (PointCloud2). https://www.github.com/tu-darmstadt-ros-pkg/hector_radiation_mapping
- **Mac without ROS:** the pure-Python `rosbags` library (pip, Python ≥3.10, Apache-2.0) reads ROS1 bags with no ROS install. https://pypi.org/project/rosbags/ The `/dose_rate` message type is custom ("configurable"), so decoding it may take some work. https://www.github.com/tu-darmstadt-ros-pkg/hector_radiation_mapping
- It is the only public dataset I found with **both a 3D scan and radiation readings** from a robot. The Manchester "GPR of 3D radiation data" record may be another, but its page would not load: **UNCONFIRMED**. https://research.manchester.ac.uk/en/datasets/gaussian-process-regression-of-3d-radiation-data-gathered-robotic/

## Other options (weaker fit)

- **ORNL urban detection dataset:** **simulated** drive-bys of a NaI detector down city streets. It has answer-key CSVs (`answerKey_training.csv`), but it is 13 GB through Globus, has no floor map, and the data is list-mode (event time + energy). Not a fit for indoor robot routing. https://pmc.ncbi.nlm.nih.gov/articles/PMC7536201
- **Bristol fixed-wing VTOL UAV gamma survey (2023):** outdoor airborne data in CSV/JSON at 10/2 Hz, CC BY 4.0. No source answer key is listed. https://data.mendeley.com/datasets/f86wbrt33r
- **Bristol UAV 3D radiation mapping (Martin 2016):** CC BY 4.0, but the file list was empty on the page. https://data.mendeley.com/datasets/d2wgbhsx4k/1
- **Bristol robot-arm radiation + laser profiling, and "source localisation via projective linear reconstruction":** tabletop CSV data, not a floor map. No license and no file list visible. https://data.mendeley.com/datasets/gts8x9f84r/1 , https://data.mendeley.com/datasets/5w5tr7xdrr
- **Fukushima JAEA/NRA airborne monitoring:** large-area outdoor dose maps. Not indoor and no robot path. https://emdb.jaea.go.jp/emdb_old/en/utilization.html
- **IEEE DataPort IoT survey meter:** requires a login and is not a robot map. https://ieee-dataport.org/node/11706
- **Berkeley LAMP (3D gamma + lidar):** papers only. I found no public data download. https://arxiv.org/pdf/1901.05038

---

## Easiest single pick for plain Python on a Mac: **Manchester LUNL** (plus its MCNP + GPR files)

Why: it is tiny (26 KB of readings), it is plain CSV (`pandas.read_csv`), the map is a .pgm image that Pillow or numpy can open, and the .yaml is 140 bytes. No ROS, no GPU, and it loads in minutes. It is also the only real dataset where the authors publish a **simulated "true" field (MCNP)** and their **own finished hazard map (GPR)**, which you can check your results against. https://api.figshare.com/v2/collections/5323571/articles
Catch: the answer key is a field, not a coordinate. You have to place the source yourself, from the MCNP peak or the hottest readings.

## Ranked shortlist (best 3)

1. **LUNL (Manchester).** Easiest to load, with an MCNP field and a GPR map to compare against.
   *Biggest risk:* there is only one source and about 400 readings, so the "lowest-dose route" demo is boring (just avoid one corner). Also, the MCNP grid is in cm and has no stated alignment to the SLAM map, so you may have to line it up by hand.
2. **JSI TRIGA (Manchester).** Same easy format, plus a big real reactor hall with several hot spots, so routing around them is interesting.
   *Biggest risk:* there is no proper answer key. You get only 2 approximate hot-spot coordinates from the paper, with no activities, and some sources are spread out. "Correct" is fuzzy, so you would compare against their GPR map instead.
3. **Hector EnRicH 2023 (TU Darmstadt).** Real data with a 3D point cloud, dose rate in µSv/h, 5 known-activity sources, and several rooms. It is the most impressive for a demo.
   *Biggest risk:* a 3.81 GB ROS bag with a custom dose message type, and the source positions are not published on the dataset page. Getting it loaded in 1 week is doable with `rosbags` but could eat most of the week.
