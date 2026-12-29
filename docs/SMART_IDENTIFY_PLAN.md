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

## New direction (Dec 27, Joshua): Qwen on the Mac, tested first
- **Why:** free, no daily limit, photos stay on our Wi-Fi, and no memory problem on the phone. The names are saved with the room, so they work later without the Mac.
- **One model, three jobs:** name everything, flag possible hazards, pick the tool that answers a typed question. It never works out a number.
- **Test:** `~/Projects/scan-to-plan-lab` (outside git). Model: Qwen3.5-9B, 4-bit. Passing scores are in `LAB.md`, written before the first run.
- **If it fails:** CLIP for hazards, a person names the rest, and the question buttons stay.
- **Found on the way:** RoomPlan only boxes furniture and appliances, so a drum or cylinder may have no box. Search the whole scan photos too, not only the crops.

CLIP as a hazard spotter only (Dec 27, same 74 photos, flag at 30%, cutoff set before the run):
| | Clear hazards | Ordinary flagged by mistake (clear) | Unclear hazards |
|---|---|---|---|
| MobileCLIP-S2 | 43 of 43 | 3 of 21 | 4 of 9 |
| CLIP ViT-B/32 (LAION) | 42 of 43 | 4 of 21 | 5 of 9 |

With words like "trash can" missing from its list, MobileCLIP flagged 19 of 22 ordinary things. Most of these photos had been used before, so this is a hint, not a final score.

### Lab results (Dec 27)
Fresh photos, scored once, answers and instructions locked before the run. Full report: `~/Projects/scan-to-plan-lab/results/REPORT.md`.

| | Round 1 (first instructions) | Round 2 (new instructions + word check) | Needed in round 2 |
|---|---|---|---|
| Clear hazards flagged | 24 of 25 | 27 of 27 | 26 |
| Unclear hazards caught | 12 of 13 | 14 of 15 | 12 |
| Ordinary flagged by mistake | 8 of 32 (fail) | 3 of 25 | 3 at most |
| Named right | 51 of 64 (fail) | 45 of 57 (**fail by one**) | 46 |

- Right tool for a typed question: 30 of 30 (tidy questions; the prompt must keep "if no tool fits, pick cannotTell").
- **The word check is needed:** without it, round 2 flags 21 of 27. Qwen can write "biohazard" and still pick an ordinary kind.
- It was added after seeing the practice misses, before the fresh run. Naming in round 2 used a slightly looser rule (strict: 42 of 57).
- Fire extinguishers are ordinary (Joshua, before any new photo was scored).
- Not tested yet: photos from a real room or from the app. Only one clear glovebox was in the round 2 set.

### Mac server (Dec 27)
`tools/identify/start_server.sh` loads Qwen and answers the app on the same Wi-Fi: one JPEG in, name + hazard + reason out. It prints the address and a code to type into the app. Checked on the Mac: same answer as the lab on 8 of 8 photos, about 5 s each. Works from the iPhone 15 Plus too (below).

### In the app (Dec 27)
`Tags/MacLabeler.swift` is the real `ObjectLabeler`. Settings, Smart labels, Your Mac: type the address and code once. From then on, opening a room names its objects one by one, and unanswered test labels are replaced. A flagged object gets a red area by itself, also when its name sounds ordinary (`flaggedAs` in tags.json), and comes first in the review. Renaming it clears the flag.

Tried in the iPhone simulator on the real house scan (24 objects, 253 photos): all 24 answered, 4 to 8 s each, 0 false hazards, **about 14 of 24 named right** (judged by eye, by the assistant). A gas cylinder photo put into the scan was flagged and marked red. With the Mac off, the app says so.
- **Why names miss:** the crop is often cluttered and Qwen names the wrong thing in it: a table became "Plastic bag", a chair "Jacket". Fixed below.

### Better names: the scanner's guess (Dec 27)
RoomPlan already has a guess for each object ("table"). Qwen now gets it too (`tools/identify/qwen_hint.txt`), so it names the table and not the bag on it.

The right names were written down before any run. Tuned on the 24 photos the app sends, then scored once on 40 other photos of the same objects. In 6 of those the object can't really be seen, so 34 count.

| | Without the guess | With it |
|---|---|---|
| Tuning photos (21 count) | 12 | 20 |
| **New photos (34 count)** | **24** | **30** |

**A wrong guess can hide a hazard.** On the lab's photos, each given a made-up furniture guess, Qwen missed 1 of 52 clear hazards (a biohazard sign on a door; 0 without a guess) and flagged 8 of 57 ordinary things (4 without). So the server looks twice: hazards are decided without the guess, exactly as tested in the lab, and the guess only names ordinary things. Worked out from the saved answers, that keeps the lab's hazard scores (52 of 52, 4 of 57).
- **Cost:** about 10 s per object, not 5. Fixed below.
- **Limits:** one house, the assistant wrote the right names, and new photos show the same 24 objects. The lab photos had been used before.
- **Still wrong:** 4 photos of a kitchen cabinet with a microwave in front say "Microwave oven".

### Faster, same instructions (Dec 27)
From about 9 to 10 s per object to **about 3 s**. The model and its instructions are unchanged, only how our code runs it: 4 photos are done together (`TOGETHER` in the server, `groupSize` in the app), the second look continues from the first one's reading of the photo, and it stops once the name is written.

All 181 test photos again through the real server code, against the saved slow answers:

| | Slow | Fast |
|---|---|---|
| Clear hazards flagged | 52 of 52 | 52 of 52 |
| Unclear hazards caught | 25 of 28 | 26 of 28 |
| Ordinary flagged by mistake | 4 of 57 | 4 of 57 |
| Named right, house photos | 30 of 34 | 29 of 34 |
| Named right, lab photos | 105 of 121 | 105 of 121 |

- Doing photos together changes a few names slightly (Table, Side table). 8 together was hardly faster and needed 2 GB more memory.
- It uses the inside of mlx-vlm 0.8.6: check the answers again after updating it.
- A name-only prompt was faster still, but got 2 of 4 names right where the full one got 4, so it isn't used.

### On the iPhone 15 Plus (Dec 27)
Settings, Smart labels connected over Wi-Fi. Joshua's house scan: 23 names (1 object already had a kept label), the same as in the simulator, about 71 s of work on the Mac, 0 false hazards. A real hazard hasn't been tried on the phone.
- The phone has iOS 17.1. The drone scan used `OpacityComponent` (iOS 18), so the app couldn't be built for it. Fixed: on iOS 17 the layers appear instead of fading in. **The simulator is newer and doesn't show this: build for the phone before calling something done.**

## Asking in your own words (Dec 28)
Typed or spoken question -> Qwen picks which of the app's own answers fits -> plain code works the answer out (`RoomQuestions.swift`). Qwen never writes an answer or a number.
- **Two small questions to Qwen**, about 1 second together: is the person looking for a thing (`qwen_find.txt`), and if not, which tool fits (`qwen_ask.txt`). In one prompt that listed the room's names, it ignored things that aren't in the room ("is there a ladder?").
- **Names are matched on the phone** (fridge = Refrigerator, barrel = Drum). The Mac doesn't get the room's names.
- **Not found is never "there is none"**: it says the scan can miss things and lights up what has no name yet.
- **Voice** is turned into text on the iPhone only (`requiresOnDeviceRecognition`). If it can't, there's no voice.
- **Test:** 168 questions, of which the last 34 were written after the prompts were tuned. All but those 34 were used for tuning, so only the last 34 count as a fair score: 32 of 34.
- **Not tested:** real spoken questions, and two questions in one.
- **Exits (Dec 28):** `exits` lights up every door that goes out of the scanned area; `wayOut` picks one, says where it measured from, and why. The starting point comes from plain word matching on the phone ("nearest exit to the drum"). Not said: the end of the route. Not in the scan: it says so. 20 of 20 questions written before the last prompt change. It can't tell a real exit from a closet.
- **Ask about something unnamed (Dec 28):** it goes to the front of the naming line, by itself.
- **Least radiation on the way out (Dec 28):** `lowDoseOut` compares every way out by estimated dose (SIMULATED) and says how it differs from the shortest one. A follow-up within 3 minutes keeps the place you named. Sentences are written by our code, so the AI can never make up a number.

## Where the AI stands (Dec 28, paused by Joshua: "we'll come back to this")
**Today's app stays as it is:** Qwen on the Mac names photos and picks the answer to a question. No new menu items (like `lowDoseOut`) and no more word matching.

**The better design for Ask is plan, check, run.** The AI turns a question into a few steps with general tools (find, route, dose, stay time, measure, explain, report), code checks the steps, Swift works them out and writes the sentence. Two fresh AIs asked today's app 108 questions; 28 of the test's questions came from those and from Joshua's own way of asking (one question that branches into follow-ups). The right steps were written down first.

| 28 unseen questions | Right |
|---|---|
| Today's app | about 7 (judged by hand) |
| Qwen 9B writing steps: plain JSON / forced format / reasoning first | 16 / **17** / 13 |
| Claude Haiku 5.5, same instructions | 25 |
| Claude Sonnet 5.6, same instructions | 28 |

About 24 was needed. Qwen got 14 of 19 single questions and 3 of 9 follow-ups. So the design works and Qwen is the limit. The answer key was written by a Claude model, which may favor Claude a little. The older saved questions weren't rerun with the new design.

**Haiku on the lab's fresh internet photos** (same prompt and scoring as Qwen): clear hazards 27 of 27 (Qwen 27), unclear 15 of 15 (14), ordinary flagged by mistake 2 of 25 (3), names 53 of 57 (45). Run through Claude Code, not the API, so its speed isn't known.

**Second try with Qwen only (Dec 28, late): no gain.** Two ideas: Qwen sees its own last plan and changes it, and it's shown the solved examples most like the question. They were tuned on the 44 old questions, then locked. After that a fresh AI wrote 50 new ones (12 branching talks and 14 single questions), and the right plans were written before any model ran.

| 50 new questions | Right | Follow-ups |
|---|---|---|
| Qwen, first version | 31 | 12 of 24 |
| Qwen, both ideas | 28 (42 of 44 on the questions it was tuned on) | 10 of 24 |
| Claude Haiku 5.5, first version's instructions | 45 | 19 of 24 |

The practice score didn't carry over: real people's wording was too different from our examples. A few of the 28's misses were only strict scoring (the right step plus an extra one), not enough to change the result. The two ideas weren't scored one at a time. Not tried: training Qwen on examples, or a bigger Qwen.

**Open choice, Joshua's:** stay free with Qwen and say why in the demo, or pay for one online model for both (Haiku: $5 minimum, estimated about 2 cents per room). With an online model the key stays on the Mac, photos leave the Mac, and Qwen and today's Ask stay as the backup. Joshua is on Claude Pro, which has no API credits. Gemini's free plan: about 20 requests a day reported (not confirmed), and people may read what's sent.

**For the demo, if we stay with Qwen:** a free model running on my own Mac, so nothing leaves the network, which is also what a closed site would want. What it can't do yet: follow-up questions.

**Known problems in today's Ask, not fixed:**
- **"Where's the safest place to stand?" and "where is the lowest reading?" light up the HIGHEST radiation.** Don't demo these. Fix this first.
- It can't explain the colors, the units, the robot, or whether the radiation is real.
- "How much dose in 2 hours at the hottest spot?" is answered about the end of the route. "Does a 2 m thing fit?" lists widths without saying no.
- No tool for "that door is locked, another one": it can't tell a real exit from a closet or a locked door. Idea: tap a door and mark it Exit, Closet or Locked.

Everything is in `~/Projects/scan-to-plan-lab/plan_test/`: `prompt.txt` (instructions), `make_sets.py` (questions and right steps), `run.py` (Qwen), `bigger.py` and `photos.py` (Claude), the 108 questions with answers, and the tester's 4 out of 10 review. The test questions have been seen now: write new ones before tuning on them.
