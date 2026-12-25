# SOURCES: What we used, and what each one backs up
Status: ✅ opened and confirmed · ⚠️ partly confirmed / page not fully read · ❓ claim not yet backed by a source (needs checking)

## A. The problem (DOE needs)
| Claim | Source | Status |
|---|---|---|
| ORETTC = Oak Ridge Enhanced Technology & Training Center; AR/VR rooms; goal of an AR/VR training pipeline and "simulated environment construction" | https://hdiac.dtic.mil/wp-content/uploads/2023/05/ORETTC-overview-brief-ACSTOWE.pdf · https://www.y12.doe.gov/node/13186 | ✅ |
| ORETTC site is ~24 acres (presenter said "80-acre campus") | https://www.energy.gov/sites/default/files/2020/11/f80/fonsi-ea-2144-orettc-2020-11.pdf | ⚠️ the 80-acre figure is unconfirmed |
| NNSA has 85 contaminated excess facilities, ~$1.4B to clean up; conditions worsen over time | https://gao.gov/assets/gao-24-107173-highlights.pdf | ✅ |
| NNSA ORS focuses on Cs-137, Co-60, Am-241, Ir-192 ("protect, remove, reduce") | https://www.energy.gov/nnsa/ors · https://www.energy.gov/nnsa/office-radiological-security-ors | ✅ |
| Y-12 removal of a Cs-137 irradiator source in Manaus, Brazil (Sept 2026), after months of planning | https://www.y12.doe.gov/node/921 or /node/9321 (see research_notes/competition_vectors.md) | ⚠️ re-check which page |
| NNSA small drone (sUAS) radiological survey flights | https://nnss.gov/news/article/small-uas-radiological-survey-flights-at-the-nnss/ · https://www.energy.gov/nnsa/aerial-measuring-system-ams | ⚠️ page didn't fully load |
| Savannah River robot dog maps radiation | https://www.energy.gov/node/4860855 · https://www.wrdw.com/2026/11/23/robodog-maps-radiation-boosts-safety-srs-facility/ | ✅ |
| Dose limit 5 rem/yr TEDE (ALARA basis) | https://www.law.cornell.edu/cfr/text/10/835.202 | ⚠️ from search result |
| UCF IST / METIL co-authored the 2025 Y-12 haptic glovebox VR study | Frontiers in VR, doi:10.3389/frvir.2025.1560713 | ✅ |
| Day 1/Day 2 presenter statements (gaps, tabletop exercises, turnover, cheap drones, Brazil doorway story) | My own session notes: METIL DOE Notes.pdf | ✅ (first-hand) |

## B. Competition
| Claim | Source | Status |
|---|---|---|
| INL RadSource MR: mixed-reality planning tool for radioactive source recovery (walkthroughs, measuring, hazard zones, containers, saved sessions); controlled access | https://inlsoftware.inl.gov/product/radsource-mr-mixed-reality-planning-tool-for-radioactive-source-recovery | ✅ |
| LLNL TARANTULA (AR/VR emergency training) | https://str.llnl.gov/content/pages/2022-07/pdf/2022.07.5.pdf | ⚠️ |
| LLNL + Argon RaFTS (realistic simulated radiation on real detectors) | https://www.llnl.gov/news/llnl-argon-electronics-sign-cooperative-research-agreement-bolster-realistic-radiation | ✅ |
| Digital mock-ups for nuclear decommissioning (survey) | https://research.manchester.ac.uk/en/publications/digital-mock-ups-for-nuclear-decommissioning-a-survey-on-existing/ | ⚠️ |
| IAEA on robots, AI and 3D models in nuclear | https://www.iaea.org/bulletin/robots-ai-and-3d-models | ⚠️ |
| Commercial XR tabletop exercise example | https://docs.eon-xr.com/PremiumCourse/09_first_responders_workforce_segment/09_007_disaster_responce_tabletop/09_007_disaster_responce_tabletop.html | ⚠️ |

## C. Radiation physics + simulation
| Claim | Source | Status |
|---|---|---|
| Dose rate = Γ·A·e^(−μx)/r²; Cs-137 ≈ **0.29** rem/h per Ci at 1 m per Peplow (0.382 in the RadResponder table uses a different quantity) | https://externaltools.radresponder.net/rosstoolkit/docs/Gamma-Ray-Dose-Constants.pdf (no source named) → cite instead: https://ornl.gov/publication/specific-gamma-ray-dose-constants-current-emission-data (Peplow, Health Phys. 2020) | ✅ / ⚠️ verify the exact number in Peplow |
| Attenuation coefficients | NIST XCOM: https://www.physics.nist.gov/PhysRefData/Xcom/Text/intro.html | ✅ |
| Open-source robot radiation simulator (1/r², shielding, Poisson noise) | https://www.github.com/EEEManchester/gazebo_radiation_plugin | ✅ (no license shown) |

## D. Real robot radiation data (validation)
| Claim | Source | Status |
|---|---|---|
| Manchester JSI reactor hall: 5,502 readings, 92 min, 454 m path, CSV + PGM map, CC BY 4.0 | https://figshare.manchester.ac.uk/articles/dataset/JSI_Gamma_Radiation_Dataset_and_SLAM_Map/14152163 | ✅ (files opened and analyzed) |
| Manchester LUNL: 403 readings, 6.7 min | https://figshare.manchester.ac.uk/articles/dataset/LUNL_Gamma_Radiation_Dataset_and_SLAM_Map/14152268 | ✅ (files opened) |
| Their GPR method + scripts | https://www.nature.com/articles/s41598-021-93474-4 · https://figshare.manchester.ac.uk/articles/code/GPR_analysis_script_for_JSI_radiation_dataset/14152061 | ✅ |
| TU Darmstadt Hector robot data, Zwentendorf plant, CC BY 4.0; source positions not public | https://tudatalib.ulb.tu-darmstadt.de/handle/tudatalib/3974 · https://github.com/tu-darmstadt-ros-pkg/hector_radiation_mapping · paper doi:10.1109/SSRR59696.2023.10499940 | ✅ metadata / ⚠️ zip not opened |
| scikit-learn Gaussian process regression | https://scikit-learn.org/stable/modules/gaussian_process.html | ✅ |

## E. iPhone tech feasibility
| Claim | Source | Status |
|---|---|---|
| RoomPlan gives walls/doors/objects with sizes (CapturedRoom) | https://developer.apple.com/documentation/roomplan/capturedroom.md · https://developer.apple.com/documentation/roomplan/scanning-the-rooms-of-a-single-structure.md | ✅ |
| RoomPlan needs LiDAR | https://developer.apple.com/documentation/roomplan/roomcapturesession.md | ✅ |
| CapturedRoom is Codable (saveable as JSON); export(to:exportOptions:) | https://developer.apple.com/documentation/roomplan/capturedroom.md | ✅ |
| AR Quick Look plays USDZ animations; autoPlay off → scrubber | https://developer.apple.com/documentation/usd/autoplay.md | ✅ |
| RealityKit `Entity.write(to:)` writes .reality, not USDZ | https://developer.apple.com/documentation/realitykit/entity/write(to: · https://developer.apple.com/forums/thread/757590 | ✅ |
| AnchorEntity plane placement | https://developer.apple.com/documentation/realitykit/anchorentity.md | ✅ |
| Free Apple ID: run on own devices, 7-day expiry | https://expo.dev/blog/apple-developer-program-explained-free-vs-paid | ⚠️ (not Apple's own page) |
| Developer Mode: restart, no wipe, reduces security, can be turned off | https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device | ✅ |
| iOS Safari has no WebXR (reason for native app) | https://bugs.webkit.org/show_bug.cgi?id=309550 | ✅ |
| Unity AI/MCP is beta + paid | https://unity.com/en/blog/unity-ai-mcp-how-to-get-started | ✅ |
| KIRI Engine Room Scan exports USDZ; LiDAR on 12 Pro+ | https://www.kiriengine.app/blog/iphone-lidar-room-scan-floor-plan · https://www.kiriengine.app/features/lidar-scan | ✅ |
| ARKit collaborative sessions | https://developer.apple.com/documentation/arkit/creating-a-collaborative-session.md | ✅ |
| Apple on-device AI needs iPhone 15 Pro or newer (15 Plus, 14 Pro excluded) | https://support.apple.com/en-gb/guide/iphone/aside/iph275f4d617/26/ios/26 | ✅ |
| Free Apple ID: 3 devices, 3 apps/device, 10 App IDs, 7-day expiry | https://developer.apple.com/support/compare-memberships/ | ✅ |
| RoomPlan/RealityKit misalignment; fix = shared ARSession + anchors | https://developer.apple.com/forums/thread/849873 | ✅ |

## F. AI + security
| Claim | Source | Status |
|---|---|---|
| Claude approved for FedRAMP High / DoD IL4–5 in AWS GovCloud via Bedrock | https://www.anthropic.com/news/claude-in-amazon-bedrock-fedramp-high | ✅ |
| OpenAI GPT / Nemotron approved in GovCloud (Jun 2026) | https://aws.amazon.com/about-aws/whats-new/2026/06/addl-bedrock-model-fedramp-il-5-govcloud/ | ✅ |

## G. Earlier candidate ideas (background only)
Full notes with every URL: `research_notes/DOE problem spaces for METIL/` and `research_notes/METIL data scan/`

## Wall shielding (simulated; added Dec 15)
| Claim | Source | Status |
|---|---|---|
| Ordinary concrete, density 2.300 g/cm3 | NIST X-ray mass attenuation coefficients, Table 2: https://physics.nist.gov/PhysRefData/XrayMassCoef/tab2.html | ✅ |
| Concrete, Ordinary mu/rho = 0.08236 cm2/g at 0.6 MeV and 0.07227 at 0.8 MeV (we log-log interpolate to Cs-137's 0.662 MeV: **0.0788 cm2/g**, so mu = 0.0788 x 2.3 = 0.181 /cm = 18.1 /m) | NIST, Concrete Ordinary: https://physics.nist.gov/PhysRefData/XrayMassCoef/ComTab/concrete.html (index: .../tab4.html) | ✅ values read; interpolation is ours |
| **ASSUMPTION (not from a source):** every wall is 10 cm of concrete-equivalent, so one wall passes e^(-1.81) = 16% of the dose rate. RoomPlan walls have zero thickness, so thickness/material is our labeled choice. Doors, windows and openings are treated as gaps (no shielding). | our choice, shown in the app Key as "assumed" | ❓ by design |
| This is the narrow-beam attenuation coefficient; it ignores scatter ("buildup"), so real shielding passes somewhat more. Fine for a training simulation. | standard shielding practice | ⚠️ |

## Lead shielding for the job planner (simulated; added Dec 25)

**Source retrieval (Dec 25):** the 2 m pole, 15 s to pick up, 10 s to put away, 3 s to set down and 5 s to take over at a hand-off, 2 min to place the container, 5 cm lead container, the 120 Ci source and the 100 mrem job limit are EXAMPLES made up for testing, not from a source. **Read directly (Dec 25):** DOE-STD-1098-2017 (https://www.energy.gov/documents/doe-std-1098-2017pdf), article 311: efforts to reduce individual dose generally should not raise collective dose; article 211: special approval above 2,000 mrem in a year. Source recovery training slides citing IAEA (https://preparecenter.org/wp-content/uploads/2021/03/Adv-IRAPTER-Source-Recovery-6-3-13.pdf), slide 10: turn back at 10 R/h, total dose limit 5 R; IAEA's own document not checked. **Seen in a summary only:** OSHA 1910.120(q)(3): groups of two or more, backup standing by. The dose math uses the Cs-137 constant above and the lead value below.
| Claim | Source | Status |
|---|---|---|
| 0.7 cm of lead stops half of the radiation from Cs-137 (half-value layer) | OSHA, Shielding Layer Examples: https://www.osha.gov/ionizing-radiation/introduction/shielding-layer-examples | ⚠️ read as a search excerpt (the page blocks automated reading); open it once to confirm |
| Cross-check: NIST lead mu/rho 0.1248 at 0.6 MeV, 0.0887 at 0.8 MeV, density 11.35 gives 0.55 cm for an ideal narrow beam (interpolation is ours). OSHA's number shields less, so we use it. | https://physics.nist.gov/PhysRefData/XrayMassCoef/ElemTab/z82.html | ✅ |
| **ESTIMATES (not from a source):** reach 1.4 m and 2.8 m, long tool 1.5x slower, 1 min to place the lead, 1.4 cm sheet | our placeholders until someone who does this work gives real ones | ❓ by design |

## Before-entry sheet (added Dec 22; how each is used: `METRICS.md`)
| Claim | Source | Status |
|---|---|---|
| What a radiological work permit and a pre-job briefing should include; hot spot definition; survey points; unknown conditions | DOE-STD-1098-2017: https://www.energy.gov/documents/doe-std-1098-2017pdf | ✅ text read (Art. 321, 322, 324, 551, p. 2-14) |
| Radiation area = over 0.005 rem in 1 h at 30 cm | https://www.law.cornell.edu/cfr/text/10/835.2 | ✅ |
| Written authorization to enter radiological areas | https://www.law.cornell.edu/cfr/text/10/835.501 | ✅ |
| Information gathered before entering a hazardous site | 29 CFR 1910.120(c)(4): https://www.osha.gov/laws-regs/regulations/standardnumber/1910/1910.120 | ✅ |
