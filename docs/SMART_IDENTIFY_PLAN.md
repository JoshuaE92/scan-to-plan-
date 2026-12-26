# Smart Identify: build plan (approved Dec 22, 2026)

Goal: tap an object, the AI suggests what it is from its scan photo, a person keeps, edits or rejects it.
Background and sources: `docs/research_notes/smart_identify.md`. This plan replaces that note's model choice.

## Decisions
- **AI:** Groq free plan, `qwen/qwen3.8-27b` (reads images). No training our own model.
- **Backup:** Gemini free tier, with public internet photos only. Google may use free-tier content and people may review it, so no home scans.
- **Offline helper:** Apple's text reader (Vision) looks for warning words on labels.
- **Swappable:** the app talks to one small "identify" interface: photo in, same answer format out. Real use points it at a government-approved cloud or an on-site server.
- **Honesty rules:** always a suggestion; never says the object is radioactive or is the source; never says "safe". Unclear objects go on the "check before entry" list.

## Limits of the Groq free plan (read Dec 22; check the account page)
10 requests a minute, 100 a day, 8,000 tokens a minute, 200,000 a day. One image = 2,048 tokens. Estimate: 2 to 3 photos a minute, about 65 a day.
The model is a **preview** and can be removed at short notice. For the demo, run the room beforehand and save the answers.

## Steps
- [ ] **1. Test photos.** About 50 free-to-use photos with an answer key. Joshua approves before download.
- [ ] **2. Test on the Mac.** Score Groq and the text reader: right / said unknown / **confidently wrong**. If Groq does badly, try Gemini.
- [ ] **3. One object in the app.** Tap, suggestion, keep / edit / reject. AI pins look different from human pins. Works on the phone and survives a restart.
- [ ] **4. Real scan photos.** Props scan on the LiDAR phone, then score again.
- [ ] **5. Whole room.** Every object, plus the "check before entry" list. Before the Jan 2 feature freeze.

## Build notes
- Key: `GROQ_API_KEY` in `app/.env` (ignored by git). Never in chat, code or commits. Turn on Zero Data Retention in Groq's Data Controls.
- `Secrets.swift` reads `.env`, but a phone cannot see the Mac's file. How the key reaches the phone still has to be decided in step 3.
- Keyframes are saved sideways: rotate 90 degrees clockwise, then crop with a margin. Avoid crops under 200 pixels.
- `KeyframeLookup.best(for:)` already finds the best photo of a spot. `Tag` already has `source` and `status`.
- Handle: no internet, limit reached (HTTP 429), slow reply, bad JSON.

## Step 2 results (Dec 22, 50 internet photos)
Files: `tools/identify/groq_photo_test.py`, `tools/identify/text_reader_test.swift`, `data/identify_test/` (answers in `photos.json`, AI replies in `groq_results.json`).

- **Groq, category as scored: 44 right, 0 unknown, 6 wrong.** The prompt and scoring were set before the run and not changed after.
- 5 of the 6 were named correctly but put in the wrong category: beer kegs (p46, p47) and a wooden barrel (p50) as drums, wet floor signs (p48, p49) as hazard signs.
- 1 real miss: gloveboxes seen from outside (p34) called "industrial container".
- **It never said "unknown"**, not even on p34. Do not rely on the AI to admit doubt: the person confirms every tag.
- 35 of 36 drums, cylinders, signs, gloveboxes and X-ray devices got the right category.
- Apple text reader: 8 of 8 photos with English hazard words, 0 false alarms on the other 42.
- Speed: about 3-4 s per photo before the free limit (2 photos timed), about 20-25 s each once limited.
- Limits of this test: small, clean internet photos that the AI may have seen in training. Repeat on real scan photos (step 4). If the prompt or categories change, score them on new photos, not these.
- For step 3: show the AI's name for the object, not just its category.

## COME BACK TO THIS: evaluating errors in AI labeling (judges may ask)
Joshua flagged this on Dec 22. Be ready to answer: "How do you know when the AI is wrong?"
- Not all errors are the same: right name in the wrong category (our list's fault) vs a real misidentification (the AI's fault).
- An AI's own "I'm 90% sure" is not a reliable meter, so our code decides what gets flagged and a person confirms every tag.
- The worst error is a hazard labeled as an ordinary object with no flag. Count that separately from overall accuracy.
- Changes to the prompt are scored on new photos, with the passing score written down first.

## Retest (Dec 22): passing score, written before the run
1. No hazard gets an ordinary label without a "check before entry" flag.
2. At least 8 of 10 deliberately unclear photos are flagged.
3. Also report how many clear photos get flagged (too many = useless).

**Result (finished Dec 23): passed 1 and 2; 3 is too high.** Rule: `needs_check` in `tools/identify/groq_photo_test_v2.py`.
| Photos | Right | Flagged |
|---|---|---|
| 14 new, clear | 13 | 10 |
| 10 new, deliberately unclear | 5 (3 of the other 5 said "unknown") | 10 |
| 10 old (6 earlier misses + 4 earlier right) | 8 (5 of the 6 misses fixed; p07, right before, is now wrong) | 7 |

- Hazards given an ordinary label with no flag: 0 of 34. All 8 photos without a right answer were flagged.
- The cost: 10 of 14 clear photos were flagged too, usually "could also be ...". Too many for one list.
- Tried after the fact: flag a second guess only when an ordinary answer might be a hazard. Clear flags drop to 3 of 14, but p34 (glovebox called a metal container) gets through unflagged. That breaks check 1, so it was NOT adopted.
- Idea, untested: keep every flag, but show unclear views and possible hazards first and "could also be" as a quieter note.
- Small test with internet photos. Not accuracy on real scan crops.

## Groq free limit, measured Dec 22
- 52 photo requests used up the whole 200,000 tokens/day, about twice what the replies reported (98,850 for the first 50). Reason unknown. **Plan on about 50 photos a day.**
- It refills gradually: about one photo every 20 minutes once empty. A 24-object room check is about half a day's budget, so run it before the demo and save the answers.

## Step 3 progress
- `KeyframeLookup.cropRect(corners:in:)` written; 6 new self-tests pass (`tools/tests/run_keyframe_selftest.sh`).
- Tried on the 24 objects in the Dec 15 house scan: every one got a crop, upright. In several, something else is in front (a wall edge, a couch), because `best(for:)` checks walls but not furniture. These should come back as "check before entry"; not tested on real crops yet.
- Connected in Walkthrough (Dec 22): tapping a scanned object shows its cropped photo, with a button for the whole photo. Works on the phone (Joshua, Dec 22).
- Auto-labeling with a stand-in labeler (`AutoLabel.swift`, no AI): opening a scan suggests labels for sofas and storage; keep / rename / reject / skip in `LabelReviewViewController.swift`. Works on the phone (Joshua, Dec 22). Self-test: `tools/tests/run_autolabel_selftest.sh`.
- Next: a Groq labeler behind the same `ObjectLabeler` protocol. It also needs the cropped photo passed in, and a way to get the key onto the phone.

## Framework decision (Dec 22): build the flow first, real AI later
- Smart labels load by themselves the first time a scan opens, in groups, and are saved with it. Same review as before (keep / rename / reject / skip). No "Suggest" button.
- `StandInLabeler` fakes the answers ("TEST LABEL, no AI used"). To plug in the real AI: write one type that conforms to `ObjectLabeler` (gets a group of objects with cropped JPEGs, returns a label and reason per object) and swap it in `WorkspaceARViewController.labeler`.
- If it stops halfway, finished labels stay and only the rest are asked next time.
- COME BACK TO: test a numbered grid of 6 crops per request, to use about a sixth of the Groq allowance; score it against the one-at-a-time result (44/50). Don't use several accounts to get around the limit.
- Framework works on the phone (Joshua, Dec 22): labels load in by themselves for every object.

## LLM or neural network? (Dec 25, two AI researchers argued it out; Joshua hasn't decided yet)

Both signed the same plan: **the LLM first, no training.**

| On our public test photos | Phone model (MobileCLIP-S2) | CLIP ViT-B/32 | Groq LLM |
|---|---|---|---|
| First 50 (word list written after seeing the answers) | 46 | 46 | 44 |
| 14 newer, clear | 11 | 12 | 13 |
| 10 newer, unclear | 4 | 4 | 5 |

Nobody has tested real scan crops yet. Main reasons: a phone model that lacks the right word gives a confident wrong name (a fire extinguisher became "compressed gas cylinder" at 98-99%), and most of the LLM work is already built. The phone model wins on offline use and on photos staying on site.

1. Groq behind `ObjectLabeler`, 1 to 3 photos per request, answers saved with the scan, a person confirms. Key typed in and kept in Keychain, never in the repo. About 4-8 h.
2. Apple's text reader for hazard words, offline. About 1-3 h.
3. Backup: the saved answers, then naming by hand. If Groq's preview model goes away: a paid small model.
4. CLIP on the phone only if 1 and 2 work on the phone by Dec 30, 3-5 h at most. Apple's MobileCLIP license is research-only, so it would be the LAION model, which still has to be converted.

**What would flip it:** on 20 new prop photos, with the word list and cutoff fixed beforehand, CLIP is within 2 right names of the LLM and calls no more hazards ordinary.
