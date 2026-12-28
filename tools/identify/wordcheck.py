"""Plain word check on top of Qwen's answers. No model. Never changes the input file.

    .venv/bin/python wordcheck.py results/in.jsonl results/out.jsonl

If neither kind is a hazard, but the first or second name, or a "sees" fact, has a hazard word, then
"second" is set to that hazard kind. "first" is kept. The word is saved in "wordcheck". Bad JSON stays bad."""
import json, pathlib, re, sys

WORDS = {   # whole words, from the prompt's five hazard kinds; plural "s" also matches
    "drum": ["drum"],
    "gas_cylinder": ["gas cylinder", "gas bottle", "compressed gas"],
    "glovebox": ["glovebox", "glove box", "glove port"],
    "xray_equipment": ["x ray", "xray"],
    "hazard_sign": ["biohazard", "flammable", "corrosive", "toxic", "radioactive", "radiation"],
}


def find(texts):
    """(kind, word) for the first hazard word, or None. Capitals, underscores and punctuation are ignored."""
    clean = [" " + " ".join(re.findall(r"[a-z0-9]+", str(t).lower())) + " " for t in texts if t]
    for kind, words in WORDS.items():
        for word in words:
            if any(f" {word} " in t or f" {word}s " in t for t in clean):
                return kind, word


def check(row):
    try:
        answer = row["answer"]
        first, second = answer["first"], answer.get("second") or {}
        if first["kind"] in WORDS or second.get("kind") in WORDS:
            return row
        sees = answer.get("sees") or []
        hit = find([first.get("name"), second.get("name"), *(sees if isinstance(sees, list) else [sees])])
    except (TypeError, KeyError, AttributeError):
        return row          # bad JSON stays bad
    if hit:
        kind, word = hit
        return {**row, "answer": {**answer, "second": {"name": word, "kind": kind}}, "wordcheck": word}
    return row


if __name__ == "__main__":
    rows = [json.loads(l) for l in pathlib.Path(sys.argv[1]).read_text().splitlines() if l.strip()]
    with pathlib.Path(sys.argv[2]).open("x") as f:          # "x": refuses to overwrite a file
        for row in map(check, rows):
            f.write(json.dumps(row) + "\n")
            if "wordcheck" in row:
                print(row["file"], "->", row["answer"]["second"]["kind"], f"(word: {row['wordcheck']})")
