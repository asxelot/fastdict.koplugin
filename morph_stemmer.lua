--[[--
FastDict: instant pure-Lua morphological stemmer for on-miss exact lookups.

Generates a small, ordered list of high-precision lemmatized candidates for
the six most common Western languages (it, es, pt, fr, de, en) so inflected
forms and enclitic verbs resolve in-process without spawning sdcv.

Strict Lua 5.1 / LuaJIT; zero external dependencies.
]]

local M = {}

local DEFAULT_MAX_CANDIDATES = 5
local MIN_ROOT_CHARS = 4

local LANG_ALIASES = {
    it = "it", ita = "it", italian = "it", italiano = "it",
    es = "es", spa = "es", spanish = "es", ["espa\195\177ol"] = "es", espanol = "es", castellano = "es",
    pt = "pt", por = "pt", portuguese = "pt", ["portugu\195\170s"] = "pt", portugues = "pt",
    fr = "fr", fra = "fr", fre = "fr", french = "fr", ["fran\195\167ais"] = "fr", francais = "fr",
    de = "de", deu = "de", ger = "de", german = "de", deutsch = "de",
    en = "en", eng = "en", english = "en",
}

local function utf8Len(s)
    local n = 0
    for i = 1, #s do
        local b = s:byte(i)
        if b < 128 or b >= 192 then
            n = n + 1
        end
    end
    return n
end

-- Lowercase ASCII and UTF-8 Latin-1 uppercase letters (U+00C0..U+00DE, excluding U+00D7).
local function lowerLatin(s)
    local out = {}
    local i, n = 1, #s
    while i <= n do
        local b = s:byte(i)
        if b >= 65 and b <= 90 then
            out[#out + 1] = string.char(b + 32)
            i = i + 1
        elseif b == 0xC3 and i < n then
            local b2 = s:byte(i + 1)
            if b2 >= 0x80 and b2 <= 0x9E and b2 ~= 0x97 then
                out[#out + 1] = string.char(0xC3, b2 + 0x20)
            else
                out[#out + 1] = s:sub(i, i + 1)
            end
            i = i + 2
        else
            out[#out + 1] = s:sub(i, i)
            i = i + 1
        end
    end
    return table.concat(out)
end

--- Return true when `s` starts with an ASCII or UTF-8 Latin-1 uppercase letter.
function M.isCapitalized(s)
    if type(s) ~= "string" or #s == 0 then
        return false
    end
    local b = s:byte(1)
    if b >= 65 and b <= 90 then
        return true
    end
    if b == 0xC3 and #s >= 2 then
        local b2 = s:byte(2)
        return b2 >= 0x80 and b2 <= 0x9E and b2 ~= 0x97
    end
    return false
end

local function hasSpecialSyntax(word)
    local c = word:sub(1, 1)
    return c == "/" or c == "|" or word:find("[*?\\]") ~= nil
end

local function endsWith(s, suffix)
    local slen = #suffix
    return #s > slen and s:sub(-slen) == suffix
end

local function stripSuffix(s, suffix)
    local slen = #suffix
    if #s > slen and s:sub(-slen) == suffix then
        return s:sub(1, #s - slen)
    end
    return nil
end

-- Remove acute/circumflex accents on Spanish/Portuguese lowercase vowels.
local ACCENT_MAP = {
    ["\195\161"] = "a", ["\195\162"] = "a", ["\195\160"] = "a", -- á â à
    ["\195\169"] = "e", ["\195\170"] = "e", ["\195\168"] = "e", -- é ê è
    ["\195\173"] = "i", ["\195\174"] = "i", ["\195\172"] = "i", -- í î ì
    ["\195\179"] = "o", ["\195\180"] = "o", ["\195\178"] = "o", -- ó ô ò
    ["\195\186"] = "u", ["\195\187"] = "u", ["\195\185"] = "u", -- ú û ù
}

local function foldAccents(s)
    return (s:gsub("\195[\160-\187]", function(ch)
        return ACCENT_MAP[ch] or ch
    end))
end

local function createCollector(original, lower, max_count)
    local list = {}
    local seen = { [original] = true, [lower] = true }
    local function add(cand)
        if not cand or cand == "" or seen[cand] or #list >= max_count then
            return false
        end
        seen[cand] = true
        list[#list + 1] = cand
        return true
    end
    local function full()
        return #list >= max_count
    end
    return list, add, full
end

--- Normalize a language tag or name (e.g. "it-IT", "es_ES", "English") to
-- one of: "it", "es", "pt", "fr", "de", "en", or nil when unsupported.
function M.normalizeLang(lang)
    if type(lang) ~= "string" or lang == "" then
        return nil
    end
    local lower = lowerLatin(lang):match("^%s*(.-)%s*$")
    if not lower or lower == "" then
        return nil
    end
    if LANG_ALIASES[lower] then
        return LANG_ALIASES[lower]
    end
    local head = lower:match("^([a-z\128-\255]+)")
    if head and LANG_ALIASES[head] then
        return LANG_ALIASES[head]
    end
    return nil
end

-- =============================================================================
-- Italian (it)
-- =============================================================================

local IT_ENCLITICS = {
    -- Double enclitics (longest first)
    "glielo", "gliela", "glieli", "gliele", "gliene",
    "melo", "mela", "meli", "mele", "mene",
    "telo", "tela", "teli", "tele", "tene",
    "selo", "sela", "seli", "sele", "sene",
    "celo", "cela", "celi", "cele", "cene",
    "velo", "vela", "veli", "vele", "vene",
    -- Single enclitics
    "gli", "si", "mi", "ti", "ci", "vi", "lo", "la", "li", "le", "ne",
}

local IT_CONTRACTED_INFINITIVES = {
    dir = "dire",
    far = "fare",
    dar = "dare",
    por = "porre",
    star = "stare",
    trar = "trarre",
}

local function stemItalian(lower, strict, add, full)
    -- Try enclitic stripping first (longest match wins).
    for _, clitic in ipairs(IT_ENCLITICS) do
        local base = stripSuffix(lower, clitic)
        if base then
            -- 1. Irregular contracted infinitives (dirgli -> dire, farlo -> fare).
            local irreg = IT_CONTRACTED_INFINITIVES[base]
            if irreg then
                add(irreg)
                return
            end
            if endsWith(base, "dur") and utf8Len(base) >= 5 then
                add(base .. "re")
                return
            end
            -- 2. Gerund + enclitic (tenendosi -> tenendo / tenere / tenersi).
            local gstem = stripSuffix(base, "ando")
            if gstem and utf8Len(base) >= 6 then
                add(base)
                add(gstem .. "are")
                if clitic == "si" then
                    add(gstem .. "arsi")
                end
                return
            end
            gstem = stripSuffix(base, "endo")
            if gstem and utf8Len(base) >= 6 then
                add(base)
                add(gstem .. "ere")
                if clitic == "si" then
                    add(gstem .. "ersi")
                end
                return
            end
            -- 3. Truncated infinitive + enclitic (tenerlo -> tenere, vederci -> vedere).
            if utf8Len(base) >= MIN_ROOT_CHARS and base:match("[aei]r$") then
                add(base .. "e")
                return
            end
            -- 4. Bare enclitic fallback (lowercase only to protect proper nouns like Bertone).
            if not strict and utf8Len(base) >= MIN_ROOT_CHARS then
                add(base)
            end
            break
        end
        if full() then
            return
        end
    end

    -- Plain gerund without enclitic (guardando -> guardare, tenendo -> tenere).
    local gstem = stripSuffix(lower, "ando")
    if gstem and utf8Len(lower) >= 6 then
        add(gstem .. "are")
        return
    end
    gstem = stripSuffix(lower, "endo")
    if gstem and utf8Len(lower) >= 6 then
        add(gstem .. "ere")
        add(gstem .. "ire")
    end
end

-- =============================================================================
-- Spanish (es)
-- =============================================================================

local ES_ENCLITICS = {
    -- Double enclitics
    "noslo", "nosla", "noslos", "noslas",
    "oslo", "osla", "oslos", "oslas",
    "melo", "mela", "melos", "melas",
    "telo", "tela", "telos", "telas",
    "selo", "sela", "selos", "selas",
    -- Single enclitics
    "nos", "los", "las", "les", "me", "te", "se", "lo", "la", "le", "os",
}

local function stemSpanish(lower, strict, add, full)
    for _, clitic in ipairs(ES_ENCLITICS) do
        local raw_base = stripSuffix(lower, clitic)
        if raw_base then
            local base = foldAccents(raw_base)
            -- Gerund + enclitic (mirándolo -> mirando -> mirar).
            local gstem = stripSuffix(base, "ando")
            if gstem and utf8Len(base) >= 6 then
                add(base)
                add(gstem .. "ar")
                return
            end
            gstem = stripSuffix(base, "iendo") or stripSuffix(base, "yendo")
            if gstem and utf8Len(base) >= 6 then
                add(base)
                add(gstem .. "er")
                add(gstem .. "ir")
                return
            end
            -- Infinitive + enclitic (levantarse -> levantar, decírselo -> decir).
            if utf8Len(base) >= MIN_ROOT_CHARS and base:match("[aei]r$") then
                add(base)
                return
            end
            -- Bare enclitic strip only when lowercase AND accent shifted (high precision).
            if not strict and raw_base ~= base and utf8Len(base) >= MIN_ROOT_CHARS then
                add(base)
                return
            end
            break
        end
        if full() then
            return
        end
    end

    -- Plain gerund without enclitic.
    local folded = foldAccents(lower)
    local gstem = stripSuffix(folded, "ando")
    if gstem and utf8Len(folded) >= 6 then
        add(gstem .. "ar")
        return
    end
    gstem = stripSuffix(folded, "iendo") or stripSuffix(folded, "yendo")
    if gstem and utf8Len(folded) >= 6 then
        add(gstem .. "er")
        add(gstem .. "ir")
    end
end

-- =============================================================================
-- Portuguese (pt)
-- =============================================================================

local PT_ENCLITICS = {
    me = true, te = true, se = true, lhe = true, lhes = true,
    nos = true, vos = true, o = true, a = true, os = true, as = true,
    lo = true, la = true, los = true, las = true,
    no = true, na = true, nas = true,
}

local function stemPortuguese(lower, strict, add)
    -- Hyphenated enclitics (fazê-lo -> fazer, dizendo-lhe -> dizendo / dizer).
    local head, clitic = lower:match("^(.+)%-([a-z]+)$")
    if head and clitic and PT_ENCLITICS[clitic] then
        local base = foldAccents(head)
        -- Gerund + enclitic.
        local gstem = stripSuffix(base, "ando")
        if gstem and utf8Len(base) >= 6 then
            add(base)
            add(gstem .. "ar")
            return
        end
        gstem = stripSuffix(base, "endo")
        if gstem and utf8Len(base) >= 6 then
            add(base)
            add(gstem .. "er")
            return
        end
        gstem = stripSuffix(base, "indo")
        if gstem and utf8Len(base) >= 6 then
            add(base)
            add(gstem .. "ir")
            return
        end
        -- Dropped -r before -lo/-la/-los/-las (fazê-lo -> fazer, amá-lo -> amar).
        if clitic:sub(1, 1) == "l" and utf8Len(base) >= 3 then
            if base:match("[aei]$") then
                add(base .. "r")
                return
            end
        end
        if utf8Len(base) >= MIN_ROOT_CHARS then
            add(base)
        end
        return
    end

    -- Plain gerunds.
    local gstem = stripSuffix(lower, "ando")
    if gstem and utf8Len(lower) >= 6 then
        add(gstem .. "ar")
        return
    end
    gstem = stripSuffix(lower, "endo")
    if gstem and utf8Len(lower) >= 6 then
        add(gstem .. "er")
        return
    end
    gstem = stripSuffix(lower, "indo")
    if gstem and utf8Len(lower) >= 6 then
        add(gstem .. "ir")
        return
    end

    -- Plurals (lowercase only to protect proper names).
    if not strict then
        local stem = stripSuffix(lower, "\195\181es") -- -ões
        if stem and utf8Len(stem) >= 2 then
            add(stem .. "\195\163o") -- -ão
            return
        end
        stem = stripSuffix(lower, "\195\163es") -- -ães
        if stem and utf8Len(stem) >= 2 then
            add(stem .. "\195\163o")
            return
        end
        stem = stripSuffix(lower, "ais")
        if stem and utf8Len(stem) >= 2 then
            add(stem .. "al")
            return
        end
        stem = stripSuffix(lower, "eis")
        if stem and utf8Len(stem) >= 2 then
            add(stem .. "el")
            return
        end
    end
end

-- =============================================================================
-- French (fr)
-- =============================================================================

local function stemFrench(lower, strict, add)
    -- Normalize curly apostrophe and strip common elision prefixes.
    local normalized = lower:gsub("\226\128\153", "'")
    local stripped = normalized:gsub("^[ldmtsncj]'", ""):gsub("^qu'", "")
    if stripped ~= normalized and utf8Len(stripped) >= MIN_ROOT_CHARS then
        add(stripped)
        lower = stripped
    end

    -- Unambiguous verb endings (-ées/-és/-ée/-é -> -er, -aient/-ais/-ait -> -er).
    local verb_suffixes = {
        "\195\169es", "\195\169e", "\195\169s", "\195\169", -- -ées, -ée, -és, -é
        "aient", "ais", "ait",
    }
    for _, suf in ipairs(verb_suffixes) do
        local stem = stripSuffix(lower, suf)
        if stem and utf8Len(stem) >= 2 and utf8Len(stem .. "er") >= MIN_ROOT_CHARS then
            add(stem .. "er")
            return
        end
    end

    if strict then
        return
    end

    local stem = stripSuffix(lower, "aux")
    if stem and utf8Len(stem) >= 2 then
        add(stem .. "al")
        return
    end
    stem = stripSuffix(lower, "euses") or stripSuffix(lower, "euse")
    if stem and utf8Len(stem) >= 2 then
        add(stem .. "eux")
        return
    end
    stem = stripSuffix(lower, "ions") or stripSuffix(lower, "iez")
    if stem and utf8Len(stem) >= 3 then
        add(stem .. "er")
    end
end

-- =============================================================================
-- German (de)
-- =============================================================================

local function stemGerman(lower, strict, add)
    -- Past participle ge-...-t / ge-...-en (unambiguous verb form).
    if lower:sub(1, 2) == "ge" and utf8Len(lower) >= 6 then
        local rest = lower:sub(3)
        local pstem = stripSuffix(rest, "en")
        if pstem and utf8Len(pstem) >= 3 then
            add(pstem .. "en")
            return
        end
        pstem = stripSuffix(rest, "t")
        if pstem and utf8Len(pstem) >= 3 and utf8Len(pstem .. "en") >= MIN_ROOT_CHARS then
            add(pstem .. "en")
            return
        end
    end

    -- German capitalizes all nouns, so keep generic endings strictly lowercase.
    if strict then
        return
    end

    local stem = stripSuffix(lower, "ten")
    if stem and utf8Len(stem) >= 3 then
        add(stem .. "en")
        add(stem)
        return
    end
    stem = stripSuffix(lower, "te")
    if stem and utf8Len(stem) >= 3 then
        add(stem .. "en")
        return
    end
    for _, suf in ipairs({ "en", "em", "er", "es" }) do
        stem = stripSuffix(lower, suf)
        if stem and utf8Len(stem) >= MIN_ROOT_CHARS then
            add(stem)
            return
        end
    end
end

-- =============================================================================
-- English (en)
-- =============================================================================

local EN_DOUBLE_CONSONANTS = {
    b = true, d = true, g = true, m = true, n = true, p = true, r = true, t = true,
}

local function stemEnglish(lower, strict, add)
    -- -ies / -ied -> -y (studied -> study, cities -> city).
    local stem = stripSuffix(lower, "ies") or stripSuffix(lower, "ied")
    if stem and utf8Len(stem) >= 3 then
        add(stem .. "y")
        return
    end

    -- -ing (running -> run, making -> make, jumping -> jump).
    stem = stripSuffix(lower, "ing")
    if stem and utf8Len(stem) >= 3 then
        if utf8Len(stem) >= MIN_ROOT_CHARS then
            local last = stem:sub(-1)
            if EN_DOUBLE_CONSONANTS[last] and stem:sub(-2, -2) == last then
                add(stem:sub(1, -2))
            end
            add(stem)
        end
        add(stem .. "e")
        return
    end

    -- -ed (walked -> walk, liked -> like, stopped -> stop).
    stem = stripSuffix(lower, "ed")
    if stem and utf8Len(stem) >= 3 then
        if utf8Len(stem) >= MIN_ROOT_CHARS then
            local last = stem:sub(-1)
            if EN_DOUBLE_CONSONANTS[last] and stem:sub(-2, -2) == last then
                add(stem:sub(1, -2))
            end
            add(stem)
        end
        add(stem .. "e")
        return
    end

    -- Plurals strictly lowercase to avoid mangling names like James/Charles.
    if strict then
        return
    end

    stem = stripSuffix(lower, "es")
    if stem and utf8Len(stem) >= 3 then
        if utf8Len(stem) >= MIN_ROOT_CHARS then
            add(stem)
        end
        add(stem .. "e")
        return
    end
    if not endsWith(lower, "ss") and not endsWith(lower, "us") and not endsWith(lower, "is") then
        stem = stripSuffix(lower, "s")
        if stem and utf8Len(stem) >= MIN_ROOT_CHARS then
            add(stem)
        end
    end
end

local STEMMERS = {
    it = stemItalian,
    es = stemSpanish,
    pt = stemPortuguese,
    fr = stemFrench,
    de = stemGerman,
    en = stemEnglish,
}

--- Return up to `max_candidates` (default 5) lemmatized lookup candidates for
-- `word` in the given language(s). `langs` may be a single language string or
-- an array of language strings/tags. Capitalized words only receive
-- unambiguous verbal/enclitic transformations to avoid false positives on
-- proper nouns.
function M.candidates(word, langs, max_candidates)
    if type(word) ~= "string" or word == "" then
        return {}
    end
    if word:find("%s") or hasSpecialSyntax(word) or utf8Len(word) < 5 then
        return {}
    end
    max_candidates = max_candidates or DEFAULT_MAX_CANDIDATES
    if max_candidates <= 0 then
        return {}
    end

    local lang_list
    if type(langs) == "string" then
        local norm = M.normalizeLang(langs)
        if not norm then
            return {}
        end
        lang_list = { norm }
    elseif type(langs) == "table" then
        lang_list = {}
        local seen_lang = {}
        for _, raw in ipairs(langs) do
            local norm = M.normalizeLang(raw)
            if norm and not seen_lang[norm] then
                seen_lang[norm] = true
                lang_list[#lang_list + 1] = norm
            end
        end
        if #lang_list == 0 then
            return {}
        end
    else
        return {}
    end

    local lower = lowerLatin(word)
    local strict = M.isCapitalized(word)
    local list, add, full = createCollector(word, lower, max_candidates)

    for _, lang in ipairs(lang_list) do
        local fn = STEMMERS[lang]
        if fn then
            fn(lower, strict, add, full)
            if full() then
                break
            end
        end
    end

    return list
end

return M
