# METRICS: what the rundown and its details sheet show, and why
The test for every metric: **would it change what a team does before going in?** If not, it's not on the sheet.
Built in `RoomFacts.swift` by plain code, no AI. The same facts, reasons and sources are saved to `facts.json`, which is what the AI summary will be given. The AI may reword them; it never works out a number.

## The five questions
| Question | What we show | What the source says | Source |
|---|---|---|---|
| How much radiation, and where? | Highest estimate (SIMULATED), closest object | Work permits include the work area's radiological conditions; so does the minimum pre-job briefing | DOE-STD-1098-2017 Art. 321.1b (p. 3-8), 324.2b (p. 3-9) |
| ↳ compared with what? | Flag above 50 µSv/h | "Radiation area" = over 0.005 rem in 1 hour at 30 cm from the source or surface | 10 CFR 835.2 |
| What will the plan cost us? | Route dose vs budget, walking time, stay limit | Permits include stay time controls, as applicable; planned duration is gathered before entry | DOE-STD-1098-2017 Art. 321.1g; 29 CFR 1910.120(c)(4)(iii) |
| Can we get in and out? | Floor area, doorways, narrowest one | Approximate size, and accessibility, gathered before entry | 29 CFR 1910.120(c)(4)(i), (iv) |
| What is in there? | How many objects have a name a person confirmed | Hazards expected on site, and hazardous substances involved | 29 CFR 1910.120(c)(4)(v), (viii) |
| What don't we know? | Floor with no photo, floor far from a reading, objects the scanner was unsure about | Surveys need enough points to characterize the radiation; entry into unknown conditions is permit work | DOE-STD-1098-2017 Art. 551.6 (p. 5-14), 322.1f (p. 3-8) |

DOE-STD-1098-2017 is guidance ("should"), not law. 10 CFR 835 and 29 CFR 1910.120 are regulations. We use them to choose what to show; the app does not make anyone compliant.

## The rundown (what is said out loud)
The sheet was too much to read, so Workspace opens with **Rundown**: at most five short points, spoken while the thing they're about lights up on the model. The full sheet is one tap away (All details).
1. The highest estimate
2. and 3. The two most urgent objects nobody has confirmed, with their photo and Keep / Rename / Reject
4. The route, its time and dose
5. What isn't confirmed or measured, and what a scan can't see

## Order of "Check before entry"
1. Radiation level or missing readings, then dose/route problems, then no doorway
2. Unconfirmed objects within 2 m of the highest estimate (same side of a wall), closest first
3. Unconfirmed objects within 1 m of the route, closest first
4. Everything else unconfirmed, as one line
5. Objects with no clear photo, then route stretches far from any reading

## Our own choices (no source; say so if asked)
- 2 m from the highest estimate, 1 m from the route, 2 m from a reading. The last matches where the heat map starts to fade.
- The 100 µSv budget, 60 s at the work spot and 0.5 m/s walking speed (router settings).
- OSHA's "accessibility" is written for whole sites (by air and road). Using it for rooms and doorways is our adaptation.
- "Floor with no photo" is a minimum: walls block the view in the calculation, furniture doesn't.

## Left out on purpose
- **Plain object count.** "24 objects" doesn't change a decision. It's only used as "X of 24 confirmed".
- **"Hot spot".** DOE defines it: over 100 mrem/h on contact AND more than 5 times the general area (DOE-STD-1098-2017 p. 2-14, item 3). Ours is an estimate on the floor, so we say **highest estimate**.
- **"Safe", or a risk score.** The scan can't see contamination, gas, chemicals or what's inside a container. The sheet lists those as things it can't tell you.
- **Which object is the source.** The closest object to the highest estimate isn't proof. The estimate peaks where a reading was taken.

## Not covered yet
- Only the single highest estimate is used, so a second separate source would be missed here (the heat map still shows it).
- Emergency plan, protective gear and communications are required briefing topics the scan has no data for.
