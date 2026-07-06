#!/usr/bin/env python3
"""Generate tiny StarDict fixture dictionaries for FastDict tests.

Usage: make_fixture.py <outdir>
Creates <outdir>/dz/fixture.{ifo,idx,syn,dict.dz}   (sametypesequence=h)
        <outdir>/plain/fixture.{ifo,idx,dict}       (sametypesequence=x, no syn)
"""
import struct
import sys
import zlib
from pathlib import Path

LOWER = bytes(c + 32 if 65 <= c <= 90 else c for c in range(256))


def sd_key(w: bytes):
    """stardict_strcmp sort key: ascii-casefolded bytes, then raw bytes."""
    return (w.translate(LOWER), w)


# fixture 'dz': sametypesequence=h, with .syn
H_WORDS = [
    ("Book", "<b>Book</b>: the capitalized entry, long enough to span a couple of 64-byte dictzip chunks for boundary testing."),
    ("apple", "<b>apple</b>: a fruit."),
    ("book", "<b>book</b>: bound pages, distinct from the capitalized entry."),
    ("book", "<b>book</b> (2): a second entry with the same headword."),
    ("zebra", "<b>zebra</b>: striped animal."),
    ("яблуко", "<b>яблуко</b>: фрукт, написаний кирилицею для UTF-8 тесту."),
]
H_SYNS = [
    ("apples", "apple"),
    ("books", "book"),      # must resolve to BOTH 'book' entries? no: points at one entry
    ("яблуками", "яблуко"),
    ("зебра", "zebra"),
]

# fixture 'plain': sametypesequence=x, no syn, uncompressed .dict
X_WORDS = [
    ("cat", "<k>cat</k>kit<tr>kaet</tr> &amp; <b>feline</b>"),
    ("dog", "<k>dog</k>pes &lt;canine&gt;"),
]


def build(words, syns, outdir, base, sts, compress):
    outdir.mkdir(parents=True, exist_ok=True)
    entries = sorted(
        [(w.encode("utf-8"), d.encode("utf-8")) for w, d in words],
        key=lambda e: sd_key(e[0]),
    )
    dict_data = b""
    idx = bytearray()
    offsets = []
    for w, d in entries:
        offsets.append((w, len(dict_data), len(d)))
        dict_data += d
        idx += w + b"\0" + struct.pack(">II", len(dict_data) - len(d), len(d))
    word_index = {}
    for i, (w, _, _) in enumerate(offsets):
        word_index.setdefault(w, i)  # first entry wins (sdcv syn targets one entry)
    syn = bytearray()
    syn_entries = sorted(
        [(s.encode("utf-8"), word_index[t.encode("utf-8")]) for s, t in syns],
        key=lambda e: sd_key(e[0]),
    )
    for s, n in syn_entries:
        syn += s + b"\0" + struct.pack(">I", n)
    (outdir / f"{base}.idx").write_bytes(idx)
    if syn_entries:
        (outdir / f"{base}.syn").write_bytes(syn)
    if compress:
        (outdir / f"{base}.dict.dz").write_bytes(dictzip(dict_data, chlen=64))
    else:
        (outdir / f"{base}.dict").write_bytes(dict_data)
    ifo = [
        "StarDict's dict ifo file",
        "version=2.4.2",
        f"wordcount={len(entries)}",
    ]
    if syn_entries:
        ifo.append(f"synwordcount={len(syn_entries)}")
    ifo += [
        f"idxfilesize={len(idx)}",
        f"bookname=Fixture {base} {sts}",
        f"sametypesequence={sts}",
    ]
    (outdir / f"{base}.ifo").write_text("\n".join(ifo) + "\n", encoding="utf-8")


def dictzip(data: bytes, chlen: int) -> bytes:
    chunks = [data[i:i + chlen] for i in range(0, len(data), chlen)]
    co = zlib.compressobj(9, zlib.DEFLATED, -15)
    parts = []
    for ch in chunks:
        parts.append(co.compress(ch) + co.flush(zlib.Z_FULL_FLUSH))
    parts[-1] += co.flush(zlib.Z_FINISH)
    sizes = [len(p) for p in parts]
    assert max(sizes) < 0x10000 and len(sizes) < 0x10000
    ra = struct.pack("<HHH", 1, chlen, len(sizes))
    ra += b"".join(struct.pack("<H", s) for s in sizes)
    xfield = b"RA" + struct.pack("<H", len(ra)) + ra
    hdr = (b"\x1f\x8b\x08\x04" + struct.pack("<I", 0) + b"\x02\x03"
           + struct.pack("<H", len(xfield)) + xfield)
    trailer = struct.pack("<II", zlib.crc32(data) & 0xFFFFFFFF, len(data) & 0xFFFFFFFF)
    return hdr + b"".join(parts) + trailer


def main():
    out = Path(sys.argv[1])
    build(H_WORDS, H_SYNS, out / "dz", "fixture", "h", compress=True)
    build(X_WORDS, [], out / "plain", "fixture", "x", compress=False)
    print("fixtures written to", out)


if __name__ == "__main__":
    main()
