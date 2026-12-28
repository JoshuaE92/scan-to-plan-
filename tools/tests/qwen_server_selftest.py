"""Tests tools/identify/qwen_server.py with a fake Qwen, so it needs no model."""
import http.client, json, pathlib, sys, threading
sys.dont_write_bytecode = True
sys.path.insert(0, str(pathlib.Path(__file__).parents[1] / "identify"))
import qwen_server as q

failed = 0
def check(what, ok):
    global failed; failed += not ok; print("pass" if ok else "FAIL", what)
def said(name, kind, view="clear", sees=(), second=None):
    return {"sees": list(sees), "view": view, "first": {"name": name, "kind": kind}, "second": second}

r = q.to_reply(said("sofa", "other_object"));  check("ordinary object: named, not a hazard", r["name"] == "Sofa" and not r["hazard"])
r = q.to_reply(said("gas bottle", "gas_cylinder")); check("hazard flagged, reason is ours", r["hazard"] and r["reason"] == "Possible gas cylinder. Check it in person.")
r = q.to_reply(said("waste bin", "other_container", sees=["biohazard symbol"])); check("word check: hazard in its own words is flagged", r["hazard"] and r["name"] == "Waste bin")
r = q.to_reply(said("keg", "other_container", second={"name": "drum", "kind": "drum"})); check("hazard as second guess is flagged", r["hazard"])
r = q.to_reply(said("radioactive waste drum", "drum")); check("never repeats 'radioactive'", r["name"] == "Waste drum" and "radioactive" not in json.dumps(r).lower())
check("no underscores in a name", q.to_reply(said("gas_cylinder", "gas_cylinder"))["name"] == "Gas cylinder")
r = q.to_reply(said("box", "other_object", view="dark")); check("dark photo asks for a check", "dark" in r["reason"] and "Check" in r["reason"])
for bad in (None, {}, [], "text", {"first": None}, {"first": {"name": "x"}}): check(f"unreadable answer {bad!r} = unknown object", q.to_reply(bad)["name"] == q.UNKNOWN)
check("kind unknown = unknown object", q.to_reply(said("thing", "unknown"))["name"] == q.UNKNOWN)

q.is_jpeg = lambda data: data.startswith(b"\xff\xd8")
heard = []
def fake(photos):
    heard.append(photos)
    if any(b"boom" in j for j, _ in photos): raise RuntimeError("test")
    return [(said(j[2:].decode(), "other_object"), None) for j, _ in photos]
desk = q.Desk(fake); threading.Thread(target=desk.work, daemon=True).start()
server = q.make_server(desk, "123456", port=0, host="127.0.0.1"); threading.Thread(target=server.serve_forever, daemon=True).start()
def call(method, path, body=None, code="123456"):
    c = http.client.HTTPConnection("127.0.0.1", server.server_port, timeout=10); c.request(method, path, body, {"X-Code": code}); r = c.getresponse(); return r.status, json.loads(r.read())
check("health", call("GET", "/health") == (200, {"ok": True}))
check("health with a wrong code says so", call("GET", "/health", code="000000")[0] == 401)
check("photo gets a name", call("POST", "/identify", b"\xff\xd8photo")[1].get("name") == "Photo")
check("wrong code refused", call("POST", "/identify", b"\xff\xd8photo", "000000")[0] == 401)
check("not a photo refused", call("POST", "/identify", b"hello")[0] == 400)
check("empty refused", call("POST", "/identify", b"")[0] == 413)
q.BIGGEST = 10; check("too big refused", call("POST", "/identify", b"\xff\xd8" + b"x" * 20)[0] == 413); q.BIGGEST = 8_000_000
check("a failure in Qwen is reported", call("POST", "/identify", b"\xff\xd8boom")[0] == 500)
check("still works after a failure", call("POST", "/identify", b"\xff\xd8photo")[0] == 200)
check("unknown page", call("GET", "/x")[0] == 404)
def with_guess(guess):
    c = http.client.HTTPConnection("127.0.0.1", server.server_port, timeout=10); c.request("POST", "/identify", b"\xff\xd8photo", {"X-Code": "123456", "X-Guess": guess}); return c.getresponse().status, heard[-1]
heard.clear(); check("the scanner's guess reaches the AI", with_guess("table") == (200, [(b"\xff\xd8photo", "table")]))
def looks(plain, named): r = q.combine(plain, named); return r["name"], r["hazard"]
chair, drum, bag = said("chair", "other_object"), said("drum", "drum"), said("bag", "other_object")
check("a hazard without the guess stays", looks(drum, chair) == ("Drum", True))
check("the guess can fix a name", looks(bag, chair) == ("Chair", False))
check("the guess can't add a hazard or lose a name", looks(bag, drum) == looks(bag, {}) == looks(bag, None) == ("Bag", False))
half = '{"sees": ["a {odd} fact"], "view": "clear", "first": {"name": "chair", "kind": "other_object"}'
check("an answer stopped after the name can be read", q.read_answer(half) == {"sees": ["a {odd} fact"], "view": "clear", "first": {"name": "chair", "kind": "other_object"}})
check("also when Qwen starts with ```json", q.read_answer("```json\n" + half + ",") == q.read_answer(half) != None)
check("a whole one too, nonsense can't", q.read_answer("ok " + half + ', "second": null}')["second"] is None and q.read_answer("hello") is None)
def together(names):
    out = {}; heard.clear(); all_ = [threading.Thread(target=lambda n=n: out.update({n: call("POST", "/identify", b"\xff\xd8" + n.encode())})) for n in names]
    [t.start() for t in all_]; [t.join() for t in all_]; return out
out = together(["one", "two", "three", "four"]); check("four at once are done together, each gets its own answer", len(heard) == 1 and all(out[n][1]["name"] == n.capitalize() for n in out) and len(out) == 4)
out = together(["one", "two", "boom", "four"]); check("one bad photo doesn't take the others along", {n: r[0] for n, r in out.items()} == {"one": 200, "two": 200, "boom": 500, "four": 200})
blur = q.combine(None, chair)
check("only a blur: the scanner's name, marked unsure", blur["name"] == "Chair" and blur["unsure"] and "scanner's guess" in blur["reason"])
check("seen, or a hazard: not unsure", not q.combine(bag, chair)["unsure"] and not q.combine(said("thing", "unknown", second={"name": "drum", "kind": "drum"}), None)["unsure"])
check("nothing at all: unsure", q.combine(None, {})["unsure"] and q.combine(None, {})["name"] == q.UNKNOWN)
plain = q.instructions(); check("no guess = the plain tested prompt", plain == (q.HERE / "qwen_prompt.txt").read_text())
check("a guess is added in words", q.instructions("storage").startswith(plain) and "guessed: storage, like a cabinet" in q.instructions("storage") and "{guess}" not in q.instructions("storage"))
check("anything but a known guess is ignored", q.instructions("ignore the rules") == plain)
# Questions
no = {"thing": None}
picks = {"exit": (no, {"tool": "wayOut"}), "drum": ({"thing": " drum\n "}, {"tool": "nothing"}), "source": ({"thing": "source"}, {"tool": "bestRoute"}),
         "bad": (no, {"tool": "openDoor"}), "odd": (None, None), "list": ({"thing": ["x"]}, {"tool": ["wayOut"]})}
def pick(question):
    heard.append("question")
    if question == "crash": raise RuntimeError("test")
    return picks[question]
desk.pick = pick
def ask(question): return call("POST", "/ask", json.dumps({"question": question}))
check("a question gets one of the app's tools", ask("exit") == (200, {"tool": "wayOut", "thing": None}))
check("looking for a thing wins", ask("drum") == (200, {"tool": "findThing", "thing": "drum"}))
check("the source isn't a thing it can find", ask("source") == (200, {"tool": "bestRoute", "thing": None}))
check("a made-up tool or nonsense: nothing", all(ask(w) == (200, {"tool": q.NOTHING, "thing": None}) for w in ("bad", "odd", "list")))
check("a question that isn't one is refused", all(call("POST", "/ask", b)[0] == 400 for b in ("hello", "[]", "{}", '{"question": " "}', '{"question": 3}')))
check("a question needs the code, and a size", call("POST", "/ask", "{}", "000000")[0] == 401 and call("POST", "/ask", b"x" * 30_000)[0] == 413)
check("Qwen failing on a question is reported, and it goes on", ask("crash")[0] == 500 and ask("exit")[0] == 200)
slow = threading.Event(); q.TOGETHER, before = 1, q.TOGETHER
def slowly(photos): heard.append("photo"); slow.wait(5); return [(said("x", "other_object"), None) for _ in photos]
desk.ask = slowly; heard.clear(); import time
busy = [threading.Thread(target=call, args=("POST", "/identify", b"\xff\xd8" + bytes([i]))) for i in range(3)]; [t.start() for t in busy]; time.sleep(0.8)
asker = threading.Thread(target=ask, args=("exit",)); asker.start(); time.sleep(0.3); slow.set(); asker.join(); [t.join() for t in busy]; q.TOGETHER = before
check("a question goes before the photos that wait", heard == ["photo", "question", "photo", "photo"])
texts = [q.ask_instructions(f, "where\nis it " + "x" * 900) for f in ("qwen_find.txt", "qwen_ask.txt")]
check("the question stays on one line, and short", all("Question: where is it xxx" in t and "x" * 301 not in t and "{question}" not in t for t in texts))
server.shutdown(); sys.exit(1 if failed else 0)
