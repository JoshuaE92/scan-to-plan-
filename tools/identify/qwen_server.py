"""Runs Qwen on this Mac and names objects for the app over the same Wi-Fi. Only /talk goes to the internet (see crew_brain.py).

    tools/identify/start_server.sh

The app sends:   POST /identify   header X-Code: <the code this prints>   body: one JPEG
                 optional header X-Guess: what the room scanner calls it ("table"), see qwen_hint.txt
It gets back:    {"name": "Gas cylinder", "hazard": true, "kind": "gas_cylinder", "view": "clear", "reason": "...", "unsure": false}
                 unsure = Qwen can't see what it is. The name, if there is one, is only the scanner's guess
The app sends:   POST /ask   header X-Code   body: {"question": "is there a ladder?"}
It gets back:    {"tool": "findThing", "thing": "ladder"}, or a tool from qwen_ask.txt and null
                 Qwen only picks which of the app's own answers fits. It never writes an answer or works out a number.
The app sends:   POST /order   header X-Code   body: {"said": "uh head over by the couch", "talk": ["Enrico: I'm at the door."], "places": ["Sofa 1", ...]}
It gets back:    {"orders": [{"who": "Enrico", "do": "go", "place": "Sofa 1"}], "unclear": null}. Training, "Lead the team". Only actions and places on the list
The app sends:   POST /talk   header X-Code   body: everything the training team knows, see crew_brain.py
It gets back:    {"orders": [...], "say": [{"who": "Leona", "text": "..."}], "plan": "...", "by": "<the AI that answered>"}. 503 = no key, or no AI could answer
GET /health answers {"ok": true}, to check the connection. With an X-Code header it checks the code too.

Photos that arrive together are done together, up to 4: about 3 seconds per object, 9 if each went alone.
Photos are not kept. The prompt and word check are the versions tested on Dec 27 (docs/SMART_IDENTIFY_PLAN.md).
Our code writes the reason, not the AI. A person confirms every name.
"""
import hmac, io, json, os, pathlib, queue, re, secrets, socket, sys, tempfile, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import crew_brain, wordcheck

HERE = pathlib.Path(__file__).parent
LAB = pathlib.Path(os.environ.get("QWEN_LAB", pathlib.Path.home() / "Projects/scan-to-plan-lab"))
PORT = int(os.environ.get("QWEN_PORT", 8791))
CODE_FILE = pathlib.Path.home() / ".scan2plan_ai_code"       # outside the repo, so it's never committed
TOGETHER = 4                                                 # photos at once. 8 is hardly faster and needs 2 GB more memory
BIGGEST = 8_000_000                                          # bytes; the app's crops are far smaller
HAZARDS = {"drum": "drum", "gas_cylinder": "gas cylinder", "hazard_sign": "hazard sign or label",
           "glovebox": "glovebox", "xray_equipment": "X-ray equipment"}
VIEWS = {"blurry": "blurry", "dark": "dark", "blocked": "partly blocked", "too_small": "too small"}
UNKNOWN = "Unknown object"
NOTHING = "nothing"                                          # no tool can answer it
TOOLS = set(re.findall(r"(?m)^- (\w+):", (HERE / "qwen_ask.txt").read_text()))
# Not something the scan can find, even if Qwen thinks so. The source least of all
NOT_THINGS = {"source", "sources", "radiation", "hazard", "hazards", "danger", "gas", "mold", "contamination", "door", "doors", "doorway", "doorways", "exit", "exits", "entrance", "entrances", "entry", "entry point", "entry points", "way out", "ways out", "way in", "ways in", "this", "that", "null", "none"}
# What RoomPlan can call an object, in words for Qwen. Anything else the app sends is ignored, so no other text gets into the instructions
GUESSES = {k: k for k in ("refrigerator", "stove", "bed", "sink", "toilet", "bathtub", "oven", "dishwasher", "table", "sofa", "chair", "fireplace", "television", "stairs")}
GUESSES |= {"storage": "storage, like a cabinet, shelf or dresser", "washerDryer": "washer or dryer"}


def instructions(guess=None):
    """The tested prompt, plus what the scanner thinks the object is, if we know"""
    text = (HERE / "qwen_prompt.txt").read_text()
    return text + "\n" + (HERE / "qwen_hint.txt").read_text().replace("{guess}", GUESSES[guess]) if guess in GUESSES else text


def to_reply(answer):
    """Turns Qwen's answer into what the app shows. An answer we can't read is an unknown object, never an error."""
    try:
        answer = wordcheck.check({"answer": answer})["answer"]
        first, second = answer["first"], answer.get("second") or {}
        name, kind, view = str(first["name"]), str(first["kind"]), str(answer.get("view"))
        hazard = next((k for k in (kind, second.get("kind")) if k in HAZARDS), None)
    except (TypeError, KeyError, AttributeError):
        return {"name": UNKNOWN, "hazard": False, "kind": "unknown", "view": "unknown",
                "reason": "The AI couldn't tell what this is. Check it in person."}
    # A photo can't show this, so the app never repeats it, even when it's copied from a label
    name = re.sub(r"(?i)\b(non-?)?(radioactive|contaminated|irradiated)\b", "", name)
    name = " ".join(name.replace("_", " ").split())[:60]
    if not name or kind == "unknown":
        name = UNKNOWN
    if hazard:
        reason = f"Possible {HAZARDS[hazard]}. Check it in person."
    elif name == UNKNOWN:
        reason = "The AI couldn't tell what this is. Check it in person."
    elif view != "clear":
        reason = f"The photo is {VIEWS.get(view, 'unclear')}, so this is a guess. Check it in person."
    else:
        reason = "Suggested from the scan photo."
    return {"name": name[:1].upper() + name[1:], "hazard": hazard is not None, "kind": hazard or kind, "view": view, "reason": reason}


def combine(plain, named):
    """Two looks at one photo. `plain`, without the scanner's guess, is the only one that decides about hazards: a wrong
    guess once made Qwen miss a biohazard sign. `named`, with the guess, only gives ordinary things a better name."""
    plain = to_reply(plain)
    plain["unsure"] = plain["name"] == UNKNOWN and not plain["hazard"]
    if plain["hazard"] or named is None: return plain
    named = to_reply(named)
    if named["hazard"] or named["name"] == UNKNOWN: return plain
    # Shown only a blur, Qwen still says "chair" if the scanner says so. That isn't seeing it
    if plain["unsure"]: named["reason"] = "The AI couldn't tell from the photo. The name is the scanner's guess. Check it in person."
    return {**named, "unsure": plain["unsure"]}


def one_line(text, longest):
    return " ".join(str(text).split())[:longest]


def ask_instructions(file, question):
    return (HERE / file).read_text().replace("{question}", one_line(question, 300))


def to_choice(looking, answer):
    """Two small questions to Qwen, because in one it ignored things that aren't in the room: is the person looking for a
    thing, and if not, which tool fits. Only a tool the app has; anything else is "nothing": then the app says it doesn't know."""
    thing = looking.get("thing") if isinstance(looking, dict) else None
    thing = one_line(thing, 40) if isinstance(thing, str) else ""
    if thing and thing.lower() not in NOT_THINGS: return {"tool": "findThing", "thing": thing}
    tool = answer.get("tool") if isinstance(answer, dict) else None
    return {"tool": tool if isinstance(tool, str) and tool in TOOLS else NOTHING, "thing": None}


ACTIONS = {"go", "measure", "wait", "leave", "report", "follow", "take", "bring"}
CREW = {"enrico": "Enrico", "leona": "Leona", "richard": "Richard", "everyone": "everyone"}


def order_instructions(job):
    fill = {"{places}": ", ".join(one_line(p, 40) for p in job["places"][:80]), "{talk}": "\n".join(one_line(t, 200) for t in job["talk"][-4:]) or "(nothing yet)",
            "{said}": one_line(job["said"], 300)}
    return re.sub(r"\{places\}|\{talk\}|\{said\}", lambda m: fill[m.group(0)], (HERE / "qwen_order.txt").read_text())


def to_orders(answer, places):
    """One order we can't carry out makes the whole answer unclear: half an order is worse than asking again"""
    known, orders = {p.lower(): p for p in places}, []
    given = answer.get("orders") if isinstance(answer, dict) else None
    for order in given if isinstance(given, list) else []:
        do, place = (order.get("do"), order.get("place")) if isinstance(order, dict) else (None, None)
        place = known.get(place.lower()) if isinstance(place, str) and place.lower() != "null" else None
        said_place = isinstance(order, dict) and order.get("place") not in (None, "null", "")
        if do not in ACTIONS or do in ("go", "bring") and not place or do == "measure" and said_place and not place: return {"orders": [], "unclear": None}
        who = CREW.get(str(order.get("who")).lower())
        orders.append({"who": who, "do": do, "place": place if do in ("go", "measure", "take", "bring") else None})
    unclear = answer.get("unclear") if isinstance(answer, dict) else None
    return {"orders": orders, "unclear": one_line(unclear, 120) if isinstance(unclear, str) and not orders else None}


FIRST = re.compile(r'"first"\s*:\s*\{[^{}]*\}')


def read_answer(text):
    """Qwen's text -> its answer. The second look is stopped after "first", so its missing end is added. None = not readable"""
    whole, first = re.search(r"\{.*\}", text, re.S), FIRST.search(text)
    for found in (whole and whole.group(0), first and text[text.find("{"):first.end()] + "}"):       # from the first {: Qwen often starts with ```json
        try: return json.loads(found)
        except (TypeError, ValueError): pass


def load_qwen():
    """Returns two functions that have to run on one thread:
    ask([(jpeg, guess), ...]) -> [(plain answer, answer with the guess or None), ...], and pick(question) -> (the thing they look for, the tool).

    Three things make it fast, and none changes the instructions: the photos are done together, the second look continues
    from the first one's reading of the photo, and it stops when the name is there. Uses the inside of mlx-vlm 0.8.6,
    so check the answers again after an update."""
    import mlx.core as mx
    from mlx_vlm import generate, load
    from mlx_vlm.apc import APCManager
    from mlx_vlm.generate.ar import BatchGenerator, _split_prompt_kwargs_per_row
    from mlx_vlm.prompt_utils import apply_chat_template
    from mlx_vlm.sample_utils import make_logits_processors
    from mlx_vlm.utils import prepare_inputs
    from mlx_vlm.vision_cache import VisionFeatureCache
    model, processor = load(str(LAB / "models/Qwen3.5-9B-MLX-4bit"))
    decode = processor.tokenizer.decode

    def prepare(paths, guesses, seen):
        prompts = [apply_chat_template(processor, model.config, instructions(g), num_images=1, enable_thinking=False) for g in guesses]
        inputs = prepare_inputs(processor, images=paths, prompts=prompts, image_token_index=getattr(model.config, "image_token_index", None),
                                resize_shape=(1024, 1024), add_special_tokens=False, pad_to_uniform_size=False)
        ids, pixels, mask = inputs.pop("input_ids"), inputs.pop("pixel_values"), inputs.pop("attention_mask")
        ready = model.get_input_embeddings(ids, pixels, mask=mask, vision_cache=seen, _image_key=" ".join(paths), **inputs)
        rows = _split_prompt_kwargs_per_row({**inputs, **{k: v for k, v in ready.to_dict().items() if v is not None}}, len(paths))
        return ids, mask, rows, [[t for t, m in zip(i, k) if m] for i, k in zip(ids.tolist(), mask.tolist())]

    def ask(photos):
        with tempfile.TemporaryDirectory() as folder:                 # deleted as soon as Qwen is done
            paths = [os.path.join(folder, f"{i}.jpg") for i in range(len(photos))]
            for path, (jpeg, _) in zip(paths, photos): pathlib.Path(path).write_bytes(jpeg)
            seen, again = VisionFeatureCache(), [i for i, (_, g) in enumerate(photos) if g in GUESSES]
            first = prepare(paths, [None] * len(photos), seen)
            second = prepare([paths[i] for i in again], [photos[i][1] for i in again], seen) if again else None
        for i, row in enumerate(first[2]): row["_apc_semantic_hash"] = i + 1                    # which photo it is
        for k, i in enumerate(again):                                                           # the instructions are the same up to here
            same = next(n for n, (a, b) in enumerate(zip(first[3][i], second[3][k])) if a != b)
            first[2][i]["_apc_checkpoint_len"] = second[2][k]["_apc_checkpoint_len"] = same
            second[2][k]["_apc_semantic_hash"] = i + 1
        # In memory only (no disk store), and gone after these photos
        run = BatchGenerator(model.language_model, processor, prefill_batch_size=len(photos), completion_batch_size=2 * len(photos),
                             compute_logprobs=False, apc_manager=APCManager(num_blocks=8, overrides={"checkpoint_entries": 2 * len(photos) + 2}))

        def add(look):
            rules = [make_logits_processors(repetition_penalty=1.1, repetition_context_size=100) for _ in look[2]]
            return run.insert(look[0], 400, prompt_kwargs=look[2], logits_processors=rules, attention_mask=look[1])
        try:
            plain, named, said, started = add(first), [], {}, set()
            while run.has_work or (again and not named):
                if again and not named and (len(started) == len(photos) or not run.has_work): named = add(second)
                for r in run.next()[1]:
                    started.add(r.uid)
                    if r.finish_reason != "stop": said.setdefault(r.uid, []).append(r.token)
                    if r.uid in named and not r.finish_reason and "}" in decode([r.token]) and FIRST.search(decode(said[r.uid])): run.remove(r.uid)
        finally:
            run.close(); mx.clear_cache()
        read = lambda uid: read_answer(decode(said.get(uid, [])))
        # {} = it looked again but that wasn't readable, None = no second look
        return [(read(u), (read(named[again.index(i)]) or {}) if i in again else None) for i, u in enumerate(plain)]

    def pick(question):
        def ask(file):
            prompt = apply_chat_template(processor, model.config, ask_instructions(file, question), num_images=0, enable_thinking=False)
            reply = generate(model, processor, prompt, max_tokens=30, temperature=0.0, verbose=False)
            return read_answer(getattr(reply, "text", reply))
        return ask("qwen_find.txt"), ask("qwen_ask.txt")

    def order(job):
        prompt = apply_chat_template(processor, model.config, order_instructions(job), num_images=0, enable_thinking=False)
        reply = generate(model, processor, prompt, max_tokens=160, temperature=0.0, verbose=False)
        return read_answer(getattr(reply, "text", reply))
    return ask, pick, order


def is_jpeg(data):
    from PIL import Image
    try:
        with Image.open(io.BytesIO(data)) as image:
            if image.format != "JPEG" or image.width * image.height > 50_000_000: return False
            image.load()
        return True
    except Exception:
        return False


class Desk:
    """Where photos and questions wait for Qwen. `work` does the photos that are waiting, up to 4 together.
    A question goes before them: someone is standing there waiting for the answer."""
    def __init__(self, ask, pick=None, order=None): self.ask, self.pick, self.order, self.waiting, self.questions = ask, pick, order, queue.Queue(), queue.Queue()

    def identify(self, jpeg, guess): return self.wait_for(lambda done: self.waiting.put((jpeg, guess, done)))

    def choose(self, question): return self.first(lambda: to_choice(*self.pick(question)))

    def understand(self, job): return self.first(lambda: to_orders(self.order(job), job["places"]))

    def first(self, job):
        def put(done):
            self.questions.put((job, done))
            self.waiting.put(None)                      # wakes `work` up
        return self.wait_for(put)

    def wait_for(self, put):
        done = queue.Queue()
        put(done)
        reply = done.get()
        if isinstance(reply, Exception): raise reply
        return reply

    def answer_questions(self):
        while not self.questions.empty():
            job, done = self.questions.get()
            start = time.time()
            try: reply = job()
            except Exception as error: reply = error
            done.put(reply)
            print(f"a question in {time.time() - start:.1f} s", flush=True)          # not the question itself

    def work(self):
        while True:
            jobs, until = [], None
            while len(jobs) < TOGETHER:
                try: job = self.waiting.get(timeout=None if until is None else max(0, until - time.time()))
                except queue.Empty: break
                self.answer_questions()
                if job is None: continue
                if until is None: until = time.time() + 0.3      # the app sends 4 at once; give the others a moment to arrive
                jobs.append(job)
            start = time.time()
            for job, reply in zip(jobs, self.replies(jobs)): job[2].put(reply)
            print(f"{len(jobs)} photos in {time.time() - start:.1f} s", flush=True)

    def replies(self, jobs):
        try: return [combine(*looks) for looks in self.ask([job[:2] for job in jobs])]
        except Exception as error:
            print("Qwen failed:", error, flush=True)
            return [error] if len(jobs) == 1 else [self.replies([job])[0] for job in jobs]      # one bad photo doesn't take the others along


def make_server(desk, code, port=PORT, host="", talk=crew_brain.answer):
    class Handler(BaseHTTPRequestHandler):
        timeout = 15                        # a phone that walks out of range can't block the next one
        server_version, sys_version = "scan2plan", ""

        def answer(self, status, body):
            data = json.dumps(body).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def knows_code(self):
            if hmac.compare_digest(self.headers.get("X-Code", "").encode(), code.encode()): return True
            time.sleep(1)                   # makes guessing the code slow
            self.answer(401, {"error": "wrong code"})
            return False

        def do_GET(self):
            if self.path != "/health": return self.answer(404, {"error": "not found"})
            if "X-Code" in self.headers and not self.knows_code(): return
            self.answer(200, {"ok": True})

        def do_POST(self):
            if self.path not in ("/identify", "/ask", "/order", "/talk"): return self.answer(404, {"error": "not found"})
            if not self.knows_code(): return
            length = self.headers.get("Content-Length", "")
            if not length.isdigit(): return self.answer(411, {"error": "no photo size"})
            if not 0 < int(length) <= (BIGGEST if self.path == "/identify" else 20_000): return self.answer(413, {"error": "empty or too big"})
            if self.path == "/ask": return self.do_ask(self.rfile.read(int(length)))
            if self.path == "/order": return self.do_order(self.rfile.read(int(length)))
            if self.path == "/talk": return self.do_talk(self.rfile.read(int(length)))
            jpeg = self.rfile.read(int(length))
            if len(jpeg) != int(length) or not is_jpeg(jpeg): return self.answer(400, {"error": "not a readable JPEG"})
            try: reply = desk.identify(jpeg, self.headers.get("X-Guess"))
            except Exception:               # the app skips this one and asks again next time
                return self.answer(500, {"error": "the AI failed on this photo"})
            print(f"{reply['name']} | hazard: {reply['hazard']}", flush=True)
            self.answer(200, reply)

        def do_ask(self, body):
            try:
                question = json.loads(body)["question"]
                if not isinstance(question, str) or not question.strip(): raise ValueError
            except (ValueError, KeyError, TypeError, AttributeError): return self.answer(400, {"error": "not a readable question"})
            try: self.answer(200, desk.choose(question))
            except Exception as error:
                print("Qwen failed:", error, flush=True)
                self.answer(500, {"error": "the AI failed on this question"})

        def do_order(self, body):
            try:
                job = json.loads(body)
                texts = lambda v: isinstance(v, list) and all(isinstance(t, str) for t in v)
                if not (isinstance(job["said"], str) and job["said"].strip() and texts(job["talk"]) and texts(job["places"])): raise ValueError
            except (ValueError, KeyError, TypeError): return self.answer(400, {"error": "not a readable order"})
            try: self.answer(200, desk.understand(job))
            except Exception as error:
                print("Qwen failed:", error, flush=True)
                self.answer(500, {"error": "the AI failed on this order"})

        def do_talk(self, body):            # doesn't wait for Qwen: another computer does the work
            try:
                job = json.loads(body)
                texts = lambda v: isinstance(v, list) and all(isinstance(t, str) for t in v)
                if not (all(isinstance(job[k], str) for k in ("said", "goal", "limit", "plan")) and all(texts(job[k]) for k in ("talk", "places", "facts"))): raise ValueError
            except (ValueError, KeyError, TypeError): return self.answer(400, {"error": "not readable"})
            start = time.time()
            try: reply = talk(job)
            except Exception as error:
                print("The team's AI failed:", error, flush=True)
                return self.answer(503, {"error": "no AI could answer"})
            print(f"the team answered in {time.time() - start:.1f} s ({reply['by']})", flush=True)     # not what was said
            self.answer(200, reply)

        def log_message(self, *args): pass

    server = ThreadingHTTPServer((host, port), Handler)
    server.daemon_threads = True
    return server


def saved_code():
    if not CODE_FILE.exists():
        with os.fdopen(os.open(CODE_FILE, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f:
            f.write(f"{secrets.randbelow(10**6):06d}")
    return CODE_FILE.read_text().strip()


if __name__ == "__main__":
    print("Loading Qwen...", flush=True)
    desk = Desk(*load_qwen())
    server = make_server(desk, saved_code())
    threading.Thread(target=server.serve_forever, daemon=True).start()
    name = socket.gethostname().removesuffix(".local")
    print(f"Ready. In the app:\n  Address: {name}.local:{PORT}\n  Code: {CODE_FILE.read_text().strip()}\nControl-C stops it.", flush=True)
    try: desk.work()                                    # Qwen has to stay on the thread that loaded it
    except KeyboardInterrupt: sys.exit(0)
