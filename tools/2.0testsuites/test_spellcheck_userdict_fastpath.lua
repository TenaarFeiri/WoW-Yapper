#!/usr/bin/env lua
-- ---------------------------------------------------------------------------
-- test_spellcheck_userdict_fastpath.lua
-- Run from the repo root:  lua tools/2.0testsuites/test_spellcheck_userdict_fastpath.lua
-- ---------------------------------------------------------------------------
-- Regression test: the user-dictionary and YAS learning getters sit on the
-- per-keystroke spellcheck/autocomplete paths. They used to re-run their
-- EnsureTable structure blocks unconditionally (~2.4k calls per multi-chunk
-- post). The fast paths must:
--   1. create the structure on first use (slow path),
--   2. return the SAME tables on later calls with ZERO EnsureTable calls,
--   3. keep the legacy-flat migration and stranded-partition folds exact,
--   4. retrofit pre-Phase-0 YAS partitions exactly once.
-- ---------------------------------------------------------------------------

local PASS, FAIL, TESTS, FAILURES = "PASS", "FAIL", 0, 0

local function check(label, condition)
    TESTS = TESTS + 1
    if condition then
        print("  [" .. PASS .. "] " .. label)
    else
        FAILURES = FAILURES + 1
        print("  [" .. FAIL .. "] " .. label)
    end
end

-- ===========================================================================
-- Minimal WoW environment mock
-- ===========================================================================

_G.DEFAULT_CHAT_FRAME = { AddMessage = function() end }
_G.GetTime = function() return 100 end
_G.time = os.time
_G.C_Timer = {
    NewTimer = function(_, fn) return { Cancel = function() end, _fn = fn } end,
    After = function(_, fn) fn() end,
}
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end

local YapperName = "Yapper"
local YapperTable = {
    Config = {
        System = { DEBUG = false, VERBOSE = false },
        Spellcheck = { Enabled = true, Locale = "enUS" },
    },
}

local function loadModule(path)
    local loader, err = loadfile(path)
    if not loader then
        print("FATAL: cannot load " .. path .. ": " .. tostring(err))
        os.exit(1)
    end
    loader(YapperName, YapperTable)
end

loadModule("Src/Utils.lua")
YapperTable.Utils.Print = function() end
YapperTable.Utils.VerbosePrint = function() end
YapperTable.Utils.DebugPrint = function() end

-- Count every EnsureTable so the tests can assert the steady state is free.
local ensureCalls = 0
local realEnsureTable = YapperTable.Utils.EnsureTable
YapperTable.Utils.EnsureTable = function(self, t)
    ensureCalls = ensureCalls + 1
    return realEnsureTable(self, t)
end

loadModule("Src/Spellcheck.lua")
loadModule("Src/Spellcheck/Adaptive.lua")

local Spellcheck = YapperTable.Spellcheck
local YAS = YapperTable.Spellcheck.YAS

-- ===========================================================================
-- 1. GetUserDictStore / GetUserDict fast paths
-- ===========================================================================
print("\nTest 1: user dict store creation and steady state")

_G.YapperDB = {}
ensureCalls = 0

local dict = Spellcheck:GetUserDict("enUS")
check("first call creates the locale partition", type(dict) == "table")
check("partition has the three word lists",
    type(dict.AddedWords) == "table" and type(dict.IgnoredWords) == "table"
        and type(dict.BlockedWords) == "table")
local created = ensureCalls
check("creation path paid EnsureTable calls", created > 0)

ensureCalls = 0
local again = Spellcheck:GetUserDict("enUS")
check("second call returns the same partition", again == dict)
check("steady state: no EnsureTable calls", ensureCalls == 0)

for _ = 1, 50 do Spellcheck:GetUserDict("enUS") end
check("50 steady-state calls: still zero EnsureTable", ensureCalls == 0)

-- A wiped sub-list is re-ensured (defensive structure repair still works).
dict.BlockedWords = nil
local repaired = Spellcheck:GetUserDict("enUS")
check("missing sub-list is re-ensured", type(repaired.BlockedWords) == "table")
check("repair paid EnsureTable calls", ensureCalls > 0)

-- ===========================================================================
-- 2. Legacy flat migration still fires through the fast path
-- ===========================================================================
print("\nTest 2: legacy flat migration")

_G.YapperDB = {
    Spellcheck = {
        Dict = {
            AddedWords = { "legacyword" },
            IgnoredWords = { "oldignore" },
        },
    },
}
ensureCalls = 0

local migrated = Spellcheck:GetUserDict("enUS")
check("legacy flats removed from the store root",
    _G.YapperDB.Spellcheck.Dict.AddedWords == nil
        and _G.YapperDB.Spellcheck.Dict.IgnoredWords == nil)
check("legacy words folded into the first locale partition",
    migrated.AddedWords[1] == "legacyword"
        and migrated.IgnoredWords[1] == "oldignore")
check("stranded _legacy partition consumed",
    _G.YapperDB.Spellcheck.Dict._legacy == nil)

ensureCalls = 0
Spellcheck:GetUserDict("enUS")
check("post-migration steady state: zero EnsureTable", ensureCalls == 0)

-- ===========================================================================
-- 3. Stranded partitions fold into the first real locale that asks
-- ===========================================================================
print("\nTest 3: stranded partition fold")

_G.YapperDB = {
    Spellcheck = {
        Dict = {
            enBase = { AddedWords = { "stranded" }, IgnoredWords = {}, BlockedWords = {} },
        },
    },
}

local folded = Spellcheck:GetUserDict("enGB")
check("stranded enBase folded into enGB", folded.AddedWords[1] == "stranded")
check("stranded partition removed from the store",
    _G.YapperDB.Spellcheck.Dict.enBase == nil)

-- An existing partition must still consume a stranded partition that
-- appears later (the fold runs on every call, fast path included).
_G.YapperDB.Spellcheck.Dict.enBase = { AddedWords = { "latestranded" }, IgnoredWords = {}, BlockedWords = {} }
local existing = Spellcheck:GetUserDict("enGB")
check("existing partition still folds a late stranded partition",
    existing.AddedWords[2] == "latestranded")

-- ===========================================================================
-- 4. YAS GetLocaleDB fast path
-- ===========================================================================
print("\nTest 4: YAS GetLocaleDB creation and steady state")

_G.YapperDB = { SpellcheckLearned = {} }
YAS:Init()
ensureCalls = 0

local db = YAS:GetLocaleDB("enUS")
check("first call creates the learning partition", type(db) == "table")
check("partition has the retrofit tables",
    type(db.freq) == "table" and type(db.intent) == "table"
        and type(db.rejected) == "table" and type(db.bigram) == "table"
        and type(db.errProfile) == "table"
        and type(db.errProfile.ops) == "table"
        and type(db.errProfile.conf) == "table")
-- Fresh partitions are built as literals (no EnsureTable); the fast path
-- matters for every call AFTER creation, asserted below.

ensureCalls = 0
check("second call returns the same partition", YAS:GetLocaleDB("enUS") == db)
check("steady state: no EnsureTable calls", ensureCalls == 0)

for _ = 1, 50 do YAS:GetLocaleDB("enUS") end
check("50 steady-state calls: still zero EnsureTable", ensureCalls == 0)

-- ===========================================================================
-- 5. YAS retrofit of a pre-Phase-0 partition
-- ===========================================================================
print("\nTest 5: YAS retrofit")

_G.YapperDB = {
    SpellcheckLearned = {
        enUS = {
            freq = { hello = { c = 2, t = 1 } },
            bias = {},
            auto = {},
            autoCount = 0,
            total = 1,
            -- no intent/rejected/bigram/errProfile: pre-Phase-0 shape
        },
    },
}
YAS.db = _G.YapperDB.SpellcheckLearned
ensureCalls = 0

local retro = YAS:GetLocaleDB("enUS")
check("retrofit tables added",
    type(retro.intent) == "table" and type(retro.rejected) == "table"
        and type(retro.bigram) == "table" and type(retro.errProfile) == "table"
        and type(retro.errProfile.ops) == "table")
check("existing freq data preserved", retro.freq.hello ~= nil)
check("retrofit paid EnsureTable calls", ensureCalls > 0)

ensureCalls = 0
YAS:GetLocaleDB("enUS")
check("post-retrofit steady state: zero EnsureTable", ensureCalls == 0)

-- ===========================================================================
-- 6. YAS stranded-source fold (fast path included)
-- ===========================================================================
print("\nTest 6: YAS stranded-source fold")

_G.YapperDB = {
    SpellcheckLearned = {
        enBase = { freq = { stranded = { c = 3, t = 1 } }, total = 1 },
    },
}
YAS.db = _G.YapperDB.SpellcheckLearned

local merged = YAS:GetLocaleDB("enUS")
check("stranded enBase merged into enUS", merged.freq.stranded ~= nil)
check("stranded partition removed",
    _G.YapperDB.SpellcheckLearned.enBase == nil)

-- A late stranded partition must still fold into an existing partition.
_G.YapperDB.SpellcheckLearned.enBase = { freq = { late = { c = 1, t = 1 } }, total = 1 }
local existing = YAS:GetLocaleDB("enUS")
check("existing partition still folds a late stranded source",
    existing.freq.late ~= nil)

print(("\nResults: %d/%d passed"):format(TESTS - FAILURES, TESTS))
if FAILURES > 0 then
    os.exit(1)
end
print("All user-dict fast path tests passed.")
