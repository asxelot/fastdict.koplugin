local engine_mod = require("engine")
local morph = require("morph_stemmer")
local stardict = require("stardict")

local function has(list, target)
    for _, v in ipairs(list) do
        if v == target then
            return true
        end
    end
    return false
end

local function be32(n)
    local b4 = n % 256
    n = (n - b4) / 256
    local b3 = n % 256
    n = (n - b3) / 256
    local b2 = n % 256
    n = (n - b2) / 256
    local b1 = n % 256
    return string.char(b1, b2, b3, b4)
end

-- Build a tiny temporary StarDict dictionary with optional .ifo lang= header.
local function with_temp_dict(opts, fn)
    local base = os.tmpname()
    os.remove(base)
    local dict_dir = base .. "/d"
    local mk = os.execute(string.format("mkdir -p %q", dict_dir))
    assert(mk == 0 or mk == true, "mkdir failed: " .. dict_dir)
    local entries = {}
    for _, pair in ipairs(opts.entries) do
        entries[#entries + 1] = { pair[1], pair[2] }
    end
    table.sort(entries, function(a, b)
        return stardict.cmp(a[1], b[1]) < 0
    end)
    local dict_parts, idx_parts = {}, {}
    local off = 0
    for _, e in ipairs(entries) do
        local word, def = e[1], e[2]
        dict_parts[#dict_parts + 1] = def
        idx_parts[#idx_parts + 1] = word .. "\0" .. be32(off) .. be32(#def)
        off = off + #def
    end
    local dict_data = table.concat(dict_parts)
    local idx_data = table.concat(idx_parts)
    local function write_file(path, data)
        local f = assert(io.open(path, "wb"))
        f:write(data)
        f:close()
    end
    write_file(dict_dir .. "/t.dict", dict_data)
    write_file(dict_dir .. "/t.idx", idx_data)
    local ifo = {
        "StarDict's dict ifo file",
        "version=2.4.2",
        "wordcount=" .. #entries,
        "idxfilesize=" .. #idx_data,
        "bookname=" .. opts.bookname,
        "sametypesequence=m",
    }
    if opts.lang then
        ifo[#ifo + 1] = "lang=" .. opts.lang
    end
    write_file(dict_dir .. "/t.ifo", table.concat(ifo, "\n") .. "\n")

    local ok, err = pcall(fn, base)
    os.execute(string.format("rm -rf %q", base))
    if not ok then
        error(err, 2)
    end
end

T.add("morph: normalizeLang handles aliases, tags, accents, unsupported", function()
    T.eq(morph.normalizeLang("it"), "it")
    T.eq(morph.normalizeLang("it-IT"), "it")
    T.eq(morph.normalizeLang("Italiano"), "it")
    T.eq(morph.normalizeLang("es_ES"), "es")
    T.eq(morph.normalizeLang("espa\195\177ol"), "es")
    T.eq(morph.normalizeLang("pt-BR"), "pt")
    T.eq(morph.normalizeLang("portugu\195\170s"), "pt")
    T.eq(morph.normalizeLang("fr-FR"), "fr")
    T.eq(morph.normalizeLang("fran\195\167ais"), "fr")
    T.eq(morph.normalizeLang("de-DE"), "de")
    T.eq(morph.normalizeLang("Deutsch"), "de")
    T.eq(morph.normalizeLang("English"), "en")
    T.eq(morph.normalizeLang("ja"), nil)
    T.eq(morph.normalizeLang(""), nil)
    T.eq(morph.normalizeLang(nil), nil)
end)

T.add("morph: candidates for all 6 languages (it, es, pt, fr, de, en)", function()
    -- Italian
    local it = morph.candidates("tenendosi", "it")
    assert(has(it, "tenendo") and has(it, "tenere"), "it tenendosi")
    assert(#it <= 5, "it max candidates")
    assert(has(morph.candidates("guardandolo", "it"), "guardare"), "it guardandolo")
    assert(has(morph.candidates("tenerlo", "it"), "tenere"), "it tenerlo")
    assert(has(morph.candidates("dirgli", "it"), "dire"), "it dirgli")
    assert(has(morph.candidates("farlo", "it"), "fare"), "it farlo")
    assert(has(morph.candidates("darlo", "it"), "dare"), "it darlo")
    assert(has(morph.candidates("porlo", "it"), "porre"), "it porlo")
    assert(has(morph.candidates("dandoglielo", "it"), "dando"), "it double enclitic")
    assert(has(morph.candidates("Tenendosi", "it"), "tenere"), "it capitalized gerund+enclitic")

    -- Spanish
    local es = morph.candidates("mir\195\161ndolo", "es")
    assert(has(es, "mirando") and has(es, "mirar"), "es mirandolo")
    assert(has(morph.candidates("dec\195\173rselo", "es"), "decir"), "es decirselo")
    assert(has(morph.candidates("levantarse", "es"), "levantar"), "es levantarse")

    -- Portuguese
    assert(has(morph.candidates("faz\195\170-lo", "pt"), "fazer"), "pt faze-lo")
    local pt_ger = morph.candidates("dizendo-lhe", "pt")
    assert(has(pt_ger, "dizendo") and has(pt_ger, "dizer"), "pt dizendo-lhe")
    assert(has(morph.candidates("a\195\167\195\181es", "pt"), "a\195\167\195\163o"), "pt acoes")

    -- French
    assert(has(morph.candidates("all\195\169es", "fr"), "aller"), "fr allees")
    assert(has(morph.candidates("parlaient", "fr"), "parler"), "fr parlaient")
    assert(has(morph.candidates("l\226\128\153arbre", "fr"), "arbre"), "fr elision curly")
    assert(has(morph.candidates("journaux", "fr"), "journal"), "fr journaux")
    assert(has(morph.candidates("heureuse", "fr"), "heureux"), "fr heureuse")

    -- German
    assert(has(morph.candidates("gemacht", "de"), "machen"), "de gemacht")
    assert(has(morph.candidates("gesehen", "de"), "sehen"), "de gesehen")
    assert(has(morph.candidates("spielte", "de"), "spielen"), "de spielte")
    assert(has(morph.candidates("gro\195\159es", "de"), "gro\195\159"), "de grosses")

    -- English
    T.eq(morph.candidates("running", "en")[1], "run", "en running")
    assert(has(morph.candidates("studied", "en"), "study"), "en studied")
    assert(has(morph.candidates("cities", "en"), "city"), "en cities")
    assert(has(morph.candidates("liked", "en"), "like"), "en liked")
    assert(has(morph.candidates("making", "en"), "make"), "en making")
    T.eq(morph.candidates("stopped", "en")[1], "stop", "en stopped")
end)

T.add("morph: proper-noun guards, gating, and input limits", function()
    for _, lang in ipairs({ "it", "es", "pt", "fr", "de", "en" }) do
        T.eq(#morph.candidates("Kalle", lang), 0, lang .. " Kalle")
        T.eq(#morph.candidates("Rowena", lang), 0, lang .. " Rowena")
        T.eq(#morph.candidates("Bertone", lang), 0, lang .. " Bertone")
    end
    T.eq(#morph.candidates("James", "en"), 0, "en James")
    T.eq(#morph.candidates("Haus", "de"), 0, "de noun Haus")
    assert(not has(morph.candidates("tenendosi", "en"), "tenere"), "en gates out it")
    T.eq(#morph.candidates("tenendosi", "ja"), 0, "unsupported lang")
    T.eq(#morph.candidates("two words", "it"), 0, "phrase")
    T.eq(#morph.candidates("/regex", "it"), 0, "special syntax")
    T.eq(#morph.candidates("casa", "it"), 0, "short word")
    T.eq(#morph.candidates("tenendosi", "it", 1), 1, "max_candidates respected")
end)

T.add("engine: on-miss morph fallback uses doc_lang, .ifo lang, and guards proper nouns", function()
    with_temp_dict({
        bookname = "IT-EN Dict",
        lang = "it-en",
        entries = {
            { "casa", "home" },
            { "tenere", "to hold" },
            { "berto", "FALSE POSITIVE" },
        },
    }, function(dir)
        local e = engine_mod.new{ dict_dirs = { dir }, cache_dir = dir }
        -- Direct hit wins without stemming
        local hit = assert(e:lookup_words({ "casa" }))
        T.eq(hit[1][1].word, "casa")

        -- Fallback to .ifo lang=it-en (source language "it")
        local ifo_res = assert(e:lookup_words({ "tenendosi" }))
        T.eq(ifo_res[1][1].word, "tenere")

        -- doc_lang override gates out Italian rules when reading an English book
        local gated = assert(e:lookup_words({ "tenendosi" }, nil, { doc_lang = "en-US" }))
        T.eq(#gated[1], 0)

        -- Proper noun guard inspects words[1] even when words[2] is lowercased
        local proper = assert(e:lookup_words({ "Bertone", "bertone" }, nil, { doc_lang = "it-IT" }))
        T.eq(#proper[1], 0, "Bertone must not match berto")
        T.eq(#proper[2], 0, "lowercased duplicate must not bypass guard")
    end)

    -- Tagged English dict: short plural + adverb still resolve, capitalized James guarded
    with_temp_dict({
        bookname = "EN Dict",
        lang = "en-US",
        entries = {
            { "cat", "feline" },
            { "splendid", "great" },
            { "jame", "FALSE POSITIVE" },
            { "run", "move fast" },
        },
    }, function(dir)
        local e = engine_mod.new{ dict_dirs = { dir }, cache_dir = dir }
        T.eq(assert(e:lookup_words({ "running" }))[1][1].word, "run")
        T.eq(assert(e:lookup_words({ "cats" }))[1][1].word, "cat")
        T.eq(assert(e:lookup_words({ "splendidly" }))[1][1].word, "splendid")
        local proper = assert(e:lookup_words({ "James", "james" }, nil, { doc_lang = "en-US" }))
        T.eq(#proper[1], 0, "James must not match jame")
        T.eq(#proper[2], 0, "lowercased james duplicate must not bypass guard")
    end)
end)

T.add("engine: end-to-end on-miss lookup for es, pt, fr, de", function()
    local cases = {
        { lang = "es", inflected = "mir\195\161ndolo", lemma = "mirar" },
        { lang = "pt", inflected = "faz\195\170-lo", lemma = "fazer" },
        { lang = "fr", inflected = "parlaient", lemma = "parler" },
        { lang = "de", inflected = "gemacht", lemma = "machen" },
    }
    for _, c in ipairs(cases) do
        with_temp_dict({
            bookname = c.lang .. " Dict",
            lang = c.lang,
            entries = { { c.lemma, "def" } },
        }, function(dir)
            local e = engine_mod.new{ dict_dirs = { dir }, cache_dir = dir }
            local res = assert(e:lookup_words({ c.inflected }))
            T.eq(#res[1], 1, c.lang .. " " .. c.inflected)
            T.eq(res[1][1].word, c.lemma, c.lang .. " lemma")
        end)
    end
end)
