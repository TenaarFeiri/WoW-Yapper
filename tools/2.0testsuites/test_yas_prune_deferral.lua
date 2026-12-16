#!/usr/bin/env lua
-- ---------------------------------------------------------------------------
-- test_yas_prune_deferral.lua
-- Run from the repo root:  lua tools/2.0testsuites/test_yas_prune_deferral.lua
-- ---------------------------------------------------------------------------
-- Regression test: YAS cap maintenance moved off the send path.
--
-- The record path used to run full-table prunes inline (a 2000-entry freq
-- prune measured ~11 ms, bigrams ~14 ms — a dropped frame per send once the
-- tables reached cap). Now:
--   1. Prune/PruneBigrams precompute scores and sort once — the eviction
--      ORDER is identical to the old comparator (score = (c*u)/(ageDays+1),
--      highest kept; ties were unspecified before and remain so, so the
--      golden data below uses strictly distinct scores);
--   2. RecordUsage no longer prunes inline — tables may overshoot cap;
--   3. every RecordUsage write schedules the (previously dead) background
--      consolidation job, whose bigram phase sweeps both caps;
--   4. driving the job bounds the tables to ~90% of cap.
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
-- Minimal WoW environment mock (fixed clock installed BEFORE loading:
-- Adaptive.lua localises `time` at load).
-- ===========================================================================

local NOW = 1000000
local DAY = 86400
_G.YapperDB = {}
_G.time = function() return NOW end
_G.GetTime = function() return 500 end
_G.C_Timer = {
    -- After is a no-op: tests drive _ConsolidationStep manually so the
    -- job's progress is deterministic.
    NewTimer = function() return { Cancel = function() end } end,
    NewTicker = function() return { Cancel = function() end } end,
    After = function() end,
}

local YapperName, YapperTable = "Yapper", {
    Utils = {
        EnsureTable = function(_, t) return type(t) == "table" and t or {} end,
        Print = function() end,
        VerbosePrint = function() end,
        DebugPrint = function() end,
    },
    Config = {
        Spellcheck = { Enabled = true, YASFreqCap = 100, YASBigramCap = 200 },
        System = { DEBUG = false },
    },
    Spellcheck = {
        IsDebugEnabled = function() return false end,
        Dictionaries = { enUS = {} }, -- YAS:IsEnabled requires a loaded dictionary
        IsEnabled = function() return true end,
        GetLocale = function() return "enUS" end,
        GetDictionary = function() return nil end,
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

loadModule("Src/Spellcheck/Adaptive.lua")
local YAS = YapperTable.Spellcheck.YAS
YAS:Init()

--- Drive the consolidation job to completion, emulating what the
--- production tick does on the final step (clears the job handle).
local function DrainConsolidation()
    local steps = 0
    while YAS:_ConsolidationStep() do
        steps = steps + 1
        if steps > 10000 then error("consolidation job did not terminate") end
    end
    YAS._consolidating = nil
    return steps
end

-- ===========================================================================
-- 1. Eviction parity (freq): the precomputed sort evicts exactly the
--    lowest-scored entries per the documented formula.
-- ===========================================================================
print("\nTest 1: freq prune eviction parity")

YAS:Reset("enUS")
local db = YAS:GetLocaleDB("enUS")

-- 12 entries with strictly distinct scores (no tie-order dependence).
-- score = c / (ageDays + 1).
local entries = {
    { w = "a1", c = 10, t = NOW - 0 * DAY },  -- 10
    { w = "a2", c = 2,  t = NOW - 0 * DAY },  -- 2
    { w = "a3", c = 10, t = NOW - 9 * DAY },  -- 1
    { w = "a4", c = 5,  t = NOW - 0 * DAY },  -- 5
    { w = "a5", c = 1,  t = NOW - 2 * DAY },  -- 1/3
    { w = "a6", c = 8,  t = NOW - 1 * DAY },  -- 4
    { w = "a7", c = 3,  t = NOW - 0 * DAY },  -- 3
    { w = "a8", c = 20, t = NOW - 39 * DAY }, -- 0.5
    { w = "a9", c = 4,  t = NOW - 2 * DAY },  -- 4/3
    { w = "a10", c = 6, t = NOW - 0 * DAY },  -- 6
    { w = "a11", c = 2, t = NOW - 4 * DAY },  -- 0.4
    { w = "a12", c = 9, t = NOW - 0 * DAY },  -- 9
}
for _, e in ipairs(entries) do
    db.freq[e.w] = { c = e.c, t = e.t }
end
db.total = #entries

-- Expected: sort by score desc, keep 9, evict the rest.
local scored = {}
for _, e in ipairs(entries) do
    scored[#scored + 1] = { w = e.w, score = e.c / ((NOW - e.t) / DAY + 1) }
end
table.sort(scored, function(x, y) return x.score > y.score end)
local expectedKeep, expectedEvict = {}, {}
for i, s in ipairs(scored) do
    if i <= 9 then expectedKeep[s.w] = true else expectedEvict[s.w] = true end
end

YAS:Prune("freq", 10, "enUS")

local survivors = 0
for w in pairs(db.freq) do
    survivors = survivors + 1
    check("evicted entry is gone (" .. w .. ")", expectedKeep[w] == true)
end
check("exactly the top 9 survive", survivors == 9)
for w in pairs(expectedKeep) do
    check("high-score entry kept (" .. w .. ")", db.freq[w] ~= nil)
end
check("total maintained", db.total == 9)

-- ===========================================================================
-- 2. Eviction parity (bigrams)
-- ===========================================================================
print("\nTest 2: bigram prune eviction parity")

YAS:Reset("enUS")
db = YAS:GetLocaleDB("enUS")
-- Strictly distinct scores.
local bentries = {
    { p = "<s>", n = "b1", c = 9, t = NOW - 0 * DAY },   -- 9
    { p = "<s>", n = "b2", c = 1, t = NOW - 0 * DAY },   -- 1
    { p = "<s>", n = "b3", c = 5, t = NOW - 0 * DAY },   -- 5
    { p = "<s>", n = "b4", c = 2, t = NOW - 3 * DAY },   -- 0.5
    { p = "<s>", n = "b5", c = 8, t = NOW - 0 * DAY },   -- 8
    { p = "b1",  n = "b6", c = 1, t = NOW - 5 * DAY },   -- 1/6
    { p = "b3",  n = "b7", c = 7, t = NOW - 0 * DAY },   -- 7
}
for _, e in ipairs(bentries) do
    db.bigram[e.p] = db.bigram[e.p] or {}
    db.bigram[e.p][e.n] = { c = e.c, t = e.t }
end
db.bigramCount = #bentries

local bscored = {}
for _, e in ipairs(bentries) do
    bscored[#bscored + 1] = { key = e.p .. "\0" .. e.n,
        score = e.c / ((NOW - e.t) / DAY + 1) }
end
table.sort(bscored, function(x, y) return x.score > y.score end)
local bKeep = {}
for i = 1, 6 do bKeep[bscored[i].key] = true end  -- limit 7 -> keep 6, evict 1

YAS:PruneBigrams(7, "enUS")

local btotal = 0
for prev, bucket in pairs(db.bigram) do
    for nxt in pairs(bucket) do
        btotal = btotal + 1
        check("surviving bigram is a top-6 entry (" .. prev .. "->" .. nxt .. ")",
            bKeep[prev .. "\0" .. nxt] == true)
    end
end
check("bigram prune evicts to 90% of limit", btotal == 6)
check("bigramCount set to targetSize", db.bigramCount == 6)

-- ===========================================================================
-- 3. RecordUsage at cap: no inline prune, consolidation scheduled
-- ===========================================================================
print("\nTest 3: record path defers cap maintenance")

YAS:Reset("enUS")
-- Overshoot the freq cap (100).
for i = 1, 105 do
    YAS:RecordUsage("w" .. i, "enUS")
end
db = YAS:GetLocaleDB("enUS")
check("overshoot is NOT trimmed inline", db.total == 105)
check("consolidation job scheduled by the write",
    YAS._consolidating ~= nil)

-- A second StartConsolidation while the job runs refuses.
check("running job blocks a second one",
    YAS:StartConsolidation("enUS") == false)

-- ===========================================================================
-- 4. Driving the job bounds the tables
-- ===========================================================================
print("\nTest 4: consolidation sweeps both caps")

-- Bigram overshoot: one word per line -> one <s>->w bigram each.
for i = 106, 215 do
    YAS:RecordUsage("w" .. i, "enUS")
end
db = YAS:GetLocaleDB("enUS")
check("bigram overshoot present", (db.bigramCount or 0) >= 200)

DrainConsolidation()

db = YAS:GetLocaleDB("enUS")
check("freq bounded to ~90% of cap (100 -> 90)", db.total <= 90)
check("bigram bounded to ~90% of cap (200 -> 180)",
    (db.bigramCount or 0) <= 180)

-- A finished job can be scheduled again by the next write.
check("job restartable after completion",
    YAS:StartConsolidation("enUS") == true)
DrainConsolidation()

-- ===========================================================================
-- 5. Pinned intent records survive the prune path
-- ===========================================================================
print("\nTest 5: pinned intent records never evicted")

YAS:Reset("enUS")
db = YAS:GetLocaleDB("enUS")
for i = 1, 12 do
    db.intent["t" .. i] = { c = i, t = NOW }
end
db.intent["pinned"] = { c = 0, t = 0, pinned = "INTENTIONAL" }
db.intentCount = 13

YAS:Prune("intent", 10, "enUS")
check("pinned record survives the prune", db.intent["pinned"] ~= nil)

print(("\nResults: %d/%d passed"):format(TESTS - FAILURES, TESTS))
if FAILURES > 0 then
    os.exit(1)
end
print("All YAS prune deferral tests passed.")
