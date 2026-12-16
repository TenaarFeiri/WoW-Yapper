#!/usr/bin/env lua
-- ---------------------------------------------------------------------------
-- test_spellcheck_verdict_memo.lua
-- Run from the repo root:  lua tools/2.0testsuites/test_spellcheck_verdict_memo.lua
-- ---------------------------------------------------------------------------
-- Regression test: the IsWordCorrect verdict memo collapses the per-keystroke
-- repeat chain (the scan window re-asks unchanged neighbour words) without
-- changing any verdict. The memo must:
--   1. serve identical verdicts, including the affix (true, true) pair;
--   2. hit on repeated words (IsWordCorrectUncached called once per word);
--   3. invalidate on user-dictionary mutation (TouchUserDict epoch);
--   4. invalidate on the session name registry epoch (Names.Add/Clear);
--   5. invalidate on dictionary/engine lifecycle (_verdictEpoch bumps);
--   6. invalidate on a locale change;
--   7. stay bounded (reset past the cap, verdicts still correct).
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
    After = function() end,
}
_G.YapperAPI = {
    CheckWord = function() return false end,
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

-- Controlled collaborators: the unit under test is the memo wrapper and its
-- invalidation wiring, not the dictionary maths.
local addedSet, ignoredSet = {}, {}
local blockedWords = {}
local namesKnown = {}
local namesEpoch = 0

Spellcheck.GetDictionary = function()
    return { set = { hello = true, world = true } }
end
Spellcheck.GetLocale = function() return Spellcheck._testLocale or "enUS" end
Spellcheck.GetActiveEngine = function()
    return {
        NormaliseWord = function(w) return (w or ""):lower() end,
        StripAffixes = function(_, w)
            if w:sub(-1) == "s" and #w > 1 then return w:sub(1, -2) end
            return nil
        end,
    }
end
Spellcheck.GetUserSets = function()
    return addedSet, ignoredSet
end
Spellcheck.IsWordBlocked = function(_, w)
    return blockedWords[w] == true
end
YapperTable.Names = {
    epoch = namesEpoch,
    IsName = function(_, token) return namesKnown[token] == true end,
}

-- Count the uncached computations.
local uncachedCalls = 0
local realUncached = Spellcheck.IsWordCorrectUncached
Spellcheck.IsWordCorrectUncached = function(self, word)
    uncachedCalls = uncachedCalls + 1
    return realUncached(self, word)
end

local function Reset()
    addedSet, ignoredSet = {}, {}
    blockedWords = {}
    namesKnown = {}
    namesEpoch = 0
    YapperTable.Names.epoch = 0
    Spellcheck._testLocale = nil
    Spellcheck._verdictEpoch = nil
    Spellcheck._wordVerdictMemo = nil
    uncachedCalls = 0
end

-- ===========================================================================
-- 1. Verdicts identical + memo hits
-- ===========================================================================
print("\nTest 1: verdicts identical, repeats hit the memo")

Reset()
check("dictionary word is correct", Spellcheck:IsWordCorrect("hello") == true)
check("unknown word is incorrect", Spellcheck:IsWordCorrect("wurd") == false)
check("two uncached computations so far", uncachedCalls == 2)

check("repeat 'hello' hits the memo",
    Spellcheck:IsWordCorrect("hello") == true and uncachedCalls == 2)
check("repeat 'wurd' hits the memo",
    Spellcheck:IsWordCorrect("wurd") == false and uncachedCalls == 2)

-- Affix verdict: "hellos" strips to "hello" (in dict, unblocked) -> (true, true)
local correct, isAffix = Spellcheck:IsWordCorrect("hellos")
check("affix verdict is (true, true)", correct == true and isAffix == true)
uncachedCalls = 0
local c2, a2 = Spellcheck:IsWordCorrect("hellos")
check("affix verdict memo-hit preserves the pair",
    uncachedCalls == 0 and c2 == true and a2 == true)

-- ===========================================================================
-- 2. User-dictionary mutation invalidates (TouchUserDict epoch)
-- ===========================================================================
print("\nTest 2: TouchUserDict invalidates the memo")

Reset()
check("unknown word starts incorrect", Spellcheck:IsWordCorrect("wurd") == false)
addedSet["wurd"] = true
local epochBefore = Spellcheck._verdictEpoch
Spellcheck:TouchUserDict({})
check("TouchUserDict bumps the verdict epoch",
    Spellcheck._verdictEpoch == (epochBefore or 0) + 1)
check("word re-evaluated after user-dict mutation",
    Spellcheck:IsWordCorrect("wurd") == true and uncachedCalls == 2)

-- Ignore semantics: an ignored word is never flagged (still correct), but
-- the mutation must still invalidate — demonstrated via the blocklist path,
-- which IsWordBlocked consults from the same user-dict sets.
addedSet["wurd"] = nil
ignoredSet["hello"] = true
Spellcheck:TouchUserDict({})
check("ignored word is never flagged (semantics unchanged)",
    Spellcheck:IsWordCorrect("hello") == true)
blockedWords["hello"] = true
ignoredSet["hello"] = nil  -- the user-override check fires before the blocklist
Spellcheck:TouchUserDict({})
check("user-blocked dictionary word becomes incorrect",
    Spellcheck:IsWordCorrect("hello") == false)

-- ===========================================================================
-- 3. Name-registry epoch invalidates
-- ===========================================================================
print("\nTest 3: Names epoch invalidates the memo")

Reset()
check("non-name word incorrect", Spellcheck:IsWordCorrect("wurd") == false)
namesKnown["wurd"] = true
namesEpoch = namesEpoch + 1
YapperTable.Names.epoch = namesEpoch
check("learned name becomes vocabulary",
    Spellcheck:IsWordCorrect("wurd") == true and uncachedCalls == 2)

-- ===========================================================================
-- 4. Dictionary / engine lifecycle invalidates
-- ===========================================================================
print("\nTest 4: _verdictEpoch lifecycle bumps invalidate")

Reset()
check("word starts incorrect", Spellcheck:IsWordCorrect("wurd") == false)
-- Simulate a dictionary registration / engine change epoch bump.
Spellcheck._verdictEpoch = (Spellcheck._verdictEpoch or 0) + 1
blockedWords = {}  -- engine semantics changed: nothing blocked now
check("word re-evaluated after the lifecycle bump",
    Spellcheck:IsWordCorrect("wurd") == false and uncachedCalls == 2)

-- A blocked dictionary word flips to incorrect via the blocklist path.
check("dictionary word starts correct", Spellcheck:IsWordCorrect("hello") == true)
blockedWords["hello"] = true
Spellcheck._verdictEpoch = Spellcheck._verdictEpoch + 1
check("blocked dictionary word becomes incorrect",
    Spellcheck:IsWordCorrect("hello") == false)

-- ===========================================================================
-- 5. Locale change invalidates
-- ===========================================================================
print("\nTest 5: locale change invalidates the memo")

Reset()
Spellcheck:IsWordCorrect("hello")
Spellcheck._testLocale = "enGB"
check("locale change recomputes",
    Spellcheck:IsWordCorrect("hello") == true and uncachedCalls == 2)

-- ===========================================================================
-- 6. Memo stays bounded
-- ===========================================================================
print("\nTest 6: memo bound")

Reset()
for i = 1, 2100 do
    Spellcheck:IsWordCorrect("w" .. i)
end
local memo = Spellcheck._wordVerdictMemo
check("memo reset past the cap", memo.n <= 2048)
check("verdicts still correct after the reset",
    Spellcheck:IsWordCorrect("w1") == false and Spellcheck:IsWordCorrect("hello") == true)

-- Empty/nil words never cache.
check("empty word is false", Spellcheck:IsWordCorrect("") == false)

print(("\nResults: %d/%d passed"):format(TESTS - FAILURES, TESTS))
if FAILURES > 0 then
    os.exit(1)
end
print("All verdict memo tests passed.")
