# Nuclear/Radiation Education and Immersive Training: Games, XR Simulators, AI Tutors — Need, Existing Work, Evidence

## 1. Why DOE cares (workforce + literacy) and what tools already exist

### Takeaway
DOE expects a large nuclear workforce gap (375,000+ skilled workers by 2050), and its main education response so far is roadmaps, grants and university reactor access, not polished games. Educational reactor and radiation sims do exist (IAEA PC simulators, a university AP1000 game, a TU Delft VR radioactivity lab, Argonne XR digital twins), but most have no published learning evaluation.

### Cited Findings
- DOE projects the nuclear sector will need **more than 375,000 skilled workers by 2050**, both to keep current plants running and to deploy next-generation reactors — [ANS Nuclear News, Nov 2026](https://www.ans.org/news/article-8538/building-nuclears-nextgen-workforce/)
- ORAU's Nuclear Energy Academic Roadmap (NEAR) has 70+ recommendations in four pillars: **career awareness**, pipeline/pathway development, financial support and shared academic resources. The career-awareness group cut about 20 recommendations to 6 priorities and plans a turnkey guide to help K-12 teachers fit nuclear content into crowded schedules — [ANS](https://www.ans.org/news/article-8538/building-nuclears-nextgen-workforce/); [ORAU NEAR](https://orau.org/nuclear-energy-academic-roadmap/index.html)
- The Energy & Natural Resources (ENR) Career Cluster has been adopted by 30+ states. A Pathway to Trades Summit (Oak Ridge, May 2026) focused on electricians, welders and other trades — [ANS](https://www.ans.org/news/article-8538/building-nuclears-nextgen-workforce/)
- DOE-NE runs related grants, e.g. "$49M to Enhance Nuclear Safety Training and Workforce Development" and awards to widen student access to university research reactors (titles only seen in search results; details not fetched) — [energy.gov](https://www.energy.gov/node/4857267); [energy.gov](https://www.energy.gov/node/4855563)
- **Argonne (DOE lab)** tested gaming/XR tech to train the nuclear workforce. It built a digital twin of the 220+ heater zones at its METL liquid-metal test facility, linked to live data, plus a virtual 800-gallon sodium tank with labeled valves/pipes tied to QR codes. The stated reason: today's workers grew up with games and devices, and the industry needs to recruit and train them. A single plant employs 500–800 workers (NEI figure). **No quantitative learning results were reported**; one headset was judged too heavy for daily use — [Argonne](https://www.anl.gov/article/argonne-tests-gaming-technology-to-train-nuclear-workforce)
- **Kennesaw State (Apr 2026):** engineering and game-design faculty built a video game simulating the **AP1000** reactor (incl. passive safety systems) for students, including high schoolers. Players follow guided tasks, make decisions and get immediate feedback. Effectiveness **not yet evaluated** — [KSU News](https://www.kennesaw.edu/news/stories/2026/engineering-game-design-nuclear-science-interactive-learning.php); related student poster: [KSU Digital Commons](https://digitalcommons.kennesaw.edu/undergradsymposiumksu/spring2025/spring2025/78/)
- **IAEA** gives free PC-based "basic principle" reactor simulators (PWRs incl. an integral PWR/SMR, VVER-1000, AP-600, BWR/ESBWR, PHWR/ACR-700; HTGR and SFR in development) to member-state institutions. Requests need official government sign-off. IAEA says they are **introductory education tools, not for operator training or licensing** — [IAEA](https://www.iaea.org/node/23517)
- **TU Delft "Radioactivity" VR app:** students handle sources, detectors and shielding to see radiation fall off with distance and barriers; physics "designed to match real-world." Built because students were often barred from real radioactivity experiments for safety reasons and only two educators covered the country. One teacher can monitor up to 20 students. **No formal evaluation reported.** It is not a cloud chamber — [TU Delft NewMedia Centre](https://newmediacentre.tudelft.nl/radioactivity/)
- An AR cloud-chamber radioactivity experiment exists in the literature (Monash, "safe augmented reality experimentation on cloud chamber radioactivity"; title only, not read) — [Monash](https://research.monash.edu/en/publications/safe-augmented-reality-experimentation-on-cloud-chamber-radioacti/)
- ESA has a classroom guide for building a real cloud chamber ("radioactivity in a cosmic setting") — [ESA](https://www.esa.int/Education/Teachers_Corner/Cloud_chamber_-_radioactivity_in_a_cosmic_setting_Teach_with_space_P03)
- ASEE papers on nuclear education games/sims came up in search (not read) — [ASEE 1](https://peer.asee.org/47063.pdf); [ASEE 2](https://nemo.asee.org/public/conferences/374/papers/50839/download)

### Inferences
- The "need" story DOE presenters can stand behind: big workforce gap + career-awareness priority in NEAR + K-12 teachers short on time and materials. A free, browser-based, teacher-friendly sim fits the "shared academic resources" and "career awareness" pillars.
- Pattern across existing tools: lots of builds, very few measured outcomes. An evaluation plan (even a small pre/post quiz) would set a student project apart.
- A real cloud chamber needs dry ice/isopropyl alcohol and a radioactive source or cosmic rays. A virtual one fixes access and safety issues and can show what a real one can't (labeling alpha vs beta vs muon tracks, changing source type on demand).

### Gaps
- No public info found on "Nuclear Sim City" or the "Radiation Cloud Chamber XR Simulator" as named DOE projects; they may be internal or new.
- Did not verify specific ORNL/INL/NNSA outreach apps, NEI's materials, "Navigating Nuclear" (Discovery Education/API program), or PhET's nuclear sims — no fetched source.
- NNSA workforce-pipeline numbers not found.

## 2. Evidence for games/XR/simulation in learning; when it works vs. not

### Takeaway
Simulation/VR has a moderate positive average effect (around g ≈ 0.4–0.5 for practical skills), but **more immersion does not mean more learning**: desktop VR did as well as or better than headsets in a 2024 meta-analysis, and a well-known experiment found headset VR raised presence but lowered learning. Design (practice, feedback, low extra load) matters more than the hardware.

### Cited Findings
- 2024 meta-analysis (International Journal of STEM Education) of **37 controlled experiments (72 effect sizes, 2000–2022)**: VR had a moderate positive effect on practical skills, **Hedges' g = 0.477** — [Springer, IJ STEM Ed 2024](https://link.springer.com/article/10.1186/s40594-024-00487-2)
  - Low-immersion VR (PC, tablet, phone) **g = 0.615** vs. high-immersion headset **g = 0.377**; difference not significant.
  - Practice-based approach had the largest effect (g = 0.842).
  - Medicine g = 0.790 (only significant subject); **engineering g = 0.115 and science g = 0.113, both small and non-significant**.
  - Limits: high heterogeneity (I² = 83.7%), possible publication bias (Egger p = 0.0036).
- **Makransky, Terkildsen & Mayer (2019), Learning & Instruction:** 52 university students did a science lab simulation on desktop vs. headset VR. Headset VR gave **more presence (d = 1.30) but less learning (d = 0.80)** and higher EEG-measured cognitive load (d = 0.59) — [iMotions summary](https://imotions.com/blog/adding-immersive-virtual-reality-to-a-science-lab-simulation-causes-more-presence-but-less-learning)
- Digital games meta-analysis: Clark, Tanner-Smith & Killingsworth (2016), *Review of Educational Research* 86(1), 79–122, covering 2000–2012 studies (effect sizes not on the fetched page) — [SRI](https://sri.com/publication/digital-games-design-and-learning-a-systematic-review-and-meta-analysis-brief)
- Other VR meta-analyses seen in search (not read): World Bank VR training meta-analysis; TUM "Potential of Immersive VR to Enhance Learning" — [World Bank](https://documents1.worldbank.org/curated/en/204701616091079027/pdf/Meta-Analysis-Assessing-the-Effects-of-Virtual-Reality-Training-on-Student-Learning-and-Skills-Development.pdf); [TUM](https://www.edtech.tum.de/?p=2606)

### Inferences
- Having no headset is not a real weakness: the evidence supports a desktop/web build as about as good.
- "Wow factor" (presence) is not the same as learning. A demo should show a learning mechanic (predict → act → feedback), not just visuals.
- Science/engineering effects were small, so a nuclear sim should be humble about its claims and include a way to measure learning.

### Gaps
- Did not retrieve exact effect sizes from Clark et al. (2016) or Wouters et al. (2013). Commonly cited values (about g ≈ 0.3 for games vs. non-game teaching) are from memory and **not verified here**.
- No study found measuring learning from a nuclear-specific game or a virtual cloud chamber.

## 3. Negative transfer / "bad habits" from simulation training

### Takeaway
"Training scars" — habits copied from unrealistic practice — are a real, long-discussed idea in firearms and police training, but the famous example (officers dying with spent brass in their pockets, Newhall 1970) is a **myth**. The documented version is milder. The practical fix is to match the motions and decisions you care about (functional fidelity) and give correct feedback, and to keep games to awareness rather than procedures.

### Cited Findings
- The Newhall (1970) "pocket full of brass" story is false: Officer James Pence had no brass in his pocket, and crime scene photos show his six empty shells on the ground — [Lucky Gunner](https://www.luckygunner.com/lounge/gunfight-myth-a-pocket-full-of-brass/amp/)
- A documented case: Bill Jordan's *No Second Place Winner* (about 5 years before Newhall) describes officer Sam McKone finding his pocket full of fired cases after a gunfight, pocketed without noticing; he survived. Jordan's lesson: "people will automatically do what they have been trained to do, provided that training has been thorough and intensive" — [Lucky Gunner](https://www.luckygunner.com/lounge/gunfight-myth-a-pocket-full-of-brass/amp/)
- Firearms trainers use "training scars" for this habit-transfer problem — [Active Response Training](https://www.activeresponsetraining.net/training-scars); [Buckeye Firearms](https://www.buckeyefirearms.org/node/10767)
- IAEA explicitly limits its free reactor simulators to education, **not operator training** — an example of scoping a sim to avoid teaching wrong procedures — [IAEA](https://www.iaea.org/node/23517)
- Military/NASA reports on simulator fidelity and transfer came up in search (not read): Champney et al., "An examination of virtual environment training fidelity on training effectiveness" — [ResearchGate](https://researchgate.net/profile/Roberto-Champney/publication/316612165_An_examination_of_virtual_environment_training_fidelity_on_training_effectiveness/links/5b7f0584a6fdcc5f8b636dfc/An-examination-of-virtual-environment-training-fidelity-on-training-effectiveness.pdf); [DTIC](https://apps.dtic.mil/sti/pdfs/ADA493584.pdf); [NASA NTRS](https://ntrs.nasa.gov/api/citations/20190001997/downloads/20190001997.pdf)

### Inferences
- This supports the DOE speaker's point: games for **awareness/concepts** (how fission, control rods and decay heat work; why shielding works) are low-risk; training **specific motor procedures** needs high fidelity and validation.
- For a reactor or cloud-chamber sim, the "bad habit" risk is mostly **wrong mental models** (e.g., a reactor that responds instantly to rods, or radiation shown as visible glowing clouds). Fix: use real physics (point kinetics, inverse-square, real track shapes) and label any simplifications on screen.

### Gaps
- Could not fetch the Champney fidelity paper or a peer-reviewed study with a measured negative-transfer case (aviation/VR). The weapon-reload example the DOE speaker gave was not found in sources.

## 4. ADDIE model for XR/serious games

### Takeaway
ADDIE = Analysis, Design, Development, Implementation, Evaluation — a standard instructional design process. In VR work, researchers argue for a "dynamic" ADDIE with evaluation at every phase, and experts rank **interactive feedback design** as the top factor.

### Cited Findings
- ADDIE overview (five phases) — [Wikipedia](https://en.wikipedia.org/wiki/ADDIE_model)
- Li & Sun (NYCU Taiwan; around 2022+), "Identifying key factors of dynamic ADDIE model for instructional virtual reality design": a fuzzy Delphi study with 9 professors and 9 teachers kept **23 key factors** — [UCL Discovery](https://discovery.ucl.ac.uk/10201194/1/Manuscript_VR%20ADDIE_ILE_AOM.pdf)
  - Analysis: focus groups, learner observation, surveys
  - Design: expert surveys, multimedia principles, storyboarding
  - Development: choosing the tool (e.g., Unity) and display (e.g., HTC Vive), 3D modeling, **interactive feedback design (ranked highest)**
  - Implementation: prior-knowledge test, pre-class and in-class instruction, formative assessment
  - Evaluation: formative evaluation at each phase plus summative tests and surveys. Formative evaluation ranked top, supporting a non-linear "dynamic" ADDIE.
  - Limit: measures expert agreement, not learning outcomes.
- Other ADDIE+VR applications seen (not read), e.g. disaster nursing VR — [J-STAGE](https://www.jstage.jst.go.jp/article/hedn/12/1/12_2024-ABST13/_article/-char/en)

### Inferences
- In a 3-week solo project, ADDIE maps onto: week 1 Analysis+Design (learning objectives, storyboard), week 2 Development, week 3 Implementation+Evaluation (pilot with a few peers, pre/post quiz). Showing this mapping signals instructional design literacy to IST/METIL reviewers.

### Gaps
- No peer-reviewed study comparing ADDIE vs. other models (e.g., SAM, agile) for XR outcomes was found.

## 5. Learning-by-teaching / teachable agents, incl. LLM-based

### Takeaway
Learning by teaching has solid foundational evidence (Betty's Brain, the "protégé effect"), and early LLM teachable-agent studies show gains. The main risk is that LLMs are "too smart": students end up being told answers instead of teaching. Good designs limit what the agent knows and make it ask "why" questions.

### Cited Findings
- **Protégé effect (foundational, 2009):** Chase, Chin, Oppezzo & Schwartz, *J. Science Education & Technology* 18(4), 334–352. With Betty's Brain, 8th graders who believed they were teaching an agent spent more time on learning activities and learned more, with the **biggest benefit for lower-achieving students**. 5th graders treated agents socially, took responsibility and acknowledged errors more. Proposed reasons: responsibility, revision-friendly setting, protecting students' egos from failure — [Stanford](https://purl.stanford.edu/zm369yx3532)
- **AlgoBo / TeachYou (CHI 2024, KAIST/Stanford):** GPT-4 tutee chatbot. A plain GPT-4 tutee seemed "overly competent": of 546 messages, 244 were knowledge-telling and only **15 knowledge-building**. Fixes: a "Reflect-Respond" pipeline holding the agent's knowledge in a limited JSON state (an empty state scored zero on quizzes), and "mode-shifting" where the agent asks why/how questions every third message, which increased knowledge-building talk (p = 0.03, d = 0.71). A "Teaching Helper" flagged bad teaching patterns, but there was no significant metacognition gain. n = 40 — [arXiv 2309.14534](https://arxiv.org/html/2309.14534v3)
- **Teachable ChatGPT in programming (arXiv 2412.15226):** 41 CS students; teaching a GPT-4 agent vs. control gave higher knowledge scores (adjusted 11.86 vs 10.53), better code clarity/readability, fewer submissions (1.95 vs 2.90), and higher self-efficacy. **No gain in code correctness**, likely because GPT-4 wrote correct code so students got no bug-fixing practice. Authors suggest a weaker model or deliberately flawed output. Limits: small sample, short-term, no retention test — [arXiv 2412.15226](https://arxiv.org/html/2412.15226v1)
- Other recent work seen (not read): LLM teachable agent in music education (learning gains and cognitive load); students as instructors of LLMs in CS education; "Chrysalis" comparing active teaching vs. passive learning with AI agents — [arXiv 2504.00636](https://ar5iv.arxiv.org/html/2504.00636); [arXiv 2508.05979](https://arxiv.org/pdf/2508.05979); [arXiv 2510.05271](https://arxiv.org/html/2510.05271v1); [BEA 2025](https://aclanthology.org/2025.bea-1.19)

### Inferences
- The student's "explain to AI virtual employees who then test you" idea has direct support (protégé effect, AlgoBo). To avoid known pitfalls, the employees should: (a) start with limited knowledge and only "know" what the player taught them, (b) ask why/how questions, (c) sometimes make realistic mistakes for the player to catch, and (d) have their final "test" graded against a fixed answer key, not the LLM's own judgement, to limit hallucination.
- Risk to flag for nuclear content: an LLM agent could confidently say wrong physics. Ground it in a small, checked fact sheet. This also lines up with UCF's need to self-regulate AI tool use (log prompts, disclose AI use, no student data sent out).

### Gaps
- No LLM teachable-agent study in nuclear/radiation education found.
- No long-term retention evidence for LLM teachable agents.

## 6. UCF IST / METIL connection to this kind of work

### Takeaway
METIL (Mixed Emerging Technologies Integration Lab) at UCF IST is led by David Metcalf and focuses on learning tech, simulation and visualization. No public DOE or nuclear project link was found.

### Cited Findings
- David Metcalf, Ph.D., Associate Research Professor, directs METIL at UCF IST. METIL was founded to bridge corporate learning and simulation techniques with non-profit and social entrepreneurship. Areas: simulation, mobilization, visualization systems, operational excellence. Past industry clients: 3Com, Fujitsu, FedEx Ground, Tyco. **No DOE/energy/nuclear mention** on the page — [UCF IST](https://www.ist.ucf.edu/?p=471)
- IST describes itself as a partner for advancing technologies (page not read in detail) — [UCF IST](https://www.ist.ucf.edu/?p=3758)

### Inferences
- METIL's learning-tech focus fits an education/awareness game better than a high-fidelity operator trainer.

### Gaps
- No public evidence found of UCF IST–DOE nuclear education projects; the winternship's DOE partnership may be recent or unpublicized.

## 7. Tools/assets a solo dev could use in about 3 weeks

### Takeaway
A web demo is realistic: free reference sims exist (IAEA, for comparison only), and the physics needed (reactor point kinetics, inverse-square shielding, simple particle tracks) is textbook-level. Engine choices (Three.js/Unity WebGL/Godot) were not checked against sources here.

### Cited Findings
- IAEA basic-principle PC simulators are free but need official member-state approval, so they are not practical to obtain in 3 weeks; useful as design references — [IAEA](https://www.iaea.org/node/23517)
- TU Delft's radioactivity VR shows a working feature set: sources, detectors, shielding, distance falloff, teacher monitoring, tutorial level — [TU Delft](https://newmediacentre.tudelft.nl/radioactivity/)
- Li & Sun list Unity as a typical VR development tool in ADDIE's Development phase — [UCL Discovery](https://discovery.ucl.ac.uk/10201194/1/Manuscript_VR%20ADDIE_ILE_AOM.pdf)

### Inferences
- A browser build (Three.js or Unity WebGL) matches "no headset" and the evidence that desktop VR works about as well.
- Reactor core: one-group point kinetics with one delayed-neutron group is a few lines of code and gives realistic delayed response (avoids the "instant reactor" wrong mental model).
- Cloud chamber: draw alpha (short, thick, straight), beta (long, thin, wiggly), muon (long, straight) tracks with randomized rates by chosen source.

### Gaps
- Did not verify open-source point-kinetics libraries, Geant4 web alternatives, PhET nuclear sims, or Roblox/Minecraft Education nuclear content — no fetched source. These need checking before citing.
