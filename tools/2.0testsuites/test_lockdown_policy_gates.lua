#!/usr/bin/env lua
-- ---------------------------------------------------------------------------
-- test_lockdown_policy_gates.lua  —  LockdownPolicy verdict & regime gates
-- Run from the repo root:  lua tools/2.0testsuites/test_lockdown_policy_gates.lua
-- ---------------------------------------------------------------------------
-- Loads the REAL Src/Utils.lua and Src/Policies/LockdownPolicy.lua and
-- exercises the lockdown decision layers:
--
--   1. IsChatMessagingLockdown is a live, unmemoised read of
--      C_ChatInfo.InChatMessagingLockdown (the authoritative send-time
--      verdict; the test suite toggles the global between calls and
--      asserts fresh reads).
--   2. IsChatLockdown still covers the Chat restriction type plus the
--      messaging state (regression guard).
--   3. IsAnyAddOnRestrictionExceptCombatActive skips the 12.x Combat type:
--      Combat-only enforcement must NOT read as a handback regime, because
--      chat stays fully usable during plain fights.
--   4. The restriction memos invalidate on ADDON_RESTRICTION_STATE_CHANGED
--      and expire with their TTL.
--   5. Utils:IsChatHandbackRegime truth table (messaging lockdown or any
--      non-Combat restriction).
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

_G.date = os.date

local mockNow = 1000
_G.GetTime = function() return mockNow end

-- Controllable restriction table: [typeName] = active
local restrictionActive = {}
local messagingLocked = false

_G.Enum = {
    AddOnRestrictionType = {
        Combat        = 0,
        Encounter     = 1,
        ChallengeMode = 2,
        PvPMatch      = 3,
        Map           = 4,
        Chat          = 5,
    },
    AddOnRestrictionState = {
        Activating = 0,
        Active     = 1,
        Inactive   = 2,
    },
}

_G.C_RestrictedActions = {
    IsAddOnRestrictionActive = function(restrictionType)
        for name, value in pairs(_G.Enum.AddOnRestrictionType) do
            if value == restrictionType then
                return restrictionActive[name] == true
            end
        end
        return false
    end,
}

_G.C_ChatInfo = {
    InChatMessagingLockdown = function() return messagingLocked end,
}

-- The policy registers a watcher frame on first memoised read; capture it
-- so tests can fire the invalidation event.
local createdFrames = {}
_G.CreateFrame = function()
    local frame = { events = {} }
    function frame:SetScript(_, script) frame.onEvent = script end
    function frame:RegisterEvent(event) frame.events[event] = true end
    createdFrames[#createdFrames + 1] = frame
    return frame
end

local function FireRestrictionEvent()
    -- The watcher is created lazily on the first memoised read.
    Policy:IsAnyAddOnRestrictionActive()
    for _, frame in ipairs(createdFrames) do
        if frame.onEvent and frame.events.ADDON_RESTRICTION_STATE_CHANGED then
            frame.onEvent()
        end
    end
end

-- ===========================================================================
-- Build YapperTable and load the real modules
-- ===========================================================================

local YapperTable = {}
YapperTable.Config = { System = { DEBUG = false } }

local function loadModule(path)
    local loader, err = loadfile(path)
    if not loader then
        print("FATAL: cannot load " .. path .. ": " .. tostring(err))
        os.exit(1)
    end
    loader("Yapper", YapperTable)
end

loadModule("Src/Utils.lua")
YapperTable.Utils.Print = function() end
YapperTable.Utils.DebugPrint = function() end
YapperTable.Utils.VerbosePrint = function() end

loadModule("Src/Policies/LockdownPolicy.lua")

local Utils = YapperTable.Utils
local Policy = YapperTable.LockdownPolicy

local function ClearRestrictions()
    for name in pairs(restrictionActive) do restrictionActive[name] = nil end
    messagingLocked = false
    -- Expire both memos so each test starts from a fresh read.
    mockNow = mockNow + 1
end

-- Expire the memos after flipping restriction state without a full reset.
local function ExpireMemos()
    mockNow = mockNow + 1
end

local function FireRestrictionEvent()
    -- The watcher is created lazily on the first memoised read.
    Policy:IsAnyAddOnRestrictionActive()
    for _, frame in ipairs(createdFrames) do
        if frame.onEvent and frame.events.ADDON_RESTRICTION_STATE_CHANGED then
            frame.onEvent()
        end
    end
end

-- ===========================================================================
-- 1. IsChatMessagingLockdown is a live read
-- ===========================================================================
print("\nTest 1: IsChatMessagingLockdown is a live, unmemoised read")

ClearRestrictions()
check("messaging unlocked reads false", Policy:IsChatMessagingLockdown() == false)
messagingLocked = true
check("messaging locked reads true on the next call", Policy:IsChatMessagingLockdown() == true)
messagingLocked = false
check("messaging unlocked again reads false immediately", Policy:IsChatMessagingLockdown() == false)

check("Utils wrapper routes to the policy", Utils:IsChatMessagingLockdown() == false)
messagingLocked = true
check("Utils wrapper tracks the live switch", Utils:IsChatMessagingLockdown() == true)
messagingLocked = false

-- ===========================================================================
-- 2. IsChatLockdown covers Chat type + messaging
-- ===========================================================================
print("\nTest 2: IsChatLockdown regression guard")

ClearRestrictions()
check("clean state reads false", Policy:IsChatLockdown() == false)

restrictionActive.Chat = true
check("Chat restriction active reads true", Policy:IsChatLockdown() == true)
restrictionActive.Chat = nil

messagingLocked = true
check("messaging lockdown reads true", Policy:IsChatLockdown() == true)
messagingLocked = false

-- ===========================================================================
-- 3. ExceptCombat skips the Combat type
-- ===========================================================================
print("\nTest 3: IsAnyAddOnRestrictionExceptCombatActive skips Combat")

ClearRestrictions()
check("clean state reads false", Policy:IsAnyAddOnRestrictionExceptCombatActive() == false)

-- Combat-only enforcement: plain fight on a 12.x client. Chat stays usable,
-- so this must NOT read as a handback regime.
restrictionActive.Combat = true
check("Combat-only enforcement reads false", Policy:IsAnyAddOnRestrictionExceptCombatActive() == false)
check("broad any-restriction still reads Combat", Policy:IsAnyAddOnRestrictionActive() == true)

-- Any other type reads true.
restrictionActive.Combat = nil
restrictionActive.Map = true
ExpireMemos()
check("Map restriction reads true", Policy:IsAnyAddOnRestrictionExceptCombatActive() == true)
restrictionActive.Map = nil
ExpireMemos()

restrictionActive.Encounter = true
check("Encounter restriction reads true", Policy:IsAnyAddOnRestrictionExceptCombatActive() == true)
restrictionActive.Encounter = nil
ExpireMemos()

restrictionActive.Chat = true
check("Chat restriction reads true", Policy:IsAnyAddOnRestrictionExceptCombatActive() == true)
restrictionActive.Chat = nil
ExpireMemos()

-- Combat combined with another type still reads true.
restrictionActive.Combat = true
restrictionActive.ChallengeMode = true
check("Combat + ChallengeMode reads true", Policy:IsAnyAddOnRestrictionExceptCombatActive() == true)
restrictionActive.Combat = nil
restrictionActive.ChallengeMode = nil
ExpireMemos()

check("Utils wrapper routes to the policy", Utils:IsAnyAddOnRestrictionExceptCombat() == false)
restrictionActive.Map = true
ExpireMemos()
check("Utils wrapper tracks the live switch", Utils:IsAnyAddOnRestrictionExceptCombat() == true)
restrictionActive.Map = nil

-- ===========================================================================
-- 4. Memo TTL + event invalidation
-- ===========================================================================
print("\nTest 4: restriction memos invalidate on the restriction event")

ClearRestrictions()
Policy:IsAnyAddOnRestrictionActive()
Policy:IsAnyAddOnRestrictionExceptCombatActive()

-- Flip state without advancing the clock: only an event invalidation (or
-- TTL expiry) can make the next read see it.
restrictionActive.Map = true
check("memoised any-restriction read is stale within the TTL",
    Policy:IsAnyAddOnRestrictionActive() == false)
check("memoised handback read is stale within the TTL",
    Policy:IsAnyAddOnRestrictionExceptCombatActive() == false)

-- TTL expiry self-heals both memos.
mockNow = mockNow + 1
check("any-restriction memo expires with the TTL",
    Policy:IsAnyAddOnRestrictionActive() == true)
check("handback memo expires with the TTL",
    Policy:IsAnyAddOnRestrictionExceptCombatActive() == true)
restrictionActive.Map = nil

-- Event invalidation: the ADDON_RESTRICTION_STATE_CHANGED watcher nils
-- both memos without a TTL wait.
ClearRestrictions()
Policy:IsAnyAddOnRestrictionActive()
Policy:IsAnyAddOnRestrictionExceptCombatActive()
restrictionActive.PvPMatch = true
FireRestrictionEvent()
check("event invalidates the any-restriction memo",
    Policy:IsAnyAddOnRestrictionActive() == true)
check("event invalidates the handback memo",
    Policy:IsAnyAddOnRestrictionExceptCombatActive() == true)
restrictionActive.PvPMatch = nil

-- ===========================================================================
-- 5. IsChatHandbackRegime truth table
-- ===========================================================================
print("\nTest 5: Utils:IsChatHandbackRegime truth table")

ClearRestrictions()
check("clean state: no handback", Utils:IsChatHandbackRegime() == false)

messagingLocked = true
check("messaging lockdown: handback", Utils:IsChatHandbackRegime() == true)
messagingLocked = false

restrictionActive.Chat = true
check("Chat restriction: handback", Utils:IsChatHandbackRegime() == true)
restrictionActive.Chat = nil
ExpireMemos()

restrictionActive.Map = true
check("Map restriction: handback", Utils:IsChatHandbackRegime() == true)
restrictionActive.Map = nil
ExpireMemos()

restrictionActive.Combat = true
check("Combat-only: no handback (chat usable in plain fights)",
    Utils:IsChatHandbackRegime() == false)
restrictionActive.Combat = nil

-- ===========================================================================
-- 6. IsAddOnRestrictionActive fail-closed behaviour
-- ===========================================================================
print("\nTest 6: single-type probe fail-closed")

ClearRestrictions()
check("nil type reads false", Policy:IsAddOnRestrictionActive(nil) == false)
check("unknown type reads false", Policy:IsAddOnRestrictionActive(999) == false)

-- ===========================================================================
-- 7. DescribeLockdown / DebugLockdownSnapshot diagnostics
-- ===========================================================================
print("\nTest 7: lockdown belief snapshot")

ClearRestrictions()
local snapshot = Policy:DescribeLockdown()
check("snapshot names the messaging verdict",
    snapshot:find("InChatMessagingLockdown=false", 1, true) ~= nil)
check("snapshot names every restriction type",
    snapshot:find("Combat=false", 1, true) ~= nil
        and snapshot:find("Chat=false", 1, true) ~= nil
        and snapshot:find("Map=false", 1, true) ~= nil)

restrictionActive.Map = true
messagingLocked = true
snapshot = Policy:DescribeLockdown()
check("snapshot reflects live switches",
    snapshot:find("InChatMessagingLockdown=true", 1, true) ~= nil
        and snapshot:find("Map=true", 1, true) ~= nil)
ClearRestrictions()

-- Utils wrapper: "" while DEBUG is off (hot decision points call it
-- unconditionally), the snapshot while DEBUG is on.
YapperTable.Config.System.DEBUG = false
check("snapshot wrapper is empty while DEBUG is off",
    Utils:DebugLockdownSnapshot() == "")
YapperTable.Config.System.DEBUG = true
check("snapshot wrapper returns the live picture while DEBUG is on",
    Utils:DebugLockdownSnapshot():find("InChatMessagingLockdown=", 1, true) ~= nil)
YapperTable.Config.System.DEBUG = false

print(("\nResults: %d/%d passed"):format(TESTS - FAILURES, TESTS))
if FAILURES > 0 then
    os.exit(1)
end
print("All lockdown policy gate tests passed.")
