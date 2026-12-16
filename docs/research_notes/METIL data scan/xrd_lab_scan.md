# Virtual XRD Lab: Data Availability Scan (2026-12-15)

Key: ✅ exists and usable / ⚠️ partial / ❌ not public / (unconfirmed) = I couldn't open a page that proves it

---

## 1. Crystal structures

- ✅ **Materials Project (MP)**: you need a free account. Your API key is on your dashboard once you log in. https://docs.materialsproject.org/downloading-data/using-the-api/getting-started
  - Data license is CC BY 4.0 ("By downloading Content… User agrees to accept the Creative Commons Attribution 4.0 License"). https://legacy.materialsproject.org/terms
  - (unconfirmed) Fe bcc = mp-13, Fe fcc = mp-150. The MP page failed to load. Note that MP structures are 0 K DFT results, not measured at temperature.
- ✅ **COD (Crystallography Open Database)**: "entirely open-access", 520,000+ CIF entries (Nov 2024). https://en.wikipedia.org/wiki/Crystallography_Open_Database
- ✅ **Iron, both phases measured at high temperature (in COD):**
  - α-Fe bcc, Im-3m, a = 2.89 Å at **994 K**. COD 9013477. https://www.crystallography.net/9013477.html
  - γ-Fe fcc, Fm-3m, a = 3.639 Å at **1196 K**. COD 9012707. https://www.crystallography.net/9012707.html
  - Both entries come from Basinski, Hume-Rothery & Sutton (1955), *Proc. R. Soc. A* 229, 459.
  - Transition temperatures: α→γ at about 912 °C, γ→δ (bcc again) at about 1394 °C, Curie point 771 °C. https://en.wikipedia.org/wiki/Delta_iron
- ✅ **Quartz, a full temperature series (AMCSD, the free mineral structure database):** Kihara (1990), *Eur. J. Mineral.* 2, 63. Structures at 298, 773, 813, 838 K (α phase) and 848, 854, 859, 869, 891, 920, 972, 1012, 1078 K (P6₂22, the β phase). Each one has a CIF download. https://rruff.geo.arizona.edu/AMS/minerals/quartz
  - α-quartz P3₁21 is also in COD as 1526860 (Tucker, Dove & Keen 2001, a study of heating through α→β). https://www.crystallography.net/cod/1526860.html
- ✅ **KNbO₃ (best match to real heated data; see section 5):** COD has an orthorhombic (Amm2-type) entry, 1544560. https://www.crystallography.net/1544560.html
  - Its tetragonal and cubic phases: (unconfirmed) COD entries not opened. You can build them from the refined parameters in the Skjærvø 2018 paper (see section 5).

## 2. Pattern simulation

- ⚠️ **pymatgen XRDCalculator**: `XRDCalculator(wavelength, symprec, debye_waller_factors)`. It has **no temperature input**. You pass Debye-Waller (B) factors per element, which the docs say "are temperature dependent". It also accepts anisotropic U values per site. It returns **stick peaks only**: the docs say nothing about broadening or background. https://pymatgen.org/pymatgen.analysis.diffraction.html
  - So temperature = you do it yourself: (a) scale the lattice using expansion data from section 3, (b) raise B with temperature, (c) swap in the other phase's CIF above the transition temperature. (This approach is my design. It is standard practice, but I haven't cited a source for it.)
- ✅ **PysimXRD (the simulator behind SimXRD-4M)**: MIT license, `pip install Pysimxrd`. Its knobs: `thermo_vibration`, `grainsize`, `mixture_noise_ratio`, `background_order`/`background_ratio`, `zero_shift`, detector geometry, preferred orientation, lattice deformation. https://pypi.org/project/Pysimxrd/ · repo https://github.com/Bin-Cao/SimXRD
  - The SimXRD-4M paper simulates grain size, internal stress, orientation, thermal vibration, zero shift, noise and background, with 33 random conditions per crystal. https://arxiv.org/html/2406.15469v2
  - **Best fit for "every run exports a labeled synthetic pattern."**
- ✅ **Dans_Diffraction**: reads CIFs and simulates powder patterns (`xtl.Scatter.powder()`). Apache-2.0 for the core files, `pip install Dans-Diffraction`. Its docs don't mention background or thermal parameters. https://github.com/DanPorter/Dans_Diffraction
- ⚠️ **xrayutilities**: powder model with crystallite size and strain broadening plus instrument settings. The page doesn't mention Debye-Waller factors or a powder background. License not stated on that page. https://xrayutilities.sourceforge.io/simulations.html
- ⚠️ **GSAS-II**: open-source Python, with Rietveld/Pawley and sequential (temperature-series) refinement. The page doesn't mention simulation or Mac support. Heavier than you need for a demo. https://subversion.xray.aps.anl.gov/trac/pyGSAS

## 3. Thermal expansion / lattice parameter vs temperature

- ✅ **Iron**: Basinski et al. 1955 measured lattice spacings from 20 to 1502 °C. At α→γ the interatomic distance increases. The abstract has no numbers. https://scilit.com/publications/bbf255665af2ecc15323acd24816fcf1
  - The two COD points above (994 K bcc, 1196 K fcc) are usable anchors. The full table is in the paper, which may be paywalled (unconfirmed).
- ✅ **Quartz**: the Kihara 1990 series above *is* a lattice-vs-temperature table (read a and c from each CIF). https://rruff.geo.arizona.edu/AMS/minerals/quartz
  - Rammo & Farid 1994: XRD from 300 to 966 K. Lattice growth is nonlinear (fit with a polynomial), and "the expansion is zero" from 768 to 966 K. The abstract has no values. https://www.cambridge.org/core/journals/powder-diffraction/article/abs/thermal-expansion-coefficients-and-gruneisen-parameters-of-quartz-at-high-temperature-by-xray-method/A0AFFB2B7D3680BBFF4B3A4CB3D32958
- ✅ **KNbO₃**: Rietveld refinement tables vs temperature come with the dataset in section 5. https://zenodo.org/records/5013537

## 4. Container / cladding effects

- ❌ **A public library of measured "empty container" patterns**: not found.
- ✅ **Recipe 1, crystalline containers (Be, Al, graphite)**: simulate them like any crystal from an MP or COD structure, then add the peaks. (This recipe is my design, not from a source.)
  - Be-dome holders really are used for air-sensitive XRD. https://sandia.gov/research/publications/details/a-beryllium-dome-specimen-holder-for-xrd-analysis-of-air-sensitive-material-2008-06-10
- ✅ **Recipe 2, amorphous containers (glass, quartz capillary)**: add one broad Gaussian "hump".
  - Silica glass hump is at about **21° 2θ (Cu Kα)**.
  - Soda-lime glass shows two humps, at about 22.8° and 30.6°.
  - Source: https://arxiv.org/pdf/2404.01899
- ⚠️ **Kapton**: gives low-angle diffuse scatter plus weak halos. No exact positions given. https://gisaxs.com/index.php/Background
  - A J. Appl. Cryst. 2018 paper measured Kapton film to model it as a background. https://journals.iucr.org/j/issues/2018/06/00/kc5079/kc5079fig1.html

## 5. Real heated (in-situ / variable-temperature) XRD data

- ✅ **KNbO₃ high-temperature lab XRD (best pick)**: raw Bruker `.raw` scans from 40 to 650 °C, heating and cooling, plus refinement tables and a temperature calibration. License CC0. https://zenodo.org/records/5013537 (also on Dryad: https://datadryad.org/dataset/doi:10.5061/dryad.td26kr2)
  - Paper: Skjærvø et al. 2018, *R. Soc. Open Sci.* 5, 180368 (CC BY). Transitions on heating: orthorhombic→tetragonal at about **219 °C** and tetragonal→cubic at about **403 °C**. Measured with Cu Kα (Bruker D8). https://pmc.ncbi.nlm.nih.gov/articles/PMC6030299
- ✅ **Acetylene-ammonia co-crystal**: `.xy` Cu Kα scans at 85–120 K plus CIFs, CC0. This is cooling-range thermal expansion only. https://data.caltech.edu/records/vvpzf-fee25
- ⚠️ **opXRD**: 92,552 experimental patterns, CC BY 4.0. It includes in-situ annealing sets (LBNL-C: Mn-Sb-O heated up to 850 °C). These materials are not Fe or quartz. https://arxiv.org/html/2503.05577v2 · https://zenodo.org/records/14289287
- ⚠️ **Pt and LSCFM thin films, room temperature to 735 °C (synchrotron)**: https://doi.org/10.57745/RVHUP6. License not stated. Source: https://pubs.rsc.org/en/content/articlehtml/2026/dd/d6dd00067c
- ⚠️ **CsPbBr₃ superlattices, temperature-dependent XRD**: CC BY. Temperature range not stated. https://zenodo.org/records/14173707
- ⚠️ **Fe-alloy XRD vs temperature (PETRA III)**: raw .tiff images. License "Not set" and alloys not named. https://www.data.gov.uk/dataset/d7cafe99-a1f4-4482-9a42-b51058476fc8/x-ray-diffraction-temperature-and-scanning-electron-microscopy-data-on-fe-alloys-in-2023
- ❌ **Iron α→γ or quartz α→β in-situ XRD as public downloadable files**: not found (unconfirmed absence).
  - The Anton Paar quartz report (1 °C steps, (111) peak goes to near zero) is behind an email form. https://www.anton-paar.com/at-de/service-support/dokumente/applikationsberichte/htk-1200-quartz-low-to-high-phase-transition/
- ⚠️ **RRUFF**: room-temperature mineral reference data. Its download page offers Windows software (CrystalSleuth, XtalDraw) for educational use. It has no heated patterns (unconfirmed for every record). https://rruff.info/about/about_download.php

## 6. Organic polymorph transformations

- **Combustion**: burning turns an organic solid into gases (CO₂, H₂O), and powder XRD needs crystalline solids. So combustion is not XRD-relevant. Only the solid-solid form change before melting or burning is. https://serc.carleton.edu/research_education/geochemsheets/techniques/XRD.html
- ✅ **Carbamazepine Form III → Form I on heating (recommended #1)**
  - Literature range is 168–175 °C. A synchrotron DSC-XRD study (Diamond I12, 10 °C/min, Rietveld) saw Form III peak at about 140 °C and then convert. CSD codes: Form I = CBMZPN11, Form III = CBMZPN01. Paper is CC BY 4.0. https://pmc.ncbi.nlm.nih.gov/articles/PMC6175174/
  - Form III (P2₁/n, anhydrous C15H12N2O, 100 K) is in COD as 2107460. https://www.crystallography.net/cod/2107460.html
  - Caution: several nearby COD entries (2107456/57/58/59, 7216032, 1506790) are the **dihydrate** (C15H16N2O3), not anhydrous. https://www.crystallography.net/cod/2107456.html
  - Form I in COD: not found (unconfirmed). Get it free through CCDC Access Structures, where CSD entries can be "searched, viewed, and downloaded free of charge". https://support.ccdc.cam.ac.uk/support/solutions/articles/103000306360-what-data-can-i-download-from-the-ccdc-
- ✅ **Glycine γ → α at about 440 K (recommended #2, with caveat)**: the open (CC BY) ISIS dataset is **neutron** total scattering, not XRD. Structures for both forms would still let you simulate XRD. https://b2find.eudat.eu/dataset/3f656117-ec45-506f-9828-debd93ef57a9
- ⚠️ **Sulfathiazole III → I**: enantiotropic (each form is stable in its own temperature range), but this study used Raman/DSC with no XRD, and the temperature wasn't on the page. https://repository.lincoln.ac.uk/articles/journal_contribution/Insight_into_thermally_induced_solid-state_polymorphic_transformation_of_sulfathiazole_using_simultaneous_in_situ_Raman_spectroscopy_and_differential_scanning_calorimetry/24334855
- ⚠️ **Paracetamol I → II**: one variable-temperature XRD paper reports Form I → II completing at about 164–166 °C, but **that article is retracted**. Don't use it as the anchor. https://pmc.ncbi.nlm.nih.gov/articles/PMC6974489
- Not checked: ROY, caffeine, urea.

## 7. 3D crystal visualization (browser / Mac)

- ✅ **3Dmol.js**: WebGL, BSD license, reads CIF (also VASP and others), embeds in web pages and Jupyter. https://github.com/3dmol/3Dmol.js · https://3dmol.csb.pitt.edu/
  - Unit-cell drawing: r3dmol (an R wrapper of 3Dmol.js) has `m_add_unit_cell`, so the base library likely has it too (not seen in the README; unconfirmed). https://search.r-project.org/CRAN/refmans/r3dmol/html/m_unit_cell.html
- ✅ **Crystal Toolkit**: the Plotly Dash + React framework behind the MP website. It takes pymatgen Structures directly. License not named on the page. https://github.com/materialsproject/crystaltoolkit
- three.js: you would write it yourself (spheres at atom sites plus a cell box). No specific crystal example verified.
- All of the above run in a browser, so no NVIDIA GPU is needed.

---

## Pitch line

"The **structures are real**: measured CIFs for iron bcc at 994 K and fcc at 1196 K, a 13-temperature quartz series across α→β, KNbO₃, and carbamazepine Forms I and III. The **expansion data are real**: measured lattice-vs-temperature series. One **real heated XRD dataset** (KNbO₃, 40–650 °C, CC0) lets me check my synthetic output against experiment.

The **assumed parts** are the way temperature is applied (lattice scaling plus Debye-Waller factors plus a phase swap at the transition), and the container signals (simulated Be/Al peaks and a ~21° glass hump), because no public library of measured container patterns exists. Synthetic patterns use open simulators (pymatgen, PysimXRD, MIT license)."
