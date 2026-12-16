# Competition & pitch vectors: scan -> shared 3D hazard workspace -> AR tabletop
Researched 2026-12-15. UNCONFIRMED = not verified on an opened page.

## 1. Existing tools (the gap)
- **INL RadSource MR**: the closest competitor. A mixed-reality planning tool for end-of-life recovery of sealed radioactive sources (ORS-type removals). Users walk through real facilities in MR headsets, "measure room dimensions, map hazard zones, place virtual equipment like trailers or containment vessels", make a 3D mesh, record voice notes, and save/share sessions. It is controlled software, only for authorized orgs. No training/tabletop export mentioned. https://inlsoftware.inl.gov/product/radsource-mr-mixed-reality-planning-tool-for-radioactive-source-recovery
  - Pitch take: do NOT claim "nobody does this". Position as complementary: phone/drone capture (no headset needed), a radiation heatmap layer, multi-user remote workspace, and reuse of each removal as an exercise scenario.
- **LLNL TARANTULA**: AR/VR NEST training. Simulated gamma/neutron fields, smartphone-in-3D-printed detector proxies, multiplayer, instructor AR tablet, room dimensions/shielding in the calculations. Planned teleconference tabletop exercises. Does not say whether real sites are scanned. https://str.llnl.gov/content/pages/2022-07/pdf/2022.07.5.pdf
- **LLNL RaFTS + Argon Electronics** (CRADA, 2020): add-on to real detectors so they register simulated radiation. Hardware detector-training tool, not site planning. https://www.llnl.gov/news/llnl-argon-electronics-sign-cooperative-research-agreement-bolster-realistic-radiation
- **Academic/IAEA**: VR digital mock-ups for decommissioning and AR radiation visualization exist (Manchester survey; IAEA bulletin "Robots, AI and 3D models"). UNCONFIRMED details (pages not opened). https://research.manchester.ac.uk/en/publications/digital-mock-ups-for-nuclear-decommissioning-a-survey-on-existing/ , https://www.iaea.org/bulletin/robots-ai-and-3d-models
- Matterport/NavVis in nuclear, commercial VR tabletop exercise platforms (e.g., EON-XR has generic disaster tabletops): UNCONFIRMED for nuclear use. https://docs.eon-xr.com/PremiumCourse/09_first_responders_workforce_segment/09_007_disaster_responce_tabletop/09_007_disaster_responce_tabletop.html
- **The gap seen:** tools are either planning-only (RadSource MR, headset, restricted) or training-only (TARANTULA, RaFTS, generic scenes). None confirmed to carry one real site scan from planning into a reusable tabletop exercise.

## 2. Pitch facts
- **ORETTC** = Oak Ridge Enhanced Technology and Training Center (not "Nuclear & Radiological Emergency Response Training center"). First building is the ERTF: $15M, 40,000 sq ft, with AR/VR rooms; it opened Jan 2023. SNRAF is the second building. https://www.y12.doe.gov/node/13186
  - The ORETTC brief lists AR/VR headsets, "simulated environment construction", AI response, and a goal to "build a game design pipeline for AR/VR training". This lines up directly with the idea. https://hdiac.dtic.mil/wp-content/uploads/2023/05/ORETTC-overview-brief-ACSTOWE.pdf
  - **Acreage:** the EA says about 24.1 acres disturbed, about 24 acres transferred to the county for the ERTF, plus a fire tower and rubble pit. "80-acre campus" = UNCONFIRMED. "FRIA" = UNCONFIRMED (not found). It may be the separate Nuclear & Radiological Field Training Center, "the only facility of its kind in the world" (acreage not stated). https://www.energy.gov/sites/default/files/2020/11/f80/fonsi-ea-2144-orettc-2020-11.pdf , https://www.y12.doe.gov/node/921
- **Brazil removal:** In Sept 2026, a Y-12 team removed a Cs-137 blood-irradiator source from HEMOAM in Manaus after NNSA supplied an X-ray replacement. It was Y-12's 8th international source removal in 3 years and followed "months of planning". https://www.energy.gov/node/4861368
- **CIRP:** 11 states/territories are cesium-irradiator-free as of Sept 2025. No nationwide count found. https://www.energy.gov/node/4852649
- **Goiânia 1987:** an abandoned Cs-137 source was scrapped and spread undetected for over 2 weeks. About 250 people were contaminated, 4 died, and it left 3,000 m3 of waste. https://www.iaea.org/node/5098
- **Drones:** NNSA's Aerial Measuring System and NNSS run small-UAS radiological survey flights. The detailed page failed to load, so the details are UNCONFIRMED. https://nnss.gov/news/article/small-uas-radiological-survey-flights-at-the-nnss/ , https://www.energy.gov/nnsa/aerial-measuring-system-ams

## 3. Alarm response / two-fence
- ORS's Alarm Response Training at Y-12: 180 courses, 6,400+ participants, 48 states and 19 countries over 10 years (as of 2019). It uses real sources and alarm scenarios, and no VR is mentioned. A scanned site could prep responders for their own local hospital/irradiator layout before ART. https://www.y12.doe.gov/node/9321
- PIDAS/two-fence testing tools: nothing confirmed. Skip unless asked.

## 4. New vectors (not in the current idea)
1. **Offline/air-gapped mode.** RadSource MR is controlled software, so sensitive site scans probably can't sit on a public cloud. Local-only processing and export is a selling point.
2. **Multilingual partner-country sessions.** ART trains people from 19 countries, and removals happen abroad (Brazil). Live annotation translation (e.g., Portuguese) for host-site staff and regulators.
3. **Change over time.** Compare scans before and after removal, or yearly, to show the source is gone and spot layout changes (new walls, blocked doors) before a team arrives.
4. **Responder handoff.** Pre-built site models for local police/fire (ART's audience) so a 911 alarm comes with a floor plan, source room, and access routes.
5. **Regulator/after-action package.** Auto-generate the shared plan, measurements, and dose estimates as a report for the host regulator, plus an after-action replay for training.
