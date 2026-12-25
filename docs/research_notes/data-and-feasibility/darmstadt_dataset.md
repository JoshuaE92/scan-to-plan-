# Hector EnRicH 2023 Radiation Mapping Dataset (TU Darmstadt): notes

Checked 2026-12-15. "UNCONFIRMED" means I could not see it on a real page.
Access note: the TUdatalib site has bot protection (Anubis), so direct loads failed. I read its metadata page through a cached copy. I could NOT open the 3.81 GB zip, so the file list *inside* it is not verified.

## Key links
- B2FIND record: https://b2find.eudat.eu/dataset/36e3684a-2541-5604-8f49-0232e74af5ce
- Real landing page (TUdatalib): https://tudatalib.ulb.tu-darmstadt.de/handle/tudatalib/3974
- Full metadata view: https://tudatalib.ulb.tu-darmstadt.de/items/74a1fc27-49c8-42f1-9b22-dcbfc19b606b/full
- Code (MIT license): https://github.com/tu-darmstadt-ros-pkg/hector_radiation_mapping
- Paper (SSRR 2023, paywalled): https://ieeexplore.ieee.org/abstract/document/10499940 (DOI 10.1109/SSRR59696.2023.10499940)

## Basic facts
- Title "Hector Enrich 2023 Radiation Mapping Dataset", v1.0, issued 2023-10-17. Authors Kevin Daun, Jonas Süß, Martin Volz, Oskar von Stryk. Funded by BMBF project KIARA (13N16274). https://tudatalib.ulb.tu-darmstadt.de/items/74a1fc27-49c8-42f1-9b22-dcbfc19b606b/full
- The description has only 3 sentences. It says the data is "processed robot onboard data (dose rate, 3D pointclouds, camera, localization, map)" from the KIARA Telemax robot. The scenario is a simulated radiation accident covering about 30 m x 25 m over several rooms. https://b2find.eudat.eu/dataset/36e3684a-2541-5604-8f49-0232e74af5ce
- Event: EnRicH 2023 (the European Robotics Hackathon, 4th edition), Zwentendorf nuclear plant, Austria, June 12-16, 2023. Team Hector won the "Radiation Measuring & Mapping" award. https://emergencity.de/news/darmstadt-rescue-robots-at-the-international-top , https://www.fkie.fraunhofer.de/en/press-releases/enrich2023-review.html
- Two robots took part: Scout (wheeled scout) and Telemax (tracked, examines sources). The dataset is from Telemax. https://www.informatik.tu-darmstadt.de/sim/sim_start/news_details_284288.en.jsp

## 1. Files offered
- ONE file: `hector_enrich_2023_radiation_mapping_dataset.zip`, 3.81 GB, ZIP. https://tudatalib.ulb.tu-darmstadt.de/items/74a1fc27-49c8-42f1-9b22-dcbfc19b606b/full
- The GitHub README says the test data is "a processed ROS bag file", played with `rosbag play telemax_run2_processed_straight_init.bag`. So the zip almost certainly holds a **ROS1 (Noetic) .bag**. https://github.com/tu-darmstadt-ros-pkg/hector_radiation_mapping
- Number of runs: UNCONFIRMED. The README names only run2. "run2" suggests other runs happened, but the metadata gives no run count.
- No CSV, PCD/PLY, PGM+YAML, video, ROS2 db3 or mcap file is listed anywhere. Everything is probably inside the bag as ROS topics (UNCONFIRMED until the zip is opened).

## 2. Radiation source positions (the "answer key")
- Published: **5 sources**, described as "Cobalt-70", **about 0.7 GBq each**, about **50 mSv/h at contact** and **230 µSv/h at 1 m** (estimated). https://b2find.eudat.eu/dataset/36e3684a-2541-5604-8f49-0232e74af5ce
  - "Cobalt-70" is almost certainly a typo for **Co-60**. Co-70 is not a practical isotope, and 0.7 GBq of Co-60 gives roughly 0.2-0.25 mSv/h at 1 m, which matches 230 µSv/h. This is my own reasoning, not a published statement.
- **Source POSITIONS: NOT published** in the dataset metadata (checked: no positions, no ground-truth file). https://b2find.eudat.eu/dataset/36e3684a-2541-5604-8f49-0232e74af5ce
- Not in the GitHub README either. https://github.com/tu-darmstadt-ros-pkg/hector_radiation_mapping
- The paper may show them in a figure, but it is closed access (Semantic Scholar lists no open PDF), so this is UNCONFIRMED. https://api.semanticscholar.org/graph/v1/paper/DOI:10.1109/SSRR59696.2023.10499940?fields=title,openAccessPdf
- Fallback: estimate the positions yourself from the hot spots in the data (the README's sample map images show the result). Or email the authors, or get the paper through the UCF library.

## 3. Map, point cloud, camera
- 2D occupancy map: the README says the node needs `/map` (`nav_msgs/OccupancyGrid`), and the bag is meant to drive the node. So the bag very likely has it. In-bag topic names are UNCONFIRMED. https://github.com/tu-darmstadt-ros-pkg/hector_radiation_mapping
- 3D point cloud: the node needs `/pointcloud_accumulated` (`sensor_msgs/PointCloud2`). The metadata says "3D pointclouds". Same source as above.
- Camera: the metadata lists "camera". Format (raw vs compressed image), frame rate and resolution are all UNCONFIRMED. No video file is listed.

## 4. Radiation data
- The node reads a configurable message type on `/dose_rate` with fields `cps` (counts per second) and `rate` (dose rate), shown in **µSv/h**. Config: `hector_radiation_mapping/config/params.yaml` (`messageKey_cps: "cps"`, `messageKey_rate: "rate"`, `radiationUnit: "µSv/h"`). https://github.com/tu-darmstadt-ros-pkg/hector_radiation_mapping/blob/master/hector_radiation_mapping/config/params.yaml
- **Position is NOT inside the radiation message.** The code takes the message's header frame_id and looks up its pose in the TF tree (`lookupTransform("world", frameId, ...)` in `sampleManager.cpp`). So to get "where was each reading" you must rebuild the robot's pose from the `/tf` messages in the bag. https://github.com/tu-darmstadt-ros-pkg/hector_radiation_mapping/blob/master/hector_radiation_mapping/src/hector_radiation_mapping/sampleManager.cpp
- Timestamps: yes, every ROS message has a header stamp, and bags also store receive time.
- Sensor model and sample rate: UNCONFIRMED (not in the metadata or README; probably in the paper).
- Their GP uses GPyTorch with ScaleKernel(RBF), and CUDA is hard-coded off. So their own method runs on CPU and needs no NVIDIA GPU. https://github.com/tu-darmstadt-ros-pkg/hector_radiation_mapping/blob/master/hector_gaussian_process/scripts/gp.py

## 5. Reading on a Mac without ROS
- `rosbags` (pip install rosbags) is "pure python" and has no ROS dependency. It reads/writes rosbag1 and rosbag2, and includes `rosbags-convert`. https://ternaris.gitlab.io/rosbags/
- I installed it (v0.11.11, needs Python >=3.10). It ships mcap and sqlite3 storage for rosbag2. I checked the source: `AnyReader` registers message types from the definitions embedded in ROS1 bags, so custom radiation messages decode with no extra setup. I tested this by writing and then reading back a ROS1 bag with a made-up custom `DoseRate` message, with no ROS installed: it worked.
- Images: the separate `rosbags-image` package (on PyPI, v0.10.4) converts image messages to numpy/OpenCV. https://pypi.org/project/rosbags-image/
- Point clouds: PointCloud2 can be decoded with plain numpy. Open3D 0.20.0 has macOS arm64 wheels for Python 3.10-3.14 if needed. https://pypi.org/project/open3d/
- OccupancyGrid is just width, height, resolution, origin and an int8 array. Save it as a PNG and you have a floor map for the browser.
- No ROS needed: export once to JSON/CSV/PNG/PLY in Python, then the browser app loads those small files.

## 6. License and citation
- Dataset: **CC BY 4.0** (open access). Credit the authors. https://tudatalib.ulb.tu-darmstadt.de/items/74a1fc27-49c8-42f1-9b22-dcbfc19b606b/full
- Code: MIT. The README asks you to cite: J. Süß, M. Volz, K. Daun, O. von Stryk, "Online 2D-3D Radiation Mapping and Source Localization using Gaussian Processes with Mobile Ground Robots," IEEE SSRR 2023, pp. 39-46, doi:10.1109/SSRR59696.2023.10499940. https://github.com/tu-darmstadt-ros-pkg/hector_radiation_mapping
- Also cite the dataset itself (authors, title, TUdatalib, 2023, handle tudatalib/3974). The repository shows no dataset DOI, and DataCite has no record.

## 7. Paper
- SSRR 2023 paper (above). From the abstract: online 2D+3D GP mapping with pre-sampling and local updates; tested at EnRicH 2023; "best localization and mapping of five sources". https://www.semanticscholar.org/paper/b32e10050a1122f95995152edb6cb9ca12380537
- Closed access, so figures and source positions are UNCONFIRMED. The README images (`misc/media/sample_map.jpg`, `3DComplete.jpg`, `enrich_2023.gif`) show what the 2D and 3D results look like. https://github.com/tu-darmstadt-ros-pkg/hector_radiation_mapping

## Verdict
**Yes, realistic in a week** for the replay, the GP heat map and route planning. On a Mac: pip install rosbags, then a Python script that pulls out `/dose_rate`, `/tf`, `/map` and `/pointcloud_accumulated`, rebuilds the pose for each reading, and exports JSON + PNG (+ a downsampled point cloud). Budget 1-2 days for the export, the rest for the app.

**Biggest risks:**
1. **No published source positions.** You can't score the map against a true answer key without the paper (or an email to the authors). Without it, "score" means comparing with your own estimated peaks or the authors' published figures.
2. **Unverified zip contents.** It is 3.81 GB and I couldn't open it. Topic names, camera format and the number of runs must be checked on first download (`rosbags` + `AnyReader.topics`).
3. Rebuilding poses from `/tf` (chaining map->odom->base->sensor frames) is the trickiest coding step.
