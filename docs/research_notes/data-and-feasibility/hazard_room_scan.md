# Hazard Room: data availability scan (2026-12-15)

Legend: ✅ exists and usable / ⚠️ partial / ❌ not public. "(unconfirmed)" means I could not check it on a page.
Note: the GitHub API and the figshare API were blocked in this session, so repo "last commit" dates and some figshare licenses could not be read.

## 1. Radiation physics: ✅
- Dose constants table (rem/h at 1 m per 1 Ci): Cs-137 0.382, Co-60 1.370, Ir-192 0.592, Am-241 0.314. The table names no source. https://externaltools.radresponder.net/rosstoolkit/docs/Gamma-Ray-Dose-Constants.pdf
- Citable modern source: Peplow, "Specific Gamma-Ray Dose Constants with Current Emission Data", Health Physics 118(4):402-416, 2020, DOI 10.1097/HP.0000000000001136. Covers 1,264 nuclides (SCALE) and 1,192 nuclides (ICRP 107). https://ornl.gov/publication/specific-gamma-ray-dose-constants-current-emission-data (OSTI copy, unconfirmed: https://www.osti.gov/servlets/purl/1607209)
- Attenuation coefficients: NIST XCOM gives attenuation for any element, compound or mixture from 1 keV to 100 GeV. That covers concrete, lead, steel and air at 662 keV (Cs-137) and 1.17/1.33 MeV (Co-60). https://www.physics.nist.gov/PhysRefData/Xcom/Text/intro.html
- Model the Manchester plugin uses: 1/r² fall-off, Beer-Lambert absorption through objects, Poisson counts, summed sources. https://www.github.com/EEEManchester/gazebo_radiation_plugin
- Formula (standard physics): dose rate = Γ·A·e^(−μx)/r². Γ is the dose constant, A the activity, μ the attenuation coefficient from XCOM, x the shield thickness, r the distance.

## 2. Open-source radiation simulation: ✅/⚠️
- **gazebo_radiation_plugin** (Univ. of Manchester): ⚠️ The code is public and simulates point sources, 1/r², Beer-Lambert shielding, directional sensors and Poisson noise. It has 45 commits, 14 stars and 5 open issues. It targets ROS Kinetic/Gazebo 7, and a Melodic/Gazebo 9 branch "also seems to work with Noetic". No license is shown on the repo page. Not maintained in practice: those ROS versions are end-of-life, and the last commit date could not be read (unconfirmed). It needs ROS/Gazebo, so it is not useful on a Mac with three.js. Copy its math in JS instead. https://www.github.com/EEEManchester/gazebo_radiation_plugin
  - Paper (MDPI Robotics 2021, open access): https://www2.mdpi.com/2218-6581/10/3/86
  - Manchester 3D nuclear assets in Gazebo .sdf format: drums, 200 L barrels, IBCs, crates, pallets, a drum store room, and an industrial environment with stairs and trenches. The license text was not visible on the page. https://figshare.manchester.ac.uk/articles/code/3D_Simulation_Assets_for_Nuclear_Environments_Gazebo_Format_/25224974
- **PG-RAD** (Lund Univ., 2026): ✅ Python, MIT license. Simulates the counts a moving detector records past Cs-137 sources, with air attenuation, detector angle and counting statistics. It does not model shielding or scatter yet, and it is only tested on x86_64 Linux. https://github.com/pim-n/pg-rad and https://lup.lub.lu.se/student-papers/record/9238749
- "RadSim" as a named robot tool: ❌ I found no such public project (unconfirmed).
- Geant4-based lightweight robot sim: not found in these searches (unconfirmed). It is overkill for this demo anyway.

## 3. Real radiation mapping datasets: ✅
- **LUNL Gamma Radiation Dataset + SLAM Map** (Manchester, posted 2021): ✅ This is the best match. A ground robot with a CeBr3 detector logged counts per second with x/y positions in an indoor lab (Lancaster Univ. Neutron Laboratory) on 05/12/2019. It ships as a .txt CSV, a .pgm occupancy map and a .yaml map scale. The license was not shown on the page; figshare is usually CC BY (unconfirmed). https://figshare.manchester.ac.uk/articles/dataset/LUNL_Gamma_Radiation_Dataset_and_SLAM_Map/14152268
- **JSI Gamma Radiation Dataset + SLAM Map**: ✅ Same format, recorded in a TRIGA Mark II reactor hall on 31/01/2020. https://figshare.manchester.ac.uk/articles/dataset/JSI_Gamma_Radiation_Dataset_and_SLAM_Map/14152163
- A related MCNP-simulated gamma flux for the LUNL source could serve as a "truth" layer (page title only; contents unconfirmed). https://figshare.manchester.ac.uk/articles/dataset/MCNP_Simulated_Gamma_Flux_from_LUNL_Source/14152559
- **Hector EnRicH 2023 dataset** (TU Darmstadt): ✅ CC BY 4.0, open access. A Telemax robot recorded dose rate, 3D point clouds, images and maps inside the decommissioned Zwentendorf nuclear plant (Austria), with **5 hidden sources**. Ships as one zip. https://b2find.eudat.eu/dataset/36e3684a-2541-5604-8f49-0232e74af5ce (hosted at tudatalib.ulb.tu-darmstadt.de/handle/tudatalib/3974)
- **Safecast**: ✅ CC0, with bulk exports in a public S3 bucket (`safecast-opendata-public-us-east-1`, no AWS account needed), updated continuously. It is outdoor street-level data, so good only for realistic values and not for a room layout. https://registry.opendata.aws/safecast/
- **Chernobyl Exclusion Zone spatial dataset** (ESSD 2020): ✅ 540 sites with exposure dose rate (mR/h) and Cs-137 and other deposition values, under the Open Government Licence. It is hosted by NERC EIDC and needs registration. DOI 10.5285/a408ac9d-763e-4f4c-ba72-73bc2d1f596d. https://essd.copernicus.org/articles/12/1861/2020/
- Chernobyl UAV 2017/18 (DANS): ❌ for radiation. It holds multispectral and lidar data only, with restricted access. https://b2find.eudat.eu/dataset/57866de6-e2ef-59a9-b69b-71280717ee60
- **Fukushima (NRA RAMDAS, formerly JAEA EMDB)**: ⚠️ Air dose rate data with downloads by year, and a vehicle-borne survey was added in October 2026. The page does not list UAV data, file formats or terms. https://radioactivity.nra.go.jp/emdb/ ; the move from JAEA is noted at https://emdb.jaea.go.jp/emdb_old/en/portals/b1010301
- DOE UAV gamma surveys: not found as downloadable data in these searches (unconfirmed / likely ❌).

## 4. Sparse readings to full map: ✅
- scikit-learn GaussianProcessRegressor gives a mean and a standard deviation. It has RBF, Matern and WhiteKernel kernels. BSD license. https://scikit-learn.org/stable/modules/gaussian_process.html
- Manchester GPR script for the LUNL data: Python/GPy, interpolates the robot readings onto the SLAM map and writes a CSV, and runs in under a minute. It is a ready-made baseline. https://figshare.manchester.ac.uk/articles/code/GPR_analysis_script_for_LUNL_radiation_dataset/14152058 (a JSI version also exists: https://figshare.manchester.ac.uk/articles/code/GPR_analysis_script_for_JSI_radiation_dataset/14152061)
- Paper: "Use of GPR for Radiation Mapping of a Nuclear Reactor with a Mobile Robot" (Sci. Reports 2021). https://www.nature.com/articles/s41598-021-93474-4
- **hector_radiation_mapping**: MIT license, ROS Noetic. Does 2D/3D GP mapping, uncertainty maps and source localization. Paper: SSRR 2023, DOI 10.1109/SSRR59696.2023.10499940. https://www.github.com/tu-darmstadt-ros-pkg/hector_radiation_mapping
- Source localization paper (projective linear reconstruction): https://www.ncbi.nlm.nih.gov/pmc/articles/PMC7865332/

## 5. 3D environments and splat viewers: ⚠️
- Poly Haven: ✅ CC0. Example: the "Industrial Pipe & Valve 01" warehouse HDRI, which gives lighting/background only and is not a mesh. https://polyhaven.com/a/industrial_pipe_and_valve_01 . CC0 props such as barrels exist (unconfirmed which ones).
- Manchester Gazebo nuclear assets (see section 2): the meshes could be converted to glTF (unconfirmed effort; license not shown).
- Sketchfab nuclear/industrial interiors: ⚠️ The ones I opened were not free CC. "Reactor room" (3DHaupt) shows no CC license. "Abandoned soviet industrial room" and "warehouse" are paid "royalty free". https://sketchfab.com/3d-models/reactor-room-6398ae4d8625432d84b4641bc3f96cdf , https://sketchfab.com/3d-models/abandoned-soviet-industrial-room-ar-vr-5100daeb03964c4e9cceb4db7fdb7578 , https://sketchfab.com/3d-models/warehouse-53dd5cc4e5c246bd86cd4fe6b29b8992 . Free CC-BY ones may exist with the "downloadable" filter (unconfirmed).
- NVIDIA Omniverse sample scenes: not checked (unconfirmed). They are USD and heavy, so a poor fit for three.js.
- Public industrial-interior Gaussian splats: ⚠️ The "abandoned factory building" splat is paid on FAB. https://sketchfab.com/3d-models/abandoned-factory-building-0eb23859659a4112a714f9f18a52990e . InteriorGS has 1,000 indoor splat scenes with occupancy maps, but they are homes, stores and museums, not industrial; access is gated and under a custom license. https://huggingface.co/datasets/spatialverse/interiorgs
- **Spark** (World Labs): ✅ MIT. Targets 98%+ WebGL2 devices and reads .ply, .spz, .splat, .ksplat and .sog. Active, with 662 commits and 3.8k stars. Safari/Mac is not named, but WebGL2 runs in Safari and Chrome on Mac (Mac support unconfirmed by the project page). https://github.com/sparkjsdev/spark
- **GaussianSplats3D** (mkkellogg): ⚠️ No longer actively developed, and the author points to Spark. It needs COOP/COEP headers, or `sharedMemoryForWorkers=false`. https://raw.githubusercontent.com/mkkellogg/GaussianSplats3D/main/README.md

## 6. Multi-user viewing: ✅
- Plain WebSockets: simplest option for sending positions and the map state (standard; no source needed).
- **Colyseus**: MIT, free, self-hosted Node.js. The server holds the state and sends clients delta patches. JS SDK `@colyseus/sdk`. https://colyseus.io/
- **networked-aframe**: MIT. Syncs A-Frame entities over WebSocket or WebRTC. Updated 2026-03-30 (SourceForge mirror). https://sourceforge.net/projects/networked-aframe.mirror/
- **Liveblocks**: hosted, free plan with no card: 500 monthly active rooms and 10 simultaneous connections per room. https://liveblocks.io/docs/pricing/plans/free
- **Croquet**: ⚠️ Its network was deprecated on 2025-07-30, and the successor Multisynq needs a domain-restricted API key. Pricing is not stated. https://croquet.io/multisynq/

## 7. Aging DOE facilities (optional): ⚠️
- GAO-24-107173: NNSA has 85 contaminated excess facilities at 7 sites, an estimated $1.4B to decommission, and conditions "worsen over time". This highlights page gives no corrosion details. https://gao.gov/assets/gao-24-107173-highlights.pdf
- More detailed reports (not opened): GAO-20-161 https://www.gao.gov/assets/gao-20-161.pdf ; DOE-IG-0931 https://www.energy.gov/sites/default/files/2015/01/f19/DOE-IG-0931.pdf
- No public per-room corrosion or contamination dataset found: ❌. Corrosion visuals would be art.

## Pitch line
"The physics (dose constants from ORNL/Peplow, attenuation from NIST XCOM) and the mapping method (Gaussian process regression, as in Manchester and TU Darmstadt robot studies) are real. We check our pipeline against real robot gamma surveys from a UK neutron lab, a reactor hall and a decommissioned Austrian nuclear plant. The room, its hidden sources and the corrosion visuals are synthetic, which is exactly why we can score map accuracy against ground truth."
