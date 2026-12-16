--[[
    Names.lua
    Session-only registry of player names observed in-world. Feeds the
    spellcheck pipeline so character names count as known vocabulary:
    never flagged, never autocorrected, and offered to autocomplete.

    Safety model -- fail-closed everywhere:
      * Every ingress passes Utils:IsSecret; secret values are never
        stored, compared, concatenated, or persisted.
      * Nothing is collected while combat is active (InCombatLockdown) --
        combat halts all harvesting, including sources that would still
        return data.
      * Nothing is collected while ANY addon restriction type is
        enforced; restricted contexts can hand back secret strings even
        from APIs that are safe at other times.
      * Entering a restricted state purges the buffer; it rebuilds from
        fresh sweeps once clear.
      * Memory only: a fixed-size ring that is never written to
        SavedVariables.
]]

local _, YapperTable = ...

local Names = {}
YapperTable.Names = Names

local string_lower  = string.lower
local string_gmatch = string.gmatch
local math_min      = math.min
local ipairs        = ipairs
local pcall         = pcall
local type          = type

-- Ring capacity: comfortably covers a large guild, friends, raid, and
-- city traffic. Oldest entries evict first.
local CAPACITY = 512

-- Guild harvest scaling: GUILD_ROSTER_UPDATE fires for presence churn
-- (online/offline) that never changes the member list, so a full re-harvest
-- of a roster-heavy guild per update dominated Yapper's self time on RP
-- realms. The count gate skips unchanged rosters (a slow periodic refresh is
-- the safety net for same-count changes), and large rosters are harvested in
-- per-frame chunks so no single frame -- the combat-exit flush lands on the
-- regen frame -- carries the whole list.
local GUILD_REFRESH_SECONDS = 300
local GUILD_HARVEST_CHUNK   = 40

Names._set                 = {}     -- canonical lowercase key -> true
Names._order               = {}     -- FIFO eviction order
Names.epoch                = 0      -- bumped on every registry mutation; the
                                    -- spellcheck verdict memo keys on this
Names._pendingSweep        = false  -- a sweep was requested while unsafe
Names._retryScheduled      = false  -- a deferred-sweep retry is queued
Names._dirtySources        = {}     -- debounced source-specific sweeps
Names._dirtySweepScheduled = false  -- a dirty-source sweep timer is queued
Names._spellcheckAvailable = nil    -- last observed Spellcheck.Enabled state
Names._lastGuildCount      = nil    -- membership count at the last guild harvest
Names._lastGuildHarvestAt  = nil    -- GetTime() of the last guild harvest
Names._guildHarvest        = nil    -- in-flight chunked guild harvest job

-- ---------------------------------------------------------------------------
-- Gates
-- ---------------------------------------------------------------------------

--- Harvest gate: false while combat is active or ANY addon restriction
--- type is enforced. Combat is an absolute stop -- never harvest during
--- combat, including "safe" combat where APIs still return data.
local function CanHarvest()
    local pol = YapperTable.LockdownPolicy
    if pol and type(pol.IsCombatLockdown) == "function" then
        if pol:IsCombatLockdown() then return false end
    elseif InCombatLockdown() then
        return false
    end
    if pol and type(pol.IsAnyAddOnRestrictionActive) == "function"
        and pol:IsAnyAddOnRestrictionActive() then
        return false
    end
    return true
end
Names._CanHarvest = CanHarvest

--- The registry exists only to feed spellcheck and autocomplete. When
--- spellcheck is disabled neither consumer can use it, so harvesting is a
--- hard no-op rather than a deferred sweep: unlike combat/restrictions,
--- there is no temporary unsafe state to catch up from.
local function IsSpellcheckAvailable()
    local sc = YapperTable.Spellcheck
    return sc and type(sc.IsEnabled) == "function" and sc:IsEnabled() == true
end
Names._IsSpellcheckAvailable = IsSpellcheckAvailable

-- ---------------------------------------------------------------------------
-- Storage
-- ---------------------------------------------------------------------------

local function AddKey(self, key)
    if self._set[key] then return end
    self._set[key] = true
    self._order[#self._order + 1] = key
    if #self._order > CAPACITY then
        local evict = table.remove(self._order, 1)
        self._set[evict] = nil
    end
    -- Registry mutation: the spellcheck verdict memo keys on this epoch
    -- (a "not a name" verdict goes stale the moment a name is learned).
    self.epoch = self.epoch + 1
end

--- Shared secret check -- also covers secret TABLES (canaccesstable /
--- issecrettable): restricted contexts can hand back a roster table that
--- throws on plain indexing.
local function IsSecret(v)
    local utils = YapperTable.Utils
    return utils and type(utils.IsSecret) == "function" and utils:IsSecret(v) == true
end

-- ---------------------------------------------------------------------------
-- Deferred sweeps
-- ---------------------------------------------------------------------------

-- A harvest attempted during combat or ANY restriction is deferred to
-- the first moment no safety gate is active at all. Restriction-end
-- dispatches can be swallowed by loading screens and non-chat
-- restrictions raise no regen event, so a slow retry chain is the
-- guarantee; event flushes below are only for promptness. The chain
-- exists only while a sweep is pending -- zero cost in normal play.
local SWEEP_RETRY_SECONDS = 2

local function ScheduleSweepRetry()
    if Names._retryScheduled then return end
    Names._retryScheduled = true
    C_Timer.After(SWEEP_RETRY_SECONDS, function()
        Names._retryScheduled = false
        if Names._pendingSweep then
            Names:SweepRoster()
        end
    end)
end

--- Store one raw name (character, battletag, or account display name).
--- Refuses silently on secrets, non-strings, and unsafe contexts --
--- Add() is the storage boundary, so the combat/restriction gate lives
--- here as well as at the harvest callers.
function Names:Add(raw)
    -- Gates run BEFORE any value operation: a secret string throws even
    -- on `== ""` comparisons in tainted execution, so the value is not
    -- touched until it has passed the safe predicates.
    if not IsSpellcheckAvailable() then return end
    if not CanHarvest() then
        -- Dropped this value, but queue a catch-up sweep so deferred
        -- harvesting resumes at the first fully-unrestricted moment.
        self._pendingSweep = true
        ScheduleSweepRetry()
        return
    end
    if IsSecret(raw) then return end
    if type(raw) ~= "string" or raw == "" then return end
    -- Size bound: real character names (< 32 bytes), Forever surnames,
    -- and BattleTags sit far under this; it caps stored-key size against
    -- garbage inputs.
    if #raw > 128 then return end
    -- Strip BattleTag discriminators ("Name#1234"); character names
    -- cannot contain '#'.
    if raw:find("#", 1, true) then
        raw = raw:gsub("#.*$", "")
        if raw == "" then return end
    end
    -- NormaliseCharName owns casing, "-Realm" suffixes, and Forever's
    -- Firstname-Lastname/Firstname Lastname forms -> "first last".
    local utils = YapperTable.Utils
    local norm = utils and utils.NormaliseCharName and utils:NormaliseCharName(raw)
    if type(norm) ~= "string" or norm == "" or #norm > 64 then return end
    -- Require at least one letter-ish byte (ASCII alpha or UTF-8
    -- lead/continuation byte >= 0x80, covering accented and non-Latin
    -- names): pure punctuation/digit junk can never be a name.
    if not norm:find("[%a\128-\255]") then return end
    AddKey(self, norm)
    -- Forever surnames normalise to "first last": index each part so
    -- either spelling is recognised as a known name.
    for part in string_gmatch(norm, "%S+") do
        AddKey(self, part)
    end
end

--- True when a token is a known player name (case-insensitive).
function Names:IsName(token)
    if IsSecret(token) then return false end
    if type(token) ~= "string" or token == "" then return false end
    return self._set[string_lower(token)] == true
end

--- First stored name extending `lowerPrefix` (FIFO order), or nil.
--- Used by autocomplete as a suggestion tier below learned vocabulary.
function Names:FindByPrefix(lowerPrefix)
    if IsSecret(lowerPrefix) then return nil end
    if type(lowerPrefix) ~= "string" or lowerPrefix == "" then return nil end
    local plen = #lowerPrefix
    for _, key in ipairs(self._order) do
        -- Plain-find prefix test: no per-candidate substring allocation
        -- on the per-keystroke autocomplete path.
        if #key > plen and key:find(lowerPrefix, 1, true) == 1 then
            return key
        end
    end
    return nil
end

function Names:Clear()
    self._set = {}
    self._order = {}
    -- Purged registry: the guild count gate must not skip the rebuild, and
    -- any in-flight chunked harvest is obsolete.
    self._lastGuildCount = nil
    self._guildHarvest = nil
    -- Registry mutation: invalidate the spellcheck verdict memo.
    self.epoch = self.epoch + 1
end

--- Live follow Spellcheck.Enabled. Disabling drops the session buffer and
--- cancels catch-up work; timers already in flight remain accounted for by
--- their scheduled flags but no-op through the feature gate. Enabling
--- requests a normal guarded full sweep.
function Names:OnSpellcheckConfigChanged()
    local enabled = IsSpellcheckAvailable()
    if enabled == self._spellcheckAvailable then return end
    self._spellcheckAvailable = enabled

    if enabled then
        self:SweepRoster()
    else
        self:Clear()
        self._pendingSweep = false
        self._dirtySources = {}
    end
end

-- ---------------------------------------------------------------------------
-- Harvesting
-- ---------------------------------------------------------------------------

local function HarvestGroup(self)
    self:Add(UnitName("player"))
    local n = GetNumGroupMembers() or 0
    local inRaid = IsInRaid()
    local prefix = inRaid and "raid" or "party"
    -- partyN covers members excluding the player; raidN includes them.
    for i = 1, (inRaid and n or n - 1) do
        self:Add(UnitName(prefix .. i))
    end
end

local function HarvestWowFriends(self)
    for i = 1, C_FriendList.GetNumFriends() or 0 do
        local ok, info = pcall(C_FriendList.GetFriendInfoByIndex, i)
        if ok and type(info) == "table" and not IsSecret(info) then
            self:Add(info.name)
        end
    end
end

--- Advance the chunked guild harvest by one chunk; re-queues while entries
--- remain. Cancelled by Clear() (purge) and superseded by a newer harvest.
local function ProcessGuildHarvestChunk(self)
    local job = self._guildHarvest
    if not job then return end
    local endIdx = math_min(job.cursor + GUILD_HARVEST_CHUNK - 1, job.total)
    for i = job.cursor, endIdx do
        local ok, name = pcall(GetGuildRosterInfo, i)
        if ok then
            self:Add(name)
        end
    end
    job.cursor = endIdx + 1
    if job.cursor <= job.total then
        C_Timer.After(0, function()
            ProcessGuildHarvestChunk(self)
        end)
    else
        self._guildHarvest = nil
    end
end

local function HarvestGuild(self)
    -- Guild roster. NOTE: C_GuildInfo.GuildRoster/GuildRoster is a
    -- REQUEST (returns nothing; server-side 10s throttle) -- the read API
    -- is the classic GetNumGuildMembers/GetGuildRosterInfo pair, whose
    -- name field is "Name-Realm" (handled by NormaliseCharName). Since
    -- 8.0 the guild is a club internally, so reads can hand back secret
    -- strings under restrictions: each result still passes through
    -- Add()'s IsSecret gate.
    local gn = GetNumGuildMembers() or 0
    local now = GetTime()
    if gn > 0 and gn == self._lastGuildCount
        and (now - (self._lastGuildHarvestAt or 0)) < GUILD_REFRESH_SECONDS then
        return
    end
    if gn == 0 and IsInGuild() then
        -- Guilded but cache cold: request a refresh. The resulting
        -- GUILD_ROSTER_UPDATE re-sweeps once data lands; the 10s
        -- throttle keeps a still-empty cache from spamming requests.
        pcall(C_GuildInfo.GuildRoster)
        return
    end

    -- Chunked: the first chunk runs synchronously (small rosters and the
    -- test harness stay synchronous), the remainder yields a chunk per
    -- frame so a roster-heavy flush never costs more than a couple of ms
    -- in any single frame.
    self._lastGuildCount = gn
    self._lastGuildHarvestAt = now
    self._guildHarvest = { cursor = 1, total = gn }
    local job = self._guildHarvest
    local endIdx = math_min(job.cursor + GUILD_HARVEST_CHUNK - 1, job.total)
    for i = job.cursor, endIdx do
        local ok, name = pcall(GetGuildRosterInfo, i)
        if ok then
            self:Add(name)
        end
    end
    job.cursor = endIdx + 1
    if job.cursor <= job.total then
        C_Timer.After(0, function()
            ProcessGuildHarvestChunk(self)
        end)
    else
        self._guildHarvest = nil
    end
end

local function AddBnetAccountInfo(self, info)
    if type(info) ~= "table" or IsSecret(info) then return end
    self:Add(info.accountName)
    self:Add(info.battleTag)
    local ga = info.gameAccountInfo
    if type(ga) == "table" and not IsSecret(ga) then
        self:Add(ga.characterName)
    end
end

local function HarvestBnetFriends(self)
    for i = 1, BNGetNumFriends() or 0 do
        local ok, info = pcall(C_BattleNet.GetFriendAccountInfo, i)
        if ok then
            AddBnetAccountInfo(self, info)
        end
    end
end

-- A presence event carries the changed friend's index. Only that row is
-- inspected; the volatile presence fields that fired the event (area,
-- rich presence, AFK state, ...) are irrelevant to the name registry.
local function HarvestBnetFriend(friendIndex)
    if not IsSpellcheckAvailable() then return end
    if type(friendIndex) ~= "number" or IsSecret(friendIndex) then return end
    if friendIndex < 1 or friendIndex % 1 ~= 0 then return end
    if not CanHarvest() then
        Names._pendingSweep = true
        ScheduleSweepRetry()
        return
    end
    if friendIndex > (BNGetNumFriends() or 0) then return end

    local ok, info = pcall(C_BattleNet.GetFriendAccountInfo, friendIndex)
    if ok then
        AddBnetAccountInfo(Names, info)
    end
end

local function SweepSources(self, sources, clearPending)
    if not IsSpellcheckAvailable() then return end
    if not CanHarvest() then
        self._pendingSweep = true
        ScheduleSweepRetry()
        return
    end
    if clearPending then
        self._pendingSweep = false
    end

    if sources.group then HarvestGroup(self) end
    if sources.friends then HarvestWowFriends(self) end
    if sources.guild then HarvestGuild(self) end
    if sources.bnet then HarvestBnetFriends(self) end
end

local ALL_SOURCES = { group = true, friends = true, guild = true, bnet = true }

--- Enumerate roster-type sources: self, group members, WoW friends,
--- guild roster, and Battle.net friends. Deferred (not dropped) when a
--- sweep is requested during combat or restrictions.
function Names:SweepRoster()
    SweepSources(self, ALL_SOURCES, true)
end

-- Roster events arrive in bursts, but the registry does not need
-- millisecond freshness. Coalesce each dirty source into one short-deferred
-- sweep; a Battle.net presence change never dirties the whole roster.
local DIRTY_SWEEP_DELAY_SECONDS = 1

local function ScheduleSourceSweep(source)
    if not IsSpellcheckAvailable() then return end
    Names._dirtySources[source] = true
    if Names._dirtySweepScheduled then return end
    Names._dirtySweepScheduled = true
    C_Timer.After(DIRTY_SWEEP_DELAY_SECONDS, function()
        Names._dirtySweepScheduled = false
        local sources = Names._dirtySources
        Names._dirtySources = {}
        SweepSources(Names, sources, false)
    end)
end

-- ---------------------------------------------------------------------------
-- Init
-- ---------------------------------------------------------------------------

-- Chat events whose second payload arg is the sender's character name.
local SENDER_EVENTS = {
    "CHAT_MSG_SAY", "CHAT_MSG_YELL",
    "CHAT_MSG_EMOTE", "CHAT_MSG_TEXT_EMOTE",
    "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER",
    "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER", "CHAT_MSG_RAID_WARNING",
    "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_INSTANCE_CHAT_LEADER",
    "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER",
    "CHAT_MSG_WHISPER", "CHAT_MSG_BN_WHISPER",
    "CHAT_MSG_CHANNEL",
}

--- Idempotent by construction: every registration is keyed handlerId
--- "Names", so re-calling Init after UnregisterAll() (disable/re-enable
--- via OverrideYapper) restores the handlers instead of duplicating
--- them. The trailing sweep is a cheap re-harvest.
function Names:Init()
    self._spellcheckAvailable = IsSpellcheckAvailable()

    local events = YapperTable.Events
    if not (events and events.Register) then
        self:SweepRoster()
        return
    end

    -- Chat senders. Dropped (not deferred) while unsafe: the stream is
    -- constant, and roster sweeps pick up anyone missed.
    for _, ev in ipairs(SENDER_EVENTS) do
        events:Register("PARENT_FRAME", ev, function(_, sender)
            Names:Add(sender)
        end, "Names")
    end

    -- Roster refreshes dirty only their own source and are coalesced.
    -- FRIENDLIST_UPDATE covers character friends; Battle.net friends use
    -- the separate BN event family. (No PLAYER_ENTERING_WORLD: the boot
    -- handler unregisters the whole event after first dispatch, which
    -- would kill this registration.)
    for ev, source in pairs({
        GROUP_ROSTER_UPDATE = "group",
        FRIENDLIST_UPDATE   = "friends",
        GUILD_ROSTER_UPDATE = "guild",
    }) do
        events:Register("PARENT_FRAME", ev, function()
            ScheduleSourceSweep(source)
        end, "Names")
    end

    -- Membership changes need a Battle.net scan; ordinary presence changes
    -- carry the affected index and inspect only that row. A nil index is
    -- the API's "unknown/batch" form and falls back to a debounced scan.
    events:Register("PARENT_FRAME", "BN_FRIEND_LIST_SIZE_CHANGED", function()
        ScheduleSourceSweep("bnet")
    end, "Names")
    events:Register("PARENT_FRAME", "BN_FRIEND_INFO_CHANGED", function(friendIndex)
        if type(friendIndex) == "number" then
            HarvestBnetFriend(friendIndex)
        else
            ScheduleSourceSweep("bnet")
        end
    end, "Names")

    -- Leaving combat flushes a sweep deferred mid-fight.
    events:Register("PARENT_FRAME", "PLAYER_REGEN_ENABLED", function()
        if Names._pendingSweep then
            Names:SweepRoster()
        end
    end, "Names")

    -- Restriction transitions (12.x clients): purge on entry -- the
    -- buffer may hold data gathered from a context that has become
    -- untrusted -- and resweep once clear.
    if type(C_RestrictedActions) == "table"
        and type(C_RestrictedActions.IsAddOnRestrictionActive) == "function" then
        events:Register("PARENT_FRAME", "ADDON_RESTRICTION_STATE_CHANGED", function(_, state)
            local rstates = Enum.AddOnRestrictionState
            if rstates and state == rstates.Inactive then
                Names:SweepRoster()
            else
                -- Activating/Active (or an unrecognised state): purge.
                Names:Clear()
            end
        end, "Names")
    end

    self:SweepRoster()
end
