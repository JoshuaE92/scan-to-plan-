# Track 2: Remote and hazardous-environment work at DOE/NNSA sites (mapping, digital twins, teleoperation, XR)

Scope note: about 30 search/fetch calls. Sources are mostly 2021–2026 DOE/EM, Y-12, LANL, Argonne, and peer-reviewed papers. Public material on NNSA weapons-production sites (Y-12, KC NSC, Pantex) is thin on purpose (security), so many specifics from the winternship talks cannot be confirmed publicly. Those are listed under Gaps.

## 1. What hazardous-environment problems do DOE/NNSA sites describe?

### Takeaway
Sites describe the same core problem: people have to go into places with radiation, contamination, or toxic vapor (gloveboxes, sealed process cells, waste facilities, aging buildings) to inspect, handle material, or plan maintenance. The documents on those places are often old or wrong. Gloveboxes are hard to work in (thick gloves, little feel), and training for rare high-hazard tasks is hard to get.

### Cited Findings
- Glovebox operators wear PPE and thick puncture-proof gloves that reduce tactile sensitivity. Training opportunities are limited, and there are few resources for regular practice in a physical glovebox. Training targets high-hazard, low-occurrence tasks that are impractical or unsafe to rehearse. — [Hornsby et al., Frontiers in VR, Mar 2025 (Y-12/ORETTC + UCF IST + HaptX)](https://frontiersin.org/journals/virtual-reality/articles/10.3389/frvir.2025.1560713/full)
- Y-12's ORETTC uses XR to train on "low-occurrence, high-consequence" scenarios that are too dangerous to practice in the real world. — [Y-12 "Extending reality," Jul 2025](https://www.y12.doe.gov/node/14676)
- ORETTC's director said the next step after VR training is letting trained workers stay out of the hazard area while robots do the tasks there. — [Y-12 "Small demonstration could yield big results," Mar 2025](https://www.y12.doe.gov/node/14361)
- DOE-EM Oak Ridge (OREM): many EM waste sites lack hot cells or gloveboxes and rely on labor-intensive manual handling. Existing hot cell and glovebox manipulation needs frequent maintenance and has limited dexterity. OREM needs to limit worker exposure to radioactive contamination and mercury vapor. — [Lee & Park (Argonne), arXiv 2411.13994, 2024](https://export.arxiv.org/pdf/2411.13994)
- Savannah River Site, Salt Waste Processing Facility (SWPF): many areas are closed to human entry and posted as radiation or contamination areas. A 3D laser-scan effort was used so staff could plan repairs and maintenance without entering. — [DOE EM, Feb 2021](https://www.energy.gov/node/4773813)
- LANL/LANSCE (aging accelerator, to run through 2050): hands-on maintenance is possible only during a three-month annual shutdown, and legacy documentation was missing details that LiDAR scans revealed. — [LANL 1663, Nov 2025](https://www.lanl.gov/media/publications/1663/lidar-at-lansce)
- UK decommissioning research describes the same problem (cited here as an analog): manual entry exposes workers to radiation and unsafe heights, and documentation of many buildings is unreliable. — [UCL ICRA 2022 VR nuclear paper](https://discovery.ucl.ac.uk/10177392/1/ICRA_2022__VR_Nuclear.pdf)

### Inferences
- Problems fall into four groups: (a) hands-on glovebox work (dexterity, feel, fatigue, training access), (b) getting eyes and measurements into rooms people can't or shouldn't enter, (c) old or unreliable drawings of aging facilities, and (d) planning work around short maintenance windows.

### Gaps
- No public Y-12 source names the specific product lines or the "Xbox controller remote manipulation" setup mentioned in the talk.
- Found no recent public problem statements from Pantex, Hanford, Sandia, or KC NSC on glovebox or hazardous work. Not searched deeply.
- No public data on glovebox injury or breach rates (the Frontiers paper does not discuss breaches).

## 2. How are robots and teleoperation used today? What are the pain points?

### Takeaway
Most robotics at DOE sites is still at the testing or demonstration stage. Examples: SRS's robot dog (testing, low-risk areas first), Argonne/ORNL's portable dual-arm telerobot hot cell (surrogate waste only), and FIU–Y-12 haptic-glove robot-hand demos. Known pain points are latency, poor "feel" (haptic transparency), limited dexterity, maintenance, depth perception and situational awareness, and operator fatigue.

### Cited Findings
- **SRS robot dog (2026):** a four-legged robot at SWPF identifies radiation boundaries in real time, takes consistent readings in hard-to-reach areas, generates 3D room models, runs autonomous inspections on predefined routes, carries ultrasonic imagers, and has an optional arm. The data supports job planning, shielding placement, and spotting changing readings. Status: still in testing, starting in low-risk areas and moving toward the most hazardous. No dose-savings numbers are published. — [DOE EM, Oct 20 2026](https://www.energy.gov/node/4860855); [WRDW, Nov 23 2026](https://www.wrdw.com/2026/11/23/robodog-maps-radiation-boosts-safety-srs-facility/)
- **Argonne/ORNL portable hot cell telerobot for DOE-EM Oak Ridge:**
  - Hardware: gantry-mounted dual-arm robot (UR5e + UR16e) with dexterous hands (qbSofthand2, Shadow Hand) and a stereo head camera that follows the operator's head.
  - Operator station: bimanual Franka haptic devices, a force-feedback haptic glove, and a VR headset. Software runs on ROS.
  - Testing: tested on nine tasks with surrogate waste in a non-radiation environment. No quantitative results. One task failed on the first try because the bottle was in an unreachable orientation, then succeeded after a regrasp.
  - Pain points named: latency, haptic transparency, perceived robot inertia, and joint friction.
  - [arXiv 2411.13994](https://export.arxiv.org/pdf/2411.13994)
- **FIU + Y-12:** on Feb 17, 2025, an FIU grad student used a haptic glove to move a robotic hand remotely at ORETTC. FIU has worked with Y-12 for about 4.5 years through the MSIPP program. — [Y-12, Mar 2025](https://www.y12.doe.gov/node/14361)
- **FIU ARC:** has an Applied Robotics and Remote Systems Lab and earlier work on dexterous robotic manipulators for gloveboxes. Search hits only; pages not fetched in depth. — [FIU ARC lab page](https://eicdev.fiu.edu/phparc/?p=3481); [FIU ARC glovebox manipulators slides](https://eicdev.fiu.edu/phparc/wp-content/uploads/2019/09/Aparna-Dextrous-Robotic-Manipulators-for-gloveboxes-1.pdf)
- **Related glovebox-robotics literature (titles from search; not read in full):**
  - "Towards Cooperative Control of Humanoid Robots for Handling High-Consequence Materials in Gloveboxes" (WM paper 17291) — [OSTI](https://www.osti.gov/biblio/22802328)
  - "Remotely teleoperating a humanoid robot to perform fine motor tasks with virtual reality" — [OSTI](https://www.osti.gov/biblio/22977740-remotely-teleoperating-humanoid-robot-perform-fine-motor-tasks-virtual-reality)
  - UKAEA "Robot-assisted glovebox teleoperation for nuclear industry" (Robotics 2021) — [UKAEA](https://scientific-publications.ukaea.uk/papers/robot-assisted-glovebox-teleoperation-for-nuclear-industry/)
- **Pain points (UCL ICRA 2022 decommissioning study):**
  - Why robots are rarely used: they are chosen for ruggedness at the expense of operator cognitive workload and situational awareness.
  - Prior work shows better depth perception reduces driving mistakes.
  - Study design: VR (Unity, live 3D point cloud, PS5 controller, Vive) compared with a monitor interface, 18 trained operators.
  - Results: VR had fewer collisions (p=.020) but took longer (+257 s, p=.002). Physical demand was higher in VR (p=.008). There was no significant difference in NASA-TLX workload or SART situational awareness.
  - [UCL ICRA 2022](https://discovery.ucl.ac.uk/10177392/1/ICRA_2022__VR_Nuclear.pdf)

### Inferences
- A consumer gamepad (Xbox or PS5) is already a common teleop input in research prototypes (the UCL study used a PS5 controller). This supports the Y-12 talk's Xbox-controller mention, but it is not confirmed for Y-12.
- Recurring tradeoff: richer 3D/VR views reduce collisions and errors but can cost time and add physical fatigue.

### Gaps
- No public numbers on dose savings from DOE robot deployments.
- Could not find FIU ARC's newest DOE-EM robotics reports (2023–2026) in detail.
- No source found on DOE operator training time for teleoperation.

## 3. Digital twins at DOE sites (live data, Omniverse/OpenUSD/Isaac Sim, radiation in 3D)

### Takeaway
DOE digital twins exist but are mostly built in game engines (Unity, Unreal) or BIM tools (Revit). Publicly confirmed live-data links are small-scale: for example, Y-12 ORETTC headsets reading data from and commanding a motor at UTK. I found no public source confirming NVIDIA Omniverse or Isaac Sim at Y-12 or KC NSC. INL's 2026 NVIDIA partnership covers "digital twins," and UKAEA uses Omniverse, but these are reactor and fusion work, not production sites.

### Cited Findings
- **Y-12 ORETTC:**
  - Builds "high-fidelity digital twins" in Unreal Engine and Unity.
  - Built a system where XR headsets send commands to, and read live data from, physical devices elsewhere. Staff remotely ran a motor at a UTK partner facility.
  - Goals: predict maintenance needs and improve machine capacity and reliability.
  - Y-12 is developing digital twins "at various scales."
  - [Y-12, Jul 2025](https://www.y12.doe.gov/node/14676)
- **INL + NVIDIA (Feb 2026, Genesis Mission):**
  - Plans generative AI, digital twins, and agentic workflows, with data from INL's NRAD and MARVEL reactors used to validate the twins.
  - INL is evaluating on-premises NVIDIA systems for real-time operations.
  - The release does not mention Omniverse or OpenUSD.
  - [INL news release](https://inl.gov/news-release/idaho-national-laboratory-to-accelerate-nuclear-energy-deployment-with-nvidia-ai-through-the-genesis-mission/)
- **UKAEA (fusion, UK; an analog):** building digital twins in NVIDIA Omniverse. — [NVIDIA blog, 2022](https://blogs.nvidia.com/blog/ukaea-digital-twins-omniverse)
- **Argonne (2021):** a facility "digital twin" (a simulated version of APS/CNM, plus ORNL and LBNL facilities) for previewing experiments, funded with $1.68M over three years. No live data or Omniverse is mentioned. — [Argonne, Mar 2021](https://www.anl.gov/article/sneak-preview-new-platform-allows-scientists-to-explore-research-environments-virtually)
- **The Argonne/ORNL telerobot paper** mentions a "robotic digital twin" framework but gives no details. — [arXiv 2411.13994](https://export.arxiv.org/pdf/2411.13994)
- **Radiation in 3D:**
  - The SRS robot dog pairs real-time radiation readings with 3D room models. — [DOE EM 2026](https://www.energy.gov/node/4860855)
  - Academic work maps radiation in a nuclear reactor with a mobile robot using Gaussian process regression (Manchester). — [Sci Reports 2021](https://www.nature.com/articles/s41598-021-93474-4)

### Inferences
- The "Aspen / Omniverse / OpenUSD / Isaac Sim / SolidWorks / ingestion pipeline" stack described in the talk looks like an internal direction, not something publicly documented. A demo showing CAD → USD → live sensor overlay would match the speaker's vision, but it is an inference.

### Gaps
- No public evidence of Omniverse, OpenUSD, or Isaac Sim in use at any NNSA production site.
- No public example of a DOE twin with continuous live radiation or process data at facility scale.
- Aspen process-model integration with 3D twins at DOE: not found.

## 4. Gaussian splatting, LiDAR, and photogrammetry for facility mapping

### Takeaway
LiDAR / laser scanning is established at DOE sites (SRS SWPF, LANL LANSCE) for planning, training, and fixing bad drawings. I found no public DOE or NNSA use of Gaussian splatting; it appears only in general robotics and SLAM research.

### Cited Findings
- **SRS SWPF (2021):** a three-month laser-scan effort built 3D virtual models of areas closed to human entry. Uses:
  - planning repairs and upgrades
  - a catalog of 3D views of sealed areas to train new personnel
  - possible virtual public tours
  - VR tools for operations, engineering, maintenance, and training
  - No dose-savings figures.
  - [DOE EM](https://www.energy.gov/node/4773813)
- **LANL LANSCE (2025):** in-house staff scanned the facility with LiDAR. The point cloud was used to validate and update a Revit BIM model and was merged with CAD.
  - Uses: placing new electrical panels virtually and sharing the plans with bidders, catching details missing from legacy documents, and planning year-round despite the short shutdown window.
  - Limitation: the lab lacks Revit-trained MEP modelers.
  - Goal: a digital twin of every legacy structure (described as aspirational).
  - [LANL 1663](https://www.lanl.gov/media/publications/1663/lidar-at-lansce)
- Gaussian splatting SLAM and mapping work exists in general robotics (e.g., VIGS-SLAM, RT-GuIDE), but none of it is DOE-specific. — [VIGS SLAM arXiv](https://arxiv.org/pdf/2501.13402); [RT-GuIDE arXiv](https://arxiv.org/pdf/2409.18122)

### Inferences
- Splatting's selling point over LiDAR point clouds is photoreal, walkable views from cheap camera capture. That fits the speaker's "walkable site model / tabletop view" idea, but splats are not metrically precise the way LiDAR/BIM is. A likely real pattern is splat for context plus CAD/LiDAR for measurement. This is an inference, not sourced.

### Gaps
- No DOE or nuclear-industry Gaussian splatting deployment found. Fukushima 3D work turned up in search but was not confirmed as splatting.

## 5. XR at KC NSC and other NNSA sites (work instructions, training, collaboration)

### Takeaway
Y-12 has the best public record: haptic VR glovebox training (peer-reviewed), collaborative XR for additive manufacturing, and shipping headsets to other NSE sites for remote collaboration. KC NSC has at least an AR work-instruction app, presented at Sandia's XR Conference in 2023, but no public results. JigSpace use at KC NSC is not publicly documented.

### Cited Findings
- **KC NSC:** "KCNSC Augmented Reality Work Instruction App," presented by Chris Phu, Scott McElfresh, and Matt Gipson at Sandia's 5th Annual XR Conference, Aug 2023. Only the title and keywords are public. — [Sandia digitalops Mediasite](https://digitalops.sandia.gov/Mediasite/Showcase/xr/Presentation/926a942578164496a2b2863740734f371d/Info)
- Sandia hosts an annual cross-NSE XR conference, which shows XR is a coordinated enterprise interest. — [same source](https://digitalops.sandia.gov/Mediasite/Showcase/xr/Presentation/926a942578164496a2b2863740734f371d/Info)
- **Y-12 collaborative XR for additive manufacturing:**
  - Headsets, tablets, and PCs turn CAD models and CT scans into 3D visuals for production teams.
  - Used for troubleshooting and design decisions without stopping the shop floor.
  - ORETTC can ship headsets to other NSE sites so remote users collaborate "as if in the same room."
  - [Y-12, Jul 2025](https://www.y12.doe.gov/node/14676)
- **Y-12 haptic glovebox training:**
  - About 3 years of development. Setup: HaptX gloves, an MR headset, and a physical glovebox for a material-sorting exercise.
  - Approved by Y-12 Training and being considered for the training pipeline.
  - [Y-12, Jul 2025](https://www.y12.doe.gov/node/14676)
  - Y-12 partnered with HaptX. — [PR Newswire](https://prnewswire.com/news-releases/y-12-national-security-complex--haptx-partner-to-advance-us-government-training-missions-301927636.html)
- **Study results (Hornsby et al. 2025):**
  - Design: 24 real glovebox operators, within-subjects comparison of physical glovebox vs. VR with haptic gloves vs. VR with controllers.
  - Time: both VR conditions took about 2x the physical time. Haptic and controller conditions were nearly identical.
  - Errors: near zero in all conditions. Exertion was similar across conditions.
  - Second haptic trial (n=5): about 15% faster.
  - Limitations: virtual bolt mechanics did not match reality. HaptX coauthors declared a conflict of interest. The authors call the study underpowered.
  - Coauthors include UCF's Institute for Simulation & Training (David Metcalf's METIL lab).
  - [Frontiers in VR](https://frontiersin.org/journals/virtual-reality/articles/10.3389/frvir.2025.1560713/full)
- **Honeywell (KC NSC's M&O parent, Honeywell FM&T)** markets AR for industrial training. This is commercial and not evidence about KC NSC. — [Honeywell press, Feb 2024](https://www.honeywell.com/us/en/press/2024/02/honeywell-enhances-its-industrial-training-experience)

### Inferences
- UCF's METIL is a direct co-author with Y-12 ORETTC, so a demo that extends the glovebox-training or remote-collaboration line has a clear audience.

### Gaps
- KC NSC: no public data on AR work-instruction outcomes (error rates, time), JigSpace use, or deployment scale.
- Pantex and Sandia XR deployment specifics: not searched in depth.

## 6. Evidence that XR/3D/telepresence beats 2D tools

### Takeaway
The evidence is mixed and depends on the task. In nuclear-relevant studies, VR/3D views cut collisions but took longer and added physical effort. VR glovebox training took twice as long as the real box, with similar errors. A 2025 AR assembly study found a speed–accuracy tradeoff (31% faster, but more errors). Claims like "better decisions" should be treated as hypotheses to measure, not settled facts.

### Cited Findings
- **VR vs. monitor teleop (UCL ICRA 2022, n=18):** fewer collisions (p=.020) but slower (+257 s) and higher physical demand. No difference in workload or situational awareness. Operators preferred the 3D map. — [UCL](https://discovery.ucl.ac.uk/10177392/1/ICRA_2022__VR_Nuclear.pdf)
- **VR vs. physical glovebox training (n=24):** VR took about 2x as long, errors were near zero across conditions, and exertion was similar. — [Frontiers in VR 2025](https://frontiersin.org/journals/virtual-reality/articles/10.3389/frvir.2025.1560713/full)
- **AR assembly guidance on HoloLens 2 (n=29, Lego task):**
  - Comparison: spatial visual guidance plus occlusion avoidance vs. a virtual "manual" screen.
  - Results: 31% faster, but mistakes rose from 0.5 to 2.4 on average. No significant difference in cognitive load (p=.673). The authors say prior literature on cognitive load is mixed.
  - [arXiv 2503.05649](https://arxiv.org/html/2503.05649v1)
- Systematic reviews of industrial AR exist (e.g., a City, University of London review of AR applications; a 2022 Springer review). They were not read in detail here. — [City review](https://openaccess.city.ac.uk/id/eprint/22127/); [Springer 2022](https://link.springer.com/10.1007/s40684-022-00444-w)

### Inferences
- A good 3-week demo should build in a simple A/B measurement (time, errors, or collisions for a 2D vs. 3D view) instead of assuming 3D is better. That matches what DOE-adjacent studies actually measure.

### Gaps
- No DOE/NNSA-published metrics on XR work instructions or remote collaboration outcomes.
- No meta-analysis read in full. The broader AR-instruction effect sizes are unconfirmed here.

## 7. Tools and datasets a solo developer could use in ~3 weeks without hardware

### Takeaway
Everything needed for a simulated demo is open: the ROS/Gazebo radiation plugin, Unity (as UCL used), Three.js Gaussian splat viewers, Isaac Sim, and gamepad input. The hardware-free path is: a simulated radiation field plus a simulated robot or scene, then a 2D vs. 3D/XR viewer.

### Cited Findings
- **Gazebo radiation plugin** (University of Manchester, open source): simulates ionising radiation sources and sensors in Gazebo/ROS for nuclear inspection. Paper: "Simulating Ionising Radiation in Gazebo for Robotic Nuclear Inspection Challenges," Robotics 2021. — [GitHub](https://www.github.com/EEEManchester/gazebo_radiation_plugin); [MDPI paper](https://mdpi.com/2218-6581/10/3/86)
- **Gaussian process regression** has been used to build radiation maps from sparse robot readings. This could be reproduced on simulated data. — [Sci Reports 2021](https://www.nature.com/articles/s41598-021-93474-4)
- **Three.js Gaussian splat viewers:** mkkellogg/GaussianSplats3D, sparkjs/spark, and huggingface/gsplat.js are open-source web renderers. These are search hits; their features were not verified. — [GaussianSplats3D](https://github.com/mkkellogg/GaussianSplats3D); [Spark](https://github.com/sparkjsdev/spark); [gsplat.js](https://github.com/huggingface/gsplat.js/)
- **Isaac Sim** has a 2026 paper describing GPU-accelerated robotics simulation. — [arXiv 2606.03551](https://arxiv.org/pdf/2606.03551)
- **The UCL stack is a reproducible reference design:** a robot point cloud (RTAB-Map) streamed over WebSockets into Unity, with a gamepad controller. — [UCL](https://discovery.ucl.ac.uk/10177392/1/ICRA_2022__VR_Nuclear.pdf)

### Inferences
- Candidate demo shapes, matched to the needs above (not yet chosen):
  - (a) a web viewer that overlays a simulated radiation field on a 3D or splat scene, with a 2D-heatmap vs. 3D comparison
  - (b) a simulated glovebox arm in Isaac Sim or MuJoCo driven by an Xbox gamepad, with camera-only vs. 3D-twin views
  - (c) a 3D work-instruction step viewer (JigSpace-like) built in Three.js
- Isaac Sim needs an NVIDIA RTX GPU. A MacBook can't run it locally, so it would need a cloud GPU. MuJoCo, Gazebo (via Docker), and Three.js run locally. This is general knowledge and was not verified in this session.

### Gaps
- Did not verify which public Gaussian splat scenes depict industrial or lab interiors. Common public datasets such as Mip-NeRF 360 are not industrial (unverified here).
- Did not confirm the Isaac Sim or Omniverse hardware requirements or the macOS situation from a primary source.
