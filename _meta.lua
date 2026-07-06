local _ = require("gettext")
return {
    name = "fastdict",
    fullname = _("FastDict"),
    description = _([[Instant dictionary lookups: answers exact-word lookups in-process instead of spawning sdcv, avoiding a full scan of large .syn files on every lookup. Fuzzy search still uses sdcv.]]),
}
