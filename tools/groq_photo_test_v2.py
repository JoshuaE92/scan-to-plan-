"""Smart Identify retest: better categories, and our code (not the AI) decides what gets flagged.

Run from the project folder:  SSL_CERT_FILE=/etc/ssl/cert.pem python3 tools/groq_photo_test_v2.py [how_many]
Continues where it stopped. The key is read from RoomPlanExampleApp/.env and is never printed.
"""
import base64, json, pathlib, sys, time, urllib.error, urllib.request

MODEL = "qwen/qwen3.8-27b"
FOLDER = pathlib.Path("data/identify_test")
RESULTS = FOLDER / "groq_results_v2.json"
HAZARDS = {"drum", "gas_cylinder", "hazard_sign", "glovebox", "xray_equipment"}
KINDS = HAZARDS | {"other_container", "other_sign", "other_object", "unknown"}
PROMPT = """You help plan entry into a hazardous work area. Look at the main object in this photo.
Reply with JSON only, filling in the fields in this order:
{"sees": [...], "view": ..., "first": {"kind": ..., "name": ...}, "second": {"kind": ..., "name": ...} or null}
sees: up to 4 short facts you can actually see (shape, material, parts, readable words). No conclusions.
view: exactly one of clear, blurry, dark, blocked, too_small. Use clear only if you can see enough of the object to identify it.
first: your best answer.
second: a different object it could realistically be, given only what you can see. Use null if nothing else fits.
kind is exactly one of:
- drum: an industrial shipping or storage drum, steel or plastic. Not a beer keg or wooden barrel
- gas_cylinder: a compressed gas cylinder
- hazard_sign: a sign or label warning of a radiation, chemical, fire or biological hazard
- glovebox: a sealed box with built-in gloves or round glove ports
- xray_equipment: a device that produces X-rays
- other_container: any other container, such as a keg, wooden barrel, tank or bin
- other_sign: any other sign, such as wet floor or exit
- other_object: anything else you can identify
- unknown: you cannot tell what it is
name is a short plain name. Never say that something is safe or that it is radioactive."""


def needs_check(answer):
    """The rule: returns the reasons this object goes on the 'check before entry' list."""
    first, second = answer.get("first") or {}, answer.get("second") or {}
    reasons = []
    if first.get("kind") not in KINDS or first.get("kind") == "unknown":
        reasons.append("no clear answer")
    if answer.get("view") != "clear":
        reasons.append("view: " + str(answer.get("view")))
    if second and second.get("kind") != first.get("kind"):
        reasons.append("could also be " + str(second.get("name")))
    return reasons


def load_key():
    for line in pathlib.Path("RoomPlanExampleApp/.env").read_text().splitlines():
        if line.startswith("GROQ_API_KEY="):
            return line.split("=", 1)[1].strip().strip("\"'")
    return ""


def ask(key, image_path):
    image = base64.b64encode(image_path.read_bytes()).decode()
    body = {"model": MODEL, "temperature": 0, "max_completion_tokens": 400, "reasoning_effort": "none",
            "response_format": {"type": "json_object"},
            "messages": [{"role": "user", "content": [
                {"type": "text", "text": PROMPT},
                {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64," + image}}]}]}
    request = urllib.request.Request("https://api.groq.com/openai/v1/chat/completions", json.dumps(body).encode(),
        {"Authorization": "Bearer " + key, "Content-Type": "application/json", "User-Agent": "photo-test/1.0"})
    for attempt in range(6):
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                reply = json.load(response)
            return json.loads(reply["choices"][0]["message"]["content"]), reply["usage"]["total_tokens"]
        except urllib.error.HTTPError as error:
            if error.code not in (429, 500, 502, 503):
                sys.exit(f"Groq refused the request: {error.code} {error.read().decode()[:400]}")
            wait = float(error.headers.get("retry-after") or 20)
            if wait > 60:   # the daily limit refills bit by bit, so say why we're waiting
                message = json.loads(error.read()).get("error", {}).get("message", "")
                print(f"waiting {wait / 60:.0f} min:", message.split(" on ")[-1][:200], flush=True)
            if wait > 3600:
                sys.exit("That's over an hour. Run again later to continue.")
            time.sleep(wait + 1)
        except (urllib.error.URLError, TimeoutError, ConnectionError) as error:     # the internet dropped: wait, then try again
            print("connection problem, trying again in 60 s:", error, flush=True)
            time.sleep(60)
    sys.exit("Groq kept failing. Run again to continue.")


# New photos first, then the 6 earlier misses and 4 that were right.
tests = [dict(id=p["id"], file=p["file"], truth=p["answer"], accept=p["accept"],
              group="unclear" if p["unclear"] else "clear") for p in json.loads((FOLDER / "photos_new.json").read_text())]
OLD = {"p34": "glovebox", "p46": "other_container", "p47": "other_container", "p48": "other_sign", "p49": "other_sign",
       "p50": "other_container", "p07": "drum", "p12": "gas_cylinder", "p29": "hazard_sign", "p39": "other_container"}
tests += [dict(id=i, file=i + ".jpg", truth=k, accept=[k], group="old") for i, k in OLD.items()]
tests = tests[:int(sys.argv[1])] if len(sys.argv) > 1 else tests

key = load_key() or sys.exit("No key found in RoomPlanExampleApp/.env")
results = json.loads(RESULTS.read_text()) if RESULTS.exists() else {}
for t in tests:
    if t["id"] in results:
        continue
    answer, tokens = ask(key, FOLDER / "photos" / t["file"])
    flags, kind = needs_check(answer), (answer.get("first") or {}).get("kind")
    right = kind in t["accept"]
    danger = bool(HAZARDS & set(t["accept"])) and kind not in HAZARDS and not flags
    results[t["id"]] = {**t, "right": right, "flags": flags, "danger": danger, "tokens": tokens, "answer": answer}
    RESULTS.write_text(json.dumps(results, indent=1, ensure_ascii=False))
    print(t["id"], t["group"], "RIGHT" if right else "WRONG", "| truth:", t["truth"], "| AI:", kind, "-",
          (answer.get("first") or {}).get("name"), "| flags:", flags, "| DANGER" if danger else "", flush=True)

for group in ("clear", "unclear", "old"):
    g = [results[t["id"]] for t in tests if t["group"] == group]
    print(f"{group}: {len(g)} photos, right {sum(r['right'] for r in g)}, flagged {sum(bool(r['flags']) for r in g)}, "
          f"hazard called ordinary with no flag {sum(r['danger'] for r in g)}")
