#!/usr/bin/env python3
"""Compare FastDict engine output against sdcv --exact-search on real dicts.

Usage: parity.py <dict_dir> <sdcv_binary> <luajit_binary>
Run from the plugin directory (plugins/fastdict.koplugin).

Samples headwords and syn forms from every dictionary under <dict_dir>,
looks them all up through both implementations, and diffs the result sets.
"""
import json
import re
import subprocess
import sys
import tempfile
from collections import Counter
from pathlib import Path

IDX_SAMPLE_EVERY = 500     # ~400 words from a 200k dict
SYN_SAMPLE_EVERY = 20000   # ~86 words from a 1.7M syn

UNESC = {"\\\\": "\\", "\\n": "\n", "\\t": "\t", "\\r": "\r"}

def unescape(s: str) -> str:
    return re.sub(r"\\[\\ntr]", lambda m: UNESC[m.group()], s)


def read_idx_words(path):
    data = path.read_bytes()
    words, i = [], 0
    while i < len(data):
        z = data.index(0, i)
        words.append(data[i:z].decode("utf-8", "replace"))
        i = z + 9
    return words


def read_syn_words(path):
    data = path.read_bytes()
    words, i = [], 0
    while i < len(data):
        z = data.index(0, i)
        words.append(data[i:z].decode("utf-8", "replace"))
        i = z + 5
    return words


def sample(dict_dir):
    words = []
    for ifo in sorted(Path(dict_dir).rglob("*.ifo")):
        base = ifo.with_suffix("")
        idx = base.with_suffix(".idx")
        if idx.exists():
            words += read_idx_words(idx)[::IDX_SAMPLE_EVERY]
        syn = base.with_suffix(".syn")
        if syn.exists():
            words += read_syn_words(syn)[::SYN_SAMPLE_EVERY]
    # engine defers special-syntax words to sdcv by design; skip them here
    words = [w for w in words if w and not any(c in w for c in "*?\\") and w[0] not in "/|"]
    # dedupe, keep order
    seen = set()
    result = [w for w in words if not (w in seen or seen.add(w))]
    assert result, f"no dictionaries found under {dict_dir}"
    return result


def run_sdcv(sdcv, dict_dir, words):
    out = subprocess.run(
        [sdcv, "--utf8-input", "--utf8-output", "--json-output",
         "--non-interactive", "--exact-search", "--data-dir", dict_dir, "--", *words],
        capture_output=True, text=True, check=True).stdout
    per_word = {}
    lines = [ln for ln in out.splitlines() if ln.strip()]
    assert len(lines) == len(words), f"sdcv returned {len(lines)} lines for {len(words)} words"
    for wi, line in enumerate(lines):
        for r in json.loads(line):
            per_word.setdefault(wi, Counter())[(r["dict"], r["word"], r["definition"])] += 1
    return per_word


def run_engine(luajit, dict_dir, words):
    with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False) as tf:
        tf.write("\n".join(words) + "\n")
        words_file = tf.name
    out = subprocess.run(
        [luajit, "test/parity_dump.lua", dict_dir, words_file],
        capture_output=True, text=True, check=True).stdout
    per_word = {}
    for line in out.splitlines():
        wi, dname, word, definition = line.split("\t", 3)
        definition = unescape(definition)
        per_word.setdefault(int(wi) - 1, Counter())[(dname, word, definition)] += 1
    return per_word


def main():
    dict_dir, sdcv, luajit = sys.argv[1], sys.argv[2], sys.argv[3]
    words = sample(dict_dir)
    print(f"comparing {len(words)} sampled words...")
    a = run_sdcv(sdcv, dict_dir, words)
    b = run_engine(luajit, dict_dir, words)
    bad = 0
    for wi, w in enumerate(words):
        sa, sb = a.get(wi, Counter()), b.get(wi, Counter())
        if sa != sb:
            bad += 1
            print(f"MISMATCH {w!r}: sdcv={sum(sa.values())} engine={sum(sb.values())}")
            for d, word, defi in sorted((sa - sb).elements())[:2]:
                print(f"  only sdcv:   {d} / {word} / {defi[:120]!r}")
            for d, word, defi in sorted((sb - sa).elements())[:2]:
                print(f"  only engine: {d} / {word} / {defi[:120]!r}")
    print(f"{len(words) - bad}/{len(words)} words identical")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
