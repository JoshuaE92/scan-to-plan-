# Smart Identify: research (Dec 22, 2026)

Question: how should the app work out what each scanned object is, and should we train our own model?

Status marks: ✅ read at the source · ⚠️ search summary or partial read only · ❓ not confirmed

## Recommendation
1. **Now:** use an existing image AI on photo crops from the scan. Every answer is a suggestion that a person confirms.
2. **Then, only if the first step works by Dec 30:** train a small offline detector with Apple's Create ML for **three** things: hazard signs, drums, gas cylinders.
3. **Do not train** a "radioactive device" recognizer. We found no open photo set for it, and a photo cannot show that something is radioactive.
4. Test both on the same photos, which neither has seen.

## 1. What to recognize
| Object | Why it matters | How to handle it |
|---|---|---|
| Hazard sign or label (including the radiation trefoil) | Direct written evidence of a hazard | AI now; detector class 1 |
| Drum / barrel | Standard waste container | AI now; detector class 2 |
| Gas cylinder | Pressure or fire hazard; can block a route | AI now; detector class 3 |
| Crate, transport case, bulk container (IBC) | May hold something; affects access | AI only |
| Possible source device (radiography camera, portable gauge, irradiator) | What a recovery team looks for | AI may say "possible"; always goes to "check before entry" |
| Anything unclear | The unknowns are the point | "Unknown", goes to "check before entry" |

The class choices are our judgment, based on these sources:
- ✅ GAO-14-293 describes radiography cameras, well logging sources and irradiators, and reports thefts of radiography cameras: https://www.gao.gov/assets/gao-14-293.pdf
- ✅ Georgia EPD's public guide shows portable gauges, radiography devices and XRF analyzers with typical colors and weights, and notes they may sit inside a labeled transport case: https://epd.georgia.gov/document/pdf/common-devices-containing-radioactive-materials-revised-apr-2008/download
- ✅ NRC: the warning symbol is a magenta or black trefoil on yellow: https://www.nrc.gov/reading-rm/basic-ref/glossary/radiation-warning-symbol.html
- ✅ NRC: devices with radioactive material have wrongly ended up as scrap metal: https://www.nrc.gov/materials/miau/miau-reg-initiatives/orphan.html
- ⚠️ IAEA has a recognition manual (Nuclear Security Series 5) and a device catalogue with photos. Catalogue access is restricted. The manual's PDF would not load for us: https://www-pub.iaea.org/MTCD/publications/PDF/Pub1278_web.pdf

**Rule for the app (our safety rule):** no sign seen does NOT mean safe. Never show "safe" or "clear".

## 2. Data
| Source | Contents | License | Verdict |
|---|---|---|---|
| HAZMAT-13 | 1,685 original images, 13 sign classes including Radioactive, boxes and masks | ✅ MIT on the repo; images are on Google Drive (not opened) | **Use first for signs.** Use the originals, not the 52,845 augmented copies |
| CylinDeRS | 7,060 images, about 25,260 cylinders | ✅ paper CC BY; ⚠️ dataset CC BY 4.0 per search listing | **Use for cylinders.** Check the license at download. 800 images contain people |
| Manchester nuclear 3D assets | 200 L barrel, 500 L drum, IBC, crate, pallet, fire extinguisher and more; 2.8 GB in total | ✅ CC BY 4.0 (figshare record) | **Use for synthetic drum images** (Barrel.zip is 7.8 MB). Credit the authors |
| Open Images V7 | Has a "Barrel" class: 106 images in validation + test | ⚠️ annotations CC BY 4.0; photos listed as CC BY 2.0, Google says to verify each one | Possible for drums. ❓ Many may be wooden barrels. "Drum" may mean the instrument |
| Roboflow Hazmat Placards (Digital ERG) | 2,563 images | ⚠️ CC BY 4.0 per search listing | Backup for signs |
| Our own props photos | Drums, signs and cylinders in real rooms | Ours | **Needed.** Closest match to what the app will see |

Not useful:
- `tastangh/hazmat-barrel-detection`: ✅ no license, so all rights are reserved.
- Nuclear waste RGB-D set (arXiv 1703.06370): ✅ 217 small items such as bottles, gloves and pipe joints. No drums. ❓ No download found.
- LogiScope-VQA: ✅ CC BY-NC-SA, so non-commercial and share-alike.

**Weakest area: drums.** We found no ready-made, clearly licensed set of industrial drum photos. The plan is Manchester renders plus our own photos, with some filtered Open Images.

Links: https://github.com/mrl-amrl/HAZMAT13 · https://pmc.ncbi.nlm.nih.gov/articles/PMC11859601/ · https://figshare.manchester.ac.uk/articles/code/3D_Simulation_Assets_for_Nuclear_Environments_Gazebo_Format_/25224974 · https://storage.googleapis.com/openimages/web/factsfigures_v7.html · https://universe.roboflow.com/digital-erg/hazmat-placards

## 3. Which model
**Evidence**
- ✅ SafeSceneReason (Aug 2026 preprint), 84 hazard-identification questions: the six proprietary or large models scored 54% to 89%. Useful, but not enough to trust without review. These are questions about workplace scenes, not our task. https://arxiv.org/abs/2608.09230
- ✅ LogiScope-VQA (Sept 2026 preprint): even top commercial models show a significant gap to human performance on warehouse hazards. https://arxiv.org/abs/2609.09790
- ⚠️ Mine personnel study (2026): trained detectors reached F1 0.84 to 0.87; detectors used without training reached 0.32 to 0.55. It had about 25,000 training images and looked for people, so it shows training helps, not what score we would get. https://www.mdpi.com/1424-8220/26/17/5646
- ✅ CylinDeRS: best trained model reached 91% mAP for finding gas cylinders.

| | Image AI (cloud) | Create ML detector | Ultralytics YOLO |
|---|---|---|---|
| Training data | None | Some | Some |
| Works offline | No | Yes | Yes |
| Can explain and say "unknown" | Yes, but can be confidently wrong | No, only label + score | No, only label + score |
| License | Paid API | Apple tool, no copyleft | ✅ Vendor says: open-source the whole project (AGPL-3.0) or buy a license |
| Fit | **Step 1** | **Step 2** | Avoid unless Create ML falls short |

- ⚠️ Apple's guidance for Create ML transfer learning is as few as 80 examples per class, iOS 14 or later (search summary of Tech Talk 10155; the page has no readable transcript). Treat 80 as a minimum. https://developer.apple.com/videos/play/tech-talks/10155
- ❓ No speed figures found for iPhone 15 Plus. We check saved photos, not live video, so speed matters less. Measure it on the phone.

**Practical details for the image AI (Claude docs)** ✅ https://platform.claude.com/docs/en/build-with-claude/vision
- Rotated images, and images under 200 pixels, raise the risk of mistakes. **Our keyframes are saved sideways, so rotate them 90° clockwise before sending.** Crop with some margin.
- A 1000×1000 photo is 1,296 tokens, about half a cent of input on Opus 5.6. All 24 objects in the house scan would be about $0.12 plus the text and the answers.
- Structured outputs can request fixed JSON fields, but models later than Claude 5.5 may still miss the schema, so the app must handle a bad reply. https://platform.claude.com/docs/en/build-with-claude/structured-outputs

## 4. A fair test
1. Take about 50 photos: drums, signs, cylinders, ordinary look-alikes (trash can, water heater, plain yellow sign) and unclear shots.
2. Write down the right answers **before** running any model.
3. Keep test photos separate by **room and prop**, not just by photo. Two shots of the same bin in training and test would inflate the score.
4. Report three numbers: right, said "unknown", and **confidently wrong**. The last one matters most for safety.
5. Run the image AI and the detector on the same photos.
6. State the sample size. With 50 photos, 80% right really means roughly 67% to 89% (95% interval).

Pitch line: "On N photos it had never seen, it got X right, said unknown on Y, and was confidently wrong on Z."

## 5. Build order
1. Props scan on the LiDAR phone (blocks everything else).
2. One object: tap → rotate and crop the best photo → image AI → keep / edit / reject. AI tags need their own look; today all pins look the same.
3. Run it over every object, and add the "check before entry" list.
4. Run the 50-photo test.
5. Dec 30 decision: train the three-class detector only if steps 1 to 4 are done.

Known gap: this names objects RoomPlan already boxed. For anything RoomPlan missed, the person taps the spot. A detector run over all keyframes could later find those too.

## Not verified
- The Roboflow pages blocked automated reading, so their licenses and counts come from search listings.
- No dataset was downloaded or inspected, and no model was run.
- The IAEA manual was not read.
