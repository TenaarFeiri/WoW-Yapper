#!/usr/bin/env lua
-- ---------------------------------------------------------------------------
-- test_spellcheck_build_job.lua
-- Run from the repo root:  lua tools/2.0testsuites/test_spellcheck_build_job.lua
-- ---------------------------------------------------------------------------
-- Golden parity for the time-sliced suggestion build: the synchronous
-- GetSuggestions and the job-driven build (_BeginSuggestionBuild →
-- _SuggestionBuildStep × N → _FinishSuggestionBuild) must produce identical
-- suggestion tables — across early returns, multi-slice pools (>200
-- candidates), and the #out>=100 abort — and the job-driven build must
-- populate the suggestion cache under the key the sync path hits.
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
    NewTimer = function() return { Cancel = function() end } end,
    After = function() end,
}
_G.YapperAPI = {
    CheckWord = function() return false end,
    FindMisspellings = function() return {} end,
}
_G.C_AddOns = {
    GetAddOnInfo = function(addon) return addon, nil, nil, true, "DEMAND_LOADED" end,
    IsAddOnLoaded = function() return true end,
    LoadAddOn = function() return true end,
}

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

loadModule("Src/Spellcheck.lua")
loadModule("Src/Spellcheck/Dictionary.lua")
loadModule("Src/Spellcheck/Engine.lua")

local Spellcheck = YapperTable.Spellcheck

-- The real production English engine registers via
-- YapperAPI:RegisterLanguageEngine — delegate into the real Spellcheck
-- (YapperAPI's wrapper forwards to the underscore method; see API.lua).
_G.YapperAPI.RegisterLanguageEngine = function(_, familyId, engine)
    return Spellcheck:_RegisterLanguageEngine(familyId, engine)
end
assert(loadfile("Dictionaries/Yapper_Dict_en/Engine.lua"))("Yapper", YapperTable)

-- Wide candidate budget: dynamicCap must not abort before the pool's long
-- tail is iterated, so the multi-slice path is exercised.
Spellcheck.GetMaxCandidates = function() return 1000 end

-- Dictionary: 250 long same-prefix words (shape-failing for a 3-letter
-- query — they consume slice budget without scoring) plus 10 short ones
-- (they score) — the pref2 pool spans multiple slices while out stays
-- below the abort threshold.
local words = {}
for i = 1, 250 do words[#words + 1] = "aa" .. i .. string.rep("x", 30) end
for i = 1, 10 do words[#words + 1] = "aa" .. i end
words[#words + 1] = "hello"
words[#words + 1] = "world"

Spellcheck:RegisterDictionary("enUS", {
    words = words,
    languageFamily = "en",
})

-- ===========================================================================
-- Parity driver
-- ===========================================================================

local function DeepEqualSuggestions(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    if #a ~= #b then return false end
    for i = 1, #a do
        local ea, eb = a[i], b[i]
        if type(ea) ~= type(eb) then return false end
        if ea.kind ~= eb.kind or ea.value ~= eb.value then return false end
        if ea.score ~= eb.score then return false end
        if (ea.baseScore or nil) ~= (eb.baseScore or nil) then return false end
    end
    return true
end

--- Drive the job engine manually; returns result, step calls.
--- (The final call returns false but still processed the last slice, so
--- the call count — not the true-return count — is the slice count.)
local function JobDriven(word)
    local job = Spellcheck:_BeginSuggestionBuild(word)
    if job.done then return job.result, 0, job end
    local calls = 0
    while true do
        calls = calls + 1
        if calls > 1000 then error("suggestion job did not terminate") end
        if not Spellcheck:_SuggestionBuildStep(job) then break end
    end
    return Spellcheck:_FinishSuggestionBuild(job, true), calls, job
end

local PARITY_WORDS = { "aa3", "aa250", "zz9", "hello", "Aa3", "aa150", "{x", "" }

print("\nTest 1: sync vs job-driven parity")

for _, word in ipairs(PARITY_WORDS) do
    Spellcheck:ClearSuggestionCache()
    local sync = Spellcheck:GetSuggestions(word)
    Spellcheck:ClearSuggestionCache()
    local async, steps = JobDriven(word)
    check("parity for '" .. word .. "' (" .. #sync .. " entries, "
        .. steps .. " slices)", DeepEqualSuggestions(sync, async))
end

-- ===========================================================================
-- Multi-slice coverage: the pref2 pool (300 candidates) must span >1 slice
-- for a query whose shape window keeps out below the abort threshold.
-- ===========================================================================
print("\nTest 2: multi-slice build")

Spellcheck:ClearSuggestionCache()
local job = Spellcheck:_BeginSuggestionBuild("aaz")
check("job is evaluable", job.done == false)
local calls = 0
while true do
    calls = calls + 1
    if calls > 1000 then error("job did not terminate") end
    if not Spellcheck:_SuggestionBuildStep(job) then break end
end
local async = Spellcheck:_FinishSuggestionBuild(job, true)
check("long-tail pool spans multiple slices", calls >= 2)
check("no abort threshold hit (out < 100)", #job.out < 100)
Spellcheck:ClearSuggestionCache()
local sync = Spellcheck:GetSuggestions("aaz")
check("multi-slice parity for 'aaz'", DeepEqualSuggestions(sync, async))

-- ===========================================================================
-- Cache population: the job-driven build stores under the same key the
-- sync path hits — the post-build GetSuggestions returns the same table.
-- ===========================================================================
print("\nTest 3: cache population identity")

Spellcheck:ClearSuggestionCache()
local built = JobDriven("hello")
local hit = Spellcheck:GetSuggestions("hello")
check("sync path hits the job-populated cache", hit == built)

-- ===========================================================================
-- Abort parity: a pool whose candidates all score drives #out past the
-- 100-entry abort in both drivers.
-- ===========================================================================
print("\nTest 4: abort parity")

-- All-short dictionary: every candidate passes the shape filter and scores,
-- so out crosses 100 and the abort fires mid-pool.
local shortWords = {}
for i = 1, 260 do shortWords[#shortWords + 1] = "bb" .. i end
Spellcheck:RegisterDictionary("enUS2", {
    words = shortWords,
    languageFamily = "en",
    engine = {},
})
-- Swap the active dictionary by pointing the locale at the new registration.
Spellcheck.Dictionaries["enUS"] = Spellcheck.Dictionaries["enUS2"]

Spellcheck:ClearSuggestionCache()
local syncAbort = Spellcheck:GetSuggestions("bb7")
Spellcheck:ClearSuggestionCache()
local asyncAbort = JobDriven("bb7")
check("abort parity (all-score pool)",
    DeepEqualSuggestions(syncAbort, asyncAbort))
check("abort bounded the candidate pool", #syncAbort <= 100 + 2)

-- Early-return jobs carry the direct result.
local raidJob = Spellcheck:_BeginSuggestionBuild("{x")
check("raid-icon job is a direct result",
    raidJob.done == true and type(raidJob.result) == "table")
local emptyJob = Spellcheck:_BeginSuggestionBuild("")
check("empty-word job is a direct result",
    emptyJob.done == true and #emptyJob.result == 0)

print(("\nResults: %d/%d passed"):format(TESTS - FAILURES, TESTS))
if FAILURES > 0 then
    os.exit(1)
end
print("All suggestion build job tests passed.")
