--[[
    Taint-free overlay that replaces Blizzard's chat input.

    Since WoW 12.0.0 any addon touching the default EditBox taints it,
    which blocks SendChatMessage during encounters.  We sidestep this by
    hooking Show() (taint-safe), hiding Blizzard's box, and presenting
    our own overlay in the same spot.  The overlay was never part of the
    protected hierarchy so it can send freely even in combat.
    We then defer back to Blizzard's own editbox under lockdown.
]]

local _, YapperTable      = ...

local EditBox             = {}
YapperTable.EditBox       = EditBox
local Utils               = YapperTable.Utils

-- User bypass flag
local UserBypassingYapper = false
local BypassEditBox       = nil



-- Overlay widgets (created lazily).
EditBox.Overlay            = nil
EditBox.OverlayEdit        = nil
EditBox.ChannelLabel       = nil
EditBox.LabelBg            = nil

-- Channel / input state.
EditBox.HookedBoxes        = {}
EditBox.OrigEditBox        = nil
EditBox.ChatType           = nil
EditBox.Language           = nil
EditBox.Target             = nil
EditBox.ChannelName        = nil
EditBox.LastUsed           = {}
EditBox.HistoryIndex       = nil
EditBox.HistoryCache       = nil
EditBox.HistoryDraft       = nil
EditBox.PreShowCheck       = nil
EditBox._attrCache         = {}

-- Session-only per-tab channel memory, keyed by chatFrame:GetName();
-- value: { chatType, target, channelName, language }. Not persisted.
EditBox._tabChannelMemory  = {}

-- Short-lived hint captured from incoming whispers on a matching whisper
-- tab/window; consumed by open-selection policy.
EditBox._incomingWhisperAffinity = nil

-- Lockdown FSM flags (combat / M+ handoff), grouped to stay self-contained.
EditBox._lockdown = {
    ticker           = nil,    -- C_Timer ticker polling for lockdown start
    handedOff        = false,  -- overlay handed back to Blizzard
    idleTimer        = nil,    -- defers handoff until user stops typing
    eventRunning     = false,  -- REGEN_DISABLED/CHALLENGE_MODE_START active
    textHooked       = false,  -- OnTextChanged hook installed for idle reset
    savedDraft       = false,  -- draft was saved due to lockdown
    savedDuring      = false,  -- save occurred while already in lockdown
    showHandled      = false,  -- Show-hook lockdown path already ran
}

-- Overlay display state.
EditBox._overlayUnfocused  = nil   -- removed: focus state lives in _focusHandlers (EditBoxCompat)

-- Multiline onboarding hint state. Deliberately session-only: the hint
-- should reappear once per login/reload.
EditBox.MultilineHint       = nil
EditBox._multilineHintShown = false
EditBox._multilineHintTimer = nil

-- Reply queue for recent whisper targets (most-recent at index 1)
EditBox.ReplyQueue         = {}
local REPLY_QUEUE_MAX      = 20

--- Centralized lockdown cleanup.
--- Cancels all timers/tickers and resets flags.  Call from Hide(),
--- HandoffToBlizzard(), and the REGEN_ENABLED handler.
function EditBox:ClearLockdownState()
    local ld = self._lockdown
    if ld.idleTimer then
        ld.idleTimer:Cancel()
        ld.idleTimer = nil
    end
    if ld.ticker then
        ld.ticker:Cancel()
        ld.ticker = nil
    end
    ld.eventRunning = false
    -- Consume the Show-hook lockdown evidence so PLAYER_ENTERING_WORLD's
    -- hasPendingLockdown synthesis can't refire on a stale flag.
    ld.showHandled = false
end

--- Return Yapper's currently visible chat editor, preferring multiline while
--- it is open and falling back to the single-line overlay. IsShown can
--- return a SECRET boolean while addon restrictions are enforced, which
--- errors on any boolean test from tainted code -- SafeWidgetBoolean
--- pcalls the read and yields nil ("unknown"), so an unreadable state
--- fails closed (treated as hidden) instead of raising.
function EditBox:GetActiveEditor()
    local ml = YapperTable.Multiline
    if ml and ml.EditBox
        and Utils:SafeWidgetBoolean(ml.Frame, "IsShown") == true then
        return ml.EditBox
    end
    if self.OverlayEdit
        and Utils:SafeWidgetBoolean(self.Overlay, "IsShown") == true then
        return self.OverlayEdit
    end
    return nil
end

--- Centralize focus override updating. Sets/clears CHAT_FOCUS_OVERRIDE
--- based on the currently visible Yapper editor, lockdown, and bypass state.
function EditBox:UpdateFocusOverride()
    -- Keep ACTIVE_CHAT_EDIT_BOX aligned too: Blizzard's GetActiveWindow must
    -- return the visible editor natively (EditBoxCompat.lua explains why we
    -- can't wrap the query).
    if self._SyncActiveChatWindow then
        self:_SyncActiveChatWindow()
    end
    do
        local inLockdown = YapperTable.Utils and YapperTable.Utils:IsChatLockdown()
        local inCombat = InCombatLockdown()
        local restricted = self._restrictionArmed
            or (YapperTable.Utils and YapperTable.Utils:IsChatLockdown())
        local activeEditor = self:GetActiveEditor()
        local editorActive = activeEditor and not self._lockdown.handedOff

        -- Only install CHAT_FOCUS_OVERRIDE while a Yapper editor is actually
        -- visible. Keeping it active while hidden makes ChatFrameUtil.OpenChat("")
        -- short-circuit to a hidden editor and can break addons that rely on
        -- OpenChat + ChatFrameUtil.GetActiveWindow(). Never install it while a
        -- restriction is armed/enforced: the stored reference is permanently
        -- tainted, and OpenChat:434's read of it poisons every later
        -- execution that reaches the secret-latched internals (#876).
        if editorActive
            and not restricted
            and not UserBypassingYapper
            and not BypassEditBox
            and not ((inLockdown or inCombat) and not editorActive)
        then
            ChatFrameUtil.SetChatFocusOverride(activeEditor)
        else
            ChatFrameUtil.ClearChatFocusOverride()
        end
    end
end

-- Reply-queue helpers

function EditBox:AddReplyTarget(name, kind)
    if name == nil then return end
    if Utils:IsSecret(name) then return end
    if type(name) == "string" and name == "" then return end
    kind = kind or "WHISPER"
    if kind == "BN" then kind = "BN_WHISPER" end

    -- Dedupe on name+kind
    for i = #self.ReplyQueue, 1, -1 do
        local e = self.ReplyQueue[i]
        if e and e.name == name and e.kind == kind then
            table.remove(self.ReplyQueue, i)
            break
        end
    end

    table.insert(self.ReplyQueue, 1, { name = name, kind = kind })

    while #self.ReplyQueue > REPLY_QUEUE_MAX do
        table.remove(self.ReplyQueue)
    end
end

-- Next reply target for `currentName`: if it equals the queue front, advance
-- by `direction` (wrapping); otherwise return the front. -> name, kind | nil
function EditBox:NextReplyTarget(currentName, direction)
    if not self.ReplyQueue or #self.ReplyQueue == 0 then return nil end
    direction = direction or 1
    local q = self.ReplyQueue
    if currentName and q[1] and q[1].name == currentName then
        local idx = 1 + (direction or 1)
        if idx < 1 then idx = #q end
        if idx > #q then idx = 1 end
        return q[idx].name, q[idx].kind
    end
    return q[1].name, q[1].kind
end

-- Slash command -> chatType.
local SLASH_MAP                = {
    s           = "SAY",
    say         = "SAY",
    y           = "YELL",
    yell        = "YELL",
    e           = "EMOTE",
    em          = "EMOTE",
    emote       = "EMOTE",
    me          = "EMOTE",
    p           = "PARTY",
    party       = "PARTY",
    i           = "INSTANCE_CHAT",
    instance    = "INSTANCE_CHAT",
    g           = "GUILD",
    guild       = "GUILD",
    o           = "OFFICER",
    officer     = "OFFICER",
    ra          = "RAID",
    raid        = "RAID",
    rw          = "RAID_WARNING",
    raidwarning = "RAID_WARNING",
}

-- Tab-cycle order.
local TAB_CYCLE                = {
    "SAY", "EMOTE", "YELL", "PARTY", "INSTANCE_CHAT",
    "RAID", "RAID_WARNING", "GUILD", "OFFICER",
}

-- Pretty names for the channel label.
local LABEL_PREFIXES           = {
    SAY           = "Say:",
    EMOTE         = "Emote",
    YELL          = "Yell:",
    PARTY         = "Party:",
    PARTY_LEADER  = "Party Leader:",
    RAID          = "Raid:",
    RAID_LEADER   = "Raid Leader:",
    RAID_WARNING  = "Raid Warning:",
    INSTANCE_CHAT = "Instance:",
    GUILD         = "Guild:",
    OFFICER       = "Officer:",
    GUILD_DISCORD = "Discord:",
    WHISPER       = "Whisper",
    CHANNEL       = "Channel",
}

-- Hot-path locals
local strlower                 = string.lower

-- Chat types that are always sticky when in a group, even if StickyChannel is off.
local GROUP_CHAT_TYPES         = {
    PARTY         = true,
    PARTY_LEADER  = true,
    INSTANCE_CHAT = true,
    RAID          = true,
    RAID_LEADER   = true,
    RAID_WARNING  = true,
}

local CHATTYPE_TO_OVERRIDE_KEY = {
    SAY = "SAY",
    EMOTE = "EMOTE",
    YELL = "YELL",
    PARTY = "PARTY",
    PARTY_LEADER = "PARTY",
    WHISPER = "WHISPER",
    BN_WHISPER = "BN_WHISPER",
    INSTANCE_CHAT = "INSTANCE_CHAT",
    RAID = "RAID",
    RAID_LEADER = "RAID",
    RAID_WARNING = "RAID_WARNING",
    CHANNEL = "CHANNEL",
    CLUB = "CLUB",
    GUILD_DISCORD = "GUILD_DISCORD",
}

local function IsWhisperSlashPrefill(text)
    if type(text) ~= "string" then return false end
    local first = text:find("%S")
    local trimmed = first and text:sub(first, text:find("%s*$", first) - 1) or ""
    if trimmed == "" then return false end
    local cmd = trimmed:match("^/([%w_]+)%s+")
    if not cmd then return false end
    cmd = strlower(cmd)
    return cmd == "w" or cmd == "whisper" or cmd == "tell" or cmd == "t"
        or cmd == "cw" or cmd == "send" or cmd == "charwhisper"
end

--- Regional-unique-names (WoW: Forever) whisper targets may be "First Last"
--- or "First-Last", so a lone space cannot terminate the target. This is a
--- port of Blizzard's ChatFrameEditBoxBaseMixin:ExtractTellTarget (WHISPER
--- branch): the name is only complete once it contains an interior
--- separator boundary, and the longest prefix matching a known character
--- wins. Returns nil while the input is still an incomplete name so callers
--- keep waiting, exactly like Blizzard's own editbox.
--- @param rest string  Text after the whisper slash command.
--- @return string|nil target, string|nil remainder
local function ExtractRegionalWhisperTarget(rest)
    if type(rest) ~= "string" then return nil end
    local target = rest:match("%s*(.*)")
    if not target or target == "" then return nil end
    if target:sub(1, 1) == "|" then return nil end

    local acEntry = AUTOCOMPLETE_LIST.WHISPER_EXTRACT
    local function MatchesKnownName(candidate)
        local ok, matches = pcall(C_AutoComplete.GetAutoCompleteResults,
            candidate, 1, 0, true,
            acEntry and acEntry.include, acEntry and acEntry.exclude)
        return ok and type(matches) == "table" and #matches > 0
    end

    -- Without an interior "sep word space" boundary the surname may still be
    -- being typed.
    if not target:find("[%s-](%w+)%s") then return nil end

    -- The whole rest naming a known character means the user is still typing
    -- (Blizzard returns false to keep the raw text).
    if MatchesKnownName(target) then return nil end

    -- Keep pulling off the last word until a known name or two words remain.
    while target:find("[%s-](%w+)%s") do
        target = target:match("(.+)%s+[^%s]*")
        if MatchesKnownName(target) then break end
    end

    if not target or target == "" then return nil end
    return target, (rest:sub(#target + 1):match("^%s*(.-)%s*$"))
end

local function ParseWhisperSlash(text)
    if type(text) ~= "string" then return nil end
    local cmd, rest = text:match("^%s*/([%w_]+)%s+([%s%S]*)")
    if not cmd then return nil end
    cmd = strlower(cmd)
    if cmd ~= "w" and cmd ~= "whisper" and cmd ~= "tell" and cmd ~= "t"
        and cmd ~= "cw" and cmd ~= "send" and cmd ~= "charwhisper" then
        return nil
    end
    if Utils and Utils.HasRegionalUniqueNames and Utils:HasRegionalUniqueNames() then
        return ExtractRegionalWhisperTarget(rest)
    end
    local target, remainder = (rest or ""):match("^(%S+)%s*([%s%S]*)")
    if not target or target == "" then return nil end
    return target, remainder or ""
end

-- Detect a channel/built-in slash command (e.g. "/g", "/guild", "/1") at the
-- start of `text`. Whisper slashes are handled separately above.
local function IsChannelSlashPrefill(text)
    if type(text) ~= "string" then return false end
    local cmd = text:match("^%s*/([%w_]+)")
    if not cmd then return false end
    cmd = strlower(cmd)
    return SLASH_MAP[cmd] ~= nil or tonumber(cmd) ~= nil
end

-- Parse a channel/built-in slash command. Returns chatType, target, remainder.
-- target is nil for built-in types (e.g. GUILD) and a numeric string for
-- numbered channels (e.g. "1" for /1).
local function ParseChannelSlash(text)
    if type(text) ~= "string" then return nil end
    local cmd, rest = text:match("^%s*/([%w_]+)%s*([%s%S]*)")
    if not cmd then return nil end
    cmd = strlower(cmd)
    local num = tonumber(cmd)
    if num then
        return "CHANNEL", tostring(num), rest or ""
    end
    local chatType = SLASH_MAP[cmd]
    if chatType then
        return chatType, nil, rest or ""
    end
    return nil
end

--- Recover a usable BN target from a "|K" presence token or secret value
--- coming out of Blizzard's remembered-tell stores. The C API consumes the
--- raw value and yields the numeric account ID; prefer the readable
--- account name so labels and ReplyQueue dedup stay human-friendly,
--- falling back to the bare ID.
--- @param rawTarget any
--- @return string|number|nil
local function ResolveBnetReplyTarget(rawTarget)
    -- pcall: under addon restrictions the C call may raise on a secret
    -- input from our tainted stack; degrade to "no recovery" instead of
    -- erroring the reply path.
    local ok, id = pcall(BNet_GetBNetIDAccount, rawTarget)
    if not ok then
        Utils:VerbosePrint("BNet_GetBNetIDAccount failed: " .. Utils:SafeToString(id))
        return nil
    end
    if type(id) ~= "number" or id <= 0 then return nil end
    local info = C_BattleNet.GetAccountInfoByID(id)
    if type(info) == "table" and info.accountName
        and not Utils:IsSecret(info.accountName) then
        return info.accountName
    end
    return id
end

local function GetLastTellTargetInfo()
    if not Utils then YapperTable.Error:Throw("MISSING_UTILS") end

    if Utils:IsChatLockdown() then
        return nil, nil
    end

    local lastTell = nil
    local lastType = nil

    if EditBox.ReplyQueue and EditBox.ReplyQueue[1] then
        local entry = EditBox.ReplyQueue[1]
        if not Utils:IsSecret(entry.name) then
            lastTell = entry.name
            lastType = entry.kind
        end
    end

    if not lastTell or lastTell == "" then
        -- Fall back to Blizzard's last-tell list, which natively tracks both
        -- whisper kinds. Keep its chatType: guessing from the name
        -- misclassifies BNet friends (account names rarely contain '#').
        -- pcall: under addon restrictions the stored sender can be SECRET,
        -- and Blizzard's own `value ~= ""` comparison then errors on our
        -- tainted stack. Degrade to "no reply target" instead of erroring.
        local ok
        ok, lastTell, lastType = pcall(ChatFrameUtil.GetLastTellTarget)
        if not ok then
            Utils:VerbosePrint("Reply target unavailable: " .. Utils:SafeToString(lastTell))
            return nil, nil
        end
        if Utils:IsSecret(lastTell) then
            -- BN entries are |K tokens (or secrets under restrictions):
            -- recover the account through the C API instead of dropping
            -- the reply target outright.
            if lastType == "BN_WHISPER" then
                local recovered = ResolveBnetReplyTarget(lastTell)
                if recovered then
                    return "BN_WHISPER", recovered
                end
            end
            return nil, nil
        end
    end

    if not lastTell or lastTell == "" then
        return nil, nil
    end

    if lastType ~= "BN_WHISPER" then
        -- Only auto-detect BN when the source token is explicit BN syntax.
        if Utils:IsUnambiguousBnetTarget(lastTell) then
            if not YapperTable.Router then YapperTable.Error:Throw("MISSING_ROUTER") end
            local presenceID, bnetAccountID = YapperTable.Router:ResolveBnetTarget(lastTell)
            if bnetAccountID or presenceID then
                lastType = "BN_WHISPER"
                lastTell = bnetAccountID or presenceID
            else
                lastType = "WHISPER"
            end
        else
            lastType = "WHISPER"
        end
    end

    return lastType, lastTell
end

--- Returns the chat type and target of the last outgoing whisper sent via Yapper
--- (i.e. the last person the player whispered TO, as opposed to who whispered them).
--- Uses Blizzard's own ChatFrameUtil.GetLastToldTarget so it stays in sync with
--- sends made through either Yapper or Blizzard's native editbox.
--- @return string|nil chatType  e.g. "WHISPER" or "BN_WHISPER"
--- @return string|nil target    Character name or BNet presence ID
local function GetLastToldTargetInfo()
    local lastTold = nil
    local lastType = nil
    -- pcall + IsSecret: same secret-value containment as GetLastTellTargetInfo.
    local ok
    ok, lastTold, lastType = pcall(ChatFrameUtil.GetLastToldTarget)
    if not ok then
        return nil, nil
    end
    if Utils:IsSecret(lastTold) then
        -- Same |K/secret recovery as GetLastTellTargetInfo.
        if lastType == "BN_WHISPER" then
            local recovered = ResolveBnetReplyTarget(lastTold)
            if recovered then
                return "BN_WHISPER", recovered
            end
        end
        return nil, nil
    end
    if not lastTold or lastTold == "" then
        return nil, nil
    end

    if lastType ~= "BN_WHISPER" then
        -- Verify BNet status, same as GetLastTellTargetInfo.
        if Utils:IsUnambiguousBnetTarget(lastTold)
            and YapperTable and YapperTable.Router and YapperTable.Router.ResolveBnetTarget then
            local presenceID, bnetAccountID = YapperTable.Router:ResolveBnetTarget(lastTold)
            if bnetAccountID or presenceID then
                lastType = "BN_WHISPER"
                lastTold = bnetAccountID or presenceID
            else
                lastType = "WHISPER"
            end
        else
            lastType = lastType or "WHISPER"
        end
    end

    return lastType, lastTold
end

--- Source a whisper target from Blizzard's remembered last-tell state.
--- Character whispers accept the remembered value only when the selected
--- compose target is unusable or matches it exactly. BN_WHISPER instead
--- recovers the remembered |K token via BNet_GetBNetIDAccount into a
--- numeric account ID. Blizzard-sourced is not untainted execution.
---
--- @param chatType "WHISPER"|"BN_WHISPER"
--- @param source "tell"|"told"|nil   Which Blizzard store to prefer.
--- @param fallback any               Fallback target if Blizzard has none.
--- @return any target
--- @return boolean isSecure          True if target came from a Blizzard
---                                   store (Blizzard-sourced, not a taint
---                                   guarantee).
function EditBox:ResolveWhisperTarget(chatType, source, fallback)
    if chatType ~= "WHISPER" and chatType ~= "BN_WHISPER" then
        return fallback, false
    end
    if not source then
        return fallback, false
    end

    local ok, secureTarget, secureType
    if source == "tell" then
        ok, secureTarget, secureType = pcall(ChatFrameUtil.GetLastTellTarget)
    elseif source == "told" then
        ok, secureTarget, secureType = pcall(ChatFrameUtil.GetLastToldTarget)
    end

    -- Compare the type tag first: it is always a plain string, while the
    -- remembered target can be a secret value or a "|K" presence token,
    -- neither of which Lua may boolean-test from tainted code.
    if not ok or secureType ~= chatType then
        return fallback, false
    end

    if chatType == "BN_WHISPER" then
        -- Blizzard's remembered BN target is the |K token (or a secret
        -- under restrictions), which the friend-list scan in Router can't
        -- match. The C side of BNet_GetBNetIDAccount consumes either and
        -- yields the numeric account ID SendWhisper needs -- the same
        -- recovery ResolveWhisperFrameTarget uses for whisper tabs. On
        -- failure the Yapper-stored fallback (account name or arg13 ID)
        -- still works; it just isn't Blizzard-sourced. pcall: the C call
        -- can raise on a secret input under addon restrictions.
        local ok, id = pcall(BNet_GetBNetIDAccount, secureTarget)
        if not ok then
            Utils:VerbosePrint("BNet_GetBNetIDAccount failed: " .. Utils:SafeToString(id))
        elseif type(id) == "number" and id > 0 then
            return id, true
        end
        return fallback, false
    end

    -- IsSecret also covers nil/blank, so a secret or missing remembered
    -- WHISPER target falls back instead of erroring OnEnterPressed on a
    -- boolean test.
    if Utils:IsSecret(secureTarget) then
        return fallback, false
    end
    -- The selected compose target wins over a remembered sender that merely
    -- arrived later: only an exact match still counts as Blizzard-sourced.
    if not Utils:IsSecret(fallback) and fallback ~= secureTarget then
        return fallback, false
    end
    return secureTarget, true
end

--- Resolve a temporary whisper tab's routing into a Yapper-usable
--- (chatType, target) pair.  The tab carries its context in
--- chatFrame.chatType/chatTarget, but BN_WHISPER tabs can hold a
--- "|K...|k" presence token or a secret value there — both become nil once
--- SanitizeTarget rejects them.  For BN_WHISPER the account ID is still
--- recoverable via BNet_GetBNetIDAccount: it's a secure C call that
--- consumes the raw (Lua-unreadable) value, and a numeric ID is all
--- Router:Send needs.
--- @param chatFrame table  Blizzard chat frame (e.g. from a tab click).
--- @return string|nil chatType  "WHISPER"/"BN_WHISPER" when resolvable.
--- @return any        target    Player name or numeric BNet account ID.
function EditBox:ResolveWhisperFrameTarget(chatFrame)
    if not chatFrame or not chatFrame.isTemporary then
        return nil, nil
    end
    local chatType = chatFrame.chatType
    if chatType ~= "WHISPER" and chatType ~= "BN_WHISPER" then
        return nil, nil
    end

    local target = Utils:SanitizeTarget(chatFrame.chatTarget)
    if target and target ~= "" then
        return chatType, target
    end

    -- BN whisper tabs commonly carry a |K-protected presence token (or a
    -- secret value under addon restrictions).  The C side of
    -- BNet_GetBNetIDAccount resolves either to a numeric account ID.
    if chatType == "BN_WHISPER" then
        -- pcall: the C call can raise on a secret input under addon
        -- restrictions; an unresolvable tab yields no target.
        local ok, id = pcall(BNet_GetBNetIDAccount, chatFrame.chatTarget)
        if not ok then
            Utils:VerbosePrint("BNet_GetBNetIDAccount failed: " .. Utils:SafeToString(id))
        elseif type(id) == "number" and id > 0 then
            return chatType, id
        end
    end
    return nil, nil
end

--- Bypass Yapper and go straight to Blizzard's editbox.
function EditBox:OpenBlizzardChat()
    UserBypassingYapper = true
    -- Setup window marker that nothing else consumes: deferred intercepts
    -- (IM-mode ActivateChat branch) must not re-open Yapper while the bypass
    -- handoff is still settling, even if bookkeeping eats the flag itself.
    self._bypassUntil = GetTime() + 1
    local eb = self.OrigEditBox or _G.ChatFrame1EditBox
    BypassEditBox = eb and eb.GetName and eb:GetName() or nil

    -- Failsafe: the flag normally clears via the focus-loss poll on the
    -- bypassed box; if that edge is ever missed this timer mops it up.
    -- Re-arms while the bypassed box still holds focus.
    local function FailsafeBypassClear()
        if not UserBypassingYapper then return end
        if eb and eb.HasFocus and eb:HasFocus() then
            C_Timer.After(2, FailsafeBypassClear)
            return
        end
        EditBox._bypassUntil = nil
        EditBox._SetBypassEditBox(nil)
        EditBox._SetUserBypassingYapper(false) -- also refreshes the override
    end
    C_Timer.After(2, FailsafeBypassClear)

    -- Hand off any overlay state first. HandoffToBlizzard(true, true):
    -- silent (no lockdown message) + no deferred open of its own.
    if self.Overlay and self.Overlay:IsShown() then
        self:HandoffToBlizzard(true, true)
    end

    -- Defer to the next frame so our Show hook sees `UserBypassingYapper`
    -- and lets Blizzard's editbox win.
    C_Timer.After(0, function()
        -- If CHAT_FOCUS_OVERRIDE still points at our overlay, OpenChat's
        -- body focuses THAT instead of eb -- clear it first so the bypass
        -- can actually take keyboard focus.
        ChatFrameUtil.ClearChatFocusOverride()
        -- In chat/combat lockdown Blizzard's editbox is authoritative; do
        -- not read or write secret-sensitive attributes from this tainted
        -- callback. Non-Chat restriction types keep the normal bypass path.
        if Utils:IsChatOrCombatLockdown() then
            -- Do NOT invoke ChatFrameUtil.OpenChat (or SetFocus) from this
            -- tainted callback under enforcement: the call walks secret chat
            -- state and errors inside UpdateHeader (#876), and pcall only
            -- contains the Lua error -- the noise still reaches error
            -- handlers. While restricted our keybind overrides are also
            -- suppressed, so the native bindings already give the user the
            -- Blizzard box; just mark the bypass so our hooks yield to it.
            UserBypassingYapper = true
            if eb and eb.GetName then
                local okName, ebName = pcall(eb.GetName, eb)
                if okName and type(ebName) == "string" then
                    EditBox._SetBypassEditBox(ebName)
                end
            end
            Utils:VerbosePrint("Bypass requested during restrictions: press your chat key to open Blizzard's box.")
            return
        end

        -- Sync attributes before opening Blizzard's editbox.
        -- For whisper/BN whisper, do NOT write chatType/tellTarget to the
        -- native editbox. Blizzard owns tellTarget for whispers and normalises
        -- it (e.g. "Charname" -> "Charname-RealmName"), which can become a
        -- secret value under Midnight lockdown. Writing it from Yapper's tainted
        -- code taints the attribute and causes UpdateHeader to error.
        local chosenCT = self.ChatType or "SAY"
        local overrideCT = CHATTYPE_TO_OVERRIDE_KEY[chosenCT] or chosenCT

        -- Secret quarantine: self.Target (or the native attribute we compare
        -- against) can be a secret value under forced addon restrictions.
        -- Comparing a secret from tainted code is an immediate Lua error, so
        -- sanitize first and treat an unusable whisper target as "no target".
        local safeTarget = Utils:SanitizeTarget(self.Target)
        if (overrideCT == "WHISPER" or overrideCT == "BN_WHISPER") and not safeTarget then
            overrideCT = "SAY"
        end

        -- No native attribute writes for whispers: Blizzard owns tellTarget
        -- and writing it from tainted code can poison it. Yapper's internal
        -- ChatType/Target stay the source of truth; /w and /r still work.
        if overrideCT == "WHISPER" or overrideCT == "BN_WHISPER" then
            -- fall through to OpenChat/Show/SetFocus below
        else
            local function AttrDiffers(key, wanted)
                local differs = true
                pcall(function() differs = (eb:GetAttribute(key) ~= wanted) end)
                return differs
            end

            if AttrDiffers("chatType", overrideCT) then
                eb:SetAttribute("chatType", overrideCT)
            end

            if overrideCT == "CHANNEL" then
                if safeTarget then
                    if AttrDiffers("channelTarget", safeTarget) then
                        eb:SetAttribute("channelTarget", safeTarget)
                    end
                end
                eb:SetAttribute("tellTarget", nil)
            else
                eb:SetAttribute("tellTarget", nil)
                eb:SetAttribute("channelTarget", nil)
            end
            if self.Language then
                eb:SetAttribute("language", self.Language)
            else
                eb:SetAttribute("language", nil)
            end
        end

        -- Prefer ChatFrameUtil.OpenChat so Blizzard's callbacks (focus
        -- gained, etc.) run and other addons see a normal open.
        -- Suppress our own hooks: OpenChat's post-hook would see
        -- UserBypassingYapper and kick the intercept back to Yapper, and
        -- in IM style ActivateChat is the real entry point -- its deferred
        -- IM branch would Show() our overlay on the next frame.
        -- _bypassOpening also stops the clear-poll treating DeactivateChat's
        -- bookkeeping edge on eb (never truly focused) as a real loss.
        self._bypassOpening = true
        self._suppressOpenChatHook = true
        self._suppressActivateChatHook = true
        local okOpen, errOpen = pcall(ChatFrameUtil.OpenChat, "", eb)
        self._suppressOpenChatHook = nil
        self._suppressActivateChatHook = nil
        self._bypassOpening = nil
        -- A DeactivateChat inside OpenChat reports a focus-loss edge on the
        -- bypassed box and the clear-poll eats the flags; re-assert them so
        -- the bypass survives until the user actually leaves Blizzard's box.
        UserBypassingYapper = true
        BypassEditBox = eb and eb.GetName and eb:GetName() or nil
        if not okOpen then
            Utils:VerbosePrint("OpenChat failed: " .. Utils:SafeToString(errOpen))
        end
        if eb and eb.SetFocus then eb:SetFocus() end
    end)
end

local function SetFrameFillColour(frame, r, g, b, a, rounded)
    if not frame then return end
    -- Store the fill colour so external readers (e.g. Multiline) can copy it
    -- without relying on GetVertexColor / GetBackdropColor API quirks.
    frame._yapperFillColor = { r = r or 0, g = g or 0, b = b or 0, a = a or 1 }
    frame._yapperFillRounded = rounded and true or false
    if rounded then
        if frame._yapperSolidFill then frame._yapperSolidFill:Hide() end
        if not frame._yapperRoundedFill then
            local rf = CreateFrame("Frame", nil, frame, "BackdropTemplate")
            rf:SetAllPoints(frame)
            rf:SetFrameLevel(frame:GetFrameLevel())
            rf:SetBackdrop({
                bgFile = "Interface/ChatFrame/ChatFrameBackground",
                edgeFile = "Interface/Tooltips/UI-Tooltip-Border",
                edgeSize = 12,
                insets = { left = 2, right = 2, top = 2, bottom = 2 }
            })
            frame._yapperRoundedFill = rf
        end
        frame._yapperRoundedFill:Show()
        frame._yapperRoundedFill:SetBackdropColor(r or 0, g or 0, b or 0, a or 1)
        frame._yapperRoundedFill:SetBackdropBorderColor(r or 0, g or 0, b or 0, a or 1)
    else
        if frame._yapperRoundedFill then frame._yapperRoundedFill:Hide() end
        if not frame._yapperSolidFill then
            local tex = frame:CreateTexture(nil, "BACKGROUND")
            tex:SetAllPoints(frame)
            frame._yapperSolidFill = tex
        end
        frame._yapperSolidFill:Show()
        frame._yapperSolidFill:SetColorTexture(r or 0, g or 0, b or 0, a or 1)
    end
end

-- Export shared locals for sub-files to re-localise.
EditBox._UserBypassingYapper = function() return UserBypassingYapper end
EditBox._SetUserBypassingYapper = function(val)
    UserBypassingYapper = val
    if EditBox.UpdateFocusOverride then
        EditBox:UpdateFocusOverride()
    end
end
EditBox._BypassEditBox = function() return BypassEditBox end
EditBox._SetBypassEditBox = function(val) BypassEditBox = val end
EditBox._SLASH_MAP              = SLASH_MAP
EditBox._TAB_CYCLE              = TAB_CYCLE
EditBox._LABEL_PREFIXES         = LABEL_PREFIXES
EditBox._GROUP_CHAT_TYPES       = GROUP_CHAT_TYPES
EditBox._CHATTYPE_TO_OVERRIDE_KEY = CHATTYPE_TO_OVERRIDE_KEY
EditBox._REPLY_QUEUE_MAX        = REPLY_QUEUE_MAX
EditBox.IsWhisperSlashPrefill   = IsWhisperSlashPrefill
EditBox.ExtractRegionalWhisperTarget = ExtractRegionalWhisperTarget
EditBox.ParseWhisperSlash       = ParseWhisperSlash
EditBox.IsChannelSlashPrefill   = IsChannelSlashPrefill
EditBox.ParseChannelSlash       = ParseChannelSlash
EditBox.GetLastTellTargetInfo   = GetLastTellTargetInfo
EditBox.GetLastToldTargetInfo   = GetLastToldTargetInfo
EditBox.SetFrameFillColour      = SetFrameFillColour

--- Smartly switch from Party/Raid to Instance if the Home group is missing.
function EditBox:GetResolvedChatType(ct)
    if ct == "INSTANCE_CHAT" then
        if not IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
            if IsInRaid(LE_PARTY_CATEGORY_HOME) then
                return "RAID"
            elseif IsInGroup(LE_PARTY_CATEGORY_HOME) then
                return "PARTY"
            end
        end
    elseif ct == "PARTY" or ct == "PARTY_LEADER" then
        if not IsInGroup(LE_PARTY_CATEGORY_HOME) and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
            return "INSTANCE_CHAT"
        end
    elseif ct == "RAID" or ct == "RAID_LEADER" then
        if not IsInRaid(LE_PARTY_CATEGORY_HOME) and IsInRaid(LE_PARTY_CATEGORY_INSTANCE) then
            return "INSTANCE_CHAT"
        end
    end
    return ct
end

--- Check if a chat type is currently available (e.g., in a guild, in a raid).
function EditBox:IsChatTypeAvailable(chatType)
    if chatType == "SAY" or chatType == "EMOTE" or chatType == "YELL" then
        return true
    end
    if chatType == "PARTY" or chatType == "PARTY_LEADER" then
        return IsInGroup(LE_PARTY_CATEGORY_HOME)
    end
    if chatType == "RAID" or chatType == "RAID_LEADER" then
        return IsInRaid(LE_PARTY_CATEGORY_HOME)
    end
    if chatType == "RAID_WARNING" then
        return IsInRaid()
    end
    if chatType == "INSTANCE_CHAT" then
        return IsInGroup(LE_PARTY_CATEGORY_INSTANCE)
    end
    if chatType == "GUILD" or chatType == "OFFICER" then
        return IsInGuild()
    end
    return true
end

function EditBox:SetOnSend(fn)
    self.OnSend = fn
end

--- Reconcile a language picked via Blizzard or another addon.
--- SetGameLanguage and TRP3's Languages.setLanguage write the native
--- editbox's languageID directly, so this read-side fallback complements the
--- method hooks and keeps Yapper's send state in sync.
function EditBox:SyncLanguageFromNative(blizzEditBox)
    local candidates = {}
    if blizzEditBox then
        candidates[#candidates + 1] = blizzEditBox
    else
        -- Character language is global; prefer the default native editbox
        -- (owner used by Blizzard's language menu and TRP3) over proxies.
        candidates[#candidates + 1] = DEFAULT_CHAT_FRAME.editBox
        candidates[#candidates + 1] = self.OrigEditBox
        candidates[#candidates + 1] = _G.ChatFrame1EditBox
    end

    local languageID
    for _, candidate in ipairs(candidates) do
        if candidate then
            local ok, value = pcall(function()
                local current = candidate.languageID
                if current == nil and type(candidate.GetLanguageID) == "function" then
                    current = candidate:GetLanguageID()
                end
                return current
            end)
            if ok and value ~= nil then
                languageID = value
                break
            end
        end
    end
    if type(languageID) == "string" then
        local numericID = tonumber(languageID)
        if numericID then
            languageID = numericID
        elseif YapperTable.Core then
            languageID = YapperTable.Core:GetCharacterLanguage(languageID)
        end
    end
    if Utils and type(Utils.SanitizeNumber) == "function" then
        languageID = Utils:SanitizeNumber(languageID)
    end
    if languageID == nil then return false end

    local changed = self.Language ~= languageID
    self.Language = languageID
    if self.LastUsed then
        self.LastUsed.language = languageID
    end
    if changed and type(self.PersistLastUsed) == "function" then
        self:PersistLastUsed()
    end
    return changed
end

--- If fn(blizzEditBox) returns true, the overlay is suppressed.
--- Used by Queue to consume hardware events for send continuation.
function EditBox:SetPreShowCheck(fn)
    self.PreShowCheck = fn
end

--- Called during addon boot.
function EditBox:InitKeybinds()
    if not self.Keybinds or not self.Keybinds.Init then
        return
    end

    Utils:VerbosePrint("Initializing keybind system")
    self.Keybinds:Init()
end

--- Called on PLAYER_ENTERING_WORLD (timing-safe point for overrides).
function EditBox:RegisterKeybindOverrides()
    if not self.Keybinds or not self.Keybinds.RegisterOverrides then
        return
    end

    self.Keybinds:RegisterOverrides()
end
