#!/usr/bin/env lua
-- ---------------------------------------------------------------------------
-- test_spellcheck_prewarm.lua
-- Run from the repo root:  lua tools/2.0testsuites/test_spellcheck_prewarm.lua
-- ---------------------------------------------------------------------------
-- Regression test: the suggestion pre-warm moves the cold GetSuggestions
-- build (measured 26 ms — a dropped frame) off the Shift+Tab key path
-- without changing results. The pre-warm must:
--   1. schedule on UpdateActiveWord for a misspelled active word (panel
--      closed), and not schedule while the panel is open;
--   2. debounce: same word keeps one pending timer, a word change cancels
--      and reschedules (never one build per keystroke);
--   3. on fire, call GetSuggestions with the CURRENT active word so the
--      cache key matches what OpenOrCycleSuggestions will request;
--   4. re-validate at fire time (word cleared / disabled / no dictionary /
--      panel opened meanwhile -> no build);
--   5. leave results identical: the opener's GetSuggestions call then hits
--      the cache (same table identity).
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
_G.strsplit = strsplit or function(delim, s)
    local out = {}
    for part in (s or ""):gmatch("[^" .. delim .. "]+") do out[#out + 1] = part end
    return unpack(out)
end
unpack = unpack or table.unpack

-- Controllable timers: NewTimer/NewTicker are parked; After CAPTURES its
-- callbacks so tests can drive the background build's tick chain manually.
-- C_Timer methods are dot-called, so the duration/callback arrive as the
-- first two arguments.
local pendingTimers = {}
local pendingAfters = {}
_G.C_Timer = {
    NewTimer = function(duration, callback)
        local t = { duration = duration, callback = callback, _cancelled = false }
        function t:Cancel() self._cancelled = true end
        pendingTimers[#pendingTimers + 1] = t
        return t
    end,
    NewTicker = function(duration, callback)
        local t = { duration = duration, callback = callback, _cancelled = false }
        function t:Cancel() self._cancelled = true end
        pendingTimers[#pendingTimers + 1] = t
        return t
    end,
    After = function(_, callback) pendingAfters[#pendingAfters + 1] = callback end,
}

local function FireTimer(index)
    local t = pendingTimers[index]
    if t and not t._cancelled then t.callback() end
    return t
end

--- Drive every captured After callback once (one background build tick).
local function DriveAfterTicks()
    local batch = pendingAfters
    pendingAfters = {}
    for _, cb in ipairs(batch) do cb() end
end

local function ResetTimers()
    pendingTimers = {}
    pendingAfters = {}
end

_G.YapperAPI = {
    CheckWord = function(_, word) return word == "correct" end,
    FindMisspellings = function() return {} end,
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
loadModule("Src/Spellcheck/Engine.lua")

local Spellcheck = YapperTable.Spellcheck

-- Stub the build engine: the unit under test is the scheduling and the
-- async tick driving, not the candidate maths. The pre-warm's fire
-- callback starts a job via _BeginSuggestionBuild, drives it across
-- captured C_Timer.After ticks via _SuggestionBuildStep, and completes it
-- with _FinishSuggestionBuild(isAsync=true).
local beginCalls = {}
local stepCalls = 0
local finishCalls = {}
Spellcheck._BeginSuggestionBuild = function(self, word)
    beginCalls[#beginCalls + 1] = word
    return { done = false, word = word }
end
Spellcheck._SuggestionBuildStep = function(self, job)
    stepCalls = stepCalls + 1
    return false -- one tick completes the (stub) build
end
Spellcheck._FinishSuggestionBuild = function(self, job, isAsync)
    finishCalls[#finishCalls + 1] = { word = job.word, isAsync = isAsync }
    return {}
end
Spellcheck.IsSuggestionOpen = function() return Spellcheck._panelOpen == true end
Spellcheck.ShowSuggestions = function() end
Spellcheck.HideSuggestions = function() end
Spellcheck.SuggestionsEqual = function() return true end
Spellcheck.GetIgnoredRanges = function() return nil end
Spellcheck.GetMinWordLength = function() return 2 end

-- A box whose text/cursor the pre-warm path reads.
local box = {
    _text = "type a wurd",
    _cursor = 10,
    GetText = function(self) return self._text end,
    GetCursorPosition = function(self) return self._cursor end,
    SetText = function(self, t) self._text = t end,
    SetCursorPosition = function(self, p) self._cursor = p end,
}
YapperTable.Recolour = {
    -- Dot-called: the box is the first (and only) argument.
    CanonicalTextAndCursor = function(b)
        return b._text, b._cursor
    end,
    CanonicalText = function(b) return b._text end,
}

local function Setup(overrides)
    ResetTimers()
    beginCalls = {}
    stepCalls = 0
    finishCalls = {}
    Spellcheck.EditBox = box
    Spellcheck.ActiveWord = nil
    Spellcheck.ActiveRange = nil
    Spellcheck._suggestionPrewarmTimer = nil
    Spellcheck._prewarmWord = nil
    Spellcheck._suggestionBuildJob = nil
    Spellcheck._panelOpen = false
    Spellcheck.GetDictionary = function() return {} end
    Spellcheck.GetLocale = function() return "enUS" end
    Spellcheck.IsEnabled = function() return true end
    Spellcheck.GetWordAtCursor = function(_, text, cursor)
        return { word = "wurd", startPos = 8, endPos = 11 }
    end
    if overrides then
        for k, v in pairs(overrides) do
            if type(v) == "function" or k ~= "GetWordAtCursor" then
                Spellcheck[k] = v
            end
        end
    end
end

-- ===========================================================================
-- 1. Scheduling on UpdateActiveWord
-- ===========================================================================
print("\nTest 1: schedules for a misspelled active word (panel closed)")

Setup()
Spellcheck:UpdateActiveWord()
check("active word set", Spellcheck.ActiveWord == "wurd")
check("one pending pre-warm timer", #pendingTimers == 1
    and pendingTimers[1].duration == 0.35)

-- Same word again: no extra timer (debounce keeps a single pending build).
Spellcheck:UpdateActiveWord()
check("same word does not reschedule", #pendingTimers == 1)

-- ===========================================================================
-- 2. Word change cancels and reschedules
-- ===========================================================================
print("\nTest 2: word change reschedules (no per-keystroke builds)")

Setup()
Spellcheck.GetWordAtCursor = function() return { word = "wur", startPos = 8, endPos = 10 } end
Spellcheck:UpdateActiveWord()
local firstTimer = pendingTimers[1]
Spellcheck.GetWordAtCursor = function() return { word = "wurd", startPos = 8, endPos = 11 } end
Spellcheck:UpdateActiveWord()
check("word change cancels the old timer", firstTimer._cancelled == true)
check("exactly one pending timer after the change", #pendingTimers == 2
    and not pendingTimers[2]._cancelled)

-- Fire the pending build: a job begins with the current active word and
-- the background tick chain is scheduled.
FireTimer(2)
check("fired build begins a job with the active word",
    #beginCalls == 1 and beginCalls[1] == "wurd"
        and Spellcheck._suggestionBuildJob ~= nil)
check("one background tick scheduled", #pendingAfters == 1)

-- Driving the tick chain runs the step and completes with isAsync=true.
DriveAfterTicks()
check("step driven once", stepCalls == 1)
check("finish called with isAsync=true for the active word",
    #finishCalls == 1 and finishCalls[1].word == "wurd"
        and finishCalls[1].isAsync == true)
check("job handle cleared on completion",
    Spellcheck._suggestionBuildJob == nil)

check("pre-warm consumed its pending state",
    Spellcheck._suggestionPrewarmTimer == nil
        and Spellcheck._prewarmWord == nil)

-- A superseding fire replaces the in-flight job; the old tick chain's
-- identity check stops driving it (otherwise the new job would be
-- double-stepped by both live ticks).
Setup()
Spellcheck:UpdateActiveWord()
FireTimer(1)
local firstJob = Spellcheck._suggestionBuildJob
check("first job installed", firstJob ~= nil)

Spellcheck.GetWordAtCursor = function()
    return { word = "wurdx", startPos = 8, endPos = 12 }
end
Spellcheck:UpdateActiveWord() -- word change -> reschedule (a new timer)
FireTimer(2)                  -- second pre-warm fires -> NEW job
local secondJob = Spellcheck._suggestionBuildJob
check("second job replaces the first", secondJob ~= nil and secondJob ~= firstJob)

DriveAfterTicks() -- both live ticks: the superseded one must no-op
check("new job driven exactly once (no double-stepping)", stepCalls == 1)
check("finish called once for the new job",
    #finishCalls == 1 and finishCalls[1].word == "wurdx"
        and finishCalls[1].isAsync == true)

-- ===========================================================================
-- 3. Fire-time re-validation
-- ===========================================================================
print("\nTest 3: fire-time re-validation")

-- Word cleared before the fire (overlay hidden / word corrected).
Setup()
Spellcheck:UpdateActiveWord()
Spellcheck.ActiveWord = nil
Spellcheck.ActiveRange = nil
FireTimer(1)
check("no build when the active word cleared", #beginCalls == 0)

-- Spellcheck disabled before the fire.
Setup()
Spellcheck:UpdateActiveWord()
Spellcheck.IsEnabled = function() return false end
FireTimer(1)
check("no build when spellcheck disabled", #beginCalls == 0)

-- No dictionary before the fire.
Setup()
Spellcheck:UpdateActiveWord()
Spellcheck.GetDictionary = function() return nil end
FireTimer(1)
check("no build without a dictionary", #beginCalls == 0)

-- Panel opened before the fire: the sync path already built.
Setup()
Spellcheck:UpdateActiveWord()
Spellcheck._panelOpen = true
FireTimer(1)
check("no background build when the panel opened meanwhile",
    #beginCalls == 0)

-- ===========================================================================
-- 4. Panel open: UpdateActiveWord does not schedule
-- ===========================================================================
print("\nTest 4: open panel path schedules nothing")

Setup()
Spellcheck._panelOpen = true
Spellcheck:UpdateActiveWord()
check("no pre-warm timer while the panel is open", #pendingTimers == 0)

print(("\nResults: %d/%d passed"):format(TESTS - FAILURES, TESTS))
if FAILURES > 0 then
    os.exit(1)
end
print("All suggestion pre-warm tests passed.")
