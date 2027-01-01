"""The team's brain for "Lead the team": everything the team knows goes to an AI on the internet (Groq), and it answers as the three people.

It gets the leader's words, the talk so far, the plan, where everyone is, their dose, the readings and the names of the things in the room.
No photos, no names of real people, nothing that says which room it is. Where the source is hidden is never sent, so it can't give it away.
It only suggests orders and lines. The app checks every order and does the walking, the dose and the readings itself.

The key comes from GROQ_API_KEY or app/.env. It stays on this Mac: never in the app, never in git.
Another AI: change `ask_groq`, or list other Groq models in CREW_MODELS.
"""
import json, os, pathlib, re, ssl, time, urllib.error, urllib.request

HERE = pathlib.Path(__file__).parent
MODELS = os.environ.get("CREW_MODELS", "qwen/qwen3.8-27b,openai/gpt-oss-120b,openai/gpt-oss-20b").split(",")     # each has its own free limit
PEOPLE = {"enrico": "Enrico", "leona": "Leona", "richard": "Richard"}
DO = {"go", "measure", "take", "bring", "follow", "wait", "leave", "call"}
NEEDS_PLACE = {"go", "bring", "call"}
TIME = 9.0                                              # seconds for all tries together; the app waits 12
resting = {}                                            # model -> when its free limit is over
CALL = "call: the leader says where the source is as the final answer (\"it's in the oven\"), not as a guess or a plan. Only this ends the round."
QUIET = ("The leader said nothing now: a job just got done and it's quiet. No orders. One person speaks: what the new reading tells the team, in plain words, "
         "and one useful next step as a question. If that step is another reading, name the place: one FACTS lists as not stopped at yet. Don't repeat the number. With a single reading there is nothing to compare yet: don't call it the highest, or the lowest. "
         "With more, compare it with the HIGHEST, and never call another place the highest. Don't ask for permission to do what the leader already asked for.")


def one_line(text, longest): return " ".join(str(text).split())[:longest]


def key():
    if os.environ.get("GROQ_API_KEY"): return os.environ["GROQ_API_KEY"]
    for file in (HERE / "../../app/.env", pathlib.Path.home() / "Projects/scan-to-plan/app/.env"):
        if file.exists():
            for line in file.read_text().splitlines():
                if line.startswith("GROQ_API_KEY="): return line.split("=", 1)[1].strip().strip("\"'")


def instructions(job):
    quiet = not job["said"].strip()
    fill = {"goal": one_line(job["goal"], 120), "limit": one_line(job["limit"], 12), "places": ", ".join(one_line(p, 40) for p in job["places"][:80]),
            "facts": "\n".join(one_line(f, 600) for f in job["facts"][:120]), "plan": one_line(job["plan"], 600) or "none yet",
            "talk": "\n".join(one_line(t, 300) for t in job["talk"][-16:]) or "(nothing yet)", "said": "(quiet)" if quiet else one_line(job["said"], 600),
            "quiet": QUIET if quiet else "", "call": CALL if job.get("mustCall") else ""}
    return re.sub(r"\{(goal|limit|places|facts|plan|talk|said|quiet|call)\}", lambda m: fill[m.group(1)], (HERE / "crew_talk.txt").read_text())


def to_reply(text, job):
    """The AI's text -> what the app gets. ValueError = not usable: a made-up place or action, or nothing at all"""
    found = re.search(r"\{.*\}", text or "", re.S)
    answer = json.loads(found.group(0)) if found else None
    if not isinstance(answer, dict): raise ValueError("no answer")
    known, orders, say = {p.lower(): p for p in job["places"]}, [], []
    items = lambda name: [x for x in answer.get(name) or [] if isinstance(x, dict)] if isinstance(answer.get(name) or [], list) else []
    flat = []
    for k, o in enumerate(items("orders") if job["said"].strip() else []):       # one order can name several places. The app gets one for each, and picks the shortest walk in a group
        several = o.get("places") if isinstance(o.get("places"), list) else [o.get("place")]
        flat += [{**o, "place": p, "group": k if len(several) > 1 else None} for p in several or [None]]
    for o in flat:
        who, do, place = PEOPLE.get(str(o.get("who")).lower()), o.get("do"), o.get("place")
        place = None if place in (None, "", "null") else known.get(str(place).lower(), False)
        if not who or do not in DO or place is False or do in NEEDS_PLACE and not place: raise ValueError("an order that can't be carried out")
        orders.append({"who": who, "do": do, "place": place if do in NEEDS_PLACE | {"measure", "take"} else None, **({"group": o["group"]} if o["group"] is not None else {})})
    for s in items("say"):
        who, words = PEOPLE.get(str(s.get("who")).lower()), s.get("text")
        if who and isinstance(words, str) and words.strip(): say.append({"who": who, "text": one_line(words, 300)})
    if not orders and not say: raise ValueError("nothing said")
    plan = answer.get("plan")
    out = {"orders": orders, "say": say[:3], "plan": one_line(plan, 600) if isinstance(plan, str) else ""}
    remember = one_line(answer.get("remember"), 120) if job["said"].strip() and isinstance(answer.get("remember"), str) else ""
    if remember and remember.lower() not in {"none", "empty", "null", "n/a"}: out["remember"] = remember
    return out


def ask_groq(model, prompt, seconds):
    body = {"model": model, "messages": [{"role": "user", "content": prompt}], "max_completion_tokens": 800, "temperature": 0.4,
            "response_format": {"type": "json_object"}, "reasoning_effort": "none" if "qwen" in model else "low"}
    request = urllib.request.Request("https://api.groq.com/openai/v1/chat/completions", json.dumps(body).encode(),
                                     {"Authorization": f"Bearer {key()}", "Content-Type": "application/json", "User-Agent": "python-client/1.0"})
    safe = ssl.create_default_context(cafile="/etc/ssl/cert.pem")       # Python from python.org doesn't bring its own list
    with urllib.request.urlopen(request, timeout=seconds, context=safe) as reply: return json.load(reply)["choices"][0]["message"]["content"]


def answer(job, ask=ask_groq, models=None):
    """The first model that gives a usable answer. RuntimeError if none does: the app goes on without AI"""
    until, wrong = time.time() + TIME, []
    for model in models or MODELS:
        left = until - time.time()
        if left < 1: break
        if resting.get(model, 0) > time.time(): wrong.append(f"{model}: free limit"); continue
        try: return {**to_reply(ask(model, instructions(job), min(left, 5)), job), "by": model}
        except urllib.error.HTTPError as error:
            if error.code == 429:
                try: wait = float(error.headers.get("retry-after", 20))
                except (TypeError, ValueError): wait = 20
                resting[model] = time.time() + min(wait, 3600)
            wrong.append(f"{model}: {error.code}")
        except Exception as error: wrong.append(f"{model}: {type(error).__name__} {error}")
    raise RuntimeError("; ".join(wrong) or "no time left")
