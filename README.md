# FastDict — instant dictionary lookups for KOReader

A KOReader plugin that answers exact-word dictionary lookups **in-process**
instead of spawning a `sdcv` process per lookup. This avoids sdcv 0.5.5's
full linear re-scan of `.syn` files on every launch — with a 46 MB /
1.7M-entry inflection `.syn` (common for highly inflected languages like
Ukrainian, Polish, or Japanese-converted dictionaries) that scan alone costs
seconds per tap on an e-reader.

Background: [koreader/koreader#5437](https://github.com/koreader/koreader/issues/5437)
(2.4M-synonym dictionary → 15+ s per lookup on Kindle). sdcv 0.5.4 improved
the *search* to a binary search, but the per-launch linear index build over
the whole `.syn` file remains, and KOReader launches a fresh sdcv process
for every lookup. FastDict removes both costs: measured ~0.06 ms per lookup
vs ~34 ms per sdcv spawn on a desktop; the gap is far larger on e-ink
hardware where the `.syn` scan dominates.

## What it does

- Hooks `ReaderDictionary.rawSdcv`. Exact (tap-on-word) lookups are served
  by a pure-Lua StarDict engine: binary search over `.idx`/`.syn` using
  sidecar offset caches (`.fdx` files, built once per dictionary), with
  dictzip chunks decompressed on demand via zlib FFI.
- Fuzzy ("similar words") search, special query syntax (`*?\/|`),
  unsupported dictionaries, and any engine error fall back to the original
  sdcv path automatically. Lookups can never break, only speed up.
- Results are byte-identical to `sdcv --exact-search` output (verified by
  `test/parity.py` against sdcv 0.5.5: 600/600 sampled words identical on
  two real dictionaries, including a 202k-headword / 1.7M-synonym one).

## Install

Clone (or unzip a release) into KOReader's plugin directory, then restart
KOReader:

    # Kindle
    git clone https://github.com/asxelot/fastdict.koplugin /mnt/us/koreader/plugins/fastdict.koplugin
    # Kobo:       .adds/koreader/plugins/
    # PocketBook: applications/koreader/plugins/
    # Android:    koreader/plugins/ (via USB/MTP)

Only `_meta.lua`, `main.lua`, `engine.lua`, `stardict.lua`, `dictzip.lua`
are needed on the device; `test/` and `tools/` can be omitted.

Optional: menu → Search → FastDict → "Build index caches now" (otherwise
caches build on the first lookup; a one-time few-second wait for very large
dictionaries).

## Not supported by the engine (served by sdcv instead)

- `sametypesequence` with multiple types, resources, or 64-bit offsets
- `.idx.gz` compressed indexes
- fuzzy/regex/data queries

## Companion tool

`tools/merge_syn.py` folds a `.syn` into the `.idx` offline (run on a PC),
which also makes the sdcv fallback path fast for fuzzy searches:

    python3 tools/merge_syn.py <dict_dir> <out_dir>

## Tests (desktop, plain LuaJIT + Python 3)

    python3 test/make_fixture.py /tmp/fastdict-fixture
    luajit test/run_tests.lua /tmp/fastdict-fixture
    python3 test/parity.py <dicts_copy_dir> <sdcv-binary> <luajit-binary>

The parity harness compares full result tuples (dictionary, headword,
byte-exact definition) between the engine and a reference sdcv build.

## License and credits

GPL-3.0-or-later (see LICENSE).

- Definition rendering (`parse_data` semantics and the `xdxf2text`
  converter) is ported from [sdcv](https://github.com/Dushistov/sdcv)
  (GPL-2.0-or-later) to guarantee output parity.
- Built for [KOReader](https://github.com/koreader/koreader) (AGPL-3.0).
