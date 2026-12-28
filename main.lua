--[[--
FastDict: instant dictionary lookups.

Hooks ReaderDictionary.rawSdcv and answers exact-search lookups with the
in-process StarDict engine (see engine.lua). Fuzzy searches, special query
syntax, unsupported dictionaries, and any engine error fall through to the
original sdcv code path, so lookups can never break — only speed up.

On an exact miss the engine also retries a few high-precision morphological
candidates for it, es, pt, fr, de, and en (gated by book/dictionary language,
with capitalization guards for proper nouns), falling back to cheap English
de-inflection when no language is tagged — the one intentional behavior
addition over sdcv --exact.
]]

local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local ReaderDictionary = require("apps/reader/modules/readerdictionary")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template

local engine_mod = require("engine")

-- Shared across plugin instances (a new instance is created per document);
-- the rawSdcv hook is installed once per app run.
local shared = {
    engine = nil,
    orig_rawSdcv = nil,
    session_disabled = false,
}

local function settingEnabled()
    return G_reader_settings:nilOrTrue("fastdict_enabled")
end

local function getEngine(rd)
    if not shared.engine then
        local dict_dirs = { rd.data_dir }
        local dict_ext = rd.data_dir .. "_ext"
        if lfs.attributes(dict_ext, "mode") == "directory" then
            table.insert(dict_dirs, dict_ext)
        end
        local cache_dir = DataStorage:getDataDir() .. "/cache"
        util.makePath(cache_dir)
        shared.engine = engine_mod.new{
            dict_dirs = dict_dirs,
            cache_dir = cache_dir,
        }
    end
    return shared.engine
end

local FastDict = WidgetContainer:extend{
    name = "fastdict",
}

function FastDict:init()
    if not shared.orig_rawSdcv then
        shared.orig_rawSdcv = ReaderDictionary.rawSdcv
        ReaderDictionary.rawSdcv = function(rd, words, dict_names, fuzzy_search, lookup_progress_msg)
            if settingEnabled() and not shared.session_disabled and not fuzzy_search then
                local t0 = os.clock()
                local doc_lang = rd and rd.ui and rd.ui.doc_props and rd.ui.doc_props.language
                local ok, results_or_err, reason = pcall(function()
                    return getEngine(rd):lookup_words(words, dict_names, { doc_lang = doc_lang })
                end)
                if ok then
                    if results_or_err then
                        logger.dbg(string.format(
                            "FastDict: answered lookup in %.1f ms", (os.clock() - t0) * 1000))
                        return false, results_or_err
                    end
                    logger.dbg("FastDict: deferring to sdcv:", reason)
                else
                    logger.warn("FastDict: engine error, disabled for this session:", results_or_err)
                    shared.session_disabled = true
                end
            end
            return shared.orig_rawSdcv(rd, words, dict_names, fuzzy_search, lookup_progress_msg)
        end
    end
    self.ui.menu:registerToMainMenu(self)
end

function FastDict:buildCaches(rebuild)
    local rd = self.ui.dictionary
    if not rd then return end
    local info = InfoMessage:new{ text = _("FastDict: building dictionary index caches…") }
    UIManager:show(info)
    UIManager:forceRePaint()
    UIManager:nextTick(function()
        local engine = getEngine(rd)
        local t0 = os.clock()
        local ok, err
        if rebuild then
            ok, err = engine:rebuild_all()
        else
            ok, err = engine:build_all()
        end
        UIManager:close(info)
        if ok then
            UIManager:show(InfoMessage:new{
                text = T(_("FastDict: caches ready (%1 s)."),
                    string.format("%.1f", os.clock() - t0)),
            })
        else
            UIManager:show(InfoMessage:new{
                text = T(_("FastDict: cache build failed: %1"), tostring(err)),
            })
        end
    end)
end

function FastDict:addToMainMenu(menu_items)
    menu_items.fastdict = {
        text = _("FastDict"),
        sorting_hint = "search_settings",
        sub_item_table = {
            {
                text = _("Enable instant lookups"),
                checked_func = settingEnabled,
                callback = function()
                    G_reader_settings:toggle("fastdict_enabled")
                    shared.session_disabled = false
                end,
            },
            {
                text = _("Build index caches now"),
                callback = function() self:buildCaches(false) end,
            },
            {
                text = _("Rebuild index caches"),
                callback = function() self:buildCaches(true) end,
                separator = true,
            },
            {
                text_func = function()
                    if shared.session_disabled then
                        return _("Status: error — using sdcv (see log)")
                    end
                    if not shared.engine then
                        return _("Status: idle (loads on first lookup)")
                    end
                    local n_ok, n_bad = 0, 0
                    for _, s in ipairs(shared.engine:status()) do
                        if s.supported then n_ok = n_ok + 1 else n_bad = n_bad + 1 end
                    end
                    return T(_("Status: %1 dictionaries via FastDict, %2 via sdcv"), n_ok, n_bad)
                end,
                keep_menu_open = true,
                callback = function() end,
            },
        },
    }
end

return FastDict
