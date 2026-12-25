# Verification of pitch claims (independent check, 2026-12-15)

| # | Verdict | Note |
|---|---|---|
| 1 | CONFIRMED | Zenodo 5013537: KNbO3 high-temp powder XRD + Rietveld, CC0. Heating and cooling files cover about 40–650 °C (set-point temperatures; an alumina calibration converts them to true temperatures). |
| 2 | CONFIRMED | Skjærvø et al. 2018, R. Soc. Open Sci. 5:180368 (PMC6030299): "219 ± 7 and 403 ± 7 °C upon heating". CC BY. |
| 3 | CONFIRMED | PyPI page: "released under the MIT License", `pip install Pysimxrd`. Parameters include thermo_vibration, grainsize, mixture_noise_ratio, background_order/background_ratio. |
| 4 | CONFIRMED | XRDCalculator(wavelength='CuKa', symprec=0, debye_waller_factors=None). No temperature argument; the docstring says DW factors are temperature-dependent. |
| 5 | CONFIRMED | COD 9013477: Fe, Im-3m, a = 2.89 Å, 994 K. COD 9012707: Fe, Fm-3m, a = 3.639 Å, 1196 K. Both are Basinski, Hume-Rothery & Sutton 1955, Proc. R. Soc. A 229:459–467. |
| 6 | CONFIRMED (fix count) | AMCSD lists 17 Kihara 1990 entries (Eur. J. Mineral. 2:63–77): 8 alpha phase (298–838 K) and 9 beta phase in P6_222 (848–1078 K). The notes skip 398–697 K, and the pitch says "13-temperature", which is wrong. It is 17. |
| 7 | PARTLY | PMC6175174 gives the literature III→I range as 168–175 °C (Grzesiak, 20 °C/min). Behme & Brooke give 165–175 °C. In this study (10 °C/min), Form III peaks near 140 °C, then converts "at a lower temperature than expected". The page does not give a "150–175 °C" range. Say "about 165–175 °C (literature); seen lower, from about 140 °C, in situ". |
| 8 | CONFIRMED | PMC6974489 is marked RETRACTED ARTICLE (retraction dated 21 Jan 2020, duplicated SEM panels). Small detail: for the pure drug the body gives about 161–166 °C, not 164–166 °C. |
| 9 | CONFIRMED | B2FIND/TUdatalib: Hector EnRicH 2023 dataset, CC BY 4.0, open access. KIARA Telemax robot recorded dose rate, point clouds, camera images and maps in the decommissioned Zwentendorf NPP. Five hidden sources (0.7 GBq). |
| 10 | CONFIRMED | Manchester figshare 14152268 (Andrew West, 2021): CeBr3 counts/s with SLAM x,y,z positions, a .txt CSV, a .pgm map and a .yaml file, recorded at LUNL on 05/12/2019. The page states no license, so do not claim CC BY. |
| 11 | CONFIRMED | ORNL page: Peplow, "Specific Gamma-Ray Dose Constants with Current Emission Data", Health Phys. 118(4):402–416, 2020, DOI 10.1097/HP.0000000000001136. Covers 1,264 nuclides (SCALE) and 1,192 nuclides (ICRP 107). |
| 12 | CONFIRMED | GitHub: MIT license, "3D Gaussian Splatting renderer for THREE.js", "targeting 98%+ WebGL2 support", built by World Labs. |
| 13 | CONFIRMED | GAO-24-107173 highlights: 85 contaminated excess facilities at 7 sites (FY2023), about $1.4B to deactivate and decommission. |
| 14 | CONFIRMED (wording) | arXiv 1811.08425: in the Results section, augmentation adds up to 23 (dimensionality) and 19 (space group) points over no augmentation. The critical dataset size is "around 700" augmented spectra. These figures are in the body, not the abstract. They are likely percentage points, so write "up to 23 points" rather than "23%". The paper is on arXiv from 2018 and was published in npj Comput. Mater. in 2019. |
| 15 | CONFIRMED | Ceder-group PDF (Szymanski, Bartel, Zeng, Tu, Ceder), Table 1: CNN 93.4% vs JADE 71.4% on experimental spectra. |
| 16 | PARTLY | Esteban, Hyland & Rätsch 2017 (arXiv 1706.02633): the abstract proposes testing a model trained on synthetic data on real data (and the reverse), but it does not use the name "TSTR". The cited Emergent Mind page does not credit anyone as the originator. "Proposed by Esteban et al. 2017" is supported. "Introduced the term TSTR" is not supported by the cited pages. |

**Must correct:** (6) the quartz series has 17 temperatures, not 13. (7) do not say "150–175 °C": say about 165–175 °C (literature) or from about 140 °C in situ. (14) write "percentage points".
**Soften:** (16) say "the method was proposed by Esteban et al. 2017", not that they coined "TSTR". (10) give no license for the LUNL dataset.
