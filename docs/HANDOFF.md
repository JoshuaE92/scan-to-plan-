# Handoff: where the build stands (Dec 31, 2026)

The lead keeps this page current. Rules for agents: `AGENTS.md`. Full history: the log in `docs/PLAN.md`.

**Fixed dates:** feature freeze Jan 2 in the evening, record Jan 3, demo Jan 7.

## Right now: refining the training mode
Work happens on the branch `lead-the-team`. It holds everything newest: Lead the team, the Ask improvements and the dose colors. It is **not merged into `main`**; that is Joshua's call.

**Done: Poppy, the main robot, gives the briefing out loud** (Joshua said yes, Dec 31). They stand big on the training card, talk with their hands and say what the card says. Files: `LeadPlayer.swift` (what they say), `RoomGuide.swift` and `GuideIdles.swift` (how they move), `Narrator` in `RundownView.swift` (the voice, offline). **Next: Joshua's feedback on the voice, the pace and the flow decides the next task.** A good builder task meanwhile: Mac tests for `CrewOrders`, `Mission` and `LeadSession`.

**Committed, Joshua is trying it on his phone: the team status panel** (asked for Dec 31). Top right corner: what each person is doing, dose against the limit, and Enrico's live meter, no longer inside Poppy's card. Yellow at 50% of the limit, red at 80%. Meter: yellow over 50 µSv/h, red over 1,000. Files: `TeamStatus.swift` (the rule), `TeamStatusPanel.swift` (the look), `showPanel()` in `LeadPlayer.swift`. While the keyboard is open the meter takes the place of "waiting", or it gets squeezed out. Checked in the iPhone simulator (briefing, leading, over the limit, dead meter, look back), not on the phone.

## What "Lead the team" is
**The skill it trains is communication.** You learn a room, then lead three simulated teammates to a hidden radiation source, by typing or talking. Understanding shows in how well you guide others; it is not a quiz.

- **Enrico** takes readings and does exactly what you say. **Leona** gets the source out and questions everything. **Richard** brings the container and takes shortcuts.
- **The flow:** Plan → Lead → pick a goal → briefing (6 steps, can be skipped) → lead the team → End → results → look back at the moments.
- **The trainer** taps Good call or Flag to mark a moment, or Surprise to make something happen. For now this is on the same screen.
- **Words to orders:** plain code reads clear orders. Tricky ones go to Qwen running on the Mac, which may only answer with an order from a fixed list. Our code does dose, movement and what they say.
- Joshua wants to decide the game rules himself. Don't add scoring or new rules on your own.

**Not built:** the trainer on a second phone, saved setups.

## The training files (`app/RoomPlanSimple/`)
| File | What it does |
|---|---|
| `Rundown/LeadPlayer.swift` | The whole flow: setup, briefing, leading, surprises, results, look back |
| `Rundown/TeamStatus.swift`, `Rundown/TeamStatusPanel.swift` | The status panel: when it turns yellow and red, and how it looks |
| `Rundown/Teammate.swift` | One teammate: their steps, walking, pose |
| `Rundown/CrewOrders.swift` | Turns words into orders, without AI |
| `Rundown/LeadSession.swift` | The recording of a round, for looking back |
| `Rundown/Mission.swift` | The goals and the hidden source |
| `Rundown/AskBox.swift` | The text box and Tap to talk, shared with Ask |
| `Tags/MacLabeler.swift` | Talks to Qwen on the Mac |
| `tools/identify/qwen_server.py`, `qwen_order.txt` (from the repo's top folder) | The Mac side, and what Qwen is told |

`Rundown/TrainingPlayer.swift` is the older training, **Practice a job**. It is a separate feature.

## Checked and not checked
- **Works in the iPhone simulator:** setup, Poppy's whole spoken briefing with sound off and on, skipping the briefing, a two-person order, the results screen with the new floor colors. Also the status panel, flagging a moment, the dead meter surprise, stepping through the look back, and Retry here. All Mac tests pass; `run_lead_selftest.sh` covers orders, the source, the color rule and saved rounds.
- **Not checked in this version:** the other surprises, talking, closing in the middle of the briefing, and any of training on the phone (it is installed and opens; how the voice sounds and the microphone right after the briefing still need a try).
- **Known problem:** name signs overlap in crowded rooms.

## Gotchas
- The phone runs iOS 17.1 and the project's setting is newer, so a simulator build passing doesn't prove the phone build does. The lead does phone builds.
- iOS 18-only things to avoid or guard: `ModelSortGroup`, `BillboardComponent`, `material.faceCulling`, `OpacityComponent`, `UnlitMaterial(applyPostProcessToneMap:)`.
- See-through surfaces need a fixed draw order. Flat boxes at the same height need different thicknesses, or they flicker.
- Names already taken: `FloorPlan*` (the sample app) and `RoomGeometry` (RealityKit).
- Signing changes are never committed. Stage files by name, never `git add -A`.
- Join build and commit with `&&`, never `;`, or a failed build can get committed.
- The app came from holg/RoomPlanExampleApp. Keep `app/LICENSE`.
