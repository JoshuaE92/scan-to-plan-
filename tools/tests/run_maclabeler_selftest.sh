#!/bin/bash
# Mac dev tool: tests MacLabeler.swift against tools/identify/qwen_server.py with a fake Qwen (no model needed)
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
cp tools/tests/maclabeler_selftest.swift "$OUT/main.swift"
cat > "$OUT/fake.py" <<'P'
import sys, threading; sys.dont_write_bytecode = True; sys.path.insert(0, "tools/identify")
import qwen_server as q
q.is_jpeg = lambda data: data.startswith(b"\xff\xd8")
def said(name, kind, second=None): return {"sees": [], "view": "clear", "first": {"name": name, "kind": kind}, "second": second}
answers = {b"chair": said("chair", "other_object"), b"tank": said("tank", "gas_cylinder"), b"mystery": said("thing", "unknown", {"name": "drum", "kind": "drum"}), b"nothing": None}
def look(jpeg, guess):
    if b"what" in jpeg: return said("guess was " + str(guess), "other_object")
    if b"blur" in jpeg: return said("storage", "other_object") if guess else None
    if b"boom" in jpeg: raise RuntimeError("test")
    return answers[jpeg[2:]]
def ask(photos): return [(look(j, None), look(j, g) if g in q.GUESSES else None) for j, g in photos]
desk = q.Desk(ask, lambda question: ({"thing": "ladder"}, None))
server = q.make_server(desk, "123456", port=0, host="127.0.0.1")
print(server.server_port, flush=True); threading.Thread(target=server.serve_forever, daemon=True).start(); desk.work()
P
A=app/RoomPlanSimple
swiftc -O $A/Tags/MacLabeler.swift $A/Rundown/RoomFacts.swift $A/Rundown/RoomQuestions.swift $A/Tags/AutoLabel.swift $A/Tags/Tags.swift $A/Equipment/Equipment.swift $A/Rooms/PlanVersions.swift $A/Tags/KeyframeLookup.swift $A/Rooms/RoomLayout.swift $A/Radiation/HeatMap.swift $A/Planning/Router.swift $A/Radiation/RadiationModel.swift $A/Radiation/SurveySimulator.swift "$OUT/main.swift" -o "$OUT/m"
python3 "$OUT/fake.py" > "$OUT/port" 2>/dev/null &
FAKE=$!
trap 'kill $FAKE 2>/dev/null' EXIT
for _ in $(seq 50); do [ -s "$OUT/port" ] && break; sleep 0.1; done
"$OUT/m" "$(cat "$OUT/port")"
