# Handoff: where the build stands (Dec 31, 2026)

The lead keeps this page current. Rules for agents: `AGENTS.md`. Full history: the log in `docs/PLAN.md`.

**Fixed dates:** feature freeze Jan 2 in the evening, record Jan 3, demo Jan 7.

## Right now: refining the training mode
Work happens on the branch `lead-the-team`. It holds everything newest: Lead the team, the Ask improvements and the dose colors. It is **not merged into `main`**; that is Joshua's call.

**Done: Poppy, the main robot, gives the briefing out loud** (Joshua said yes, Dec 31). They stand big on the training card, talk with their hands and say what the card says. Files: `LeadPlayer.swift` (what they say), `RoomGuide.swift` and `GuideIdles.swift` (how they move), `Narrator` in `RundownView.swift` (the voice, offline). **Next: Joshua's feedback on the voice, the pace and the flow decides the next task.** A good builder task meanwhile: Mac tests for `CrewOrders`, `Mission` and `LeadSession`.

**Committed, Joshua is trying it on his phone: the team status panel** (asked for Dec 31). Top right corner: what each person is doing, dose against the limit, and Enrico's live meter, no longer inside Poppy's card. Yellow at 50% of the limit, red at 80%. Meter: yellow over 50 µSv/h, red over 1,000. Files: `TeamStatus.swift` (the rule), `TeamStatusPanel.swift` (the look), `showPanel()` in `LeadPlayer.swift`. While the keyboard is open the meter takes the place of "waiting", or it gets squeezed out. Checked in the iPhone simulator (briefing, leading, over the limit, dead meter, look back), not on the phone.

**Committed, Joshua is trying it on his phone (asked for Dec 31):**
- **Everyone has a voice.** Enrico, Leona and Richard speak their lines, each with their own offline iPhone voice, one at a time. The sound button on the card turns it off. They go quiet when you talk or close. `Narrator` and `Cast` in `RundownView.swift`.
- **Every round writes a diary** (`PlayLog.swift`): what he said, how the app understood it, each route with its reason, every reply, doses. Text only, one file per round, the newest 30, kept on the phone in `Library/Application Support/PlayLogs`. The lead copies it over after he plays. Never put one in the repo: it names what is in his rooms.
- **Fixed: orders thrown away.** When someone had asked a question, any answer that didn't start with a command word got "Okay, that helps" and nobody moved. "I want Enrico to walk to coffee table 1 and let me know if the readings are high" now works without AI (`CrewWords.hasOrder`, `asksPolitely`, `isQuestion`).
- **The team really talks now: one AI gets the full context** (Joshua's choice, Dec 31: "just give it the full context"). Every line he says goes phone -> Mac (`/talk` in `qwen_server.py`) -> `crew_brain.py` -> Groq, with the talk so far, his plan, the readings and everyone's state (`TeamFacts.swift`). Back come orders, spoken lines and the updated plan (`think()` and `carryOut()` in `LeadPlayer.swift`). Our code still does walking, dose, readings and safety, and checks every order. "Stop", "get out" and a short yes or no never wait for the AI. No answer = the old plain-words code for a minute. What the AI is told: `tools/identify/crew_talk.txt`.
  - **Model:** Qwen 27B first, then GPT-OSS 120B, then 20B (`CREW_MODELS`). 13 made-up turns, one run each: Qwen was clearly best, 0.4 to 1 s per answer. GPT-OSS said "Copy that" nearly every line and called it safe because the dose was 0. Claude Haiku talked best in an earlier test, but costs money (not agreed).
  - **Free limit:** about 8,000 tokens a minute and 100 requests a day per model, so a long evening of playing can run into it.
  - **To play with the AI:** in `tools/identify`, run `qwen_server.py` with the lab's Python (`~/Projects/scan-to-plan-lab/.venv/bin/python`), phone on the same Wi-Fi. Key: `GROQ_API_KEY` in `app/.env`, never committed. Words and object names go to Groq, no photos.
  - **Checked:** Mac tests; one round in the simulator (order, plan, answers, and the way back to plain words when the server was off). A plan with several stops only straight against the server. **Not yet:** on the phone, by voice.
- **In step with the voice** (Antigravity, after a playtest Dec 31; `move()` and `speakUp()` in `LeadPlayer.swift`): Enrico waits for the voice before the next walk or reading, 12 seconds at most, and says which thing a reading belongs to. Not when leaving or carrying the source. Nobody speaks up while someone talks or Joshua is using the mic: 3 s of quiet for a comment on the plan, 25 s for a nudge. `crew_talk.txt`: only Enrico measures, and a broad sweep skips places already read. Checked: Mac tests and phone build, not heard on the phone yet.
- **Voices after locking the phone** (Antigravity, Dec 31; `Narrator` in `RundownView.swift`): Enrico came back sounding like Poppy. Likely cause, not proven: the lock broke the speaker, and the retry dropped his voice. Now the voice starts fresh on unlock or after a call, and the first retry keeps the person's own voice. The line that was cut off is said again. Checked: Mac tests and phone build; lock and unlock not tried yet.
- **The AI sees the whole room now** (after a playtest Dec 31, Antigravity reviewed the idea). "Scan everything in the area" became one stop, because the AI only knew names. Every message now carries a map in words (`TeamFacts.map`): how far in, which side, distance to the door and to Enrico, what's beside it, read or not. It also gets each person's remaining stops, where Leona found nothing, and what nobody can walk up to. The AI first writes down what was asked and which places fit (`fits`), then gives the orders. **Rule from Joshua: no special order or function per complaint. If the AI can't do something, give it the missing fact.**
  - **Checked:** Mac tests and phone build; 12 new sentences live on a made-up test copy of the real room. Right with Qwen: corner, left side, all tables, all but one, the area, nearest to the door, closest to Enrico. Weak: "check stuff on your way back to the door", and re-checking sometimes skips what was read. GPT-OSS, the backup, is weaker with groups. Not played on the phone yet.
  - **Two numbers:** the briefing has a page on reading (finds the source) against dose (keeps people safe). Only a dose is said in microsieverts. Things read from one spot give one reading, not the same number twice.
  - **"Raised" is now "medium"** in the whole app (Joshua's choice): low, medium, high.
- **After his next round (Dec 31, evening). Installed on his phone, he hasn't tried it yet:**
  - **The chat scrolls** (`TalkLog` in `LeadPlayer.swift`): the whole round, also on the results page. It stays put while you read back. Not seen on a screen yet.
  - **"Go to Cabinet 7 and check everything in the area" was still one stop.** Reproduced 0 of 8 right. The AI now first cuts what was said into parts and lists the places for each part (`heard` in `crew_talk.txt`), and one order can name several places. That sentence: 9 of 9 right (Qwen 3, GPT-OSS 120B 6). GPT-OSS 120B still sends Enrico everywhere for a misheard "container five"; Qwen got it right the one time it was tried.
  - **No more "highest so far" after one reading, and Richard no longer offers to look around** (he has no meter).
  - **More facts for the AI, and memory between rounds** (Antigravity; checked by a second AI and the lead): walls, big and small things, what can't be reached, where the drawn path goes, what each person still has to do. `TeamMemory` in `LeadSession.swift` keeps a small file per room on the phone: up to 6 rules he asks the team to remember, and one line for each of the last 3 rounds. Checked with Mac tests, not live.
  - **Known, not fixed:** saved rounds (`LeadSession.folder`) of a finished version are filed under "versions_v1" for every room, so rooms can show each other's rounds.
- **Several stops: one side first, then the other** (after a playtest Dec 31, evening). "Go to Cabinet 7 and check everything in the area" made Enrico walk around a tight gap twice, because the AI chose the order and only knows straight lines. Now the AI says which places, and our code picks the order with the least real walking (`round` in `CrewFloor.swift`, `shortestWalk` in `LeadPlayer.swift`, `group` from `crew_brain.py`). Places he names himself stay in his order.
  - **Checked:** replayed on his real room: 33 m before (same as the diary), 21 m now. Mac tests, phone build, 6 sentences live with GPT-OSS 120B, all split right. **Not yet:** with Qwen (its 100 free requests of the day were used up), and on the phone.
- **No more "move closer to the wall"** (same diary). Enrico offered it, you said yes, and he measured the same spot again, because the app can only send him to things with a name. Now the AI is told that, told when he stands on a spot he already measured, and given the closest things he hasn't stopped at yet (`TeamFacts.swift`), so he offers one of those by name. Finished orders are also marked finished, so a plain "yes" doesn't restart an old one (`crew_talk.txt`).
  - **Checked:** Mac tests, phone build, live with GPT-OSS 120B (offers Table 2, "yes" sends him there). Qwen: one try, on an earlier wording, right. **Not yet:** Qwen with the final wording, and on the phone. **Known, weak:** if you ask for "the wall" or "the corner" yourself, the backup can pick a thing he already read.
- **Going around makes sense now** (`CrewFloor.swift`): people stop on the near side of a thing, not behind the wall it stands against (a real bug; probably what Joshua saw, not proven). If the walk is still long, they say why: a wall, a thing in the way, or a gap that is too tight.

## What "Lead the team" is
**The skill it trains is communication.** You learn a room, then lead three simulated teammates to a hidden radiation source, by typing or talking. Understanding shows in how well you guide others; it is not a quiz.

- **Enrico** takes readings and does exactly what you say. **Leona** gets the source out and questions everything. **Richard** brings the container and takes shortcuts.
- **The flow:** Plan → Lead → pick a goal → briefing (7 steps, can be skipped) → lead the team → End → results → look back at the moments.
- **The trainer** taps Good call or Flag to mark a moment, or Surprise to make something happen. For now this is on the same screen.
- **Words to orders:** the AI gets the full context and answers with orders from a fixed list plus what they say. Our code does dose and movement. Without the AI, plain code reads clear orders.
- Joshua wants to decide the game rules himself. Don't add scoring or new rules on your own.

**Not built:** the trainer on a second phone, saved setups.

## The training files (`app/RoomPlanSimple/`)
| File | What it does |
|---|---|
| `Rundown/LeadPlayer.swift` | The whole flow: setup, briefing, leading, surprises, results, look back |
| `Rundown/TeamStatus.swift`, `Rundown/TeamStatusPanel.swift` | The status panel: when it turns yellow and red, and how it looks |
| `Rundown/Teammate.swift` | One teammate: their steps, walking, pose |
| `Rundown/CrewFloor.swift` | Where people stop, which way they walk, why they go around |
| `Rundown/PlayLog.swift` | The diary of a round, for finding out what happened |
| `Rundown/TeamFacts.swift` | What the team knows, in plain sentences for the AI. Never where the source is |
| `Rundown/CrewOrders.swift` | Turns words into orders, without AI |
| `Rundown/LeadSession.swift` | The recording of a round, for looking back |
| `Rundown/Mission.swift` | The goals and the hidden source |
| `Rundown/AskBox.swift` | The text box and Tap to talk, shared with Ask |
| `Tags/MacLabeler.swift` | Talks to Qwen on the Mac |
| `tools/identify/crew_brain.py`, `crew_talk.txt` | The team's AI: asks Groq, checks the answer; and what it is told |
| `tools/identify/qwen_server.py`, `qwen_order.txt` (from the repo's top folder) | The Mac side, and what Qwen is told |

`Rundown/TrainingPlayer.swift` is the older training, **Practice a job**. It is a separate feature.

## Checked and not checked
- **Works in the iPhone simulator:** setup, Poppy's whole spoken briefing with sound off and on, skipping the briefing, a two-person order, the results screen with the new floor colors. Also the status panel, flagging a moment, the dead meter surprise, stepping through the look back, and Retry here. Also two orders with the "going around" sentence, the diary, and closing in the middle of a round. All Mac tests pass; `run_lead_selftest.sh` covers orders, the source, the color rule and saved rounds.
- **Not checked in this version:** how the team's voices sound (nobody has listened yet), the microphone while they speak, the other surprises, talking, closing in the middle of the briefing, and any of training on the phone (it is installed and opens; how the voice sounds and the microphone right after the briefing still need a try).
- **Known problem:** name signs overlap in crowded rooms.

## Gotchas
- The phone runs iOS 17.1 and the project's setting is newer, so a simulator build passing doesn't prove the phone build does. The lead does phone builds.
- iOS 18-only things to avoid or guard: `ModelSortGroup`, `BillboardComponent`, `material.faceCulling`, `OpacityComponent`, `UnlitMaterial(applyPostProcessToneMap:)`.
- See-through surfaces need a fixed draw order. Flat boxes at the same height need different thicknesses, or they flicker.
- Names already taken: `FloorPlan*` (the sample app) and `RoomGeometry` (RealityKit).
- Signing changes are never committed. Stage files by name, never `git add -A`.
- Join build and commit with `&&`, never `;`, or a failed build can get committed.
- The app came from holg/RoomPlanExampleApp. Keep `app/LICENSE`.
