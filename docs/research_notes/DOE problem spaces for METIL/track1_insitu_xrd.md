# Track 1: In-situ XRD during heating/reactions at DOE/NNSA labs — problem space, ML, synthetic data, visualization

Note on sourcing: about 30 searches and fetches. Several key journal pages (nature.com npj articles) would not load, so some details come from abstracts or OSTI/arXiv copies. Items marked "(search listing only)" were seen in search results but not opened.

## 0. What might "ANDT" stand for?

### Takeaway
Not confirmed. "Advanced Nondestructive Testing" is a plausible guess, but no DOE/NNSA page found ties "ANDT" to an in-situ XRD + ML project.

### Cited Findings
- Searching "ANDT" with Y-12/NNSA/Oak Ridge returned Y-12 nondestructive-assay and partnership pages, but none used the acronym "ANDT". — [Y-12 commercialization/partnership book](https://www.y12.doe.gov/sites/default/files/assets/document/ygg-16-0036R4_tt_commercialization_partnership_book.pdf); [ORNL NDA mission & vision TM-2021/2009](https://ncsp.llnl.gov/sites/ncsp/files/2026-01/ornl_tm-2021_2009_nda_mission_and_vision-final.pdf) (search listing only)
- DOE labs do run "nondestructive evaluation/examination" (NDE) programs, but under different names. Example: PNNL's June 30, 2026 NDE feature covers ultrasound, eddy current, X-ray CT, radiography and AI screening of ultrasonic data. It never uses "advanced nondestructive testing" or mentions XRD. — [PNNL, "Nuclear materials check" (2026)](https://www.pnnl.gov/news-media/nuclear-materials-check)
- Argonne also has an NDE technology page. — [ANL NDE technologies](https://www.anl.gov/nse/reference/nondestructive-evaluation-technologies) (search listing only)

### Inferences
- "Advanced NonDestructive Testing" fits, because XRD and NMR are both nondestructive. But "A" could also be "Additive" (additively manufactured parts), "Actinide", or "Accelerated". Treat it as unknown.

### Gaps
- No public source defines "ANDT" in this context. The fastest fix is to ask the presenter or a winternship coordinator.
- The project could be internal or unpublished, which would explain why searches find nothing.

## 1. What is in-situ/operando XRD, why DOE labs do it, and on what materials?

### Takeaway
In-situ XRD records diffraction patterns again and again while a sample is heated, cooled or reacting, so you can watch crystal phases appear, disappear and change size. DOE labs use it heavily on nuclear and weapons-relevant materials (uranium alloys, hydrides, irradiated materials) because those phase changes control safety and performance. The experiments run at synchrotron and neutron facilities (NSLS-II, APS, HFIR/SNS, LANSCE).

### Cited Findings
- **Example 1: hydride heating (INL, BNL, ORNL).** Researchers studied fresh and neutron-irradiated yttrium hydride (YH1.84) at NSLS-II beamline 28-ID-2-D.
  - Setup: 67.1 keV X-rays, a 2D detector, 0.1 s per pattern, pyFAI to integrate 2D images into 1D patterns, CeO2 for calibration.
  - Samples: about 0.5 mm pieces sealed twice in quartz capillaries.
  - Heating: to 600 °C at 10 °C/min, hold, cool to 200 °C, then cycle again.
  - Result: metallic yttrium disappeared above about 400 °C in the fresh sample, but at about 200 °C in the irradiated one. The authors call the results "preliminary".
  - Source: [Cinbiz, Topsakal, Le Coq, Linton, OSTI 1878701](https://www.osti.gov/servlets/purl/1878701); [ORNL publication page](https://www.ornl.gov/publication/situ-synchrotron-radiation-diffraction-study-neutron-irradiated-yttrium-hydrides-during)
- **Example 2: uranium alloy heating (Y-12, ORNL, UVA).** In-situ neutron diffraction of as-cast U–8 wt% Mo held at five temperatures. Rietveld refinement gave the phase fractions over time.
  - These fit a JMAK kinetics model.
  - The γ-phase lattice parameter shifted as Vegard's law predicts.
  - The result was a TTT diagram with fastest transformation start of about 40 min at 500–510 °C.
  - Sponsor: DOE Office of Defense Programs (NNSA).
  - Source: [J. Nucl. Mater. 477, OSTI 1253990](https://www.osti.gov/pages/biblio/1253990-phase-transformation-kinetics-wt-mo-established-situ-neutron-diffraction)
- **Other uranium-alloy work.** Includes U-6Nb studied with coupled SAXS/WAXS (ORNL) and U-Nb equation-of-state/phase-evolution work. — [ORNL U-6Nb SAXS/WAXS](https://impact.ornl.gov/en/publications/a-coupled-small-and-wide-angle-x-ray-scattering-study-of-phase-tr/); [OSTI 1544740](https://www.osti.gov/biblio/1544740-equation-state-phase-evolution-implications-understanding-dynamic-behavior-nb-alloys) (search listing only)
- **LANL hydrogen–uranium.** LANL's Actinide Research Quarterly has a feature on hydrogen's effect on uranium. — [LANL ARQ](https://www.lanl.gov/media/publications/actinide-research-quarterly/effect-of-hydrogen-on-uranium) (search listing only)
- **Example 3: fast metals data (INL-led ML).** INL helped build an ML model that interprets diffraction patterns "in hours instead of weeks", tested on orthorhombic uranium and CeO2. In a laser melting/solidification experiment with patterns 10 microseconds apart, it predicted structures and when they changed. Experts had previously taken "a week to six months" on hard pattern sets. — [INL feature (2020)](https://inl.gov/feature-story/machine-learning-for-crystal-patterns/)
- **Example 4: metals under load (APS/Argonne).** High-energy XRD maps metal polycrystals in 3D over time while they are heated or loaded. Self-supervised learning plus clustering flagged "rare events" (onset of plasticity, seen as changes in peak shape). It was at least 50× faster than traditional methods and worked on data up to 9× sparser. — [Zheng et al., arXiv 2312.03989 (2023)](https://arxiv.org/abs/2312.03989)

### Inferences
- The presenter's "tracking crystal structure while a material undergoes a reaction" matches this whole category. Likely candidates are hydriding/dehydriding (hydrogen is hard to see with X-rays, which may explain using NMR to confirm amounts) and uranium-alloy phase changes.
- These results all come from the full pipeline: 2D detector image → integrated 1D pattern → peak fits/phase fractions → kinetics plot. This matches the presenter's "3D → 2D → line plots".

### Gaps
- I found no public source naming the presenter's exact material or why NMR is used. The hydrogen-quantification link to NMR is my inference.
- Additively manufactured metals at DOE labs with in-situ XRD were not covered in what I fetched. The Argonne work above is on metal polycrystals generally.

## 2. How containers, cladding and sample environments corrupt diffraction patterns, and how it's handled

### Takeaway
Anything the beam passes through (capillary, window, furnace shield, cladding) adds its own signal and blocks some of the sample's signal. That shows up as (a) extra peaks or rings from crystalline container materials like beryllium, (b) broad humps from glass/quartz, and (c) weaker, distorted sample peaks from absorption. Today it is handled mostly with hardware choices plus "measure the empty container and subtract it", masking and Rietveld refinement. When the container signal is as strong as the sample's, simple subtraction fails.

### Cited Findings
- Beryllium, "mostly transparent to X-rays", still "contaminates the diffraction pattern with a characteristic set of intense powder diffraction rings". Each beam crossing adds its own rings. Because the beryllium has larger random crystallites the rings are uneven, so simple background subtraction is "inadequate" when that background is as strong as weak sample reflections. — [McMonagle & Probert, J. Appl. Cryst. 52 (2019)](https://pmc.ncbi.nlm.nih.gov/articles/PMC6448682/) (older but specific)
- Fixes used there:
  - collect at several detector distances and mask bad regions (Masquerade);
  - add an internal beamstop plus lead pinhole collimator, making the chamber "essentially invisible";
  - replace beryllium with flexible graphite, whose rings are about 10× weaker and smooth, allowing "simple background subtraction".
  - Source: [same](https://pmc.ncbi.nlm.nih.gov/articles/PMC6448682/)
- Absorption and temperature interact: a heated-steel neutron study saw a 15% change in Bragg-edge height at 500 °C and warned that temperature-driven attenuation changes can lead to misreading in-situ heating data. Its sample sat inside two concentric quartz tubes. — [Al-Falahat et al., J. Appl. Cryst. 55 (2022)](https://journals.iucr.org/j/issues/2022/04/00/in5052/)
- Many in-situ cells use thin glass/quartz capillaries (0.5 mm diameter, 0.01 mm wall) partly to avoid beryllium. — [Røren et al., J. Appl. Cryst. (2021)](https://pmc.ncbi.nlm.nih.gov/articles/PMC7941314/)
- In the yttrium hydride study the samples were in double-sealed quartz capillaries. The authors assumed no hydrogen exchange with the quartz rather than testing it. — [OSTI 1878701](https://www.osti.gov/servlets/purl/1878701)
- Neutron facilities document container/empty-can corrections (empty-container subtraction, absorption corrections) as standard steps in Mantid. — [ISIS Mantid data corrections guide](https://www.isis.stfc.ac.uk/Pages/Mantid-QENS-manual-corrections.aspx) (search listing only; QENS-focused)

### Inferences
- With thick metal cladding (e.g., around nuclear fuel) the problem is worse than with a glass capillary. Cladding metal has its own sharp peaks that can overlap the sample's and shift with heat (thermal expansion). It also absorbs strongly and may have texture (preferred grain orientation), making the "empty container" not truly identical to the container during the run.
- This is a natural fit for synthetic data: simulate "sample pattern + container pattern × weight + absorption scaling + noise" with known true answers, then test whether a model or filter can separate them. The presenter's need for surrogate data and filtering tools likely comes from here.

### Gaps
- I found no public paper specifically on ML removal of cladding/container peaks for nuclear fuel XRD. Either it's an open gap or it isn't public (export-controlled or classified work is likely).
- I didn't find quantitative numbers on how much various container materials distort heated XRD of actinides.

## 3. What ML is used on XRD, and the known limits

### Takeaway
Most published work trains CNNs or other neural nets on simulated patterns to identify phases, or crystal system/space group. Some use classic models (random forest, etc.) or matrix-factorization methods for in-situ series. The repeated limits are: few labeled real patterns, a gap between clean simulated and messy real patterns, mixtures of phases, and uncertainty that experts need to see.

### Cited Findings
- Szymanski et al. (Ceder group, Berkeley/LBNL) built an ensemble CNN trained on simulated patterns "augmented with physics-informed perturbations" (sample-prep and synthesis artifacts plus hypothetical solid solutions). A branching algorithm uses the probability outputs to find phase mixtures, and it was benchmarked on real patterns. — [arXiv 2103.16664 (2021)](https://arxiv.org/abs/2103.16664); [Ceder group PDF](https://ceder.berkeley.edu/publications/2021_szymanski_xrd_ML.pdf)
- Follow-up: ML coupled to a real diffractometer so early scans steer later ones. This enabled "in situ identification of short-lived intermediate phases formed during solid-state reactions" on an in-house instrument. — [Szymanski et al., npj Comput. Mater. 9 (2023), OSTI 1969980](https://www.osti.gov/pages/servlets/purl/1969980)
- Constrained non-negative matrix factorization (Maffettone, Daly, Olds) splits a stream of in-situ XRD/PDF patterns into a few component patterns plus their weights over time. Physical constraints improve results, and users can adjust constraints live as data streams in. — [arXiv 2104.00864 (2021)](https://arxiv.org/abs/2104.00864)
- Greasley & Hosein compared "conventional supervised learning algorithms in lieu of deep learning" for multi-phase ID and quantification. They trained on very limited experimental data, then added simulated data to test generalization. — [arXiv 2211.08591 (2022)](https://arxiv.org/abs/2211.08591) (abstract only; specific models and numbers not seen)
- Other quantification work: deep neural network phase quantification from XRD; optimization-based supervised phase-fraction estimation. — [PMC11364039](https://pmc.ncbi.nlm.nih.gov/articles/PMC11364039/); [arXiv 2210.10867](https://arxiv.org/abs/2210.10867) (search listing only)
- INL's model uses about 500,000 crystal information files as references. It "doesn't give results with 100% certainty but can suggest solutions quickly". — [INL feature (2020)](https://inl.gov/feature-story/machine-learning-for-crystal-patterns/)

### Inferences
- The presenter's comparison (random forest, NN, elastic net, linear regression) looks like a regression task: predicting a continuous value from a pattern, such as phase fraction, temperature or quantity (matching "NMR confirms quantities"). Elastic net and linear regression are interpretable baselines, random forest gives feature importance, and the NN gives flexibility. This is a common ladder when labeled data is scarce.
- Since each real in-situ run gives highly correlated patterns from one sample, random train/test splits can overstate accuracy. Splitting by run or sample is safer. This is an inference, not sourced.

### Gaps
- I could not open the full npj papers, so specific accuracy figures for simulated-vs-real models are missing here.
- I found no public head-to-head of RF vs elastic net vs NN on in-situ heated XRD inside containers.

## 4. How synthetic/surrogate XRD data is generated, and sim-to-real gaps

### Takeaway
The standard recipe:
1. Take crystal structures from Materials Project, COD or ICSD.
2. Compute ideal peak positions and intensities (pymatgen XRDCalculator, GSAS-II, Dans_Diffraction, VESTA, etc.).
3. Make the pattern realistic: peak broadening (crystallite size), lattice strain or expansion (peak shifts), texture, background, noise, zero shift, and mixtures.

Recent big datasets suggest well-augmented simulations can transfer to real data. But this evidence is for clean lab-style patterns, not patterns through containers at high temperature.

### Cited Findings
- SimXRD-4M: 4,065,346 simulated patterns from 119,569 Materials Project structures, each under 33 conditions.
  - Physics included: grain size, orientation, internal stress, inelastic scattering, thermal vibration, zero shift, noise, detector geometry, background; temperature variation also mentioned.
  - Setup: Cu-target, 2θ from 10° to 80°.
  - Code and data at github.com/Bin-Cao/SimXRD.
  - Models trained only on SimXRD reached RRUFF (real) space-group accuracy of 0.766 vs 0.758 on simulated test data.
  - Source: [SimXRD-4M, arXiv 2406.15469 / ICLR 2025](https://arxiv.org/html/2406.15469v2)
- SIMPOD, a simulated powder-diffraction benchmark built from COD, was published in Scientific Data (2025). — [SIMPOD PDF](https://cinfonia.uniandes.edu.co/wp-content/uploads/2026/03/s41597-025-05534-3.pdf) (search listing only)
- pymatgen has `pymatgen.analysis.diffraction.xrd.XRDCalculator` to compute patterns from structures. SCM's docs show simulating XRD from a CIF. — [pymatgen xrd.py source](https://github.com/materialsproject/pymatgen/blob/v2022.0.9/pymatgen/analysis/diffraction/xrd.py); [SCM example](https://www.scm.com/doc/PythonExamples/xrd/) (search listing only)
- Szymanski's training set used physics-informed perturbations and hypothetical solid solutions to cover off-stoichiometry. — [arXiv 2103.16664](https://arxiv.org/abs/2103.16664)

### Inferences
- Temperature effects for a 3-week demo can be approximated without special software:
  - **Thermal expansion:** scale lattice parameters by (1 + αΔT) → peaks shift left.
  - **Thermal vibration:** larger Debye–Waller factor → high-angle peaks get weaker.
  - **Phase transition:** blend phase A into phase B with a JMAK-style S-curve over temperature or time, as in the U–8Mo kinetics study.
  - **Container:** add a fixed set of container peaks and an amorphous hump, and scale sample intensity down for absorption.
- The sim-to-real gap is likely biggest for exactly the presenter's case (in-situ, inside containers, hot). Public benchmarks test on clean room-temperature patterns like RRUFF.

### Gaps
- I didn't confirm whether pymatgen's XRDCalculator directly takes a temperature or Debye–Waller input; it likely needs manual lattice scaling. Check the docs.
- GSAS-II and Dans_Diffraction documentation was not fetched in this pass.
- I found no paper measuring the sim-to-real gap specifically for in-situ, container-corrupted, high-temperature patterns.

## 5. Visualization tools, and what's missing (pattern changes ↔ 3D crystal structure)

### Takeaway
Tools for the 1D/2D side are mature:
- waterfall and heatmap plots of patterns vs temperature or time;
- sequential Rietveld refinement viewers;
- 2D detector "cake" images.

Separate tools show 3D crystal structures (VESTA, Crystal Toolkit). I found no tool that links the two interactively, e.g. "click a peak at 450 °C → see which atomic planes made it and how the unit cell changed". This looks like an open gap, but not proven.

### Cited Findings
- Reel1.0 (Aarhus, JOSS 2021) is a PyQt GUI for sequential/parametric refinements from in-situ and operando studies. It shows observed/calculated/residual 1D plots, 2D heatmaps across the series and parameter plots, linked by movable cursors. — [Reel1.0, JOSS](https://joss.theoj.org/papers/10.21105/joss.03546.pdf)
- SeriesXRD (PyPI, v0.5.0, Aug 2026, single maintainer) offers pyFAI-based batch reduction, waterfall plots, correlation heatmaps, peak-location maps, 2D "cake" images and per-frame temperature metadata. — [SeriesXRD on PyPI](https://pypi.org/project/seriesxrd/) (new and small; maturity unknown)
- Crystal Toolkit (Materials Project, 2023) is an open-source web framework for interactive crystal structure viewing, with components for simulated powder and single-crystal diffraction patterns. It powers the Materials Project website and aims to bring algorithms to scientists without programming training. No formal usability test results are reported. — [Horton et al., arXiv 2302.06147](https://web3.arxiv.org/abs/2302.06147)
- pdCIFplotter visualizes powder diffraction data in pdCIF format. — [pdCIFplotter](https://www.academia.edu/85016104/pdCIFplotter_visualizing_powder_diffraction_data_in_pdCIF_format) (search listing only)
- The yttrium hydride study used pyFAI to integrate 2D detector images into 1D patterns. This is the standard "2D → line plot" step. — [OSTI 1878701](https://www.osti.gov/servlets/purl/1878701)

### Inferences
- A solo demo could fill the "linked views" gap with Crystal Toolkit or a three.js/Plotly front end:
  - a heatmap of simulated patterns vs temperature;
  - click a row → 1D pattern;
  - click a peak → highlight its (hkl) plane in the 3D unit cell;
  - the cell grows or switches phase as temperature changes.
- pymatgen's XRDCalculator returns hkl labels per peak, which makes the peak → plane link possible (verify).

### Gaps
- I did not confirm that no such linked pattern↔3D tool exists. Searches were limited, and commercial tools (Bruker, Malvern Panalytical HighScore) were not examined.

## 6. Evidence that interactive or 3D visualization speeds interpretation

### Takeaway
I found no controlled user study showing that interactive or 3D visualization makes scientists interpret in-situ XRD faster. The evidence is indirect: claims of slow expert analysis, plus tools built for accessibility and real-time interactivity.

### Cited Findings
- Experts took "a week to six months" to return answers on hard diffraction pattern sets. INL's ML cut this to hours. This is about automation, not visualization. — [INL feature (2020)](https://inl.gov/feature-story/machine-learning-for-crystal-patterns/)
- Constrained NMF was designed so a researcher can adjust constraints interactively while data streams in during time-sensitive experiments. — [arXiv 2104.00864](https://arxiv.org/abs/2104.00864)
- Crystal Toolkit claims better accessibility for non-programmers but reports no formal usability testing. — [arXiv 2302.06147](https://web3.arxiv.org/abs/2302.06147)
- A 2026 arXiv paper on large data acquisition and analytics at synchrotron facilities exists. — [arXiv 2602.05837](https://arxiv.org/html/2602.05837v1) (search listing only; not checked for user-study content)

### Inferences
- A demo could include its own tiny evaluation, such as timing how fast someone finds the transition temperature with a static plot vs the linked view. That would be a genuine (small) contribution, since published evidence is missing.

### Gaps
- No user-study evidence found. This is a real gap in the literature, as far as these searches show.

## 7. Public datasets and open tools a solo developer could use in ~3 weeks

### Takeaway
All of these are free, run on a laptop, and need no special hardware:
- **Structures:** Materials Project / COD.
- **Pattern simulation:** pymatgen XRDCalculator, plus SimXRD's simulator code for realistic artifacts.
- **Real test patterns:** RRUFF.
- **Baseline in-situ analysis:** NMF from scikit-learn, or the constrained-NMF idea.
- **Front ends:** Crystal Toolkit, Plotly/Dash, three.js.

### Cited Findings
- Materials Project structures (MP-2024.1, 154,718 structures in Jan 2024) were the source for SimXRD-4M. Simulator code, dataset and benchmark models are open at github.com/Bin-Cao/SimXRD. — [SimXRD-4M](https://arxiv.org/html/2406.15469v2)
- RRUFF is used as the real-data test set for simulation-trained models. — [SimXRD-4M](https://arxiv.org/html/2406.15469v2)
- SIMPOD is a COD-based simulated benchmark. — [SIMPOD](https://cinfonia.uniandes.edu.co/wp-content/uploads/2026/03/s41597-025-05534-3.pdf) (search listing only)
- pymatgen XRDCalculator. — [source](https://github.com/materialsproject/pymatgen/blob/v2022.0.9/pymatgen/analysis/diffraction/xrd.py)
- Crystal Toolkit (Dash-based web components, including diffraction). — [arXiv 2302.06147](https://web3.arxiv.org/abs/2302.06147); [PyPI](https://pypi.org/project/crystal-toolkit/)
- Reel1.0 and SeriesXRD are reference designs for heatmap/waterfall UIs. — [Reel1.0](https://joss.theoj.org/papers/10.21105/joss.03546.pdf); [SeriesXRD](https://pypi.org/project/seriesxrd/)
- pyFAI handles 2D-image → 1D-pattern integration if simulated 2D detector images are wanted. — [OSTI 1878701](https://www.osti.gov/servlets/purl/1878701)

### Inferences
Problem-shaped 3-week demo candidates (for later choice, not recommendations yet):
- (a) Synthetic in-situ heating generator with container corruption, plus a benchmark comparing linear/elastic net/RF/NN on predicting phase fraction. This mirrors the presenter's list.
- (b) Linked heatmap ↔ 1D pattern ↔ 3D unit cell viewer.
- (c) Container-peak filtering tool (subtract or NMF-separate a known container signal) tested on synthetic ground truth.

Public phase-transition examples to simulate include well-known polymorph changes with Materials Project structures for both phases (e.g., α→β quartz, iron bcc→fcc). Uranium phases may also be in MP or COD (verify).

### Gaps
- I didn't verify which uranium or uranium-hydride structures are available in COD or Materials Project.
- I didn't check public in-situ XRD time-series datasets (e.g., beamline open data portals). A real heated-series dataset for testing was not located.
