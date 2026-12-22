"""Smart Identify step 2: how well does Groq's image AI name the objects in the test photos?

Run from the project folder:  SSL_CERT_FILE=/etc/ssl/cert.pem python3 tools/groq_photo_test.py [how_many]
Saves each answer as it goes, so running it again continues where it stopped.
The key is read from RoomPlanExampleApp/.env and is never printed.
"""
import base64, json, pathlib, sys, time, urllib.error, urllib.request

MODEL = "qwen/qwen3.8-27b"
FOLDER = pathlib.Path("data/identify_test")
RESULTS = FOLDER / "groq_results.json"
KINDS = ["drum", "gas_cylinder", "hazard_sign", "glovebox", "xray_equipment", "other", "unknown"]
PROMPT = """You help plan entry into a hazardous work area. Identify the main object in this photo.
Reply with JSON only: {"kind": ..., "name": ..., "reason": ...}
kind is exactly one of:
- drum: an industrial steel or plastic drum
- gas_cylinder: a compressed gas cylinder
- hazard_sign: a sign or label warning of a radiation, chemical, fire or biological hazard
- glovebox: a sealed box with built-in gloves
- xray_equipment: a device that produces X-rays
- other: you can tell what it is, and it is none of the above
- unknown: you cannot tell what it is
name is a short plain name. reason is one short sentence about what you can see.
If you are not sure, use unknown. Do not guess. Never say that something is safe or that it is radioactive."""


def load_key():
    for line in pathlib.Path("RoomPlanExampleApp/.env").read_text().splitlines():
        if line.startswith("GROQ_API_KEY="):
            return line.split("=", 1)[1].strip().strip("\"'")
    return ""


def expected_kind(photo):
    if photo["group"] == "device":
        return "glovebox" if "glovebox" in photo["answer"] else "xray_equipment"
    return {"drum": "drum", "cylinder": "gas_cylinder", "sign": "hazard_sign", "other": "other"}[photo["group"]]


def ask(key, image_path):
    image = base64.b64encode(image_path.read_bytes()).decode()
    body = {"model": MODEL, "temperature": 0, "max_completion_tokens": 300, "reasoning_effort": "none",
            "response_format": {"type": "json_object"},
            "messages": [{"role": "user", "content": [
                {"type": "text", "text": PROMPT},
                {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64," + image}}]}]}
    request = urllib.request.Request("https://api.groq.com/openai/v1/chat/completions", json.dumps(body).encode(),
        {"Authorization": "Bearer " + key, "Content-Type": "application/json", "User-Agent": "photo-test/1.0"})
    for attempt in range(5):
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                reply = json.load(response)
            return json.loads(reply["choices"][0]["message"]["content"]), reply["usage"]["total_tokens"]
        except urllib.error.HTTPError as error:
            if error.code not in (429, 500, 502, 503):
                sys.exit(f"Groq refused the request: {error.code} {error.read().decode()[:400]}")
            wait = float(error.headers.get("retry-after") or 20)
            if wait > 300:
                sys.exit(f"Daily limit reached. Try again in {wait / 60:.0f} minutes.")
            time.sleep(wait + 1)
    sys.exit("Groq kept failing after 5 tries. Run again to continue.")


key = load_key()
if not key:
    sys.exit("No key found in RoomPlanExampleApp/.env")
photos = json.loads((FOLDER / "photos.json").read_text())
photos = photos[:int(sys.argv[1])] if len(sys.argv) > 1 else photos
results = json.loads(RESULTS.read_text()) if RESULTS.exists() else {}

for photo in photos:
    if photo["id"] in results:
        continue
    start = time.time()
    answer, tokens = ask(key, FOLDER / "photos" / f"{photo['id']}.jpg")
    kind = answer.get("kind") if answer.get("kind") in KINDS else "invalid"
    want = expected_kind(photo)
    score = "right" if kind == want else "unknown" if kind == "unknown" else "wrong"
    results[photo["id"]] = {"want": want, "truth": photo["answer"], "hard": photo["hard"], "kind": kind,
        "name": answer.get("name"), "reason": answer.get("reason"), "score": score,
        "tokens": tokens, "seconds": round(time.time() - start, 1)}
    RESULTS.write_text(json.dumps(results, indent=1, ensure_ascii=False))
    print(photo["id"], score.upper(), "| truth:", photo["answer"], "| AI:", kind, "-", answer.get("name"), "|", tokens, "tokens", flush=True)

done = [results[p["id"]] for p in photos]
print("\nTotal", len(done), {s: sum(r["score"] == s for r in done) for s in ("right", "unknown", "wrong")})
