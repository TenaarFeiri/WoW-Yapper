--[[
    Policies/LockdownPolicy.lua
    Central policy object for lockdown and permission checks.
    Passive module: declares policy methods only; performs no startup work.
]]

local _, YapperTable = ...

local LockdownPolicy = {}
YapperTable.LockdownPolicy = LockdownPolicy

-- ---------------------------------------------------------------------------
-- Addon restriction API (WoW 12.x: C_RestrictedActions / Enum.AddOnRestriction*)
-- ---------------------------------------------------------------------------

-- Static capability probe: the C_RestrictedActions surface exists or not at
-- load time and never changes, but the check ran ~13k times per combat
-- engagement through the gate chains. Probe once, cache the answer.
local hasAddOnRestrictionAPI = nil

--- True when the client exposes the C_RestrictedActions surface.
--- @return boolean
function LockdownPolicy:HasAddOnRestrictionAPI()
    if hasAddOnRestrictionAPI ~= nil then return hasAddOnRestrictionAPI end
    hasAddOnRestrictionAPI = type(C_RestrictedActions) == "table"
        and type(C_RestrictedActions.IsAddOnRestrictionActive) == "function"
        and type(Enum.AddOnRestrictionType) == "table"
    return hasAddOnRestrictionAPI
end

--- Returns true when a single Enum.AddOnRestrictionType is enforced.
--- @param restrictionType number|nil
--- @return boolean
function LockdownPolicy:IsAddOnRestrictionActive(restrictionType)
    if not self:HasAddOnRestrictionAPI() or restrictionType == nil then
        return false
    end
    local ok, active = pcall(C_RestrictedActions.IsAddOnRestrictionActive, restrictionType)
    return ok and active == true
end

-- The restriction set only changes when the client dispatches
-- ADDON_RESTRICTION_STATE_CHANGED, so the any-restriction answers are
-- memoised and invalidated on that event. The memos carry a short TTL
-- because event invalidation alone cannot cover one window: the Activating
-- dispatch precedes enforcement, so a read at that moment can still see
-- "clean" and cache it; the TTL self-heals once enforcement lands. The
-- per-value IsSecret gates make that brief window safe regardless.
local RESTRICTION_MEMO_TTL_SEC = 0.1
local anyRestrictionMemo = nil -- { value, at }
local anyHandbackMemo = nil    -- { value, at } (non-Combat types only)
local restrictionWatcher = nil

local function EnsureRestrictionWatcher()
    if restrictionWatcher then return end
    restrictionWatcher = CreateFrame("Frame")
    restrictionWatcher:SetScript("OnEvent", function()
        anyRestrictionMemo = nil
        anyHandbackMemo = nil
    end)
    restrictionWatcher:RegisterEvent("ADDON_RESTRICTION_STATE_CHANGED")
end

--- Returns true while ANY addon restriction type is enforced. Non-chat
--- restrictions leave messaging usable but poison Blizzard-produced data
--- (unit names, etc.) with secret values, so tainted calls into Blizzard
--- handlers -- forwarded slash commands, unit-menu clicks -- error on secret
--- comparisons inside Blizzard code.
--- @return boolean
function LockdownPolicy:IsAnyAddOnRestrictionActive()
    local memo = anyRestrictionMemo
    if memo and (GetTime() - memo.at) < RESTRICTION_MEMO_TTL_SEC then
        return memo.value
    end
    local value = false
    if self:HasAddOnRestrictionAPI() then
        EnsureRestrictionWatcher()
        for _, restrictionType in pairs(Enum.AddOnRestrictionType) do
            if self:IsAddOnRestrictionActive(restrictionType) then
                value = true
                break
            end
        end
    end
    anyRestrictionMemo = { value = value, at = GetTime() }
    return value
end

--- True while any addon restriction type OTHER than Combat is enforced.
--- The Combat type is active during plain open-world combat on 12.x
--- clients, where chat stays fully usable; handback decisions (keybind
--- suppression, slash-command drafting) gate on this so a fight does not
--- dead-key Yapper for the whole engagement.
--- @return boolean
function LockdownPolicy:IsAnyAddOnRestrictionExceptCombatActive()
    local memo = anyHandbackMemo
    if memo and (GetTime() - memo.at) < RESTRICTION_MEMO_TTL_SEC then
        return memo.value
    end
    local value = false
    if self:HasAddOnRestrictionAPI() then
        EnsureRestrictionWatcher()
        local combatType = Enum.AddOnRestrictionType.Combat
        for _, restrictionType in pairs(Enum.AddOnRestrictionType) do
            if restrictionType ~= combatType
                and self:IsAddOnRestrictionActive(restrictionType) then
                value = true
                break
            end
        end
    end
    anyHandbackMemo = { value = value, at = GetTime() }
    return value
end

-- Returns true if chat messaging security restrictions are active.
function LockdownPolicy:IsChatLockdown()
    -- The Chat restriction type is authoritative on clients with
    -- C_RestrictedActions; InChatMessagingLockdown covers older clients.
    local chatType = Enum.AddOnRestrictionType
        and Enum.AddOnRestrictionType.Chat
    if self:IsAddOnRestrictionActive(chatType) then
        return true
    end
    return C_ChatInfo.InChatMessagingLockdown() == true
end

--- Authoritative send-time verdict: is chat messaging itself locked down
--- right now? Draft and handoff decisions verify this directly. The FSM's
--- armed/enforced flags and the memoised regime probes can transiently
--- disagree with the live state, and drafting a compose session on such a
--- transient is the "Draft saved with no combat happening" bug. Live read
--- by contract: never memoised.
--- @return boolean
function LockdownPolicy:IsChatMessagingLockdown()
    return C_ChatInfo.InChatMessagingLockdown() == true
end

--- One-line diagnostic of every signal feeding the lockdown belief: the
--- messaging verdict plus each restriction type's live state. Consumers are
--- DEBUG-gated decision points (draft gates, keybind dead-key, Show refuse)
--- so a reproduction logs WHICH signal flipped instead of a bare "lockdown"
--- claim. Live reads throughout; never memoised.
--- @return string
function LockdownPolicy:DescribeLockdown()
    local parts = {}
    local function add(label, value)
        parts[#parts + 1] = label .. "=" .. tostring(value == true)
    end
    add("InChatMessagingLockdown", C_ChatInfo.InChatMessagingLockdown())
    if self:HasAddOnRestrictionAPI() then
        for name, restrictionType in pairs(Enum.AddOnRestrictionType) do
            add(name, self:IsAddOnRestrictionActive(restrictionType))
        end
    else
        parts[#parts + 1] = "C_RestrictedActions=absent"
    end
    return table.concat(parts, " ")
end

-- Returns true if protected-frame combat restrictions are active.
function LockdownPolicy:IsCombatLockdown()
    return InCombatLockdown() == true
end

-- Returns true when either chat or combat lockdown is active.
function LockdownPolicy:IsChatOrCombatLockdown()
    return self:IsChatLockdown() or self:IsCombatLockdown()
end

-- Non-secure slash command keys whose Blizzard handlers invoke protected
-- APIs (frame toggles, unit interaction, etc.). They are absent from
-- Blizzard's secure command registry but still trip "Interface action
-- blocked" when dispatched from tainted code during combat lockdown.
local PROTECTED_COMMAND_KEYS = {
    "MACRO",         -- /m, /macro -> ShowMacroFrame -> ShowUIPanel
    "ACHIEVEMENTUI", -- /achieve, /achievements -> ToggleAchievementFrame -> ShowUIPanel
    "RAIDFINDER",    -- /lfr, /df -> PVEFrame_ToggleFrame -> ShowUIPanel
}

local ALWAYS_FORBIDDEN_COMMAND_KEYS = {
    "TARGET",
    "TARGET_EXACT",
    "TARGET_NEAREST_ENEMY",
    "TARGET_NEAREST_ENEMY_PLAYER",
    "TARGET_NEAREST_FRIEND",
    "TARGET_NEAREST_FRIEND_PLAYER",
    "TARGET_NEAREST_PARTY",
    "TARGET_NEAREST_RAID",
    "CLEARTARGET",
    "TARGET_LAST_TARGET",
    "TARGET_LAST_ENEMY",
    "TARGET_LAST_FRIEND",
    "ASSIST",
    "FOCUS",
    "CLEARFOCUS",
}

local ALWAYS_FORBIDDEN_COMMANDS = {
    ["/TARGET"] = true,
    ["/TAR"] = true,
    ["/TARGETEXACT"] = true,
    ["/CLEARTARGET"] = true,
    ["/ASSIST"] = true,
    ["/FOCUS"] = true,
    ["/CLEARFOCUS"] = true,
}

-- Slash commands Yapper emulates locally instead of forwarding to
-- Blizzard's dispatcher. Blizzard's handlers for these persist user-derived
-- text into chat-frame state that later event dispatches read back; a write
-- made under our tainted execution re-taints every dispatch that touches it
-- and trips secret-value compares under addon restrictions.
local EMULATED_COMMAND_KEYS = {
    "JOIN", -- /join, /channel, /chan -- emulated via JoinPermanentChannel so the
            -- handler's channelList/zoneChannelList write never runs
}

local function MatchesCommandAlias(command, keys)
    local upper = command:upper()
    for _, key in ipairs(keys) do
        local i = 1
        local alias = _G["SLASH_" .. key .. i]
        while alias do
            if type(alias) == "string" and alias:upper() == upper then
                return true
            end
            i = i + 1
            alias = _G["SLASH_" .. key .. i]
        end
    end
    return false
end

--- Returns true when a slash command token (e.g. "/m") resolves to an action
--- that insecure code cannot run during combat lockdown.
--- @param command string  Slash command including the leading slash.
--- @return boolean
function LockdownPolicy:IsProtectedSlashCommand(command)
    if type(command) ~= "string" or command == "" then return false end

    -- Blizzard's secure command registry (/cast, /target, /click, ...).
    if IsSecureCmd(command) then
        return true
    end

    -- Non-secure commands that still call protected APIs. Aliases are read
    -- from the SLASH_<key>i globals so localised clients resolve too.
    return MatchesCommandAlias(command, PROTECTED_COMMAND_KEYS)
end

--- Returns true when Blizzard's slash handler always reports its protected
--- action as an addon-forbidden call, even outside combat lockdown.
--- @param command string  Slash command including the leading slash.
--- @return boolean
function LockdownPolicy:IsAlwaysForbiddenSlashCommand(command)
    if type(command) ~= "string" or command == "" then return false end
    local upper = command:upper()
    return ALWAYS_FORBIDDEN_COMMANDS[upper]
        or MatchesCommandAlias(command, ALWAYS_FORBIDDEN_COMMAND_KEYS)
end

--- Returns true for slash commands Yapper emulates locally rather than
--- forwarding through Blizzard's SendText dispatch, because the Blizzard
--- handler would write tainted values into persistent chat-frame state.
--- @param command string  Slash command including the leading slash.
--- @return boolean
function LockdownPolicy:IsEmulatedSlashCommand(command)
    if type(command) ~= "string" or command == "" then return false end
    return MatchesCommandAlias(command, EMULATED_COMMAND_KEYS)
end
